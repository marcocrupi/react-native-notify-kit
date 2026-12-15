// Test-only projection. This module has no sender, credential store or retry loop.
const crypto = require('node:crypto');

const UNKNOWN = 'UNKNOWN';
const now = () => new Date().toISOString();
const digest = value => crypto.createHash('sha256').update(value).digest('hex');
const fingerprint = value => (typeof value === 'string' && value ? digest(value) : UNKNOWN);
const choice = (value, allowed) => (allowed.includes(value) ? value : UNKNOWN);
const pid = value => (Number.isSafeInteger(value) && value > 0 ? value : UNKNOWN);
const sha = value =>
  typeof value === 'string' && /^[a-f0-9]{64}$/.test(value)
    ? value
    : choice(value, ['ABSENT', 'NOT_OBSERVED']);
const utc = value =>
  typeof value === 'string' && /^\d{4}-\d\d-\d\dT/.test(value) && Number.isFinite(Date.parse(value))
    ? new Date(value).toISOString()
    : UNKNOWN;

const categories = {
  QUOTA: ['device-message-rate-exceeded', 'message-rate-exceeded', 'topics-message-rate-exceeded'],
  TRANSIENT: ['server-unavailable', 'internal-error'],
  CONFIGURATION: [
    'third-party-auth-error',
    'invalid-apns-credentials',
    'authentication-error',
    'mismatched-credential',
  ],
  INVALID_REQUEST: [
    'invalid-argument',
    'invalid-recipient',
    'invalid-payload',
    'invalid-data-payload-key',
    'payload-size-limit-exceeded',
    'invalid-options',
    'invalid-registration-token',
    'invalid-package-name',
    'registration-token-not-registered',
    'installation-id-not-registered',
  ],
  UNKNOWN: ['unknown-error'],
};
const codes = new Map(
  Object.entries(categories).flatMap(([category, names]) =>
    names.map(name => ['messaging/' + name, category]),
  ),
);
const httpCategories = {
  400: 'INVALID_REQUEST',
  401: 'CONFIGURATION',
  403: 'CONFIGURATION',
  404: 'INVALID_REQUEST',
  429: 'QUOTA',
  500: 'TRANSIENT',
  503: 'TRANSIENT',
};

function retryAfter(headers) {
  if (Object.prototype.toString.call(headers) !== '[object Object]') return UNKNOWN;
  const values = Object.entries(headers).filter(([key]) => key.toLowerCase() === 'retry-after');
  if (!values.length) return 'ABSENT';
  const value = values[0][1];
  if (values.length !== 1 || typeof value !== 'string') return UNKNOWN;
  if (/^\d+$/.test(value) && Number.isSafeInteger(Number(value))) return Number(value);
  const date = new Date(value);
  if (!Number.isFinite(date.getTime()) || date.toUTCString() !== value) return UNKNOWN;
  return Math.max(0, Math.ceil((date.getTime() - Date.now()) / 1000));
}

// Admin can also throw locally, e.g. for invalid-argument. Only an observed HTTP
// error demonstrates rejection. Never serialize messages, causes or headers.
function failure(error) {
  const response = error?.httpResponse;
  const status = response?.status;
  const rejected = Number.isInteger(status) && status >= 400 && status < 600;
  const code = codes.has(error?.code) ? error.code : UNKNOWN;
  const category = rejected ? (httpCategories[status] ?? UNKNOWN) : (codes.get(code) ?? UNKNOWN);
  const seconds = retryAfter(response?.headers);
  const details = {
    code,
    category,
    httpStatus: rejected ? status : UNKNOWN,
    detail: error?.message === 'APNs device token is invalid.' ? 'APNS_INVALID_TOKEN' : UNKNOWN,
    retryAfterSeconds: seconds,
    retry: 'STOP',
  };
  const compatible = [category, UNKNOWN].includes(codes.get(code) ?? UNKNOWN);
  if (rejected && compatible && ['QUOTA', 'TRANSIENT'].includes(category) && seconds !== UNKNOWN) {
    details.retry = 'MANUAL_BACKOFF';
    details.minimumDelaySeconds = Math.max(
      category === 'QUOTA' ? 60 : 10,
      seconds === 'ABSENT' ? 0 : seconds,
    );
  }
  return { acceptance: rejected ? 'REJECTED' : UNKNOWN, error: Object.freeze(details) };
}

function startAttempt(input) {
  const initial = {
    id: crypto.randomUUID(),
    startedAt: now(),
    correlationSHA256: fingerprint(input.correlationId),
    buildSHA256: sha(input.buildSHA256),
    registrationPid: pid(input.registrationPid),
    installationSHA256: sha(input.installationSHA256),
    installationKind: choice(input.installationKind, ['APP_LOCATION', 'FIS']),
    expected: choice(input.expected, ['sandbox', 'production']),
    observed: choice(input.observed, ['sandbox', 'production']),
    fcmSHA256: fingerprint(input.token),
    apnsSHA256: sha(input.apnsSHA256),
    registeredAt: utc(input.registeredAt),
    generatedAt: utc(input.generatedAt),
    refresh: choice(input.refresh, ['OBSERVED', 'NOT_OBSERVED', 'ABSENT']),
    autoInit: typeof input.autoInit === 'boolean' ? input.autoInit : UNKNOWN,
    toolRetries: 0,
    sdkRetries: UNKNOWN,
    retryReason: 'ABSENT',
    messageSHA256: UNKNOWN,
    delivery: 'NOT_OBSERVED',
    handler: 'NOT_OBSERVED',
    completion: 'NOT_OBSERVED',
    events: Object.freeze([]),
  };
  let terminal;
  function settle(outcome) {
    terminal ??= Object.freeze({ ...initial, ...outcome, settledAt: now() });
    return terminal;
  }
  return {
    accept(messageId) {
      const match =
        typeof messageId === 'string' && /^projects\/[^/\s]+\/messages\/([^/\s]+)$/.exec(messageId);
      return settle(
        match ? { acceptance: 'ACCEPTED', messageSHA256: digest(match[1]) } : failure(),
      );
    },
    fail(error) {
      return settle(failure(error));
    },
  };
}

// A verified device reader supplies the synthetic ID and gcm.message_id suffix.
// Keep process evidence separate (registration, NSE and readback PIDs may differ).
function observeAttempt(
  attempt,
  { correlationId, messageId, stage, pid: processId, outcome, timestamp },
) {
  const hostStages = ['fetch', 'handler', 'completion'];
  if (
    attempt.acceptance !== 'ACCEPTED' ||
    attempt.correlationSHA256 === UNKNOWN ||
    attempt.messageSHA256 === UNKNOWN ||
    fingerprint(correlationId) !== attempt.correlationSHA256 ||
    fingerprint(messageId) !== attempt.messageSHA256 ||
    ![...hostStages, 'un', 'nse'].includes(stage) ||
    (hostStages.includes(stage) &&
      attempt.events.some(event => hostStages.includes(event.stage) && event.pid !== processId)) ||
    pid(processId) === UNKNOWN
  ) {
    throw new Error('Unbound transport observation.');
  }
  const event = Object.freeze({
    stage,
    pid: processId,
    recordedAt: now(),
    timestamp: utc(timestamp),
    outcome: choice(outcome, ['SUCCESS', 'ERROR', 'TIMEOUT', 'NEW_DATA', 'NO_DATA', 'FAILED']),
  });
  const result = { ...attempt, events: Object.freeze([...attempt.events, event]) };
  if (stage === 'un' || stage === 'fetch') result.delivery = 'DELIVERED';
  if (stage === 'handler' || stage === 'completion') {
    result[stage] = attempt.events.some(e => e.stage === stage) ? 'DUPLICATE' : event.outcome;
  }
  return Object.freeze(result);
}

module.exports = { startAttempt, observeAttempt };
