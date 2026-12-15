// Run after yarn prepare. Compile the real core for Mac Catalyst. No provider or device needed.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync, spawnSync } = require('node:child_process');

process.chdir(path.join(__dirname, '..'));
const { buildNotifyKitPayload } = require('../packages/react-native/server');
const url = 'https://fixture.invalid/asset.png';
const cases = [];
function add(name, expected, first, second, legacy = false) {
  const attachments = [{ url, ...first }];
  if (second) attachments.push({ url, ...second });
  const result = buildNotifyKitPayload({
    topic: 'fixture',
    notification: {
      id: 'notice',
      title: 'Title',
      body: 'Body',
      ios: { threadId: 'thread', attachments: legacy ? [{ url }] : attachments },
    },
  });
  const { payload } = result.apns;
  assert.equal(payload.notifee_options, result.data.notifee_options);
  const options = JSON.parse(payload.notifee_options);
  if (legacy) {
    // Hand-crafted blobs bypass the builder, as in older integrations.
    options.ios.attachments = first === null ? [null] : attachments;
    if (name === 'image') {
      options.ios.attachments = [{}];
      options.image = url;
    }
    payload.notifee_options = JSON.stringify(options);
  } else {
    assert.deepEqual(options.ios.attachments, attachments);
  }
  cases.push({ name, expected, payload });
}
add('public', 'photo', { identifier: 'photo' });
add('unicode', '画像 🌊', { identifier: '画像 🌊' });
add('special', '  a/#?:%  ', { identifier: '  a/#?:%  ' });
add('numeric', '0007', { identifier: '0007' });
add('first-only', 'one', { identifier: 'one' }, { identifier: 'two' });
add('repeated', 'one', { identifier: 'one' }, { identifier: 'one' });
add('absent', null, {});
add('empty', null, { identifier: '' });
add('legacy', 'old', { id: 'old' }, null, true);
add('same', 'old', { id: 'old', identifier: 'old' }, null, true);
add('conflict', 'old', { id: 'old', identifier: 'new' }, null, true);
add('empty-id', 'new', { id: '', identifier: 'new' }, null, true);
add('invalid-public', 'old', { id: 'old', identifier: 42 }, null, true);
for (const value of [null, 42, false, {}, []]) {
  const suffix = JSON.stringify(value);
  add('invalid-identifier-' + suffix, null, { identifier: value }, null, true);
  add('invalid-id-' + suffix, 'new', { id: value, identifier: 'new' }, null, true);
}
add('image', null, {}, null, true);
add('empty-legacy', '', { id: '' }, null, true);
add('invalid-both', null, { id: 42, identifier: [] }, null, true);
add('null-element', false, null, null, true);
add('null-rect', 'rect', { id: 'rect', thumbnailClippingRect: null }, null, true);
add('invalid-coordinate', 'rect', { id: 'rect', thumbnailClippingRect: { x: {} } }, null, true);
cases.push({ name: 'local' }, { name: 'ownership' });
add(
  'failed-first',
  false,
  { url: 'https://fixture.invalid/missing.png', identifier: 'missing' },
  { identifier: 'second' },
);
add(
  'valid-rect',
  'rect',
  { id: 'rect', thumbnailClippingRect: { x: 0.25, y: 0, width: 0.75, height: 0.5 } },
  null,
  true,
);
add('missing-file', false, { url: 'https://fixture.invalid/missing.png', identifier: 'missing' });

const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'notifykit-identity-'));
try {
  const core = 'ios/NotifeeCore';
  const sdk = execFileSync('xcrun', ['--sdk', 'macosx', '--show-sdk-path'], {
    encoding: 'utf8',
  }).trim();
  const frameworks = sdk + '/System/iOSSupport/System/Library/Frameworks';
  const binary = path.join(dir, 'identity');
  execFileSync(
    'xcrun',
    [
      '--sdk',
      'macosx',
      'clang',
      '-target',
      os.machine() + '-apple-ios15.1-macabi',
      '-isysroot',
      sdk,
      '-I',
      core,
      '-iframework',
      frameworks,
      '-F',
      frameworks,
      '-fobjc-arc',
      '-fblocks',
      '-Werror',
      '-Wno-implicit-const-int-float-conversion',
      '-DNSLog=InspectLog',
      ...fs
        .readdirSync(core)
        .filter(file => file.endsWith('.m'))
        .map(file => path.join(core, file)),
      'ios/NotifeeCoreTests/NotifeeCoreAttachmentIdentityHarness.m',
      ...[
        'UIKit',
        'CoreGraphics',
        'Foundation',
        'AVFoundation',
        'ImageIO',
        'UniformTypeIdentifiers',
        'UserNotifications',
        'Intents',
      ].flatMap(name => ['-framework', name]),
      '-o',
      binary,
    ],
    { stdio: 'inherit' },
  );
  fs.writeFileSync(
    path.join(dir, 'asset.png'),
    Buffer.from(
      'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAAGUlEQVR4nGNQ7Lr/nxLMMGrAqAGjBgwXAwAhu4kfEkE2yAAAAABJRU5ErkJggg==',
      'base64',
    ),
  );
  let passed = 0;
  for (const test of cases) {
    const run = spawnSync(binary, [dir], {
      input: JSON.stringify(test),
      encoding: 'utf8',
      timeout: 10000,
    });
    console.log(
      run.status === 0 ? 'PASS' : 'FAIL',
      test.name,
      run.stdout.trim(),
      run.stderr.trim(),
      run.signal ?? '',
    );
    if (run.status === 0) passed++;
  }
  console.log(passed + '/' + cases.length + ' passed');
  if (passed !== cases.length) process.exitCode = 1;
} finally {
  fs.rmSync(dir, { recursive: true, force: true });
}
