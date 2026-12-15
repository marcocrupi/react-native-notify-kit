# FCM test receipts

The manual sender prints one JSON record for each call to the Admin SDK. Use a
unique synthetic correlation ID. Supply the device token through the existing
environment variable for that scenario and keep it out of command history. Keep
the JSON output in the private test run directory. The iOS controller records
transport attempts in `report.json` under `transport`, including rejected T0
requests. The per-scenario sender file is a snapshot before device observation.
A refused authorization makes no attempt. The usual controller identity, T0,
device, signing and cleanup checks still apply.

Each attempt gets its own random ID and UTC start and settlement times.
`correlationSHA256` hashes the caller's correlation ID. `messageSHA256` hashes the
last component of the Admin message name, corresponding to the device's
`gcm.message_id`. The FCM fingerprint hashes the exact token sent.
`registrationPid` identifies the process that acquired it. In the controller
`buildSHA256` hashes the signed host executable and installation kind
`APP_LOCATION` hashes the verified installation URL. A reinstall may change this
URL. It cannot establish the Firebase installation ID. `observed` records a
controlled initial association or separately instrumented observation. The
automatic interceptor's compiled type alone leaves this field unknown.
`autoInit` is sampled at acquisition.

| Value        | Meaning                                                                |
| ------------ | ---------------------------------------------------------------------- |
| UNKNOWN      | Data unavailable or inconclusive, including uncertain acceptance       |
| ABSENT       | Explicitly established absence                                         |
| NOT_OBSERVED | No matching observation in the available evidence                      |
| REJECTED     | An HTTP error was observed                                             |
| ACCEPTED     | Admin returned a well-formed message name                              |
| DELIVERED    | A correlated native fetch or notification-center readback was observed |

A receipt does not authorize an additional send. Use the independent handler,
completion, and ordered event fields for app processing. NSE execution,
presentation and successful application work each need their own evidence.

## Instrumented test fixtures

Use `startAttempt` from `scripts/lib/fcm-attempt.js` in the existing authorized
sender before its final dispatch guard. Pass the in-memory `token`,
`correlationId`, optional lower-case SHA-256 digests `buildSHA256`, `apnsSHA256`
and `installationSHA256` and the metadata described above. Hash APNs bytes and
the installation identifier at source. Set `installationKind` to `FIS` only for
an observed Firebase installation. Use `sandbox` or `production` for `expected`
and `observed`, UTC strings for `registeredAt` and `generatedAt`, a boolean for
`autoInit` and `OBSERVED` or `NOT_OBSERVED` for an instrumented `refresh`. Omit
unknown values. Keep raw tokens, errors, payloads and private identifiers out
of logs. Persist only the result of `attempt.accept(messageName)` or
`attempt.fail(error)` and the authorized synthetic case metadata.

After verifying each device source, use
`receipt = observeAttempt(receipt, event)` in observation order. Supply the
synthetic `correlationId`, device `messageId` suffix, numeric `pid`, UTC
`timestamp`, and `stage` from `nse`, `un`, `fetch`, `handler` or `completion`.
A fetch, handler and completion must agree on host PID. Use `outcome` from
`SUCCESS`, `ERROR`, `TIMEOUT`, `NEW_DATA`, `NO_DATA`, `FAILED` where observed.
Keep earlier and later receipts separate. Never infer missing events or attach
an observation by time alone. Use the trusted sender receipt as the base.

## Error handling

An invalid argument with the specific APNs token diagnostic is recorded as
`APNS_INVALID_TOKEN`. Other free-form text is discarded. A local validation
error alone cannot establish remote rejection. Tool-level retries are zero.
The Admin SDK can retry internally and does not report a count on this path.

Stop on accepted or uncertain outcomes and on permanent, configuration or
ambiguous errors. Only consider another independently authorized attempt after
a transient refusal marked `MANUAL_BACKOFF`. Respect `Retry-After` and the
reported first-delay floor. Use exponential backoff with jitter if failures
recur, retain a new case ID and record the reason and prior attempt ID in the
run log. Discard expired work. See the [Firebase error codes](https://firebase.google.com/docs/cloud-messaging/error-codes)
and [retry guidance](https://firebase.google.com/docs/cloud-messaging/scale-fcm#handling_retries).
