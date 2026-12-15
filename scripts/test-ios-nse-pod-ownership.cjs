#!/usr/bin/env node
'use strict';
// Isolated CocoaPods graph qualification; RN dependency installation is stubbed
// in the Ruby probe. This proves generated Podfile ownership, not an Expo build.
const fs = require('node:fs');
const assert = require('node:assert/strict');
const os = require('node:os');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const repo = path.resolve(__dirname, '..');
const root = fs.mkdtempSync(path.join(os.tmpdir(), 'notifee-issue95-pods-'));
console.log(`Evidence: ${root}`);

// Use the same compiler and flags as npm staging. Neither import can fall back
// to an ignored dist or the checked-in plugin build, even after a failed build.
const cliDir = path.join(repo, 'packages/cli');
const tsc = require.resolve('typescript/bin/tsc', { paths: [cliDir] });
const cliOutput = path.join(root, 'cli');
const expoOutput = path.join(root, 'expo');
execFileSync(
  process.execPath,
  [
    tsc,
    '--project',
    'tsconfig.json',
    '--outDir',
    cliOutput,
    '--sourceMap',
    'false',
    '--declaration',
    'false',
  ],
  { cwd: cliDir, stdio: 'inherit' },
);
execFileSync(
  process.execPath,
  [path.join(repo, 'scripts/build-nse-podfile.cjs'), '--out-dir', expoOutput],
  { stdio: 'inherit' },
);
const expo = require(path.join(expoOutput, 'shared/nse/patchPodfile.js'));
const cli = require(path.join(cliOutput, 'lib/patchPodfile.js'));

const pkg = path.join(root, 'package');
fs.mkdirSync(pkg);
for (const entry of [
  'package.json',
  'RNNotifee.podspec',
  'RNNotifeeCore.podspec',
  'ios/RNNotifee',
]) {
  fs.cpSync(path.join(repo, 'packages/react-native', entry), path.join(pkg, entry), {
    recursive: true,
  });
}
fs.cpSync(path.join(repo, 'ios/NotifeeCore'), path.join(pkg, 'ios/NotifeeCore'), {
  recursive: true,
});
const results = [];
for (const placement of ['topLevel', 'cli']) {
  for (const linkage of ['dynamic', 'static', 'none']) {
    const framework = linkage === 'none' ? '' : `  use_frameworks! :linkage => :${linkage}\n`;
    const baseline = `# frozen_string_literal: true\nplatform :ios, '15.1'\ninstall! 'cocoapods', :deterministic_uuids => true\nproject 'Probe.xcodeproj'\ntarget 'Host' do\n${framework}  probe_autolinking\n  pod 'RNNotifee', :path => '../package'\n${placement === 'cli' ? "  target 'NotifyKitNSE' do\n    inherit! :search_paths\n    pod 'RNNotifeeCore', :path => '../package'\n  end\n" : ''}end\n${placement === 'topLevel' ? `target 'NotifyKitNSE' do\n${framework}  pod 'RNNotifeeCore', :path => '../package'\nend\n` : ''}`;
    const patcher = placement === 'topLevel' ? expo : cli;
    const options = {
      targetName: 'NotifyKitNSE',
      packagePathFromIos: '../package',
      placement,
      useFrameworks: linkage === 'none' ? false : linkage,
    };
    let input = baseline;
    if (patcher === cli) {
      // Retain the legacy negative control. Only a fresh host may be scaffolded.
      assert.throws(() => cli.patchPodfileForNotifyKitNse(baseline, options), /manual/i);
      input = baseline.slice(0, baseline.indexOf("  target 'NotifyKitNSE'")) + 'end\n';
    }
    const patched = patcher.patchPodfileForNotifyKitNse(input, options);
    assert.match(patched.contents, /^target 'NotifyKitNSE' do$/m);
    assert.doesNotMatch(patched.contents, /inherit!/);
    const repeated = patcher.patchPodfileForNotifyKitNse(patched.contents, options);
    if (repeated.didChange || repeated.contents !== patched.contents)
      throw new Error('non-idempotent Podfile');
    for (const [phase, text] of [
      ['before', baseline],
      ['after', patched.contents],
      ['repeat', repeated.contents],
    ]) {
      const name = `${placement}-${linkage}-${phase}`;
      const directory = path.join(root, name);
      fs.mkdirSync(directory);
      fs.writeFileSync(path.join(directory, 'Podfile'), text);
      const log = execFileSync(
        process.env.NOTIFEE_TEST_RUBY || 'ruby',
        [path.join(repo, 'ios/NotifeeCoreTests/NsePodOwnershipProbe.rb'), directory, phase],
        {
          encoding: 'utf8',
          maxBuffer: 16 * 1024 * 1024,
          // Match React Native's framework detection for this consumer, independent of the shell.
          env: { ...process.env, USE_FRAMEWORKS: linkage === 'none' ? undefined : linkage },
        },
      );
      fs.writeFileSync(path.join(directory, 'install.log'), log);
      const result = JSON.parse(fs.readFileSync(path.join(directory, 'ownership.json')));
      if (phase !== 'before') {
        assert.deepEqual(result.extensionPods, [
          { name: 'Pods-NotifyKitNSE', pods: ['RNNotifeeCore'] },
        ]);
      }
      results.push({ name, ...result });
      console.log(
        `PASS ${name}: host core owners=${result.coreOwners.length}, helper owners=${result.helperOwners.length}`,
      );
    }
  }
}
assert.equal(results.length, 18, 'Incomplete NSE ownership matrix');
fs.writeFileSync(path.join(root, 'matrix.json'), JSON.stringify(results, null, 2) + '\n');
console.log(`PASS ${results.length} CocoaPods installations; graph evidence at ${root}`);
