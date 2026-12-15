const assert = require('node:assert/strict');
const { test } = require('node:test');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const crypto = require('node:crypto');
const { EventEmitter } = require('node:events');

// Keep the actual launch arguments, URL encoding, parser and request handler.
async function launch(scenario = 'fcm-token', exitCode = 0) {
  const script = fs.readFileSync(path.join(__dirname, '../smoke-ios-device-e2e.sh'), 'utf8');
  const source = script.slice(
    script.indexOf('const EXIT_SMOKE_FAIL = '),
    script.indexOf('async function runCallbackTest'),
  );
  const child = new EventEmitter();
  child.stdout = child.stderr = { setEncoding() {}, on() {} };
  const calls = [],
    timers = [];
  let server, callback;
  const context = {
    console: { log() {}, error() {} },
    URL,
    crypto,
    process: { env: {} },
    http: {
      createServer: handler => {
        server = handler;
      },
    },
    finish: (_, code) => calls.push(code),
    setTimeout: (fn, ms) => timers.push({ fn, ms }),
    clearTimeout() {},
    inspect: async () => calls.push('inspector'),
    spawn: (_, args) => {
      const url = new URL(args[args.indexOf('--payload-url') + 1]);
      callback = new URL(url.searchParams.get('callback'));
      calls.push('native');
      return child;
    },
  };
  const wait = vm.runInNewContext(
    source +
      `
    listenCallbackServer = async () => 49152;
    closeServerAndExit = finish;
    preflightMetroInspector = async () => ({available:true});
    dispatchDeepLinkViaInspector = inspect;
    waitCallback`,
    context,
  );
  await wait([
    scenario,
    '',
    '',
    '45',
    'xcrun',
    'device',
    'bundle',
    'notifykit://smoke/run/' + scenario,
    'localhost',
    '49152',
    '15',
    '0',
  ]);
  child.emit('close', exitCode);
  for (const timer of timers) if (timer.ms < 45000) timer.fn();
  function post(payload, target = callback) {
    const req = Object.assign(new EventEmitter(), {
      method: 'POST',
      url: target.pathname + target.search,
      setEncoding() {},
    });
    server(req, {
      writeHead() {},
      end(_, cb) {
        cb?.();
      },
    });
    req.emit('data', JSON.stringify({ scenario, status: 'PASS', ...payload }));
    req.emit('end');
  }
  return { calls, callback, post };
}
test('a delayed token callback cannot trigger a second request via Metro', async () => {
  assert.deepEqual((await launch()).calls, ['native']);
});
test('a failed token URL launch cannot be hidden by Metro', async () => {
  assert.deepEqual((await launch('fcm-token', 1)).calls, ['native', 3]);
});
test('the existing fallback still serves other scenarios', async () => {
  assert.deepEqual((await launch('displayed')).calls, ['native', 'inspector']);
});
test('reusing the callback port does not accept a stale result', async () => {
  const previous = await launch();
  const current = await launch();
  current.post({ tokenPresent: true }, previous.callback);
  assert.deepEqual(current.calls, ['native']);
  current.post({ tokenPresent: true });
  assert.deepEqual(current.calls, ['native', 0]);
});
test('a successful token result must attest token presence', async () => {
  for (const tokenPresent of [undefined, false, 'true']) {
    const request = await launch();
    request.post({ tokenPresent });
    assert.deepEqual(request.calls, ['native', 4]);
  }
  const failure = await launch();
  failure.post({ status: 'FAIL', tokenPresent: false });
  assert.deepEqual(failure.calls, ['native', 1]);
});
