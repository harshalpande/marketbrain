# Paytm Telegram review integration plan

**11 December 2026.** G6 is 4/5 (80%) and overall Paytm readiness is 28/30 (93.3%). The spare recorded ACCEPT, REJECT and EXPIRED. Four price/time policy cases and 18 isolated callback checks passed. Wrong-user and malformed callbacks were tested with isolated identities. The remaining G6.4 check is a repeat Telegram tap against the stored decision. After deploying the current operator, run `StartPaytmSupervisedLogin.ps1 -TestTelegramReplay` and tap REJECT once on the fresh paper reminder. The launcher requires a new authenticated replay event, the same saved receipt and an unchanged ledger. [Evidence](evidence/paytm-telegram-review-20261211.json).

The existing Telegram review configuration defaults to Upstox quotes and the Windows clock. Explicit quote-provider=PAYTM now selects the Paytm adapter and its VPS clock. It has no active proposal publisher. The new PaytmPaperReviewAdapter is deliberately an internal factory, now available as a managed bean only when review is explicitly enabled with quote-provider=PAYTM. The spare deployment has not activated it. It resolves instrument identity again for each review and reads a fresh quote from the authenticated supervised session using its VPS-anchored monotonic clock. It rejects missing/stale/mismatched data, expired or locked sessions and prices requiring fractional-paise rounding. Account, revision, quantity, notional and slippage decisions remain in the deterministic paper review engine.

Approved policy: PAPER_PAYTM_TEST_100S_V1, 100-second expiry, maximum quote age 15 seconds, maximum slippage 50 basis points, quantity 1, maximum notional 500000 paise (Rs5000). Earlier Upstox proposal policy identifiers cannot be reused. Successful acceptance records ACCEPTED_EXECUTION_BLOCKED.

## Sequential implementation and verification

1. Implemented locally: explicit opt-in Paytm callback wiring with the same authenticated VPS clock for proposal issuance and review. Preserve default-off behavior and the existing Upstox policy path. Test application startup, dependency wiring, locked-session denial and provider-policy mismatch.
2. Integrate a bounded review-only proposal publisher with the existing approval storage contract. Verify authenticated operator access, account revision binding, token hashing, idempotency and least-privilege database access. Do not use the restricted review writer as an unrestricted issuer.
3. Prepare one combined spare-laptop run: locally unlock the existing writer/session, issue clearly labelled ACCEPT, REJECT and expiry review proposals, deliver Telegram buttons, collect authenticated receipts, then test replay. The owner clicks ACCEPT/REJECT; expiry needs no click. Unauthorized-user and malformed-callback cases belong in isolated fixtures unless a separate test identity is explicitly provided.
4. Revalidate a real Paytm quote on ACCEPT; no stored quote can stand in for a new fetch. Plan issuance and acceptance within the existing three-quote session budget and five-second minimum spacing. If the budget cannot support the combined workflow, design and test an explicit bounded change before deployment; do not silently raise limits. REJECT, expiry and replay must not consume unnecessary quote calls.
5. Capture one automatically collected JSON containing case outcomes, timings, source revision, final receipts and cleanup. Assert no orders, reservations or fills; lock credentials/session and stop the test gateway after completion. Do not queue passwords, OTPs or raw callback tokens. Resume paper workflow integration only after reviewing this evidence.

## Local evidence and limits

133 tests passed: adapter18, supervised session22, bound-quote controller8, approval engine34, Paytm policy11, original policy6, Telegram configuration28 and Telegram verification6. No failures/errors/skips. These are local fixtures and regressions, not live Telegram or database deployment acceptance. No remote job or message was submitted for this code-only milestone. No spare-laptop rebuild is required yet.

## Callback configuration milestone

PAYTM requires PROCESS_MEMORY credentials and the exact PAPER_PAYTM_TEST_100S_V1 policy. It requires the supervised controller bean and fails startup without it; no Upstox or Windows-clock fallback occurs. Existing default-off and Upstox behavior remains covered by regressions. The runtime control socket is replaced by a mock only in the new offline Spring test; real credential handoff is not newly claimed.

Storage inspection confirms the restricted writer can record decisions through review functions but cannot issue proposals. Existing PaperApprovalDelivery can atomically issue tokens and enqueue encrypted delivery using separate authorized connections. Integrating that issuer and its bounded permissions is the next step; do not enable review on the spare machine before the combined deployment is ready.

Wiring validation: 103 targeted tests passed (12 new configuration cases), zero failures/errors/skips. See [wiring evidence](evidence/paytm-review-wiring-local-20261125.json).

## Publisher implementation and next verification

PaperPaytmReviewPublisher is an internal factory, not an enabled bean or HTTP endpoint. It prepares three BUY quantity-one review fixtures with case-labelled IDs, using a single Paytm reference quote, the active PRIMARY Telegram binding and the current ledger revision. The reference must be at most 15 seconds old and at most Rs5000; the upper price zone is capped at that notional. All have the approved 100-second window. The account must be consistent with enough unreserved cash for the zone. This is test review, not an AI-generated trading recommendation.

One reference fetch plus one fresh ACCEPT fetch uses two of the existing three session quote calls. The launcher must leave at least five seconds between provider calls. REJECT, expiry and replay require no extra provider fetch. Natural stale or out-of-zone conditions must be recorded as blocked, never treated as an accepted review.

The publisher verifies an existing bound encryption key and requires the separate marketbrain-paper-publisher role, rejecting a superuser, database/role creator, replication/bypass role or proposal-table owner/member. This account is NOT created by this change. Exact grants, credential custody, application wiring and combined runtime activation remain pending. The existing review writer cannot be used as publisher; no broad permission or owner-datasource fallback was introduced.

A prepared plan contains no button tokens. The future launcher must preserve that exact plan before dispatch; retry uses the original IDs/terms, never reprices or generates a new batch silently. enqueueBatch commits all three proposals/tokens/encrypted deliveries in one transaction, locks IDs in sorted order, and rejects duplicate or oversized batches. Each explicit dispatch uses the existing durable one-send claim. A SENDING or UNCERTAIN result needs reconciliation, not automatic resend.

Local verification: 115 Java tests, 92 offline PowerShell assertions (56 existing persistence plus 36 delivery assertions); zero failing assertions in final runs. These are fixtures, not PostgreSQL acceptance. Docker is unavailable on the development laptop. The updated disposable PostgreSQL suite adds actual three-item atomic enqueue, second-item rollback and token-preserving replay checks: 24 prepare checks plus three restart checks. It still uses fake HTTP and cannot call Paytm or Telegram.

Run on the spare laptop with Docker Desktop running:

```powershell
$ErrorActionPreference = 'Stop'
Set-Location "$env:USERPROFILE\Documents\workspace\marketbrain"
git -c gc.auto=0 -c maintenance.auto=false pull --ff-only origin main
if ($LASTEXITCODE -ne 0) { throw 'Git update failed.' }
& .\ops\windows\TestPaperPersistenceBundle.ps1 -ApprovalDelivery
```

This builds only the verification image and disposable database; it does not rebuild/restart MarketBrain. It produces one paper-delivery JSON. The existing automation allowlist does not yet expose this Docker suite; do not claim it was remotely submitted. Database batch acceptance and publisher-role deployment are separate from real G6 acceptance.

## 25 November: database batch accepted and next implementation contract

The isolated suite above is accepted: 24 prepare and 3 restart checks, 426.675 seconds, all 30 CRLF source hashes matched to b60d185. Do not rerun it unchanged. Read-only automation now collects the latest delivery report; this does not add remote Docker execution to the job allowlist.

The next deployment change must separate publisher operations from unrestricted table access. Inspection found that issuance locks portfolio/ledger rows and directly inserts proposal/token/outbox rows. Non-owner identity alone is not proof of restricted privileges. Do not grant portfolio/ledger UPDATE merely to satisfy FOR UPDATE; do not reuse the application owner or broaden the review writer.

Implement fixed-search-path, restricted publisher operations for atomic enqueue, durable dispatch claim and acknowledgement. Each operation must bind the active private recipient, exact policy, account revision and immutable proposal identity; no order/fill/reservation operations. Only the dedicated publisher receives execution permission. Claim must preserve no-resend behavior after uncertain outcomes. Test denied direct table mutations, wrong caller, conflicting/replayed batches, expired/revoked messages and crash recovery in the disposable database before any production role installation. Then integrate local credential/key custody and one combined Telegram test. No new secret input or spare-machine configuration change is needed for the design/fixture stage.

## Restricted publisher interface implementation

Candidate `paper/approval-publisher-v1.sql` now defines `paper_publish_enqueue`, `paper_publish_lock` and `paper_publish_transition`. This is not a Flyway migration. The isolated installer replaces validated schema and exact Java policy placeholders, revokes PUBLIC execution, transfers function ownership to a NOLOGIN non-owner helper, and grants only the publisher login execution plus required SELECT access. The helper alone has bounded insert/update/row-lock privileges. The production installer and credential provisioning remain unimplemented; fixture credentials must never be used there.

The publisher factory uses the restricted delivery path and rejects direct table or column mutation privileges. Preparation uses read-only account queries; the enqueue function locks and rechecks the active recipient, exact policy, instrument, account revision, cash and validity. The atomic three-proposal transaction remains in Java. Enqueue retries retain prior tokens. Dispatch commits its SENDING claim before sending; a crash or uncertain outcome cannot trigger automatic resend. Clock arguments come from the authenticated VPS-anchored Java clock; these functions do not substitute database wall time.

Verification completed locally: 51 Java tests (34 transport, 12 publisher, two batch transactions, three restricted-path/authority checks), plus 92 mocked PowerShell assertions. These do not establish SQL runtime acceptance. The disposable database suite is now 42 checks (36 prepare, six after restart), adding 15 restricted-role scenarios to the previously accepted 27. It creates roles/functions only in its disposable PostgreSQL container. MarketBrain and its database are untouched; all HTTP is fake.

Run the same `TestPaperPersistenceBundle.ps1 -ApprovalDelivery` command above after pulling the new revision. This rerun is needed because the interface and permissions changed. Its single report can now be fetched automatically through the existing queue. Successful isolated verification unlocks preparation of the production role/credential deployment, not live Telegram or order execution.

## Restricted database acceptance and application wiring

Run2fcd6e606e0247f0bc017ed6bc2867b9 passed all42 real disposable PostgreSQL checks in175.305 seconds. The collector job55ccab81-966c-442d-b48b-526c2351ac61 returned the report automatically. All37 source hashes match7b216bf. The prior SQL runtime gate is satisfied; do not rerun that unchanged suite.

PaperPublisherConfiguration is explicitly default-off. Opt-in requires PAPER, REVIEW_ONLY, PROCESS_MEMORY, an existing absolute approval-key path and the exact Paytm callback policy/dependencies. PaperPublisherRuntime starts locked and opens only the dedicated publisher connection after local unlock. Database name/OID, current/session role, role attributes and permissions are checked without falling back to the application datasource or review writer. Startup does not access the database, key file or broker, issue a proposal, or send Telegram messages.

Publisher credentials have a separate process-owned buffer and control socket at /run/marketbrain-publisher/control.sock. PaperRuntimeControl accepts an explicit --publisher target; default commands still address the writer socket. Credentials remain on stdin, never command arguments. Socket directory creation/mount permissions and Windows DPAPI credential provisioning are pending deployment work. A successful unlock indicates only memory custody, not database authentication. Runtime close erases the credential. No automatic scheduler, HTTP publication endpoint or order executor was added.

The next deployment milestone must provision the production publisher/helper roles and functions, verify exact grants, preserve the existing bound key, provision its separate credential and private socket directory, and add a bounded authenticated operator launcher. Only then enable combined ACCEPT/REJECT/expiry delivery. Keep marketbrain.paper.publisher.enabled absent/false until that deployment is complete. No application rebuild or new spare test is needed for this source-only milestone; pull the committed sources only.

Local validation: 95 Java tests passed with zero failures/errors, including existing writer/callback regressions, publisher role identity and secret erasure, locked startup, separate credentials and explicit socket selection, and rejection of invalid execution/provider/credential configurations. Spring socket binding is mocked in these local configuration tests; Linux socket deployment and production authentication are not established. [Wiring evidence](evidence/paytm-publisher-wiring-local-20261125.json).

## Off-hours installation rehearsal

PaperPublisherInstallation is the shared administrative transaction engine. It is not a startup migration or an operator command and is not invoked against the application database in this release. It requires a dedicated administrative connection and exact database name/OID/schema. It rejects existing publisher/helper roles and existing publication function names, refuses schemas with PUBLIC CREATE, bounds statement and lock waits, and locks dependencies before changing anything. It grants only the reviewed table/column permissions and the three restricted function entrypoints. Existing role/function definitions are not silently adopted, replaced or dropped. No blanket revocation of unrelated application permissions occurs.

REHEARSE_ROLLBACK executes the installation and rolls it back. INSTALL_DISABLED commits both roles as NOLOGIN without passwords; it does not activate the application. The disposable fixture alone subsequently enables its synthetic login to test operations. Production password provisioning, existing-role reconciliation and operator launcher remain pending. A failed production connection/commit must be reconciled, never blindly rerun.

The 47-check isolated suite adds five cases: wrong database OID refusal, full rehearsal rollback, rollback of newly created roles after a later SQL failure, disabled-login verification and rejection of reinstallation over existing roles. Existing permission, atomic batch, replay, expiry, delivery and restart checks now exercise this shared installer. Only disposable PostgreSQL containers are touched; fake HTTP means no Paytm/Telegram requests. The previous accepted 42-check report does not establish acceptance of these new installation cases.

Run outside market hours after pulling the latest code:

```powershell
$ErrorActionPreference = 'Stop'
Set-Location "$env:USERPROFILE\Documents\workspace\marketbrain"
git -c gc.auto=0 -c maintenance.auto=false pull --ff-only origin main
if ($LASTEXITCODE -ne 0) { throw 'Git update failed.' }
& .\ops\windows\TestPaperPersistenceBundle.ps1 -ApprovalDelivery
```

Docker Desktop must be running. The existing MarketBrain application may remain running; this does not rebuild or restart it. One paper-delivery JSON contains the result and can be collected by the existing automation queue. The suite itself is not yet a remote execution job; do not claim it was submitted automatically. Expect several minutes, with progress and bounded stage timeouts.

Market-hours work: real fresh reference and ACCEPT revalidation after installation/custody/launcher gates are complete. REJECT, expiry, unauthorized-callback and replay logic can be exercised with fixtures off-hours. Tomorrow's market session alone does not remove the remaining integration prerequisites.

Local validation: 36 Java tests passed in a separate Maven build directory, zero failures/errors/skips; 92 offline PowerShell assertions passed. An initial local rerun encountered editor-generated incomplete bytecode; the separate build recompiles the exact sources and avoids that output collision. The installer also rejects unexpected function execution grants inherited from administrative default privileges. Real 47-check database execution remains pending. [Installer evidence](evidence/paytm-publisher-installer-local-20261125.json).

## Publisher catalog preflight after accepted rehearsal

The new 47-check installer suite is accepted from run8311e17efade (full run identity in evidence): 188.204 seconds, 38 source hashes matched1392ec4, three temporary containers removed. Rehearsal rollback, later-failure rollback, disabled roles and collision refusal passed on actual disposable PostgreSQL. Do not rerun it unchanged.

The next off-hours step is GetPaperWriterPreflight.ps1 -Publisher. This selects publisher-specific role/function names in the standalone read-only catalog inspector, records database name/OID, and checks the twelve required relations, schema and PUBLIC privilege findings. The connection is read-only, repeatable-read, bounded to five seconds per query with row limits, and rolled back. No table contents are read and no role, grant, function or application setting is changed. Existing writer mode remains unchanged.

It uses the existing repository .env and process overrides through a separate Compose project. That is configured-database evidence, not proof that the current running service uses the same target. Reconcile database identity before installation. The existing application database user may lack installation authority: report that finding; do not automatically elevate, revoke permissions or adopt existing roles. Public TEMP and other permission findings require scoped interpretation, not blanket permission removal.

```powershell
$ErrorActionPreference = 'Stop'
Set-Location "$env:USERPROFILE\Documents\workspace\marketbrain"
git -c gc.auto=0 -c maintenance.auto=false pull --ff-only origin main
if ($LASTEXITCODE -ne 0) { throw 'Git update failed.' }
& .\ops\windows\GetPaperWriterPreflight.ps1 -Publisher
```

Docker Desktop and the configured database must be available. No Paytm login or market hours are needed. This builds only a standalone inspector and leaves the application running. One paper-publisher-preflight JSON is saved; the updated Observe collector can retrieve its allowlisted metadata and source hashes automatically, without raw process logs, expanded environment or credentials. Inspection findings are evidence to review, not automatic installation approval. Production role installation/custody/launcher and real Telegram acceptance still remain.

Local verification: 30 Java tests passed in an isolated Maven output tree, 117 offline PowerShell assertions passed, and collector redaction/hash/newest-selection/malformed-input/early-failure projection tests passed. Generated collector artifact verified within the queue size limit. These do not establish application database catalog acceptance. [Local evidence](evidence/paytm-publisher-preflight-local-20261125.json).

## Catalog configuration timeout correction

Run c22faf688482445382c225f3714a5ac3 stopped before build/catalog inspection: configuration exit -999, timedOut true,30.529s, no stdout/stderr. Later read-only remote version probes passed (Compose0.342s, engine0.084s). This establishes current availability, not the original stall's underlying cause. No PostgreSQL rejection or credential failure was captured.

The launcher now checks engine and Compose independently (60s each), then gives config --quiet a bounded90s with existing10s progress. Failures retain DOCKER_ENGINE_UNAVAILABLE/TIMEOUT, COMPOSE_PLUGIN_UNAVAILABLE/TIMEOUT or COMPOSE_CONFIGURATION_REJECTED/TIMEOUT plus stage/exit/timing/output lengths. No automatic retries, service restarts, credential changes or permission bypass. Collector includes these sanitized fields and can run two bounded read-only version probes after a configuration timeout; it never returns raw native output.155 offline workflow assertions and collector redaction/early-failure tests pass. Rerun the same -Publisher command above; actual catalog acceptance remains pending.

## Accepted publisher catalog and running-container reconciliation (25 November 2026)

Automatic job 0a3907fa-3a03-4d4b-9a86-b657bb1a7073 collected run eda33eeede73479f88f99640dcd4edfa. The configured catalog inspection passed in 102.484 seconds; all seven source hashes match 26eaea6. All twelve tables are present, no publisher role/function collisions or PUBLIC grants requiring remediation were found, and inspector cleanup passed. The sole installation finding is ROLE_PROVISIONING_REQUIRES_AUTHORIZED_ADMIN. Keep the application account restricted; use a separate PostgreSQL administrator for eventual provisioning. No database writes, application restart, broker or Telegram calls occurred.

The next off-hours command binds the same read-only inspector to the single running MarketBrain container's three database environment variables, retains those values only locally, checks its workspace/PAPER mode, rechecks container identity/start time/image and database settings after inspection, and requires database marketbrain/OID 16389 from the accepted report. It restores prior process variables on both success and failure. Ambiguous containers, stopped services, alternate Spring environment overrides and target mismatch stop the run. It does not prove the Spring datasource has no file/command-line override, or uniquely identify a PostgreSQL cluster; those limitations remain for installation reconciliation. The application must be running for this new check. No administrator password is needed.

```powershell
$ErrorActionPreference = 'Stop'
Set-Location "$env:USERPROFILE\Documents\workspace\marketbrain"
git -c gc.auto=0 -c maintenance.auto=false pull --ff-only origin main
if ($LASTEXITCODE -ne 0) { throw 'Git update failed.' }
& .\ops\windows\GetPaperWriterPreflight.ps1 -Publisher -RunningApplication `
    -ExpectedDatabase marketbrain -ExpectedDatabaseOid 16389
```

One publisher-preflight report is retained and collected automatically on request. A positive runtimeConfigurationMatched means the running container's database environment and the inspected target matched, not that installation occurred. Production installation, dedicated credential custody, operator launcher and real Telegram acceptance remain pending. Local validation: 173 offline workflow assertions plus collector projection/redaction tests passed; generated queue artifact checked. No Java code changed. G1-G6 remains 24/30 (80%): 100/100/80/100/100/0. Do not rerun the accepted 47-check disposable suite unchanged.
## 27 November 2026: running-configuration acceptance and administrator rehearsal

Collected automatically via job 2b94de3f-923b-4028-af9d-51a6b2b235c8: paper-publisher-preflight-20261127-112749-690ac3065fc6.json, SHA256 34E499B1809ABD30070C1E8330F5DA5060A183B22E67E98C1BDF282FFEA5FB30. Runtime configuration matched marketbrain/OID 16389; all twelve required tables, seven source hashes against 3bb8ae9, and cleanup passed. Elapsed 81.814 seconds. The only remaining catalog finding is administrator role-provisioning authority. This accepts container-environment reconciliation, not proof of all Spring configuration overrides or installed publisher permissions.

Next: TestPaperPublisherInstallation.ps1 builds the standalone Java client without replacing the application. It requires the exact accepted preflight SHA256, resolves the single running PAPER container, reuses its existing database URL locally, and prompts once for PostgreSQL administrator credentials. It sends the request through stdin, with no password argument, Docker environment, saved password file or raw native output in evidence. No Windows administrator password or broker login is requested. Credentials necessarily exist temporarily in local process memory.

After the local REHEARSE confirmation, PaperPublisherRehearsal reads the administrator catalog, requires the exact database name/OID and no unresolved catalog findings, invokes the already tested installation engine only in REHEARSE_ROLLBACK mode, then compares the catalog after rollback. It has no commit option. Temporary catalog writes are explicitly reported as requested; application account/order rows are not mutated. It rechecks application container identity/start time/image and database environment. Failed or timed-out attempts are not retried. Only its uniquely named disposable client container is eligible for cleanup; built images are retained. On failure, share/collect the report before another attempt. No HBA, firewall, service, secret custody or application settings are changed.

Run in PowerShell 7 on the spare laptop, with Docker, PostgreSQL and MarketBrain running. Avoid simultaneous schema/role administration during the short rehearsal. No market hours are required:

```powershell
$ErrorActionPreference = 'Stop'
Set-Location "$env:USERPROFILE\Documents\workspace\marketbrain"
git -c gc.auto=0 -c maintenance.auto=false pull --ff-only origin main
if ($LASTEXITCODE -ne 0) { throw 'Git update failed.' }
& .\ops\windows\TestPaperPublisherInstallation.ps1 `
    -AcceptedPreflightSha256 '34E499B1809ABD30070C1E8330F5DA5060A183B22E67E98C1BDF282FFEA5FB30'
```

The newest publisher-preflight report in C:\MarketBrainData\Review must match that hash; otherwise pass its original path with -PreflightPath. Expected result: PUBLISHER_REHEARSAL_PASSED_INSTALLATION_PENDING. One paper-publisher-rehearsal JSON supports automatic collection. The script itself requires local interactive credentials; it is not an unattended queue operation. Successful rehearsal enables preparation of the explicit disabled-role commit and credential/socket provisioning. It does not install roles, send Telegram or enable trades.

Validation: 60 Java tests passed (15 new rehearsal, 15 existing installer, 30 preflight), 94 mocked rehearsal-launcher assertions, 173 preflight regression assertions, real local stdin/EOF transport, and collector redaction/rehearsal selection tests. No Docker/PostgreSQL execution occurred on the development laptop. The previously accepted 47-check PostgreSQL suite tested the unchanged engine; it does not establish production rehearsal acceptance. G1-G6 remains 24/30 = 80%, with G6 0% until the combined real Telegram batch passes.
## 27 November: administrator rehearsal accepted; disabled installation prepared

Automatic collection job d422bfb3-0304-4fb2-a8b7-39d830848a1f returned paper-publisher-rehearsal-20261127-130549-0d602fa13a3c.json (SHA256 3CBE4E7DDB623512D0540D8EA5E7E49D3CAAEC41AD575CB421FD7E3D8F1D718A). All eight source hashes match e0c127a. Rollback verified, committed=false, loginEnabled=false, application runtime unchanged, cleanup passed. Total 172.217s including build/prompts; Java rehearsal 3.978s. This accepts the real administrator rollback transaction. No persistent publisher installation or Telegram delivery occurred.

InstallPaperPublisher.ps1 now requires that exact accepted rehearsal report. It resolves and rechecks the running container, builds a separate client and sends credentials via stdin as before. Installation confirms a current restorable backup locally, requests INSTALL_DISABLED, repeats the fresh administrator catalog/rehearsal, commits exactly the existing two NOLOGIN/passwordless roles and three publisher functions, and runs a separate read-only verification transaction. The application stays running; avoid concurrent role/schema administration. No user tables, application settings, HBA/firewall, password custody or login activation are changed. No broker or Telegram requests are made.

Readback checks exact target/admin identity, two restricted passwordless NOLOGIN roles, absent role memberships, no schema CREATE exposure, the three exact function signatures/bodies/owners/search paths/language/return types, execute-grant boundaries, and absence of direct publisher table/column writes. It does not certify future credential routing or helper privileges after arbitrary administrator changes. No existing publisher objects are silently adopted by installation. VerifyOnly can inspect the expected disabled state without calling the installer or committing.

Before the process can attempt installation, its checkpoint says UNKNOWN_AFTER_ATTEMPT. A returned commit acknowledgment changes this to COMMITTED even if later readback fails. A timeout or missing response is never interpreted as rollback. Do not rerun installation after an exception; fetch the report and use the same command with -VerifyOnly for reconciliation. The read-only mode requires the accepted rehearsal hash too and does not enable login. Both modes save one paper-publisher-install JSON for automatic collection; credentials stay local.

```powershell
$ErrorActionPreference = 'Stop'
Set-Location "$env:USERPROFILE\Documents\workspace\marketbrain"
git -c gc.auto=0 -c maintenance.auto=false pull --ff-only origin main
if ($LASTEXITCODE -ne 0) { throw 'Git update failed.' }
& .\ops\windows\InstallPaperPublisher.ps1 `
    -AcceptedRehearsalSha256 '3CBE4E7DDB623512D0540D8EA5E7E49D3CAAEC41AD575CB421FD7E3D8F1D718A'
```

Use PowerShell 7 on the spare laptop with Docker, PostgreSQL and MarketBrain running. Confirm BACKED_UP only if a current restorable database backup exists, then INSTALL_DISABLED; enter PostgreSQL administrator credentials locally. Windows elevation and market hours are not required. Success: PUBLISHER_DISABLED_VERIFIED_CREDENTIALS_PENDING. It clears persistent permission installation only; separate publisher credential/socket provisioning and the authenticated operator launcher remain before the real combined Telegram test.

Local checks: 46 Java tests (16 new verification/commit-outcome tests, 15 existing installation and 15 rehearsal tests), 154 offline installer assertions, collector projection/redaction tests and generated-job consistency. Actual production commit/readback remain untested until the spare run. The shared installation engine and rollback path were previously accepted against real PostgreSQL. G1-G6 stays 24/30 = 80%; G6 remains 0% until its end-to-end real Telegram checkpoint passes.
## 27 November: disabled installation accepted; publisher custody prepared

The production report paper-publisher-install-20261127-134129-2c472ba2753f.json was automatically collected by job 5a937481-d403-43fc-9676-f890d171e871. Its SHA256 is 8E0BAD905192D14F9C6E9FC90DA33451C35405E0557EB9AF9AE51545D55BAE1F. All nine source hashes match 06a3e74; commit acknowledged, exact disabled/passwordless roles and functions verified, running application configuration unchanged, cleanup passed. Total 213.415 seconds including prompts; Java install/readback 2.424 seconds.

InitializePaperPublisherCredential.ps1 prepares only local custody at C:\MarketBrainData\Secrets\PaperPublisher\publisher.dpapi. It generates a 48-byte payload using the established writer envelope format with a separate publisher purpose and installation hash, encrypts using Windows CurrentUser DPAPI, verifies private ACLs and decrypt/readback, and clears temporary buffers. Existing valid ciphertext is reused under an exclusive lock; damaged or differently bound files stop without replacement. Existing approval-writer credentials are not accessed. Use the same Windows user for later staging. Preserve this file and user profile; never upload the encrypted credential or password.

Run in PowerShell 7 on the spare laptop under the usual Windows user. Neither market hours, Docker nor database administrator input is needed. The accepted installation report must still exist in the review folder; an explicit -InstallationPath can select its original path. The hash below is mandatory. This verifies prior evidence, not current database state; subsequent database staging must revalidate the live catalog.

```powershell
$ErrorActionPreference = 'Stop'
Set-Location "$env:USERPROFILE\Documents\workspace\marketbrain"
git -c gc.auto=0 -c maintenance.auto=false pull --ff-only origin main
if ($LASTEXITCODE -ne 0) { throw 'Git update failed.' }
& .\ops\windows\InitializePaperPublisherCredential.ps1 `
    -AcceptedInstallationSha256 '8E0BAD905192D14F9C6E9FC90DA33451C35405E0557EB9AF9AE51545D55BAE1F'
```

Expected: PUBLISHER_CUSTODY_VERIFIED_DATABASE_STAGING_PENDING. One sanitized report is available for automatic collection. Failures preserve files and report unknown creation/retention where appropriate. This stage performs no database contact/password staging, login activation or application restart. Next: separately stage the publisher SCRAM credential while retaining NOLOGIN, then verify the dedicated connection and prepare the bounded operator launcher. No Telegram or trade activation yet.

Local validation: 14 real Windows DPAPI/ACL assertions, 40 mocked launcher assertions (accepted evidence, changed hash, enabled login, failed verification, dirty worktree and private failure), collector custody selection/hash/redaction/type checks, and generated automation artifact consistency. Spare custody acceptance pending. G1 100%, G2 100%, G3 80%, G4 100%, G5 100%, G6 0%; 24/30=80% remains unchanged until end-to-end acceptance.
## 27 November: custody accepted; disabled password staging prepared

Automatic job 45838b9f-c363-41be-957e-5b61b80af865 fetched paper-publisher-custody-20261127-155400-44648730ff4d.json, SHA256 5D46FA88EFC3D4CA5A429939D7D58CAD6ADD1BA0B78F53FBA8324ACBF84603CF. All ten source hashes match 5f68794. Custody created, verified and retained in 0.8267591 seconds; no database contact or runtime activation.

StagePaperPublisherCredential.ps1 requires this custody hash and the original accepted installation JSON. It exclusively locks and reads the existing publisher DPAPI file under the same Windows user, never creating/replacing it. An isolated Docker Java client receives administrator credentials and the generated SCRAM verifier via stdin only. Fresh target/admin/role/function/grant checks run in each transaction. No publisher sessions may exist; helper remains passwordless and both roles remain NOLOGIN. Existing different password is rejected, matching password is verified without rotation.

For a missing credential, the client stages it in a rollback transaction, proves it remains missing, commits it in a new transaction and separately verifies the match. All checks are bounded; roles/schema must not be concurrently administered. PostgreSQL administrator credentials are entered locally, not sent to the queue. No application rows, HBA/firewall settings, runtime configuration, Telegram messages or broker operations are changed. Current service must remain running so its database configuration can be checked before and after.

```powershell
$ErrorActionPreference = 'Stop'
Set-Location "$env:USERPROFILE\Documents\workspace\marketbrain"
git -c gc.auto=0 -c maintenance.auto=false pull --ff-only origin main
if ($LASTEXITCODE -ne 0) { throw 'Git update failed.' }
& .\ops\windows\StagePaperPublisherCredential.ps1 `
    -AcceptedCustodySha256 '5D46FA88EFC3D4CA5A429939D7D58CAD6ADD1BA0B78F53FBA8324ACBF84603CF'
```

Run PowerShell 7 under the custody-owning Windows user with Docker, PostgreSQL and MarketBrain running. Type STAGE_DISABLED when prompted, then enter the PostgreSQL administrator username/password. No market hours needed. Expected PUBLISHER_CREDENTIAL_VERIFIED_LOGIN_DISABLED. One sanitized JSON is collected automatically; raw process output, password and verifier are excluded. On failure preserve custody and report. If outcome is uncertain, append -VerifyOnly to reconcile without staging; do not rerun the mutation blindly. The earlier InstallPaperPublisher -VerifyOnly expects passwordless roles and is no longer the appropriate check after password staging.

Local validation: 53 Java tests (7 new credential tests plus 46 installer/rehearsal regressions), 164 mocked launcher assertions, collector selection/redaction and generated job consistency. No actual PostgreSQL execution on the development laptop. Runtime staging acceptance remains pending. Next after acceptance: dedicated connection activation and bounded operator launcher, then combined real Telegram ACCEPT/REJECT/expiry. G1 100%, G2 100%, G3 80%, G4 100%, G5 100%, G6 0%; 24/30=80%.
## 27 November 2026 publisher credential and automated follow-up

The spare laptop committed the publisher credential after the rollback rehearsal. Readback, disabled roles, runtime identity and cleanup passed in 37.27 seconds. The controller verified all 17 source hashes against 3b0c19f. Collection job 5f667715-b326-4b86-a4a1-d6cfbfad5421 returned report SHA256 ED27863E80D9B382EF779E4D263256826AF3FB072D733BAB22FAC0204BE1D206.

The subsequent unattended job cb607212-a4cf-4952-8c5b-4501b80d0ede passed all five groups (9 HTTP boundary checks, 6 review boundary checks, 25 deployed quote cases, 8 synthetic cases and RELIANCE snapshot corroboration). Continue submitting and validating eligible tests automatically until a local credential or operator interaction is required. Paytm readiness is 24/30 (80%). G6 acceptance awaits the combined Telegram workflow.

The next manual operation is StagePaperPublisherCredential.ps1 -VerifyOnly with the original accepted custody hash. It validates the credential and inventories the parsed HBA rules through the administrator connection from Docker. It reports parse errors and the presence of role-specific SCRAM and rejection rules. Rule ordering, actual publisher authentication and activation require subsequent verification. HBA_RULE_INVENTORY_CAPTURED means the inventory was obtained; inspect installationBlockers before activation.
## 28 November 2026 publisher access plan

Automatic collection job 3b5ed818-c74d-408f-a278-e43103ec251f retrieved the 97.86-second HBA inventory (SHA256 BB5C6445052F23703CBB64CB591FC255BEDC8D10BC9802F549D9DD059557AA4F). The staged credential matched, login was disabled, runtime matched and cleanup passed. The Docker route used IPv4. The parsed configuration lacked the exact-source SCRAM and publisher rejection rules.

StagePaperPublisherCredential.ps1 -PlanAccess uses the existing custody hash and local administrator prompt. It checks the live connection source is exactly 127.0.0.1, verifies the known cluster and reads up to 1 MiB plus a size sentinel from its configured HBA file. It computes a candidate with an exact database/user/IPv4 SCRAM entry followed by local, IPv4 and IPv6 rejection entries for that role. The original bytes follow the prefix with BOM and newlines preserved. The report records the original and candidate hashes. Application of the candidate and authentication remain pending. G1-G6 stays at 24/30.
## 9 December 2026: apply the accepted publisher access plan

The accepted 28 November report has SHA256 2D43F5EFCE68835264510F0D0606F3044966F908D00B408F9CC5F148BD35663B. It verified the Docker loopback source and prepared four publisher-specific rules. Readiness at handoff is 24/30. Live application of the rules is pending.

Run SetPaperPublisherAccess.ps1 on the spare laptop from elevated PowerShell 7. Enter the PostgreSQL administrator credentials locally. Keep PostgreSQL running and avoid concurrent HBA edits. The launcher checks database and cluster identity, both disabled roles, the plan fingerprint and the current file bytes. Its private backup is under C:\MarketBrainData\Secrets\PaperPublisherHba. After atomic replacement it opens a fresh administrator connection, verifies the exact candidate hash, checks PostgreSQL parsing and verifies that the four publisher rules come first. A validation failure triggers restoration of the owned file. An already installed and verified candidate is recognized without rewriting. The JSON supports automatic collection. The subsequent publisher login test is a separate milestone.
### Publisher access accepted and Docker connection test prepared

Collection job `13e8f86f-6c77-4564-8377-c559d48fe9e7` returned `PUBLISHER_RULES_VERIFIED_LOGIN_DISABLED` in the spare report dated 9 December. The source SHA256 is `7857EE60B45FB2437AA11444353821D4C03A187BC0F67637ADBF8BA6A514D7A7`. The installed configuration matched the approved hash, with all four publisher rules first. The source reported 18.63 seconds, disabled login and no failure. It did not record a source revision. G1–G6 remains 24/30 until another full checkpoint passes.

On the spare laptop run `StagePaperPublisherCredential.ps1 -TestLogin` with the accepted custody hash above. Use the Windows user that owns the publisher credential and enter PostgreSQL administrator credentials locally. The client checks the cluster, configuration and existing credential, expects a denied connection, then temporarily grants publisher login using a 90-second password expiry. It opens one read-only transaction, closes that session, restores NOLOGIN and checks that a new connection is denied. Success prints `PUBLISHER_CONNECTION_VERIFIED_LOGIN_DISABLED`. A lost database connection during cleanup can leave LOGIN set with an expired password. An inconclusive result requires administrator reconciliation before another attempt. The existing collector supports the single publisher credential report.

### 9 December 2026 — Publisher connection accepted

The spare report `paper-publisher-credential-20261209-122050-2b1c76f7ab3b.json` (SHA256 `E8157FA870063AB3B61C44C4F1BA2A9828A131E6D3EF167089D6E6C81191CD6C`) verified the read-only connection and final denial on revision `4ebba8e`. The database check took 6.69 seconds. The full run took 798.83 seconds including build and operator interaction. Runtime configuration matched and cleanup succeeded. Total remains 24 of 30 checkpoints. The next automatic observation reads four named settings and checks the publisher control socket in the running container to identify what still needs deploying for Telegram paper review.

### Future Paytm live connectivity pilot

After paper validation and explicit live authorization, use Telegram to approve a BUY for exactly one eligible, low-priced share within an owner-confirmed rupee cap. Confirm the broker fill, executable holding and any required sell authorization before offering a separate SELL approval for that same share. Post order identifiers, actual execution prices, charges and final reconciliation to the private chat. An ambiguous broker acknowledgement requires an order-status lookup before any retry. Open broker or depository authentication from a Telegram button and enter any OTP on the official page. The owner will choose the instrument and cap at the time of the pilot.

The unattended inspection job 6fb72826-4bcf-4ed4-bef2-cf9ebd5e8067 confirmed PAPER mode and enabled paper review. The deployed settings did not select Paytm for review or enable the publisher, and the publisher socket was absent.

Run `DeployPaytmSupervised.ps1 -StageLockedPublisher` on the spare laptop during an idle period. The launcher uses the accepted login report, switches the quote provider and review policy, checks that the existing writer is locked, recreates the application, waits for health, and checks both private sockets independently. Success prints `PUBLISHER_DEPLOYED_BOTH_CONTROLS_LOCKED`. This deployment can run outside market hours. The combined Telegram ACCEPT, REJECT and expiry test still requires a fresh Paytm session and the operator launcher.

### 9 December 2026 — Locked deployment accepted and Telegram operator prepared

Collection job `2fb68c92-8f0b-480c-9816-34ed2418554e` returned deployment run `5737fed054fb4cea9757d5e64c96ec6a`. All 14 Docker commands succeeded, including two final lock checks. The application passed its health check. Total elapsed time was 181.54 seconds. Job `aac670eb-7465-42a0-b509-29f12e7da8c0` then passed 9 supervised boundary checks, 6 review boundary checks, 8 quote fixtures and 25 simulated HTTP cases against a verified copy of the deployed application. The public RELIANCE mapping matched the saved universe. The actual G6 Telegram callbacks remain pending.

The paper application now supports a separate private operator socket under the publisher directory. The application control client selects it with `CHECK --operator`. The deployment script builds and checks this command while both credentials are locked. It does not publish. Market hours and broker login are unnecessary for deployment. Run `DeployPaytmSupervised.ps1 -StageLockedPublisher` while the spare application is idle. Acceptance is `PUBLISHER_OPERATOR_DEPLOYED_LOCKED`.

During the subsequent explicitly supervised market-hours test, the operator command takes a saved 32-character batch ID, uses portfolio 1 and RELIANCE, prepares three review proposals against the same fresh Paytm reference, atomically queues them and dispatches ACCEPT, REJECT and EXPIRE in order. The private credential control socket stays available separately. Both writer and publisher credentials must be unlocked. Credential readiness alone does not establish database connectivity. A partial or uncertain outcome requires reconciling the durable batch before another attempt. THREE_SENT confirms delivery acknowledgements only. Callback outcomes, expiry, replay, cash and order history must be verified separately. The live pilot remains a later milestone.

### 9 December 2026 — Operator deployment accepted

Spare deployment run `31f04d3bd0c9449c97141cec561d84b7` reached `PUBLISHER_OPERATOR_DEPLOYED_LOCKED` in 124.34 seconds, with both credential lock checks and the operator check successful. Collection job `f52af9fd-3802-4104-bd59-159cd4934c0c` confirmed process environment cleanup. On collection of this deployment status the worker also checks the local Telegram status endpoint for PAPER mode, long polling, private-chat scope and an active binding. A reply to /status on the paired phone verifies the user-to-application and return path. Real Paytm-backed review callbacks require the supervised login and database credential windows.

Queue job 9657cb3e-6478-4fce-acbf-aee50a8007c2 verified all six fields on the spare: Telegram enabled, configured, paired, private-chat-only, PAPER mode and long polling. Phone round-trip confirmation and G6 button outcomes remain pending.

On 9 December the owner confirmed the expected private Telegram reply to `/status`. This closes the phone round-trip check. The three paper decision receipts are still pending.

Before the combined button test, run `ops/windows/TestPaperReviewWindow.ps1` on the spare under PowerShell 7. Enter the PostgreSQL administrator credential locally. The single-role probes tested 90-second and 120-second login windows separately. This rehearsal checks that both roles can share one five-minute deadline on the accepted cluster, rolls back the transaction and verifies their disabled state in a new session. It can run outside market hours. Success prints `JOINT_WINDOW_ROLLBACK_VERIFIED`. The report collector recognizes `paper-publisher-window-*.json`. The subsequent market-hours run needs a supervised Paytm login and three phone actions in one batch.

### 9 December 2026 — Joint window accepted and combined phone test prepared

Collection job `4d792c83-2121-42b5-b697-a6937ff803c8` retrieved rehearsal run `9b52cc2ef55e458f8951abf2b8d67320` (SHA256 `E89DCE9A06C71C612926D64FA45B47A3E57B5B43BD7DB67521FF28626D8E11BB`). Both stages exited 0. Independent readback confirmed both database roles disabled. Elapsed time was 13.83 seconds.

During market hours, run `StartPaytmSupervisedLogin.ps1 -TestTelegramReview` on the spare. Have the paired phone available before login. The launcher fetches fresh identity-bound RELIANCE quotes, uses both local credential envelopes, then sends one batch. Tap ACCEPT on the ACCEPT case, REJECT on the REJECT case, and wait for the console prompt before tapping REJECT on EXPIRE. A successful run verifies three persisted receipts, compares account balances, revision, ledger hash and order/fill counts, locks the two controls and checks both database roles are disabled. Paper execution stays disabled. Automatic collection includes the receipt statuses in ACCEPT, REJECT, EXPIRE order.

The report ID is also the proposal batch ID. An uncertain send or cleanup leaves `C:\MarketBrainData\Review\telegram-review.pending` with the batch ID and database deadline for reconciliation. Preserve that file on failure. An expired password lifetime alone does not establish role cleanup. Read the report before another attempt.

The combined run uses up to five quote reads per supervised login. The three diagnostic reads establish quote quality. Only the internal paper publisher can consume the additional reference read, and the paper callback can consume one subsequent ACCEPT read. All reads share the five-second spacing rule. REJECT and expired callbacks need no quote. Session closure clears all three allowances.

For batch `d842f865078146839d9206da1a15f76d`, collection job `dfb8d475-d795-464b-8ad0-b24a358d5f09` verified all three deliveries and the ACCEPT and REJECT receipts. To finish EXPIRE, use `StartPaytmSupervisedLogin.ps1 -ResumeTelegramExpiry` and tap REJECT on the fresh reminder that refers to the existing expired proposal. The launcher checks the marker, verified receipts and expired delivery, opens the writer for the callback and compares the ledger before and after the recovery window. The report checkpoints reminder lookup, process launch and confirmed delivery. A failure records a sanitized stage. After independent role cleanup succeeds it archives the marker. The original run kept its pre-batch ledger snapshot only in process memory, so the later comparison covers the recovery window.

For batch `67c3f9ca864e47c5bd3dfbaf8b1169af`, collection job `50cfb86c-dd6b-4c01-a312-dce47402163f` found all three proposals and deliveries absent. The previous operator returned a generic failure. The revised operator reports the operation underway when publishing stops: OPEN, PREPARE, ENQUEUE, or DISPATCH with the case name. A failed acknowledgement can still follow a database commit or delivery. Use the stored rows to reconcile the batch. Deploy the diagnostic change using `DeployPaytmSupervised.ps1 -StageLockedPublisher` while the application is idle. This deployment verifies the locked controls. The old batch marker remains available for a separate recovery step.

### 10 December 2026 — Gateway signing timeout

The inspection at 12:06 IST found the disabled signing probe from run `0779f8cfa58847dd804f59b613e5071c` with its original worker and no signing result. Use `TestPaytmGatewayScheduledSigning.ps1 -TraceRetainedTimeout` for a separate, local-only signing attempt. The launcher checks the retained task identity, disabled state, staged worker hash and prior report hash before proceeding. A new worker records entry, helper loading, account validation, agent lookup and both signatures in its own run-specific checkpoint file. The controller includes its last readable milestone in the JSON even after timeout; the automatic collector projects that field. A missing marker also covers failure to write the first marker. Only the final verified worker result counts as a signing pass.
