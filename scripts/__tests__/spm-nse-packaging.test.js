const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const { test } = require('node:test');

// Portable guards for the Swift Package Manager path of the Notification Service
// Extension. The native builds that exercise the same rules live in
// scripts/test-ios-spm-nse.sh (macOS only).
const root = path.resolve(__dirname, '../..');
const read = relative => fs.readFileSync(path.join(root, relative), 'utf8');
const manifest = read('Package.swift');
const helper = read('packages/react-native/ios/RNNotifee/NotifeeExtensionHelper.m');
const NSE_DEFINE = 'NOTIFYKIT_SPM_NSE';

function targetBlock(name) {
  const start = manifest.search(new RegExp(`\\.target\\(\\s*name:\\s*"${name}"`));
  assert.notEqual(start, -1, `Package.swift has no ${name} target`);
  let depth = 0;
  for (let index = manifest.indexOf('(', start); index < manifest.length; index++) {
    if (manifest[index] === '(') depth++;
    if (manifest[index] === ')' && --depth === 0) return manifest.slice(start, index + 1);
  }
  throw new Error(`Unterminated ${name} target`);
}

test('Package.swift publishes RNNotifeeCore only and keeps NotifeeCore internal', () => {
  const products = [...manifest.matchAll(/\.library\(\s*name:\s*"([^"]+)"/g)].map(m => m[1]);
  assert.deepEqual(products, ['RNNotifeeCore']);
  assert.match(targetBlock('RNNotifeeCore'), /dependencies:\s*\["NotifeeCore"\]/);
  assert.match(targetBlock('NotifeeCore'), /sources:\s*\["NotifeeCore"\]/);
  assert.match(manifest, /platforms:\s*\[\.iOS\("15\.1"\)\]/);
});

test('the NSE helper imports NotifeeCore as a module only under the root manifest define', () => {
  // SWIFT_PACKAGE is also defined in React Native's scaffolded RNNotifee package,
  // which compiles the core in the same target and has no NotifeeCore module.
  assert.doesNotMatch(helper, /SWIFT_PACKAGE/);
  assert.match(
    helper,
    new RegExp(
      `#if defined\\(${NSE_DEFINE}\\)\\s*\\n@import NotifeeCore;\\s*\\n#else\\s*\\n` +
        '#import "\\.\\./NotifeeCore/NotifeeCore\\.h"\\s*\\n#endif',
    ),
  );
  const defines = [...manifest.matchAll(/\.define\("([^"]+)"/g)].map(m => m[1]);
  assert.deepEqual(defines, [NSE_DEFINE]);
  assert.match(targetBlock('RNNotifeeCore'), new RegExp(`\\.define\\("${NSE_DEFINE}"\\)`));
  assert.doesNotMatch(targetBlock('NotifeeCore'), /\.define\(/);
});

test('the npm package ships neither a Swift package manifest nor the SPM module maps', () => {
  const output = execFileSync('npm', ['pack', '--dry-run', '--json', '--ignore-scripts'], {
    cwd: path.join(root, 'packages/react-native'),
    encoding: 'utf8',
    env: { ...process.env, npm_config_loglevel: 'silent' },
  });
  const files = JSON.parse(output)[0].files.map(file => file.path);
  for (const file of files) {
    assert.doesNotMatch(file, /(^|\/)Package(@[^/]*)?\.swift$/, `npm package ships ${file}`);
    assert.doesNotMatch(file, /\.modulemap$/, `npm package ships ${file}`);
    assert.doesNotMatch(file, /SPM\//, `npm package ships ${file}`);
  }
  for (const required of [
    'RNNotifee.podspec',
    'RNNotifeeCore.podspec',
    'react-native.config.js',
    'ios/RNNotifee/NotifeeApiModule.h',
    'ios/RNNotifee/NotifeeApiModule.mm',
    'ios/RNNotifee/NotifeeExtensionHelper.h',
    'ios/RNNotifee/NotifeeExtensionHelper.m',
  ]) {
    assert.ok(files.includes(required), `npm package omits ${required}`);
  }
});

test('the SPM module maps stay in Git and the podspecs do not reference them', () => {
  for (const map of [
    'ios/NotifeeCoreSPM/module.modulemap',
    'packages/react-native/ios/RNNotifeeCoreSPM/module.modulemap',
  ]) {
    assert.ok(fs.existsSync(path.join(root, map)), `${map} is missing`);
  }
  for (const podspec of [
    'packages/react-native/RNNotifee.podspec',
    'packages/react-native/RNNotifeeCore.podspec',
    'ios/NotifeeCore.podspec',
  ]) {
    assert.doesNotMatch(read(podspec), /SPM|modulemap/, `${podspec} reads SPM-only files`);
  }
});

test('the SPM documentation keeps the manual NSE contract', () => {
  const docs = [
    'README.md',
    'packages/react-native/README.md',
    'docs/react-native/ios/remote-notification-support.mdx',
  ];
  for (const doc of docs) {
    const text = read(doc);
    // React Native 0.88 and 0.89 do not generate a manifest for NotifyKit on their own.
    assert.doesNotMatch(text, /React Native generates|no extra setup is needed/i, doc);
    assert.doesNotMatch(text, /(add|link)[^.\n]*`NotifeeCore` (product|package)/i, doc);
    for (const required of [
      /10\.10\.3/,
      /Package\.resolved/,
      /exact/i,
      /npx react-native spm scaffold/,
      /init-nse/,
      /prebuild/,
      /\$NotifeeExtension/,
    ]) {
      assert.match(text, required, `${doc} omits ${required}`);
    }
  }
});
