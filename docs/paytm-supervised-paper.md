# Supervised paper workflow: 20 November 2026 scope decision

The owner has explicitly prioritized a working supervised paper application over
unattended clock reliability. VPS UTC is accepted as the reference for this
prototype. Windows NTP synchronization, laptop/VPS offset screens, collector
publication and G3 lifecycle completion are not prerequisites for this path.
This is a scope decision, not evidence that deferred tests passed.

## Delivery sequence and acceptance

| Milestone | Current state | Runtime acceptance |
| --- | --- | --- |
| Supervised login and protected account read | Accepted on spare: login/read and cleanup, 110.105 seconds | Owner login, one-use callback, read token exchange and account-read HTTP response |
| Real quotes | Three stale samples captured on spare; mapped/fresh run pending | Verified instrument mapping, actual provider timestamp and price; missing/stale quote rejection |
| Combined Telegram actions | Pending | ACCEPT, REJECT, 100-second expiry and duplicate rejection in one batch |
| Paper execution and portal | Pending integration | Virtual cash/holdings, costs, fills and portal reconciliation |
| Unattended lifecycle and clock reliability | Deferred | Resume after supervised workflow works |

The original accepted checkpoint score remains G1 100%, G2 100%, G3 80%,
G4 60%, G5/G6 0% (17/30 accepted, 56.7%). G4.1, G4.2 and G4.4 accepted by the collected owner-login report. Callback negative and lifecycle runtime cases remain open. New code is not runtime acceptance. There is no
claim of prediction accuracy, complete paper integration or live-order readiness.

## Quote probe (21 November)

`StartPaytmSupervisedLogin.ps1 -TestQuotes -QuoteSymbol RELIANCE` reads three LTP samples, five seconds
apart, before locking the same authenticated session. The default is the
provider documentation's NSE EQUITY security ID 3456. This is a protocol probe,
not a verified company mapping; it must not feed proposals or execution.
An explicit `-QuoteSecurityId` can select another positive provider ID.

The endpoint uses only the in-memory read token and the existing fixed proxy.
Java permits at most three calls per session, spaced at least five seconds
apart. HTTP errors end the session without automatic retry. Missing packets
are recorded as NO_QUOTE; malformed, future or missing timestamps require review.
Stale packets are retained as diagnostic evidence but never marked fresh.
Fresh means age between zero and 15 seconds against the VPS-anchored clock at
receipt. This does not prove market-open status, symbol mapping or execution
eligibility. Weekend/closed-market data can complete capture while freshness
remains pending. No laptop-clock repair is required for this workflow.

Contract sources checked 21 November: [official live-data documentation](https://developer.paytmmoney.com/docs/api/live-market-data-api)
for the LTP response and read-token support; [official SDK epoch converter](https://github.com/paytmmoney/pyPMClient/blob/master/pmClient/epochConverterUtil.py)
for seconds since 1980 (add 315532800 for Unix seconds). Raw provider seconds,
converted time, VPS observation, age, price and status are recorded in one compact
report. Unknown provider fields and all credentials are excluded from queue
collection. Full instrument-master mapping and real market-hours acceptance
remain G5 work. The public master download succeeded on the controller on 21 November; its schema and selected rows are recorded in the mapping preparation evidence.

## Login implementation

`compose.paytm-supervised.yaml` opts the main application into PAPER-only login.
It cannot run alongside the synthetic rehearsal controller. The existing paper
read token authorizes local start/status/lock calls. The Docker port remains
published on Windows loopback; do not expose this HTTP surface externally.

The launcher starts the existing disabled gateway task, reads the current VPS
clock through the pinned SSH clock-reader account, and submits that anchor plus
app credentials locally. The VPS NTP flag is recorded, not used as an acceptance
gate. Java advances the anchor using `System.nanoTime()` for a 20-minute session.
Callback expiry is 10 minutes. No host wall-clock comparison is performed.
TLS certificate validation still uses the platform trust stack; grossly wrong
system dates can affect TLS independently of application time policy.

Owner authentication and OTP occur on Paytm's browser page. The callback binds
one random state to an HttpOnly SameSite cookie and consumes the token once.
Token exchange and a single account-details GET go through the fixed VPS proxy.
Only `read_access_token` is retained in application memory. Trading/public
tokens are discarded, no direct route or redirects are permitted, and no order
endpoint exists in this client. Provider responses are size bounded and raw
account data, credentials and callback URLs are excluded from reports.

Success means token exchange plus a non-empty, non-error JSON HTTP 200 account
read response. It does not verify account identity/holdings, quote entitlement,
market freshness or order capability. No provider-side logout is performed:
local lock discards references to credentials/tokens; it does not revoke tokens
at Paytm. Restart requires login again. Java cannot promise secure erasure of
immutable strings from heap memory.

The launcher polls with progress, locks the application and stops/disables its
gateway on completion or caught failure. It saves one compact JSON including
stage, sanitized provider failure and cleanup outcome. If the terminal is killed,
the gateway may remain running; the application's elapsed session still expires.
This is supervised operation, not crash/restart lifecycle acceptance.

## Run on the spare laptop

In elevated PowerShell 7, from the existing repository:

```powershell
$ErrorActionPreference = 'Stop'
git -c gc.auto=0 -c maintenance.auto=false pull --ff-only origin main
if ($LASTEXITCODE -ne 0) { throw 'Git update failed.' }
& .\ops\windows\DeployPaytmSupervised.ps1
& .\ops\windows\StartPaytmSupervisedLogin.ps1 -TestQuotes -QuoteSymbol RELIANCE
```

The deployer retains the current Compose project/overrides, builds before
replacing the application and waits for health. The launcher requests the paper
read token, developer API key/secret and encrypted OpenSSH **clock** key path.
These stay on the spare laptop. Supply the clock-key passphrase only in the
native SSH prompt and complete the browser login there. No PuTTY copying is
needed. The gateway and collector must initially be stopped/disabled; existing
failure markers are preserved rather than silently reset.

Deployment correction (20 November): Compose overlays rely on process-only
variables from earlier guarded deployment. The deployer now reconstructs those
from the existing container environment and mounts, including approval-key host
file, review directory, database OID and a new candidate image tag. It compares
the resolved Compose settings privately before building, restores temporary
process variables in `finally`, and checks applied environment/mounts afterward.
It never reads or regenerates the approval-key contents. The old image remains
available. A separate `paytm-supervised-deployment-<id>.json` is now saved even
when configuration/build fails; the same queue collector can fetch it. Local
regression coverage includes actual Compose interpolation using fixture values;
the subsequent spare deployment and login/read have now passed (21 November).

Expected success: `SUPERVISED_LOGIN_READ_PASSED_QUOTES_PENDING` with application
locked and gateway stopped/disabled. A provider error is evidence to inspect,
not a reason to rerun old clock reliability tests.

The controller can retrieve the result using the existing `paytm-denial-recovery`
job kind, `Observe` mode, pinned to this implementation's pushed revision. The
new artifact is **read-only collection**, not a gateway mutation. Rebuild/check
it with `ops/automation/Build-SupervisedReportJob.ps1`; historical recovery
artifacts remain available at their immutable revisions. Collection success
does not automatically accept the contained test result.

## Provider contract checked

Checked 20 November 2026 against Paytm's official SDK:
[authentication body and response](https://github.com/paytmmoney/pyPMClient/blob/master/pmClient/pmClient.py),
[fixed route definitions](https://github.com/paytmmoney/pyPMClient/blob/master/pmClient/constants.py),
[read-token header](https://github.com/paytmmoney/pyPMClient/blob/master/pmClient/apiService.py).
Runtime provider acceptance remains pending.

## Callback correction, 21 November 2026

The owner's actual redirect contained `success=true`, `requestToken` and `state`.
The original parser only accepted two fields, so it rejected this callback
before token exchange. It now accepts the optional exact `success=true` value;
false/empty/other values, unknown fields and duplicate (including encoded)
names remain rejected. Matching browser binding, state, expiry and one-use
consumption are still mandatory. A rejected callback carrying the current
owner's cookie closes the attempt and exposes a sanitized failure to polling.
Unrelated cookie values cannot cancel the active attempt. Starting again clears
the prior failure and creates new state/binding values.

The launcher now saves stage and application-state checkpoints during the run
with atomic replacement; the queue reader permits replacement while reading.
This avoids returning only the initial PREPARATION checkpoint while the browser
and terminal are already at LOGIN. No callback query/token is saved in reports.
Close old callback tabs and use the new browser launch on retry.

Local verification (21 November): 44 Java tests passed with zero failures/errors;
PowerShell handoff parsing/artifact equality and quote/login collection fixtures
passed. Actual quote entitlement/freshness is not yet accepted.

## Next combined run: mapped quotes

The new QuoteSymbol option downloads the fixed public equity master (25 seconds,
4 MiB maximum, no credentials or redirects), requires one NSE/EQ/E/ES row and a
unique NSE security ID, and records the source hash and selected symbol. It runs
before starting the gateway or prompting for credentials. A download or mapping
failure stops without opening a broker session. QuoteSecurityId and QuoteSymbol
are mutually exclusive. The CSV has no ISIN field: this verifies provider symbol
to ID only, not local Nifty-500 membership or corporate-action lineage.

This preparation changes scripts only; do not rebuild the already accepted app.
Run the launcher after pulling. It can capture mapped stale data now; complete
freshness acceptance during a normal market session. No exception is raised just
because a well-formed returned quote is stale; fresh remains false and execution
is disabled. The quote object's mappingVerified remains false until Java/local
universe integration; report.quoteMapping describes only the public master lookup.

Then batch the remaining callback/lifecycle negatives and quote failure cases;
finally integrate the real quote into the combined Telegram ACCEPT/REJECT/expiry/
duplicate/unauthorized review test. G6 acceptance records review only. Paper
reservations, fills, costs and P&L integration follow; live orders remain disabled.

## Approved mobile authorization requirement (21 November 2026)

When broker login or holdings authorization is required, Telegram presents an
Authorization required button. The user completes OTP/TPIN on the official
Paytm/CDSL page on their phone, not in Telegram. MarketBrain verifies the
provider result and rechecks request expiry, quote freshness, account state and
risk before continuing. Expired approvals are not replayed after authorization.
This is approved future scope, not implemented functionality.

Schedule this in G4 session/mobile callback work, before enabling unattended
broker operation; holdings authorization is additionally a pre-live SELL gate.
Keep G6 paper review separate: paper fills do not require broker authorization.
Provider-supported phone callback/redirect and eDIS completion contracts remain
to be verified. The current localhost callback works only in the spare laptop's
browser. Do not expose it unchanged or collect OTPs through the bot. Use an
opaque, short-lived, single-use owner-bound link; validate callback/state,
reject replay, keep tokens server-side, and notify only sanitized outcomes.

Acceptance: successful phone login/authorization, wrong-owner/expired/replayed
link rejection, cancellation, provider failure and timeout, pending-request
expiry during authorization, and fresh revalidation after completion. No promise
of permanent login; session expiry and provider authorization remain respected.

## Automated application boundary batch

The reviewed queue job paytm-denial-recovery in FailureFixture mode now runs
seven fixed loopback checks: status and quote reject missing/wrong tokens,
cookie-less callback and repetition reject, and invalid browser code rejects.
It uses no real credentials, does not create/lock sessions or change tasks, and
cannot contact broker endpoints. Each call is bounded to eight seconds. Report
includes only expected/actual HTTP codes, no-store and pass/fail. Observe mode
continues collecting the latest compact login/quote report. These are partial
runtime boundary evidence, not valid-cookie replay, expiry or restart proof.
Runtime result: all seven boundary checks accepted on spare through job
73838720-3697-4df6-b4a5-7d2feebd0799; 0.583 seconds for probes. No manual
script/report transfer was needed. Remaining valid-session cases are unchanged.

## Saved-universe corroboration and session follow-up

The opt-in POST /api/v1/paytm/supervised/universe-match uses the same local
paper-read authentication and request restrictions. It performs a parameterized
read of the latest saved NIFTY_500 snapshot, with a five-second query timeout
and at most two rows. Ambiguous matches, inactive instruments, non-NSE symbols,
unmatched membership and source/local ISIN disagreement fail the match.
Snapshot date and ID are returned: this is dated corroboration, not current
membership or Paytm ISIN verification (the public provider CSV has no ISIN).
No history scan, database write, migration, broker request or order is involved.

DeployPaytmSupervised.ps1 must deploy this endpoint first. Then the fixed queue
job paytm-denial-recovery in Apply mode performs this read-only RELIANCE probe, then the local negative lifecycle batch below.
Apply is the existing queue mode name; the universe probe does not mutate application or
database state. It reads the existing paper-read token locally into memory,
never returns it, requires one running application container, uses only local
Docker and loopback HTTP, and returns whitelisted identity fields. Observe still
collects reports; FailureFixture still runs the seven rejection probes.
The supervised quote launcher also requires this match before starting a
QuoteSymbol session. No additional broker login is needed for the standalone
universe probe. Deployment needs no clock repair or key/password prompts.

Local verification: 58 Java tests, four universe automation fixtures, report
filtering/compatibility, eight provider mapping fixtures, boundary fixtures and
handoff syntax/generated artifact checks passed. Session expiry now retains an
explicit SUPERVISED_SESSION_EXPIRED reason, including late quote responses.
Tests cover authenticated expiry, relogin, obsolete callback bindings and a new
application instance starting locked. These are local fixtures; spare runtime
expiry/restart and market-hours freshness acceptance are still pending. G1-G6
checkpoint percentages do not change from this preparation alone.

Spare acceptance on 21 November: guarded deployment passed (126.354s); the
automatic universe probe matched RELIANCE / INE002A01018 against the saved
2026-09-02 snapshot. All seven post-deployment rejection probes passed.
No new broker login or order was needed. This supersedes deployment/database
pending above; current membership, provider ISIN equivalence, market-hours
freshness and runtime valid-session lifecycle acceptance remain pending.


## Automated local negative lifecycle batch

Apply now follows the universe read with fourteen local HTTP assertions. It
requires the supervised session to be LOCKED before starting. It uses fake app
credentials and a synthetic time anchor solely for local negative cases; no
freshness or provider authentication is asserted. Redirect following, proxy use
and cookie storage are disabled. Callback paths can only contain success=false,
so no token exchange is attempted. Tests cover one-use browser launch, wrong
cookie preserving the owner attempt, owner cancellation, cancelled replay,
a new attempt after cancellation, old launch rejection and final lock/readback.
Each HTTP call has an eight-second limit; responses are capped at 8 KiB. Only
check names, status codes and flags are reported, never nonces/cookies/tokens.
An already active session is left alone. After an attempted fixture start, the
finally block attempts lock and verifies it, including after failures. Run with
no concurrent owner login. This does not verify authenticated expiry, provider
relogin, cold restart, or successful callback replay; those remain pending.
Four offline fixtures cover success, existing active session, request failure
with cleanup, and failed cleanup. No application rebuild or user input needed.

Runtime acceptance: job 9bf20273-543e-46ca-b8a4-45de7c9e3bff passed all fourteen
assertions and final lock on 21 November, 5.510s including universe read. Valid
authenticated callback replay and expiry/restart/relogin are still pending.

## Authenticated natural-expiry batch

Run StartPaytmSupervisedLogin.ps1 -TestQuotes -QuoteSymbol RELIANCE
-TestSessionExpiry in elevated PowerShell 7 on the spare laptop. No rebuild.
Requires the existing local owner login, application credentials, paper read
token and clock-key passphrase; do not pass those through the queue or chat.
The existing 20-minute application deadline is unchanged. After three quotes,
the fourth must return PAYTM_QUOTE_LIMIT. Poll local status every ten seconds
for at most 21 minutes until LOCKED with SUPERVISED_SESSION_EXPIRED; a quote
must then return SUPERVISED_SESSION_LOCKED. Finally lock the application and
stop/disable the gateway as usual. Keep the machine awake and the terminal open.

Each progress checkpoint updates the same compact report. The collector now
returns whitelisted sessionExpiry flags and timing, with no credentials or
callback URLs. No clock adjustment, application restart, provider relogin,
broker order or extra provider quote is intended. Runtime freshness remains
separate: stale/no-quote samples do not close G5 fresh-data acceptance. Use a
market session for fresh quote evidence; expiry can be checked outside it.

Local fixtures cover normal expiry, unexpected lock, missing limit rejection,
timeout and request failure, plus sanitized report collection. Valid-session
restart/relogin and successful callback replay remain future tests, not claims
of this batch. Await spare evidence before changing any checkpoint percentage.
Authenticated expiry accepted on spare: run 5c343090bb964577a378aff211c9f149,
total 1288.231 seconds, expiry wait 1162.899 seconds; all four expiry flags true
and application/gateway cleanup passed. Quote freshness remains pending.

## Authenticated application restart

Use -TestQuotes -QuoteSymbol RELIANCE -TestSessionRestart on the same launcher.
Do not combine with -TestSessionExpiry. After owner login and three diagnostic
quotes, require authenticated status, discover one running local Docker Compose
MarketBrain container, record only its ID/start time, restart that exact
container (no rebuild/configuration changes), and require the same ID with a
changed start time. Application must return LOCKED, readAccessVerified=false,
ordersEnabled=false, and quote must return SUPERVISED_SESSION_LOCKED.
The usual final lock and gateway stop/disable still run on success or failure.

This briefly interrupts all application functions, so run with no other test or
owner session in progress. Native restart bounded to60seconds; startup polling
has a120second deadline (a final bounded40second HTTP request may complete
later). Identity readouts contain no Docker environment or broker credentials.
Progress and sanitized sessionRestart flags are saved in the compact report.
Five offline fixtures cover success, unauthenticated precondition, surviving
session, unchanged start identity and native failure. Runtime restart and
subsequent fresh relogin are pending; do not repeat expiry just to prove them.

Authenticated restart accepted on spare: run244ae32090bb4ef4a26c869a97e01b0d,
31.413s restart check,127.841s total. Same container/start changed, session
locked and quote rejected, final application/gateway cleanup passed. Next run
StartPaytmSupervisedLogin.ps1 -TestQuotes -QuoteSymbol RELIANCE without either
lifecycle switch to establish fresh login after restart. No rebuild required.
Capture and review that result before accepting the full lifecycle checkpoint.
Freshness and successful-callback replay acceptance remain separate.


G4.5 accepted on 21 November after fresh relogin run
61fc7071189e42c69192a5411aa0726e (89.392s), read/quotes recovered and final
lock/gateway cleanup passed. Scope is supervised application expiry, local
authority revocation, graceful container restart and fresh owner relogin; not
broker-side token revocation, refresh, mobile login or abrupt power loss.
G4 now80%, total18/30=60%. Successful callback replay remains G4.3 pending;
quotes remain stale so fresh-data acceptance is still open.

## Successful callback handler replay verification

After deploying, pass -TestCallbackReplay to the supervised login launcher.
The authenticated local start request explicitly enables verifyCallbackReplay
(default false). During the original successful callback request, the session
handler is invoked again with the same query and binding while holding the
session lock. Require SUPERVISED_CALLBACK_REJECTED, unchanged exchange-attempt
count of one, and READ_ACCESS_VERIFIED; otherwise lock and fail the check.
The original request values remain local variables only and are never persisted
or put in status/reports. Status adds only requested/verified booleans and a
count. Starting a new session resets all three. Provider failures cannot mark
replay verified. Existing HTTP response clearing of the cookie is unchanged.

This is in-process successful-callback handler replay, not a second incoming
browser request. Combine it with the separately accepted HTTP boundary and
cancelled-callback checks when evaluating G4.3; do not imply new HTTP transport
replay evidence. One owner login is required. Optional mapped quote samples may
run in the same session, but stale quotes still do not establish G5 freshness.
No restart or 20-minute wait is needed. Rebuild once via the guarded deployment
script because Java has changed. The queue collects whitelisted replay evidence
from the normal compact report after the owner completes login.
G4.3 accepted from runa073c634e26145db802afedf803f6bf1 with exactly one exchange
and replay verified, together with the previous HTTP/binding/cancellation tests.
G4 now100% for the supervised path; total19/30=63.3%. Mobile callback, unattended
renewal and broker-side revocation remain outside this completed scope.

Next run: -TestQuotes -QuoteSymbol RELIANCE -RequireFreshQuotes, during an open
market session. No rebuild required. This requires three correctly identified
NSE EQUITY samples, positive prices, increasing observations, consistent
observed-minus-trade ages and each age0..15000ms. Stale or missing samples are
retained but the strict run fails with SUPERVISED_FRESH_QUOTES_NOT_OBSERVED.
Cleanup still runs. This explicit failure is a data acceptance result, not
permission to relax freshness or repeat completed login lifecycle tests.
Eight local fixtures cover fresh, stale, missing, wrong identity, inconsistent
age, invalid price, repeated observation and false freshness. Collector returns
only whitelisted counts/status. Runtime fresh acceptance remains pending.

FailureFixture queue mode now combines the seven existing HTTP rejection checks
with eight synthetic PowerShell quote-validator fixtures (same source as the
local fixture script). No credentials, session start, provider calls or writes.
These validate the launcher acceptance logic on the spare host, not malformed
provider responses traversing Java; they do not alone close G5.3. Keep actual
fresh-market evidence separate. A strict stale-data rejection is expected to
produce SUPERVISED_FRESH_QUOTES_NOT_OBSERVED and preserve all three samples.


23 November: G5.2 accepted from run45855f882f2b44a6af41a54e4b4b810c: three
RELIANCE quotes at1356.80, ages4993/3216/3677ms, strict batch and cleanup passed.
This is fresh quote retrieval, not full current-universe/provider-ISIN mapping,
no-fallback integration or unattended clock reliability acceptance. G5 now20%,
total20/30=66.7%. No repeat of this successful run is needed.
Next failure-recovery coverage uses the production Java client/session with a
mocked network:401,429,503 and timeout must lock authority without retry; a
new owner login must use the new read token and recover quote access. It is
local engineering evidence only; no actual provider errors are induced.

Local result:64 targeted Java tests passed, including all four new client/session
recovery cases. Mocked transport only; no runtime fault acceptance claimed.

## 23 November: controlled transport failure (runtime accepted; recovery pending)

Run StartPaytmSupervisedLogin.ps1 -TestQuotes -QuoteSymbol RELIANCE -TestTransportFailure on the spare laptop in elevated PowerShell 7. No rebuild is needed. The owner completes normal local login. The batch reads two samples, stops/disables the existing supervised gateway, waits five seconds, and checks the third quote returns PAYTM_TRANSPORT_OR_JSON_FAILED. It then requires a locked session and a subsequent SUPERVISED_SESSION_LOCKED response. Final cleanup still locks the app and verifies the gateway is stopped/disabled. This mode cannot combine with strict three-fresh-sample, expiry or restart tests. Stale/no-quote baselines are permitted because this tests transport failure, not new freshness acceptance.

Expected status: TRANSPORT_FAILURE_PASSED_RELOGIN_PENDING. Credentials remain local; the compact report supports automatic collection. Local seven-case failure-path fixtures and collector/artifact checks passed. This proves neither provider HTTP rate-limit behavior nor reconnection; fresh login recovery and remaining G5 integration remain pending. Readiness unchanged: G1/G2/G4 100%, G3 80%, G5 20%, G6 0%, 20/30 accepted checkpoints.

Runtime acceptance: run ab5f6bf7fd994abcb77202ae26f554fa passed all transport and cleanup checks, collected automatically. Do not repeat the fault test. Next run StartPaytmSupervisedLogin.ps1 -TestQuotes -QuoteSymbol RELIANCE -RequireFreshQuotes during market hours. The existing initial LOCKED/gateway Disabled checks, new login, three fresh samples and final cleanup will establish post-failure recovery when reviewed against this predecessor. Passwords/OTP require the owner locally; report collection remains automatic. No new deployment or readiness percentage change.


## 23 November: recovery and quote-quality batch

Post-failure relogin run 199940249c5e43c2b19a663303245383 passed with three fresh quotes and cleanup. Combined with deployed gateway loss and local HTTP401/429/503/timeout cases, supervised G5.4 is accepted (see evidence/paytm-error-reconnect-accepted-20261123.json). No actual broker rate-limit response was induced; automatic retry/reconnect is not supported. G5 is 40%, overall 21/30=70%.

The next batch completed locally: 14 production client/session/assessment cases with simulated HTTP responses, 30 targeted tests passed. All unusable data remained non-fresh, read tokens only, fixed quote destination and no extra network calls. Invalid JSON locks the session; structured unusable data remains diagnostic with fresh=false. Local integration is not deployed malformed-provider acceptance; G5.3 remains pending. No application source changed, rebuild or extra login required. Next integration work is complete instrument identity/provenance and the usable-quote boundary before Telegram review. See evidence/paytm-quote-quality-integration-20261123.json.

## 23 November: HTTP quote boundary and automated identity batch

The controller now has a package-private test constructor; the explicitly autowired production constructor retains the same configuration validation and creates the same fixed-route client. HTTP integration tests exercise start/browser/callback and quote responses through the real session, client parser and assessor with simulated provider HTTP. Fresh/stale/future/missing/wrong-ID/invalid-JSON/429 cases check no-store, read-token-only requests, no retry/fallback, denial of Origin/Forwarded headers even with a valid token, and blocked reads after locking. Caller-supplied price/fresh/mapping/order fields cannot authorize or override provider values. No new execution endpoint or changed trading policy.

FailureFixture queue jobs now combine existing seven deployed HTTP denial checks, eight synthetic PowerShell quote fixtures, and a public-master/saved-universe identity probe. It downloads only the fixed public Paytm equity CSV and uses the existing private local read token in process memory for the saved-universe read. No broker login, gateway start, orders or database writes. Symbol agreement is corroboration only; current membership and provider ISIN remain explicitly unverified. Errors are sanitized and the generated job stays under the 64KiB queue artifact limit.

No spare rebuild is required for this queue batch; the controller constructor change is for local testability and can ship with the next functional deployment. G5.1/G5.3/G5.5 remain open until their complete acceptance requirements are satisfied.

Spare result: queue4bff954f-f90e-4965-b7db-437a6f5d9526 passed the batch in12.810s, with automatic report return. See evidence/paytm-identity-boundary-spare-20261123.json. No repeat or rebuild required for this acceptance. Next work is explicit instrument identity evidence and binding that identity to the application review input; the existing quote endpoint remains diagnostic with mappingVerified=false.

## 23 November: server-resolved review quote (deployment pending)

POST /api/v1/paytm/supervised/review-quote accepts only symbol under the existing private local paper-read guard. It requires an authenticated read session before any database/reference-source access. The application resolves the latest saved Nifty snapshot and local active instrument with the existing bounded query, downloads the fixed official Paytm equity master and Nifty constituent file, and requires a unique NSE EQ symbol bridge plus equal official/local ISIN. Paytm's public master has no ISIN field: providerIsinVerified remains false, explicitly. Membership scope is LATEST_PUBLISHED_FILE, not a guarantee that the publisher updated its file today. Both source SHA256 values and saved snapshot identity/date accompany the quote.

Each public HTTPS fetch has a 15-second timeout, no redirects and a 4MiB response cap; no broker credentials are used for references. No alternate source is silently substituted. The quote uses the existing read token and fixed gateway route, preserving the session quote limit and freshness assessment. reviewEligible is true only for a fresh identity-bound quote. It is not an order permission, risk approval or trading signal. Failures return sanitized codes and reviewEligible=false; no database writes or orders are added.

Deploy once with DeployPaytmSupervised.ps1. During an open market session run StartPaytmSupervisedLogin.ps1 -TestQuotes -QuoteSymbol RELIANCE -RequireFreshQuotes -BindReviewIdentity. This uses the new server-resolved endpoint for all three reads, allows up to60seconds per call, and rejects identity/source-hash changes during the batch. The client-side public mapping remains an independent cross-check. Automatic collection includes only whitelisted identity fields and existing quote evidence. Expect three fresh samples with identityBinding.reviewEligible=true and final cleanup. A stale quote remains a correct rejection outside market hours.

This is implementation/local verification only until the spare report is accepted. G1/G2/G4 100%, G3 80%, G5 40%, G6 0%; overall21/30=70% unchanged. Future Telegram actions must fetch/revalidate again; captured review quotes are not reusable approvals.

### Mixed-series identity failure correction, 23 November
The first deployed identity run failed before quote retrieval. Reproduction against the actual official file identified the reused historical import parser rejecting unrelated RR/BE entries (496EQ/3RR/2BE). Review identity now uses a dedicated parser: exact header/width, bounded member count, unique symbols/ISINs, valid ISINs, and requested symbol must be EQ. Other well-formed series do not invalidate an unrelated EQ request. Historical import rules remain unchanged. Verified with regression tests, full downloaded reference files, and production Java public fetch on the controller. Spare acceptance pending. Stage-specific errors distinguish PAYTM_DOWNLOAD, NIFTY_DOWNLOAD, PAYTM_PARSE, NIFTY_PARSE and ISIN_MATCH; rejected quote evidence is kept before the launcher stops. Rebuild with DeployPaytmSupervised.ps1 before retrying bound fresh quotes during market hours.


**24 November 2026 - holiday batch and pilot identity accepted:** G5.1 accepted for RELIANCE NSE EQ supervised pilot from authenticated identity-bound stale response plus official latest-published constituent/local ISIN unique-symbol bridge. Not all500/segments; Paytm master has no direct ISIN. Queue40a52616-fede-4a55-8847-ba81e54e0f05 passed15 deployed HTTP denials/locked-review checks and8 synthetic validator fixtures in7.891s. Local51 Java tests passed (simulated provider HTTP). No sessions or orders created by batch. G5 rises40% to60%; G1/G2/G4 100%, G3 80%, G6 0%, total22/30=73.3%. G5.3/G5.5 remain open; fresh bound quotes await next open market session. [Evidence](evidence/paytm-holiday-identity-accepted-20261124.json).
Holiday-safe automated collection uses paytm-denial-recovery Mode FailureFixture. It requires the application session locked, leaves it locked, tests the actual deployed review endpoint, and returns one sanitized report. No owner login or Docker rebuild is required. G5.3 remains open for deployed quality integration; G5.5 remains open for complete fresh identity-bound provenance acceptance.


**25 November 2026 - G5 supervised pilot baseline accepted:** Run100d613932d3441cb5219c75acfc4c58 returned3 identity-bound fresh RELIANCE quotes, ages1492/1250/1880ms; lock/gateway cleanup passed. Queue4c13f9ee-3e49-4a7c-8899-80f32f5f10a5 passed25 simulated HTTP cases using copied deployed client/assessor/Jackson in separate native JVM,15 deployed HTTP boundary checks and8 launcher fixtures;28.321s. Jar unchanged/temp cleanup verified. G5.3 accepted on combined actual fresh/stale runs plus isolated artifact and local controller integration evidence; malformed responses were NOT injected into live broker/running application. G5.5 accepted on source-bound fresh batch plus previous actual gateway-loss/lock/no-fallback evidence. RELIANCE pilot only, not all500; official unique-symbol bridge, no direct provider ISIN. G1/G2/G4/G5 100%, G3 80%, G6 0%;24/30=80%. Next G6 combined Telegram review-only integration. [Evidence](evidence/paytm-g5-pilot-accepted-20261125.json).
Automatic FailureFixture now copies the deployed application jar into a unique local automation temp directory, verifies hashes before/after, compiles a dependency-free reflection probe with native JDK21+, and invokes copied deployed client/assessor with simulated HTTP and deployed Jackson. No application restart, provider request, token lookup for this quality probe or database access. Cleanup removes only its generated temp tree. Owner fresh login remains interactive. The launcher now labels a successful bound batch SUPERVISED_IDENTITY_BOUND_FRESH_QUOTES_PASSED; the old generic MAPPING_PENDING label did not override nested bound evidence.

### Gateway startup diagnostics

The supervised quote test checkpoints a bounded `gatewayTrace` in the login report. Each entry begins with the attempt number and seconds since that start request. While the heartbeat belongs to the previous instance, the launcher samples the matching supervisor and its signing, SSH or proxy-check child roughly every 15 seconds. Module observations, process ID and cumulative CPU milliseconds help distinguish a persistent worker from successive workers. Short-lived operations can fall between samples.

If a stopped worker qualifies for retry, the trace records the result of each baseline inspection. A `LOCK_HRESULT_` suffix captures the Windows error from the exclusive read probe. The probe requires an existing lock file and never writes it. A latch, changed status instance, unidentified worker, live matching worker or failed probe prevents a second start. The automation collector returns the trace together with the task state, heartbeat sequence and final cleanup result.

Run `StartPaytmSupervisedLogin.ps1 -GatewayOnly` in elevated PowerShell 7 on the spare laptop to isolate gateway startup at any time. A fresh transport-ready heartbeat followed by verified shutdown produces `GATEWAY_HEARTBEAT_VERIFIED`. This mode skips the application token, browser login and quote collection.

The initial deadline is 120 seconds. A running task with recent increases in CPU time on the same worker can receive another minute, up to 300 seconds per attempt. Readiness still requires a fresh heartbeat. The trace includes process priority and working set where available.

When a worker reports BLOCKED, the supervised report captures the saved failure details. Use StartPaytmSupervisedLogin.ps1 -ReadGatewayFailure from elevated PowerShell to collect an existing incident without starting a task. GATEWAY_FAILURE_EVIDENCE_CAPTURED confirms that the cause record was collected. Recovery is a separate step.

The 15 December gateway-account signing run 2325490e5c904675aadea5dcf87d9442 completed both signatures and removed the temporary task. For the saved LIST_IDENTITIES timeout on instance c04ec8b977c04dcbbfc83ac53395db02, use StartPaytmSupervisedLogin.ps1 -GatewayOnly -RecoverReviewedAgentTimeout. This verifies the signing receipt and disabled supervisor definition, archives the two matching failure markers under the worker lock, and uses the existing supervised startup and cleanup test. A changed incident stops recovery.

The supervised launcher starts a monotonic timer when it reads the VPS response line. After validating the response, it adds the elapsed milliseconds to the sampled VPS time immediately before submitting the login start request. Reports record clockHandoffMilliseconds. The adjustment covers local handling and SSH shutdown after receipt. It does not estimate network transit time or broker clock offset.

### Keeping the gateway available

Ordinary supervised paper login and ranked quote runs now keep the gateway task enabled. To bring it up independently, run `StartPaytmSupervisedLogin.ps1 -GatewayOnly -UsePersistentGateway`. For the reviewed 15 December timeout on worker c664f1f438da44d9b1162e369a3bef3b, add `-RecoverReviewedAgentTimeout` during initial startup. The recorded LIST_IDENTITIES operation took 16,043 ms. The recovery validates the exact incident and the accepted signing receipt before archiving its markers.

Before using a running gateway, the launcher waits up to 60 seconds for a later heartbeat and a successful supervisor proxy TLS health check after observation began. It checks ownership of the local listener and locks the application at the end of a login session. The existing supervisor reconnects following transient network failures and latches security failures. Its enabled boot trigger can start it after Windows restarts. An exclusive launcher lock serializes supervised sessions and explicit stops.

Run `StartPaytmSupervisedLogin.ps1 -StopPersistentGateway` to stop the gateway and disable its boot trigger. Cold-start and transport-failure diagnostics still use the disabled baseline. A healthy transport does not renew Paytm login or enable orders.
