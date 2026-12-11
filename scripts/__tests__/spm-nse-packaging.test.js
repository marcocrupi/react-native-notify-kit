const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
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
const PACKAGE_DIR = path.join(root, 'packages/react-native');
const PACKAGE = JSON.parse(read('packages/react-native/package.json'));
const REQUIRED_PACKAGE_FILES = [
  'RNNotifee.podspec',
  'RNNotifeeCore.podspec',
  'react-native.config.js',
  'ios/RNNotifee/NotifeeApiModule.h',
  'ios/RNNotifee/NotifeeApiModule.mm',
  'ios/RNNotifee/NotifeeExtensionHelper.h',
  'ios/RNNotifee/NotifeeExtensionHelper.m',
];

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

// Reads the file list from `npm pack --dry-run --json`. npm 11 prints only the
// JSON report. npm 10 runs `prepare` despite --ignore-scripts and prints the
// script's output (tsc's TSFILE lines) on stdout before the report. Script text
// may precede the report; anything else that could be a second or partial
// report is rejected.
function parsePackReport(stdout, { name, version }) {
  const lines = stdout.split(/\r?\n/);
  const starts = lines.flatMap((line, index) => (line === '[' ? [index] : []));
  // Redundant with the checks below, but names the problem when npm prints no report.
  assert.equal(starts.length, 1, `expected one JSON report from npm pack, found ${starts.length}`);
  const [start] = starts;
  for (const line of lines.slice(0, start)) {
    assert.doesNotMatch(line, /^\s*[[{]/, `unexpected JSON-like output before the report: ${line}`);
  }
  const report = JSON.parse(lines.slice(start).join('\n'));
  assert.ok(Array.isArray(report) && report.length === 1, 'expected a report for one package');
  const [entry] = report;
  assert.equal(entry.name, name);
  assert.equal(entry.version, version);
  assert.ok(Array.isArray(entry.files), 'the report has no file list');
  const files = entry.files.map(file => file.path);
  for (const file of files) {
    assert.equal(typeof file, 'string', 'a report entry has no path');
  }
  assert.equal(new Set(files).size, files.length, 'the report lists a file twice');
  assert.equal(entry.entryCount, files.length, 'entryCount does not match the file list');
  return files;
}

function packFiles(cwd, expected) {
  // execFileSync throws when npm exits nonzero, so a failed pack fails the test.
  const stdout = execFileSync('npm', ['pack', '--dry-run', '--json', '--ignore-scripts'], {
    cwd,
    encoding: 'utf8',
    env: { ...process.env, npm_config_loglevel: 'silent' },
  });
  return parsePackReport(stdout, expected);
}

function assertPackageFiles(files) {
  for (const file of files) {
    assert.doesNotMatch(file, /(^|\/)Package(@[^/]*)?\.swift$/, `npm package ships ${file}`);
    assert.doesNotMatch(file, /\.modulemap$/, `npm package ships ${file}`);
    assert.doesNotMatch(file, /SPM\//, `npm package ships ${file}`);
  }
  for (const required of REQUIRED_PACKAGE_FILES) {
    assert.ok(files.includes(required), `npm package omits ${required}`);
  }
}

test('the npm package ships neither a Swift package manifest nor the SPM module maps', () => {
  assertPackageFiles(packFiles(PACKAGE_DIR, PACKAGE));
});

test('the pack report parser takes npm 10 script output and rejects ambiguous output', () => {
  const expected = { name: 'pkg', version: '1.0.0' };
  const entry = { name: 'pkg', version: '1.0.0', files: [{ path: 'a.js' }], entryCount: 1 };
  const report = value => JSON.stringify(value, null, 2);
  const npm11 = `${report([entry])}\n`;
  const npm10 = `TSFILE: /x/dist/a.js\nTSFILE: /x/dist/a.d.ts\n${npm11}`;
  assert.deepEqual(parsePackReport(npm11, expected), ['a.js']);
  assert.deepEqual(parsePackReport(npm10, expected), ['a.js']);
  assert.deepEqual(parsePackReport(npm10.replace(/\n/g, '\r\n'), expected), ['a.js']);

  const rejected = {
    'empty output': '',
    'script output only': 'TSFILE: /x/dist/a.js\n',
    'two reports': npm11 + npm11,
    'JSON object before the report': `{"warning":true}\n${npm11}`,
    'inline JSON array before the report': `[1]\n${npm11}`,
    'JSON after the report': `${npm11}{"extra":true}\n`,
    'text after the report': `${npm11}done\n`,
    'truncated report': npm11.slice(0, -6),
    'compact report': JSON.stringify([entry]),
    'two packages': report([entry, entry]),
    'another package': report([{ ...entry, name: 'other' }]),
    'another version': report([{ ...entry, version: '2.0.0' }]),
    'no file list': report([{ ...entry, files: undefined }]),
    'file without path': report([{ ...entry, files: [{}] }]),
    'duplicate file': report([
      { ...entry, files: [{ path: 'a.js' }, { path: 'a.js' }], entryCount: 2 },
    ]),
    'wrong entryCount': report([{ ...entry, entryCount: 2 }]),
  };
  // A TypeError would mean the parser broke on the input, not that it rejected it.
  const rejection = error => error instanceof assert.AssertionError || error instanceof SyntaxError;
  for (const [label, stdout] of Object.entries(rejected)) {
    assert.throws(() => parsePackReport(stdout, expected), rejection, `accepted ${label}`);
  }
});

test('the package file assertions reject SPM files and missing required files', () => {
  assertPackageFiles(REQUIRED_PACKAGE_FILES);
  for (const forbidden of [
    'Package.swift',
    'ios/Package.swift',
    'Package@swift-5.9.swift',
    'ios/RNNotifeeCoreSPM/module.modulemap',
    'ios/NotifeeCoreSPM/module.modulemap',
    'ios/Other.modulemap',
    'ios/RNNotifeeCoreSPM/RNNotifeeCore.h',
  ]) {
    assert.throws(
      () => assertPackageFiles([...REQUIRED_PACKAGE_FILES, forbidden]),
      /ships/,
      forbidden,
    );
  }
  for (const required of REQUIRED_PACKAGE_FILES) {
    const files = REQUIRED_PACKAGE_FILES.filter(file => file !== required);
    assert.throws(() => assertPackageFiles(files), /omits/, required);
  }
});

test('a failed npm pack fails the package check', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'notifykit-pack-'));
  try {
    fs.writeFileSync(path.join(dir, 'package.json'), '{ not json');
    assert.throws(
      () => packFiles(dir, { name: 'broken', version: '0.0.0' }),
      error => /^Command failed: npm pack /.test(error.message) && error.status > 0,
    );
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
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
