const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const { test } = require('node:test');
const { sendScenario } = require('../send-test-fcm');

const hash = text => crypto.createHash('sha256').update(text).digest('hex');
const name = 'projects/fixture/messages/0:123%4';
const token = 'never-copy-this-token-or-prefix-789';
const privateText = 'private@example.test';
function send(dispatch, options = {}) {
  return sendScenario(
    {
      scenario: 'minimal',
      token,
      correlationId: 'case-1',
      qualification: { phase: 'FUNCTIONAL', authorizeSend() {} },
      ...options,
    },
    {
      admin: { getApps: () => [{}], getMessaging: () => ({ send: dispatch }) },
      serviceAccount: {},
      buildNotifyKitPayload: input => ({ token: input.token, sizeBytes: 123 }),
    },
  );
}

test('the real sender records acceptance separately from device evidence, even in reverse order', async () => {
  const calls = [];
  const first = send(() => new Promise(resolve => calls.push(resolve)));
  const second = send(() => new Promise(resolve => calls.push(resolve)), { token: 'another' });
  assert.equal(calls.length, 2);
  calls[1](name + 'b');
  const b = (await second).transport;
  calls[0](name);
  const a = (await first).transport;
  assert.equal(a.acceptance, 'ACCEPTED');
  assert.equal(a.delivery, 'NOT_OBSERVED');
  assert.equal(a.messageSHA256, hash('0:123%4'));
  assert.equal(b.messageSHA256, hash('0:123%4b'));
  assert.notEqual(a.id, b.id);
  assert.equal(a.fcmSHA256, hash(token));
  assert.equal(b.fcmSHA256, hash('another'));
  assert.equal(a.correlationSHA256, hash('case-1'));
  assert.equal(a.installationSHA256, 'UNKNOWN');
  assert.equal(a.observed, 'UNKNOWN');
  assert.equal(a.toolRetries, 0);
  assert.equal(a.sdkRetries, 'UNKNOWN');
});

test('missing or malformed provider IDs never produce successful sends', async () => {
  for (const id of ['', null, undefined, {}, ' ', 'projects/p/messages/', 'not-an-id']) {
    await assert.rejects(
      send(async () => id),
      e => e.transport?.acceptance === 'UNKNOWN',
    );
  }
});

test('provider rejection retains only safe metadata and never retries', async () => {
  let sends = 0;
  const error = {
    code: 'messaging/invalid-argument',
    message: 'APNs device token is invalid.',
    httpResponse: { status: 400, headers: { authorization: token }, data: privateText },
    cause: new Error(token),
  };
  await assert.rejects(
    send(async () => {
      sends++;
      throw error;
    }),
    e => {
      assert.equal(e.transport.acceptance, 'REJECTED');
      assert.equal(e.transport.error.code, error.code);
      assert.equal(e.transport.error.detail, 'APNS_INVALID_TOKEN');
      assert.equal(e.transport.error.category, 'INVALID_REQUEST');
      assert.equal(e.transport.error.retry, 'STOP');
      assert.doesNotMatch(JSON.stringify(e) + e.stack, /never-copy|private@/);
      return true;
    },
  );
  assert.equal(sends, 1);
});

test('ordinary console output omits token prefixes, correlation text and provider details', async t => {
  const calls = [];
  t.mock.method(console, 'log', (...args) => calls.push(args.join(' ')));
  await send(async () => name, { qualification: undefined, correlationId: privateText });
  assert.doesNotMatch(calls.join('\n'), /never-copy|private@|projects\//);
  assert.match(calls.join('\n'), /ACCEPTED/);
});

test('only independent native observations with both IDs can qualify delivery', () => {
  const { startAttempt, observeAttempt } = require('../lib/fcm-attempt');
  const attempt = startAttempt({
    token,
    correlationId: 'case-1',
    buildSHA256: hash('app'),
    registrationPid: 21,
    expected: 'sandbox',
    observed: 'production',
    installationSHA256: hash('install'),
    apnsSHA256: hash('apns'),
    registeredAt: '2026-01-02T03:04:05Z',
    refresh: 'OBSERVED',
    autoInit: false,
  });
  const a = attempt.accept(name);
  assert.equal(attempt.fail(new Error('late')), a);
  assert.equal(a.expected, 'sandbox');
  assert.equal(a.observed, 'production');
  assert.equal(a.autoInit, false);
  assert.equal(a.registrationPid, 21);
  assert.equal(a.buildSHA256, hash('app'));
  assert.equal(a.registeredAt, '2026-01-02T03:04:05.000Z');
  assert.equal(a.refresh, 'OBSERVED');
  assert.equal(a.apnsSHA256, hash('apns'));
  assert.equal(a.installationSHA256, hash('install'));
  const event = { correlationId: 'case-1', messageId: '0:123%4', pid: 42, stage: 'nse' };
  for (const bad of [
    { correlationId: 'other' },
    { messageId: 'wrong' },
    { pid: NaN },
    { stage: privateText },
  ]) {
    assert.throws(() => observeAttempt(a, { ...event, ...bad }));
  }
  const b = observeAttempt(a, event);
  assert.equal(b.delivery, 'NOT_OBSERVED');
  const c = observeAttempt(b, { ...event, stage: 'un' });
  assert.equal(c.delivery, 'DELIVERED');
  assert.equal(c.handler, 'NOT_OBSERVED');
  assert.equal(c.completion, 'NOT_OBSERVED');
  const d = observeAttempt(c, { ...event, stage: 'handler', outcome: 'ERROR' });
  assert.equal(d.handler, 'ERROR');
  const e = observeAttempt(d, { ...event, stage: 'completion', outcome: 'FAILED' });
  assert.equal(e.completion, 'FAILED');
  const duplicate = observeAttempt(e, { ...event, stage: 'completion', outcome: 'SUCCESS' });
  assert.equal(duplicate.completion, 'DUPLICATE');
  assert.equal(duplicate.events.length, 5);
  assert.equal(a.events.length, 0);
  assert.equal(observeAttempt(a, { ...event, stage: 'fetch' }).delivery, 'DELIVERED');
});

test('missing observations stay unknown, explicit absence is preserved, foreign input stays private', () => {
  const { startAttempt, observeAttempt } = require('../lib/fcm-attempt');
  const result = startAttempt({
    token,
    correlationId: privateText,
    installationSHA256: privateText,
    registrationPid: privateText,
    apnsSHA256: 'ABSENT',
    registeredAt: privateText,
    refresh: 'NOT_OBSERVED',
    autoInit: privateText,
    observed: privateText,
    expected: privateText,
    secret: privateText,
  }).fail({ code: 'messaging/' + privateText, message: token, cause: { message: privateText } });
  assert.equal(result.acceptance, 'UNKNOWN');
  assert.equal(result.apnsSHA256, 'ABSENT');
  assert.equal(result.refresh, 'NOT_OBSERVED');
  assert.equal(result.error.detail, 'UNKNOWN');
  assert.equal(result.error.retry, 'STOP');
  assert.equal(result.registeredAt, 'UNKNOWN');
  assert.doesNotMatch(JSON.stringify(result), /private@|never-copy/);
  assert.throws(() =>
    observeAttempt(result, {
      stage: 'un',
      messageId: 'UNKNOWN',
      correlationId: privateText,
      pid: 1,
    }),
  );
  assert.equal(startAttempt({}).fail(null).acceptance, 'UNKNOWN');
  assert.equal(startAttempt({}).fail({ code: 'messaging/invalid-argument' }).acceptance, 'UNKNOWN');
});

test('transient classifications use status, Retry-After and a conservative backoff floor', () => {
  const { startAttempt } = require('../lib/fcm-attempt');
  for (const [status, header, category, delay] of [
    [429, null, 'QUOTA', 60],
    [429, '99', 'QUOTA', 99],
    [500, undefined, 'TRANSIENT', 10],
    [503, '1', 'TRANSIENT', 10],
    [503, '120', 'TRANSIENT', 120],
    [403, '120', 'CONFIGURATION', undefined],
    [404, undefined, 'INVALID_REQUEST', undefined],
    [400, undefined, 'INVALID_REQUEST', undefined],
    [503, '2 seconds', 'TRANSIENT', undefined],
  ]) {
    const { error } = startAttempt({}).fail({
      httpResponse: { status, headers: header == null ? {} : { 'Retry-After': header } },
    });
    assert.equal(error.category, category);
    assert.equal(error.minimumDelaySeconds, delay);
    assert.equal(error.retry, delay ? 'MANUAL_BACKOFF' : 'STOP');
  }
  const later = new Date(Date.now() + 300000).toUTCString();
  const result = startAttempt({}).fail({
    httpResponse: { status: 503, headers: { 'retry-after': later } },
  });
  assert.ok(result.error.minimumDelaySeconds > 295);
});

test('missing correlation never binds to a non-string value', () => {
  const { startAttempt, observeAttempt } = require('../lib/fcm-attempt');
  const result = startAttempt({ token }).accept(name);
  for (const correlationId of [{}, 1, []]) {
    assert.throws(() =>
      observeAttempt(result, { correlationId, messageId: '0:123%4', stage: 'un', pid: 3 }),
    );
  }
});

test('local validation errors do not claim remote rejection in the controller', async () => {
  const { classify } = require('../lib/ios-fcm-qualification');
  await assert.rejects(
    send(async () => {
      throw { code: 'messaging/invalid-argument' };
    }),
    e => {
      assert.equal(e.transport.acceptance, 'UNKNOWN');
      assert.doesNotMatch(classify(e).message, /rejected/i);
      assert.equal(e.transport.error.code, 'messaging/invalid-argument');
      return true;
    },
  );
});

test('invalid headers and conflicting permanent codes prohibit retry guidance', () => {
  const { startAttempt } = require('../lib/fcm-attempt');
  for (const headers of [[], '30', { 'ReTry-aFtEr': '50', 'retry-after': '5' }]) {
    const { error } = startAttempt({}).fail({ httpResponse: { status: 503, headers } });
    assert.equal(error.retry, 'STOP');
  }
  const { error } = startAttempt({}).fail({
    code: 'messaging/invalid-argument',
    httpResponse: { status: 503, headers: {} },
  });
  assert.equal(error.retry, 'STOP');
});

test('JS and completion must belong to the same host as the fetch', () => {
  const { startAttempt, observeAttempt } = require('../lib/fcm-attempt');
  const a = startAttempt({ correlationId: 'case-1' }).accept(name);
  const event = { correlationId: 'case-1', messageId: '0:123%4', pid: 3, stage: 'fetch' };
  const b = observeAttempt(a, event);
  for (const stage of ['handler', 'completion']) {
    assert.throws(() => observeAttempt(b, { ...event, stage, pid: 4, outcome: 'SUCCESS' }));
  }
  assert.equal(observeAttempt(b, { ...event, stage: 'un', pid: 4 }).events.length, 2);
});

test('authorization refusal produces no attempted transport or receipt', async () => {
  const calls = [];
  await assert.rejects(
    send(async () => calls.push('send'), {
      qualification: {
        phase: 'FUNCTIONAL',
        recordAttempt: () => calls.push('receipt'),
        authorizeSend: () => {
          throw new Error('BLOCKED');
        },
      },
    }),
    /BLOCKED/,
  );
  assert.deepEqual(calls, []);
});
