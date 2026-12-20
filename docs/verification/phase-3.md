# Phase 3 verification

## Current handoff — Phase 3.2 profile isolation, 20 December 2026

Based on [PR 37](https://github.com/ipar569/DoUrStuff/pull/37) merge
`c203092449df4ccff63eefb0aa435d11dba051f6`. The new
[profile lifecycle](../architecture/account-local-storage-v2.md#authenticated-profile-lifecycle)
is exercised through host tests with real SQLite files and synthetic
identity and credential adapters. The development receiver and shipping
guest entry point do not activate account profiles. SQLite stays at v3.
No wire protocol, backend migration or production changes.

Eight new tests in `test/sign_in_coordinator_test.dart` cover cold refresh,
pending edits across X/Y switches, unchanged guest bytes, tokenless offline
work, cross-connection revocation, late disposal, missing or copied identity,
cancelled callbacks and sign-out racing a queued open. The deliberate
two-instance test emits Drift's debug warning about multiple instances.
Each file connection uses its own native executor.

### Local checks

- Flutter 3.47.6, Dart 3.13.5. `flutter pub get --enforce-lockfile`,
  `dart run build_runner build`,
  `dart format --output=none --set-exit-if-changed lib test tool development/callback_receiver/lib`
  and `flutter analyze` passed. Lockfile and generated sources unchanged.
- `flutter test --no-pub --concurrency=1 --reporter expanded test/sign_in_coordinator_test.dart test/account_store_test.dart test/account_commands_test.dart test/schema_test.dart test/domain_test.dart test/local_database_test.dart`
  passed 89 tests. `flutter test --no-pub --reporter expanded` passed 263.
- `flutter build apk --debug --no-pub` and
  `flutter build windows --release --no-pub` passed with the existing
  isolated JDK 21 settings. Android warned that the installed tools read
  SDK XML through v3 and encountered v4. Neither build tests the new manager.
- `python tool/local_backend.py --start` verified all nine pinned local
  services and loopback bindings. For each of `foundation`, `apply` and
  `snapshots` in order, ran
  `python tool/test_backend_<suite>.py --supabase .tools/supabase/supabase.exe --wire-output .tools/profile38-<suite>.json`
  and `dart run tool/check_backend_wire.dart .tools/profile38-<suite>.json`.
  Passed 8, 11 and 14 integration groups and 10, 32 and 84 decoded replies.
- `python tool/test_backend_local_commands.py --supabase .tools/supabase/supabase.exe --dart .tools/flutter/bin/dart.bat --scenario chain --output .tools/profile38-chain.json`
  passed seven SQLite commands, real PostgreSQL receipts, duplicate
  acknowledgement and four pull pages. These harnesses exercise the storage
  and server contracts separately from the new profile manager.

### Next checks

No physical Android device was available through ADB. The
[last emulator attempt](https://github.com/ipar569/DoUrStuff/pull/37#issuecomment-7882491521)
verified expiry and an ignored denial. Windows warm exchange passed earlier.
Use a secure physical Android test device with a working synthetic GitHub
session for the [receiver checks](native-callback-routing.md#maintained-development-receiver).
Verify one correlated exchange, ignored replay, sign-out and a cleared slot.
Independently exercise restart, cancellation, stale callbacks and pending
edit preservation in an isolated development target using the new manager.
Keep guest activation unchanged. Packaged Windows, native account projection,
workers, two-device acceptance and Phase 4 remain pending.

## Current handoff — Phase 3.2 browser checks, 20 December 2026

[PR 36](https://github.com/ipar569/DoUrStuff/pull/36) merged at
`b1daae88d88c566d04d8bc4b5b83cd0abbb02fcf` after independent review of
`4140dd3bde48fcb4adc0616627e5c0de703d3b87` and successful Quality,
Android and Windows jobs. Used the retained debug builds from that work
with the [maintained receiver procedure](native-callback-routing.md#maintained-development-receiver).
The shipping app still opens as a guest.

- After Docker Desktop started, `python tool/local_backend.py --start`
  verified the nine pinned services and loopback bindings. Local Auth
  reported GitHub enabled. Used the synthetic account and local public key.
- Windows NT 10.0.26300, unpackaged x64 debug executable SHA-256
  `d25002fb98ae45eeec946ae4419060d55cd95c1a0cfbabc2525f28a038ff6378`.
  The first startup check ran before the event file appeared. Once ready,
  PID 27328 received the warm browser callback in its original process.
  One commit matched the pending generation, replay was ignored and local
  sign-out succeeded. The read-only slot query returned `guest,1,1,1`.
  A second attempt began after the original per-user URI handler was
  restored. That handler ignored the unmatched callback and stayed in guest
  state. After the ten-minute deadline, reopening the maintained receiver
  cleared the extra attempt. Both journals returned `guest,1,1,1`.
- Android 11 API 30 x86_64, build `RSR1.240422.006/12134477`, APK SHA-256
  `1cdf5136c2a2fff51d71f87cde0dda0c0aa0036c95704a9f08d8b4f0736f88a5`.
  The old emulator was locked after restart. Preserved its userdata and
  used a fresh disposable AVD. After an interrupted boot and offline ADB
  attempts, `adb -s emulator-5590 install <debug-apk>` and
  `adb -s emulator-5590 reverse --no-rebind tcp:54321 tcp:54321` passed.
  With a secure lock enrolled, PID 6025 prepared a protected verifier and
  opened Chrome 83.0.4103.106, which required first-run setup. A fresh
  attempt then opened a browser tab. After two empty netcat responses,
  keeping stdin open for the response confirmed HTTP 200 from local Auth
  settings on the emulator. Android resolved the implicit browsable
  callback to the test package. Live Android return is pending.
- `flutter test --no-pub --concurrency=1 --reporter expanded test/domain_test.dart test/local_database_test.dart test/sign_in_coordinator_test.dart`
  passed all 27 tests after retrying with SDK network and cache access.
  No backend migrations or new PostgreSQL regression runs in this session.

Next, verify the Android browser callback, replay, sign-out and cleared
journal with the synthetic account. For Phase 3.2 profile lifecycle work,
keep the guest entry point unchanged. Exercise restart, cancellation and
stale callbacks in the development target. Bind profile opening to a currently authenticated owner
and backend, invalidate stale sessions and store generations on switch, and
verify that sign-out preserves pending edits. Retained session metadata alone
cannot authorize reopening a profile. Physical Android, packaged Windows,
account activation, workers and two-device sync remain open.

## Current handoff — maintained development receivers, 3 December 2026

Based on PR 35 merge `6441e0e679d8eb000f83f603eb86578290b1ce83`.
The [development receiver](../../development/callback_receiver/lib/main.dart)
shares the native credential implementation and sign-in coordinator with the
guest app. Its separate Flutter package and Android application ID keep the
receiver and callback dependencies out of the guest build.
[Build and verification procedure](native-callback-routing.md#maintained-development-receiver)

| Gate | Local evidence |
| --- | --- |
| Windows startup and failed forward | Built the debug target. `python ../../development/callback_receiver/test_windows_routing.py` passed. With no primary window, the secondary timed out and exited 1 before Dart. A fresh primary was held before Flutter initialization until a secondary had waited for readiness. The startup and warm forwards both exited 0. PID 23240 recorded one receiver start and two distinct exact raw-string matches, including the case of percent escapes. |
| Warm Windows browser | The retained probe log ended in a simulated denial in PID 28080. Its SQLite slot was guest with null generation, owner and secret. No successful warm callback was recorded. Renewed the local start page for a fresh synthetic-account attempt. |
| Android browser | Built the x86_64 debug APK and installed it on fresh API 30 emulator userdata with a secure screen lock. Android resolved the implicit callback to the development package. After provisioning the local public key, the app's sign-in button opened Chrome in PID 6187's attempt. A read-only inspection found the pending generation and protected verifier with null owner. Chrome reached first-run setup. The live exchange, replay and sign-out still need observation. |
| Flutter | Root locked dependency resolution, code generation, formatting, analysis and all 255 tests passed, including a separate run of the 27 domain, SQLite and coordinator tests. Both development debug builds passed. Android first selected JDK 11, then hit a cross-drive Kotlin incremental cache error. The successful local build used the isolated JDK 21 settings and `kotlin.incremental=false` in the staged Gradle properties. |

The root package passed `flutter analyze --no-pub` in a clean copy with
only its root dependencies resolved. The receiver passed its separate
`flutter analyze --no-pub` and formatting checks. The normal guest
`flutter build windows --release --no-pub` and `flutter build apk --debug --no-pub`
also passed.

Next, finish each live browser flow with the synthetic GitHub identity. Verify
one correlated commit, ignored replay, local sign-out and a cleared SQLite
slot per platform. Start a fresh attempt if the pending verifier expired.
Account activation, packaged Windows and physical-device gates are pending.

## Current handoff — development callback delivery, 30 November 2026

Baseline: PR 34 merged at `8effb9fa337792e1173b7c08a2e8bbf4da2352b7`.
The Windows cold probe completed a live GitHub PKCE exchange against
`http://127.0.0.1:54321` using the synthetic account and
`app.dourstuff.probe://auth/callback`. The earlier local authorize redirect
and simulated provider denial also passed.

| Gate | Observed result |
| --- | --- |
| Windows cold browser exchange | The registered cold receiver recorded exactly one decoded `attempt` equal to the journal's pending generation, `coordinator=committed`, `replay=ignored`, and local sign-out. A separate read-only SQLite query found the fixture in `guest` with null generation, owner and secret. |
| Windows cold and warm shell routing | An isolated debug copy of the native runner received two distinct synthetic shell activations and a third direct invocation. The complete URI, including lowercase `%2f` and uppercase `%2B`, matched each time in PID 26352. Only one Dart entry was recorded. The direct forwarding process (PID 3844) exited 0. Its native forwarding branch returns before Flutter initialization. |
| Windows warm provider denial | A fresh primary (PID 28080) prepared a protected verifier. The Windows shell delivered the local Auth service's complete simulated denial redirect to that PID. Exactly one `attempt` matched and the coordinator returned `reauthenticate`. |
| Windows failure controls | With the instance mutex held and no receiving window, the secondary exited 1 without entering Dart. A running primary ignored a callback with invalid UTF-8 in its query encoding, then accepted the next correlated synthetic denial in the same engine. |
| Android cold and warm routing | Installed the separate debug package on disposable Android 11/API 30 x86_64 userdata (build `RSR1.240422.006/12134477`). With no process after force-stop, Android resolved the unqualified browsable VIEW intent. A second implicit intent reached the same PID 4500. Both raw strings matched their fresh fixtures and exactly one Dart engine entry was recorded. |

The [reproduction procedure and probe source](native-callback-routing.md)
cover the exact builds, registration, manifest, forwarding and receiver
checks. The Windows tests used an unpackaged per-user registration. The
Android run exercised OS routing with synthetic callback strings. These
receivers and `app_links` were confined to a disposable checkout. The
shipping app still starts as a guest. The successful browser exchange was
cold. A successful warm browser exchange requires a separate observation.

`flutter test --no-pub --concurrency=1 --reporter expanded test/domain_test.dart test/local_database_test.dart test/sign_in_coordinator_test.dart`
passed all 27 tests. The Android and Windows debug probe builds passed.

Next, carry the verified receivers into a maintained development target.
Exercise delivery during Windows primary startup and recovery from a failed forward,
then run a live synthetic browser exchange on Android with the configured
loopback Auth service. Packaged Windows and physical-device acceptance,
account activation, profile projection, workers and two-device sync remain
open.

## Current handoff — native callback routing, 27 November 2026

Tested the guest build and native runners at PR 33 merge
`c167498c0961ad4b0a394767771bcd2c3b8b786d`. The live GitHub PKCE exchange
is blocked before redirect. The synthetic native routing checks below used
the existing test URI `app.dourstuff.probe://auth/callback` with a fresh
`attempt`. The authorized development callback URI still needs confirmation.

| Boundary | Evidence |
| --- | --- |
| Development Auth | After Docker Desktop started, `python tool/local_backend.py --start` verified nine pinned services and loopback-only bindings. On that stack, `GET /auth/v1/settings` returned HTTP 200 with GitHub disabled. A GitHub S256 request to `GET /auth/v1/authorize` with the probe redirect returned HTTP 400 (provider disabled). No provider redirect or exchange occurred. |
| Android cold and warm | Built the guest target with `flutter build apk --debug --no-pub --target-platform android-x64` using the isolated JDK 21 configuration. Installed on disposable Android 11/API 30 x86_64 userdata. Sent `am start -W -a android.intent.action.VIEW -c android.intent.category.BROWSABLE -d <probe-uri> -p app.dourstuff.dourstuff` after force-stop and again after launching MainActivity and confirming a live PID. Both attempts returned “unable to resolve”. The warm PID survived. |
| Windows protocol activation | For the current user, `AssocQueryStringW` with `ASSOCF_IS_PROTOCOL` and the open command returned `0x80070483` (no association) for `app.dourstuff.probe`. The HTTPS control resolved. Shell callback delivery is blocked at registration. |
| Windows runner forwarding | Built the current native runner with `flutter build windows --debug --no-pub -t <disposable-probe.dart>`. The probe wrote a PID-named marker and a callback-present flag when Dart started, then kept the window alive. Launched the executable with a synthetic callback argument, waited for its marker, and launched it again with a fresh callback. Both processes were alive together and produced distinct markers. The second launch started another engine. This direct-argument test bypassed shell registration and used no vault or guest database. |

`flutter test --no-pub --concurrency=1 --reporter expanded
test/sign_in_coordinator_test.dart` passed all 15 coordinator tests, including
exact callback matching, replay handling and retention of pending edits. The
first warm Android attempt used a pre-existing APK whose Flutter library had
the wrong ABI. The explicit x86_64 build above supplied the warm result.
The initial build selected JDK 11 and failed before compilation.

Resume with the authorized development Supabase origin, its registered native
redirect, and browser access to a synthetic GitHub identity. Keep the OAuth
secret in provider configuration. Verify that the returned URI carries the
original `attempt` exactly once and that the claimed verifier completes the
live exchange. Register and exercise the development receivers cold and warm.
On Windows, verify forwarding to the original instance before a second engine
opens a vault or database. Installed-native acceptance, account activation
and two-device gates remain open. Production changes and releases require
separate authorization.

## Current handoff — native credential records, 24 November 2026

PR 32 merged at `de09ad906f0e8c9d7f9f9262997f8a88161536ed`.
The dormant coordinator now has a native `CredentialProtection` implementation.
The guest entry point still opens only its guest profile. On Windows each record
uses current-user DPAPI. The full journal context supplies optional entropy.
A fresh 32-byte key inside each protected payload authenticates the complete
DPAPI blob with HMAC-SHA256. The runner checks the Windows session lock before
and after each operation. The PR's Windows check exercises a second standard
Windows user on a disposable hosted machine and requires successful same-user
DPAPI controls for both identities. See the PR for that run's result.
[Microsoft's integrity guidance](https://learn.microsoft.com/en-us/windows/win32/api/dpapi/nf-dpapi-cryptunprotectdata)

Android uses one app-private, non-exportable Android Keystore AES-256 key.
Each seal uses a fresh provider-generated 96-bit IV and GCM with a 128-bit tag
and the full journal context as associated data. Native credential operations
require API 28+, an enrolled secure screen lock and an unlocked device.
Earlier APIs and devices without a secure lock fail closed. Opening a restored
record never creates a key. A fresh sign-in can provision a missing key.
Both platforms return ciphertext to the coordinator for its conditional SQLite
commit. The app does not store a token map or use ATL.
[Android Keystore lock behavior](https://developer.android.com/reference/android/security/keystore/KeyGenParameterSpec.Builder#setUnlockedDeviceRequired(boolean))

### Native recovery evidence

The alternate target `tool/credential_record_probe.dart` uses a synthetic sign-in
provider, the production platform channel, sign-in journal and account store.
It creates an offline task operation and compares its complete payload identity
digest and pending transport state after reopening. The probe uses no network
credentials. Keep this target out of distributed guest artifacts.

- Windows NT 10.0.26300, unpackaged runner. Build with `flutter build windows
  --release --no-pub -t tool/credential_record_probe.dart`. Pass a fresh fixture
  directory as the runner's only argument. Put each phase in its `mode` file
  before starting a new process. `seed → verify → interrupt → verify` passed.
  X rejected a Y context, a changed byte and appended bytes. Y still opened.
  Exiting with a sealed replacement inside an uncommitted SQLite transaction
  recovered the original credential. `interrupt-refresh → recover-refresh`
  exercises the other crash boundary. After the committed one-time claim, a
  process lost before the replacement commits must sign in again.
- Android 11 API 30, Google APIs x86_64 build `RSR1.240422.006/12134477`.
  Built with `flutter build apk --debug --no-pub --target-platform android-x64
  -t tool/credential_record_probe.dart`. Installed only in disposable emulator
  sessions. With a secure test PIN, `seed` and `verify` passed across process
  restarts. With `dumpsys trust` reporting `deviceLocked=1`, `locked` rejected
  both native operations and the coordinator returned `storageUnavailable`
  before a provider refresh. With `deviceLocked=0`, `unlock` reopened the
  original X ciphertext and completed a fresh sign-in.
- Copied only the closed synthetic fixture to a fresh API 30 userdata image.
  `lost` rejected the original ciphertext and refresh, signed in again to
  provision a new key, rejected the old record again, and refreshed the new
  session. The pending operation still matched. This was a file-level restore.
  Android Auto Backup is disabled in the manifest. Physical OEM transfer,
  hardware protection level, packaged Windows lifecycle and installed callback
  acceptance remain open.

To repeat the Android phases on a disposable debug install, create
`files/credential-record-probe` with `adb shell run-as app.dourstuff.dourstuff`.
Write the phase name to `mode` there, force-stop the probe, and start
`app.dourstuff.dourstuff/.MainActivity`. Wait for `result` to read
`passed <phase>`. For restore, archive only that fixture directory once the
probe exits, install on fresh userdata with a secure PIN, extract the fixture
into the same app-private location with `run-as`, and run `lost`. Keep the
retained installation and its Keystore intact.

### Regression evidence and next increment

`flutter pub get --enforce-lockfile`, `dart run build_runner build`, the
generated Dart diff, `dart format --output=none --set-exit-if-changed lib test
tool`, and `flutter analyze --no-pub` passed. `flutter test --no-pub
--concurrency=1 --reporter expanded` passed 255 tests, including the separate
27-test domain, local database and coordinator run. After Docker Desktop
started, `python tool/local_backend.py --start` passed. The foundation, apply
and snapshots harnesses ran sequentially with `--supabase
.tools/supabase/supabase.exe --wire-output <capture>`. They passed 8, 11 and
14 groups. `dart run tool/check_backend_wire.dart <capture>` validated 10, 32
and 84 replies. The HTTP, local backend and retention helper suites passed
10 tests. The PR records final builds, independent review and CI.

Next, verify the exact attempt parameter through a configured development
Supabase redirect and installed cold/warm callback delivery, including Windows
single-instance forwarding. Live GitHub exchange needs an authorized development
OAuth app and synthetic identity. Keep account activation, profile projection,
workers, two-device acceptance and all production/release gates open.

## Current handoff — bounded sign-in coordinator, 22 November 2026

The guest entry point still opens only the guest database. The Phase 3.2
prototype adds a Dart GoTrue 2.27.3 adapter and a separate installation-wide
SQLite journal. Its baseline is PR 31 at
`bd3bf2d6b3a59168a6d8c3ea146cd5f2b45a6e97`.
[Feasibility review](https://github.com/ipar569/DoUrStuff/pull/31#issuecomment-7072891178)

Beginning sign-in replaces the outgoing credential and commits a fresh random
generation, the optional expected owner and a ten-minute attempt deadline.
Before returning the browser URL, the coordinator binds the sealed verifier
to that generation, backend and redirect. The configured callback endpoint
must match exactly and carry the original `attempt` query parameter. An
unmatched success or provider error leaves the current attempt available.
The installed receiver must preserve the original spelling of the URI. A
fragment always disqualifies a code exchange. For a correlated error the
coordinator also recognizes the pinned server's fragment that mirrors the
query error fields and carries its empty `sb` marker. A device clock reading
before attempt creation invalidates the pending verifier and any late commit.
[Pinned Supabase error redirect](https://github.com/supabase/auth/blob/v2.197.0/internal/api/external.go#L758-L780)

Each exchange or refresh claims its input once under a SQLite write lock.
The network and credential protection run outside that transaction. A
second conditional write commits the protected refresh token only while the
generation and phase still match. The adapter uses a memory-only SDK client
in a private isolate, with automatic refresh disabled. Only the authenticated
Supabase owner and refresh credential cross back into the coordinator.
The journal holds one active session. Switching accounts signs out the old
generation. Sign-out never opens an account or guest task file.

On restart, an unclaimed callback can resume. Losing the process after a
claim requires a fresh sign-in unless the credential commit already succeeded.
Persisted owner metadata allows a scoped refresh. Reopening that owner's
task database still requires successful authentication. The coordinator has
no authority to open profiles, run a worker, adopt guest data or start the UI.

### Verification on the Windows host

- `flutter test --no-pub --concurrency=1 --reporter expanded test/sign_in_coordinator_test.dart`
  exercises the actual SDK against a synthetic loopback HTTP server, plus
  cancellation, restart, duplicate claims, malformed and stale callbacks,
  expiry, late X exchanges, refreshes and protected writes after switching
  to Y, owner/backend mismatch, and injected protection and SQLite failures.
  The retention case reopens X's real SQLite profile and compares the complete
  pending operation with the original after sign-out and a Y login.
- `python tool/local_backend.py --start` passed after Docker Desktop started.
  The foundation, apply and snapshots harnesses ran sequentially with
  `--supabase .tools/supabase/supabase.exe --wire-output <capture>`.
  They passed 8, 11 and 14 real PostgreSQL integration groups respectively.
  `dart run tool/check_backend_wire.dart <capture>` validated 10, 32 and 84 replies.
- The task PR records final Flutter, native build, CI and review results.
  The Android build initially picked Java 11. The local Flutter configuration
  under `.tools/pr28-flutter-config` selects the project's JDK 21 via `APPDATA`.

### Next increment

Implement and test native record protection for the journal's
`CredentialProtection` contract. Test Windows per-owner key or ciphertext
failure, interrupted replacement and another Windows user. The earlier DPAPI
reopen probe passed. The earlier storage plugin candidate still needs the MSVC
ATL headers to compile. Test Android Keystore lock, key loss and restore with
retained SQLite edits. Then verify the exact attempt parameter survives the
development Supabase redirect and installed cold/warm Android and Windows
delivery, including Windows single-instance forwarding. This prototype uses
synthetic record protection and exercises no installed callback or live
GitHub exchange. Keep account activation, native projection, lifecycle,
worker and two-device acceptance open. No production or release action.

## Current handoff — native GitHub PKCE feasibility, 22 November 2026

Proceed with an isolated auth-attempt coordinator and storage
adapter prototype. Keep the app in guest mode. The pinned SDK can generate the
GitHub PKCE challenge, and a second Windows process recovered its verifier
through DPAPI. Routing a system-browser callback into the correct profile and
preserving credentials across native lifecycle failures still need evidence.
The baseline is `23a941b4961e10e1192f3cf8c29641fff86551d2`.
[PR 30 handoff](https://github.com/ipar569/DoUrStuff/pull/30#issuecomment-7059106653)

### What each runner needs

| Surface | Observed in this checkout | Next native check |
| --- | --- | --- |
| Android | `app.dourstuff.dourstuff` has a launcher-only, exported `singleTop` FlutterActivity. The main manifest sets `allowBackup="false"`. Debug/profile manifests declare Internet access. Both candidate plugins and the pinned app target a minimum API of 24. | Prefer a verified HTTPS App Link when an owned development domain and signing fingerprint are available. Register its exact host/path for VIEW, DEFAULT and BROWSABLE. With `app_links` as the receiver, disable Flutter's competing deep-link handler. Test a terminated app and a warm activity, including an activity recreated while the browser is open. Inspect the merged manifest used for the test. [Android App Links](https://developer.android.com/training/app-links/add-applinks) |
| Windows | The Win32 runner passes argv to Dart, creates a new window, and the guest entry point consumes no callback arguments. CI packages an unpackaged executable. | Register one development protocol for the test installation. Verify cold activation and forwarding to the existing instance before a second engine opens a vault or database. The pinned `app_links` example uses `SendAppLinkToInstance()`; simultaneous starts or a failed forward still require a single writer. Exercise install, upgrade and uninstall with the intended package identity. MSIX protocol declaration and unpackaged registration are distinct gates. [Windows URI activation](https://learn.microsoft.com/en-us/windows/apps/develop/launch/handle-uri-activation) |

GitHub returns to the development Supabase Auth callback (`/auth/v1/callback`).
Supabase then redirects to the app URI supplied through `redirectTo`. The
checked-in local configuration has loopback web redirects and no GitHub provider
stanza. A live test needs a synthetic GitHub identity, a configured development
OAuth app, exact native redirect entries, and an Auth endpoint reachable from
both devices. Keep the GitHub secret at the provider. Launch the system browser
and handle only the PKCE authorization code. The code is single-use and valid
for five minutes after issuance. [GitHub setup](https://supabase.com/docs/guides/auth/social-sign-in/auth-github)
· [Redirect URLs](https://supabase.com/docs/guides/auth/redirect-urls)
· [PKCE exchange](https://supabase.com/docs/guides/auth/sessions/pkce-flow)

### SDK and credential storage

The isolated Flutter 3.47.6 probe resolved `supabase_flutter 2.18.3`,
`gotrue 2.27.3`, `app_links 7.2.2`, `flutter_secure_storage 11.2.0` and
`flutter_secure_storage_windows 4.2.2`. Use these versions to reproduce the
experiment. The Supabase Flutter v3 changelog flags breaking API changes. The
October notes about a single `asyncStorage` hook were based on upstream main.
The published v2 package uses the two hooks below. [Published SDK](https://pub.dev/packages/supabase_flutter/versions/2.18.3)
· [Supabase changelog](https://supabase.com/changelog/supabase-flutter-v3)

- `FlutterAuthClientOptions.localStorage` receives serialized session JSON.
  `pkceAsyncStorage` independently receives the verifier under one fixed SDK
  key. Both default to shared preferences. Turning off session persistence
  alone leaves the verifier there. Scope the latter adapter to the immutable
  sign-in attempt. Use memory-only SDK session storage during exchange and
  explicitly persist the checked Supabase session to the owner's secure slot.
  Exclude unnecessary GitHub provider tokens. Never log a callback URL, session,
  code or verifier, including through the SDK's verbose logging.
- The SDK's default link observer accepts token fragments even in PKCE mode,
  as confirmed by its mocked callback suite. For the prototype use
  `detectSessionInUri: false` and one callback receiver. Match the configured
  scheme, authority, port and path exactly. Reject userinfo, fragments,
  ambiguous/duplicate parameters and missing or empty codes. Handle a provider
  error without exchanging a code or cancelling a newer attempt. Call
  `exchangeCodeForSession` on an attempt-scoped client with auto-refresh
  disabled. Its signed-in event must pass the same checks as the returned
  session before it can reach the active profile.
- Android secure storage uses Keystore-backed key protection and AES-GCM.
  The candidate's default `resetOnError` is true. Select explicit fail-closed
  options and test key loss, lock/unlock, restart, OEM device transfer and
  backup/restore with synthetic credentials. Key loss must surface reauthentication
  while retaining the owner's SQLite work. [Storage plugin](https://pub.dev/packages/flutter_secure_storage/versions/11.2.0)
  · [Android backup behavior](https://developer.android.com/identity/data/autobackup)
- On Windows the selected Dart FFI path uses current-user DPAPI over **one
  encrypted map**. Its regular write flushes directly to that file, its lock
  is per plugin instance, and its loader deletes the file on certain decryption
  or decoding errors. Keys for X and Y provide logical isolation during normal
  operation. A damaged file can cost both sessions. Before choosing this
  backend for the app, prove crash-safe replacement and per-owner failure
  isolation, or test a per-record Windows storage implementation. Keep the
  fresh app's legacy compatibility path disabled. [Windows plugin source archive](https://pub.dev/api/archives/flutter_secure_storage_windows-4.2.2.tar.gz)
  · [DPAPI scope](https://learn.microsoft.com/en-us/windows/win32/api/dpapi/nf-dpapi-cryptprotectdata)

### Profile switching and acceptance

`lib/main.dart` opens only the guest database. `AuthSessionStore` in
`lib/domain/ports.dart` covers refresh tokens. It has no native implementation
or attempt-verifier contract. `AccountStore.open` validates the owner and
advances a generation **in that owner's file**. Opening Y therefore cannot
invalidate an outstanding X authentication, refresh, or callback by itself.

1. Before browser launch, durably associate one active attempt with the
   backend identity, redirect, unpredictable attempt ID, activation generation,
   optional expected owner and secure verifier. Bind writes to that context
   even before the user's identity is known. Retain the single pending attempt
   across process death with an expiry. Cancellation, replacement, expiry and
   sign-out invalidate the attempt and retire its verifier.
2. Serialize callback claims across processes. Verify the outstanding attempt
   before exchange and again after every asynchronous boundary that could
   commit a session or open a profile. An old callback sent to the same URI
   can fail with the newer verifier. Its error must leave the newer attempt
   available. On ambiguous post-exchange process death, reconcile a durably
   committed session or require a fresh sign-in. Never replay a consumed code.
3. Bind the session to the authenticated Supabase user UUID and backend
   established by the exchange. Ignore any identity supplied by the callback URI.
   For reauthentication require the expected owner. Invalidate outgoing
   workers, listeners and pending credential writes before switching from X
   to Y or guest. Serialize secure writes/deletions so a late X refresh cannot
   recreate X's signed-out session. Close the old database and clear its
   projections/notifications. Preserve offline work, keep guest adoption
   explicit, and distinguish offline use of an open profile from reopening a
   signed-out one.

Next bounded increment: implement the coordinator behind a disabled account
path. Exercise cancel/restart, duplicate delivery, an X exchange or refresh
finishing after switching to Y, unexpected owner, storage failure and
sign-out with pending edits using synthetic inputs. Then run the native
callback/storage matrix on installed Android and Windows clients, including
a separate Windows user. Live GitHub exchange, installed-native acceptance,
account activation, native task projection and the two-client worker remain open.

### Verification

See the [isolated probe and exact commands](native-pkce-probe.md). The two
published SDK suites passed 17 tests using mock link delivery, transport and
preferences. Separate Windows processes passed the write and reopen checks
using the real secure-storage plugin and DPAPI. The recovered verifier
reproduced the SDK's S256 challenge. Deleting X and the attempt preserved Y.
The initial Flutter test selected Android options on the Windows host and
failed on a missing legacy method channel. The corrected fixture selects
Windows options and runs in a fresh scratch directory.

With the baseline runners and candidate plugins in scratch packages:

| Command | Result |
| --- | --- |
| `flutter build apk --debug --no-pub --target-platform android-arm64` (Java 21) | Compiled with both native plugins registered. The merged debug manifest contained Internet permission, disabled backup and a launcher-only main activity. The first bare-shell build lacked plugin registration and was excluded. The first registered build failed closing Kotlin incremental caches. The scratch-only non-incremental retry passed. |
| `flutter build windows --release --no-pub` | **Blocked on this host**. The Windows secure-storage C++ plugin requires `atlstr.h`. Visual Studio 18 Build Tools produced C1083 and `vswhere -all -products * -requires Microsoft.VisualStudio.Component.VC.ATL` returned no installation. Test on an ATL-equipped toolchain if retaining this candidate. The passing DPAPI probe runs through Dart FFI and does not compile that C++ plugin. |

The repository command `flutter test --no-pub --concurrency=1 --reporter expanded
test/account_store_test.dart test/domain_test.dart test/local_database_test.dart`
passed 26 tests, including owner mismatch and stale-generation checks on
SQLite. The feasibility probes used synthetic values outside the application
package. The production dependency lock, retained schemas and backend were
untouched.

## Current handoff — account bulk status, delete and undo, 21 November 2026

This increment builds on [PR 29](https://github.com/ipar569/DoUrStuff/pull/29#issuecomment-7051521612)
at merge `199fcbe82c15eba13fa62f6775c0fa270090addb`.
The [storage contract](../architecture/account-local-storage-v2.md#bulk-task-status-delete-and-undo)
describes selection identity, local atomicity and per-task undo proof.

- With Flutter 3.47.6, locked dependency resolution, Drift generation, format,
  analysis and `flutter test --reporter expanded` passed (240 tests).
  The focused `flutter test test/account_commands_test.dart test/domain_test.dart
  test/local_database_test.dart test/schema_test.dart --reporter expanded`
  passed 52. Tests inject a second-member failure at the dirty write, assert
  rollback of both members and the sequence, reopen the database, reject
  changed retries and check captured pending predecessor values. An initial
  test exposed strict UUID namespace parsing for valid protocol IDs. Subsequent
  member IDs now derive from a fixed v5 namespace and the batch UUID/index.
- Run `python tool/test_backend_local_commands.py --supabase .tools/supabase/supabase.exe
  --dart .tools/flutter/bin/dart.bat --scenario <scenario> --output .tools/pr30-final-<scenario>.json`
  sequentially on Windows. `bulk-status` drives four forward commands and two
  inverses. `bulk-delete` drives three forward commands and two inverses.
  Independent review identified an already-completed task with a fresh base
  that receives an applied status receipt. The real PostgreSQL regression
  confirms that this task receives no inverse.
  A second device wins the third task, then supersedes the first inverse target.
  Checks cover mixed outcomes, the exact prior status/completion, the original
  deletion UUID/revision, retry identity, durable recovery originals, pre-ack
  projections and terminal pull/snapshot parity across six total pull pages.
- `python tool/local_backend.py --start` verified nine local services and
  loopback bindings. Supabase CLI 2.120.0 `migration list --local` matched all
  26 retained migration IDs. A separate `dart run drift_dev schema dump
  lib/data/local/database.dart .tools/pr30-v3.json` matched the committed v3
  snapshot byte for byte. The existing v2 wire vocabulary carries all members.
- `python tool/test_backend_<suite>.py --supabase .tools/supabase/supabase.exe
  --wire-output .tools/pr30-<suite>-wire.json` passed 74 groups across
  foundation, apply, task_create, task_delete, task_restore, retention and
  snapshots. `dart run tool/check_backend_wire.dart .tools/pr30-<suite>-wire.json`
  validated all 419 replies. The HTTP, local binding guard and retention runner
  Python suites passed 3, 3 and 4 tests respectively.
- The existing `restore-stale` and `chain` SQLite regression scenarios passed
  two and seven commands respectively. The first chain run received HTTP 400
  from snapshot_begin during the backend snapshot suite. The isolated rerun
  passed all four pull pages. Run snapshot fault-injection and client harnesses
  at different times on the shared stack.

Next bounded Phase 3.2 work is GitHub PKCE and secure session/verifier storage
feasibility for Android and Windows. Inspect the native callback and profile
lifecycle before enabling account mode. Native materialization, installed-device
acceptance, recovery/export, adoption, the worker and Phase 4 gates remain open.
Production changes and releases require separate authorization.

## Current handoff — exact-deletion task restore, 21 November 2026

Based on the [PR 28 handoff](https://github.com/ipar569/DoUrStuff/pull/28#issuecomment-7003233772)
and merge `777967d0e61669d31cac1d8a4d27774eb70d548b`. Account SQLite v3
commits protocol v2 `task.restore` with the caller's original deletion UUID
and revision. The [storage contract](../architecture/account-local-storage-v2.md#exact-deletion-task-restore)
describes receipt-backed and downloaded deletion evidence, dependent visibility
and the server's exclusive 720-hour cutoff.

- Pinned Flutter 3.47.6. `flutter pub get --enforce-lockfile`,
  `dart run build_runner build`, `dart format --output=none --set-exit-if-changed lib test tool`,
  `flutter analyze` and `git diff --check` passed. `flutter test
  test/account_commands_test.dart test/domain_test.dart test/local_database_test.dart
  test/schema_test.dart --reporter expanded` passed 48 tests. The full
  `flutter test --reporter expanded` passed 236. Android debug and Windows
  release compilation passed with `flutter build apk --debug` (process-local
  Java 21 Flutter config) and `flutter build windows --release`.
- `python tool/local_backend.py --start` verified nine pinned services after
  starting Docker Desktop's engine. `supabase migration list --local` matched
  all 26 retained SQL files. A fresh `dart run drift_dev schema dump
  lib/data/local/database.dart .tools/pr29-v3.json` matched the v3 snapshot
  byte for byte. All snapshots, migrations, containers and volumes were retained.
- `python tool/test_backend_local_commands.py --supabase .tools/supabase/supabase.exe
  --dart .tools/flutter/bin/dart.bat --scenario <scenario> --output .tools/pr29-<scenario>.json`
  passed for `restore-visible`, `restore-cycle`, `restore-stale`,
  `restore-expired`, `restore-compacted` and `restore-receipt` (22 commands,
  12 pull pages).
  Checks cover exact-ID and exact-revision mismatches, repeated restore, dependent
  commands, independent hidden children/removals, an unresolved late edit,
  a second device replacing the deletion after local commit, server-only expiry
  and compacted content. Retry bytes, receipt overlays, page projections and
  final snapshot/recovery records were checked against PostgreSQL.
- Independent review of `5e14e41e921a1fc236dc19d0c087ecda241614a2`
  identified a dependency-free child hidden between restore acknowledgement
  and pull, and a parity assertion that skipped terminal rejection receipts.
  The child now uses the effective accepted existence evidence. The harness
  verifies recovery for each rejected patch, including wrong-ID and wrong-
  revision restores on the same task. The server-only expiry case checks the
  provisional preview separately. Follow [PR 29](https://github.com/ipar569/DoUrStuff/pull/29)
  for the final review and checks.
- `python tool/test_backend_<suite>.py --supabase .tools/supabase/supabase.exe
  --wire-output .tools/pr29-<suite>-wire.json` passed for task_restore,
  foundation, apply, retention and snapshots (8/8/11/16/14 groups).
  `dart run tool/check_backend_wire.dart .tools/pr29-<suite>-wire.json` validated
  57/10/32/65/84 actual replies. The HTTP (3), binding guard (3) and retention
  runner (4) Python tests passed. The sandbox blocked loopback in the first HTTP
  unit run and access to Flutter telemetry in the first dependency run. Both
  passed with local environment access.

Next bounded Phase 3.2 increment is bulk/undo. Bind each selected task to its
original bases or exact deletion proof, preserve atomic local intent and check
partial/stale outcomes against PostgreSQL. Account activation, native
materialization, installed-device verification and Phase 4 gates remain open.
Production changes and releases require separate authorization.

## Current handoff — local account saved views and preferences, 19 November 2026

This increment starts from the verified [PR27 handoff](https://github.com/ipar569/DoUrStuff/pull/27#issuecomment-7002823000)
and merge `a9148a7b4036deef07dcea4a830d2ed33436acc7`. SQLite v3 now commits
`view.create`, `view.edit`, `view.delete` and `preference.set` on the existing
account command path. Query edits compare the entire canonical query. Selecting
a pending view can bind its exact existence operation. Deletion conditionally
clears the effective default in sequence order and invalidates it atomically.
See the [storage contract](../architecture/account-local-storage-v2.md#saved-views-and-shared-defaults).

- Pinned Flutter 3.47.6. Locked dependency resolution and Drift generation
  passed. A fresh schema dump matched the retained v3 snapshot byte for byte.
  The v1/v2/v3 snapshots, generated helpers and 26 backend migrations are intact.
- `flutter test test/account_view_commands_test.dart test/account_saved_views_test.dart
  test/domain_test.dart test/local_database_test.dart test/schema_test.dart`
  passed 26 tests, including rollback at the default dirty marker, idempotent
  retry after reopen and guest/account status-filter compatibility.
- The guarded starter verified nine pinned services and loopback bindings.
  `python tool/test_backend_<suite>.py --supabase .tools/supabase/supabase.exe
  --wire-output .tools/pr28-<suite>-wire.json` passed for saved_views (15 groups),
  foundation (8), apply (11), retention (16) and snapshots (14).
  `dart run tool/check_backend_wire.dart .tools/pr28-<suite>-wire.json` decoded
  172, 10, 32, 65 and 84 real replies respectively.
- Five new scenarios in `tool/test_backend_local_commands.py` exercised 24
  SQLite commands across 13 PostgreSQL pull pages. They compare pre-acknowledgement
  field decisions, effective view/default values, exact originals, duplicate
  acknowledgements and the resulting snapshot. Run with `--supabase
  .tools/supabase/supabase.exe --dart .tools/flutter/bin/dart.bat --scenario
  <scenario> --output .tools/pr28-<scenario>.json`. Scenarios are `views-chain`,
  `views-switch`, `views-clear`, `views-collision` and `views-query`.
- Local Windows release and Java 21 Gradle Android debug compilation passed.
  The default Flutter Android build selected Java 11 and failed. With process-local
  `APPDATA` set to an ignored directory under `.tools`, `flutter config --jdk-dir`
  pointed to the retained Java 21 SDK and `flutter build apk --debug` succeeded.
  An early concurrent capture replay hit a Windows SQLite DLL lock. Sequential
  runs check effective values before acknowledgement and after each pull page.
- Independent review of `a9168916fffc9dd388e765ad3cd01fe93e4559d2` found that
  a guest query's `inProgress` status would be rejected by PostgreSQL. Account
  query encoding and validation now use `in_progress` and preserve stored guest
  queries. The real `views-chain` scenario includes this filter. Final suite,
  re-review, CI and merge evidence are in [PR28](https://github.com/ipar569/DoUrStuff/pull/28).

Next bounded Phase 3.2 increment after merge is exact-deletion task restore,
including its original deletion identity and dependency/visibility projection.
Bulk/undo follows. OAuth/secure persistence, native materialization, recovery/
export, adoption, sync worker and installed native acceptance remain open.
Production changes and releases require separate authorization.

## Current handoff — account tags/memberships, 19 November 2026

Base refreshed to PR26 merge `e4e729032c394ad5e04698f3df0496a3446480b4`;
the primary checkout was clean. Work continues on
`codex/phase-3-account-tags-memberships`, [PR27](https://github.com/ipar569/DoUrStuff/pull/27). PR26's
[final handoff](https://github.com/ipar569/DoUrStuff/pull/26#issuecomment-6906554884)
supersedes its pending-review notes below.

Local commands now support tag create/edit/delete and exact-pair membership
add/remove through the existing atomic original/sequence/history/dirty transaction.
Collision/dependency previews preserve whole creates, original bases, retained
receipt evidence after closure, hidden-parent removals and UUID identity. No
schema, wire version, migration, native UI or account activation change.

Verification so far (pinned `.tools/flutter/bin` executables):

- `flutter pub get --enforce-lockfile`, `dart run build_runner build` and
  `flutter analyze`: passed. Initial analysis reported five missing-brace lint
  findings, all fixed; final analysis has no issues.
- `flutter test test/account_tag_membership_commands_test.dart`: **13 passed**.
  Combined tag/domain/local-database/schema suite: **33 passed**.
  Final `flutter test --reporter expanded`: **231 passed** (ignored log
  `.tools/account-tags-flutter-tests.log`). Earlier focused commands/order/tags
  suite: **48 passed**.
- `dart format --output=none --set-exit-if-changed lib test tool`: passed,
  **63 files unchanged**. `git diff --check`: passed.
- `dart run drift_dev schema dump lib/data/local/database.dart
  .tools/account-tags-schema-v3.json`: passed, hash equals committed v3 snapshot.
  All retained snapshots/helpers/generated Dart, lockfile and **26 migrations**
  remain unchanged.
- `python tool/test_backend_http.py`, `python tool/test_local_backend.py`,
  `python tool/test_retention_runner.py`: **3/3/4 passed**. Initial HTTP tests
  failed under sandbox socket restrictions and passed with loopback permission.
- `flutter build windows --release`: passed (**9.6s**).
  `$env:JAVA_HOME=(Get-Content .tools/android-java-home.txt -Raw).Trim();
  android/gradlew.bat -p android assembleDebug -Ptarget-platform=android-arm64
  --no-daemon`: passed (**36s**), existing Gradle deprecation warnings retained.
  The direct Flutter Java-selection limitation is not claimed fixed.

Independent review of initial head `6106b99e3fa706ce8389105695a7301bc4750eb6`
found one P2: missing-tag edits/deletes using observed/absent bases could preview
conflict rather than recovery, holding subsequent work incorrectly. The fix
checks absent identity before collision comparison while retaining exact held
predecessor behavior. The real `tags-evidence` regression confirmed that missing
edits, deletes and successors need recovery. Independent re-review of code head
`0decbb857a2cdeb387dbf34871a20d4ad033d849` found no remaining actionable
findings. Hosted Quality, Android and Windows checks passed on that head.
[Review and final local build evidence](https://github.com/ipar569/DoUrStuff/pull/27#issuecomment-6967187459).

The user authorized launching Docker Desktop on 19 November. Only
`python tool/local_backend.py --start` started the backend. It verified nine
pinned services, eight passing health checks and loopback-only port bindings.

Five SQLite-to-PostgreSQL scenarios passed on the reviewed implementation:

| Scenario | Local commands | Pull pages |
| --- | ---: | ---: |
| tags-chain | 9 | 5 |
| tags-collision | 7 | 4 |
| tags-causal | 8 | 4 |
| tags-evidence | 8 | 4 |
| tags-closed | 6 | 4 |

Run each with `python tool/test_backend_local_commands.py --supabase
.tools/supabase/supabase.exe --dart .tools/flutter/bin/dart.bat --scenario
<scenario> --output .tools/pr27-reviewed-<scenario>.json`. Before acknowledging
receipts, the harness compared field decisions, effective tag names, exact pair
values and parent visibility with real PostgreSQL. It also checked retries,
duplicate acknowledgements, original bytes, local history and convergence with a
fresh snapshot. The closure scenario includes two source creates and their real
receipts before the four successor commands. See the PR timeline for the final
regression counts, reviewed head, hosted checks and merge status.

Next after delivery: views/preferences, exact-deletion restore, bulk/undo.
OAuth/secure persistence, materialization, recovery/export, adoption, worker/
lifecycle, installed/native acceptance and Phase 4 remain open. Production
changes and releases remain unauthorized.

## Current handoff — bounded account ordering, 16 November 2026

PR26 independent review of initial head `a2dbc641113a96e3f3eacccf021dd4893e4715d0`
found one P2: a downloaded recovery closure suppressed a dependency's retained
receipt evidence, producing local `recovery` where PostgreSQL returns `held`.
Two new SQLite tests (task and milestone creates) and a real `order-closed`
scenario reproduced the failure before the fix. Dependency classification now
uses retained receipt outcomes even for closed proposals; closure still suppresses
replay and never invents missing proof. The regression passes with **six local
commands / four pull pages**, including two original create collisions, two
remote-device discard closures and four later reorders. Original envelopes and
history remain intact. Focused tests now pass **95**; final full/build/scenario
reruns, exact-head re-review and hosted checks are recorded in PR26's timeline.
The initial head's Quality/Android/Windows checks passed, but do not substitute
for updated-head review/checks. Earlier implementation evidence follows.

Refreshed clean local/remote main at PR25 merge
`9efc6f82add2c428a3e17c31d7910d9a52bd650e` and read its
[final handoff](https://github.com/ipar569/DoUrStuff/pull/25#issuecomment-6888217796).
That timeline closes PR25's older pending review/CI notes below. This increment
uses branch `codex/phase-3-account-ordering` and preserves newer/unrelated work.

`task.milestone_order` now validates and commits through `commitCommand`, keeping
its exact original base, dependencies, envelope, sequence, local before/after
intent history and reminder-dirty state atomic. Dependency projection checks
same-device operation/sequence and immutable child parent identity, distinguishes
held from missing proof and keeps original reorder conflicts. Per-read causal
prefix caching avoids recursive repeated work. `visibleMilestoneOrder` filters
hidden/deleted children and appends unlisted live children by UUID without
rewriting accepted or proposed order. No native account activation or scheduler
is introduced; local intent history is not accepted status history.

Local checks on the implementation:

- Pinned `flutter pub get --enforce-lockfile`, `dart run build_runner build`,
  `dart format --output=none --set-exit-if-changed lib test tool` passed.
  `flutter analyze`: no issues. `flutter test --reporter expanded`: **216 passed**.
- `flutter test test/account_order_commands_test.dart test/account_commands_test.dart
  test/account_pull_test.dart test/account_store_test.dart test/schema_test.dart
  test/local_database_test.dart test/domain_test.dart --reporter expanded`:
  **93 passed**, including 11 new ordering tests for rollback at both final writes,
  immutable retry/reopen, invalid commands, conflicting/held chains, exact
  dependency proof, a 32-command chain, tombstones/additions and receipt/snapshot lag.
- `python tool/test_backend_http.py`, `python tool/test_local_backend.py`,
  `python tool/test_retention_runner.py`: **3 / 3 / 4 passed**.
- `dart run drift_dev schema dump lib/data/local/database.dart
  .tools/account-ordering-schema-v3.json`: byte-identical to the committed v3
  snapshot. Generated Dart, all v1/v2/v3 snapshots/helpers, lockfile and all **26**
  backend migrations are unchanged. No upgrade or backend migration was needed.
- `flutter build windows --release`: passed in **23.1 seconds**. Android's
  documented process-only Java 21 Gradle build and final backend regression totals
  are recorded below or in this PR's final timeline when completed.

The SQLite-to-PostgreSQL harness adds `ordering`, `order-held`, `order-causal`
and `order-recovery` scenarios: **23 commands / 12 whole-revision pull pages**.
All four pass on the revised implementation. They compare field decisions and
visible order **before** receipt application against real PostgreSQL, then check
duplicate submission/acknowledgement, receipt-lag order, unchanged original bytes,
local intent history and snapshot-equivalent pull. The four prior command
scenarios and foundation/apply/ordering/retention/snapshot regressions also run
sequentially; final totals and exact-head independent review/CI/merge evidence
belong in this increment's PR timeline. Do not infer success for pending checks.

Docker's engine was stopped; the installed engine was launched and only
`python tool/local_backend.py --start` started/verified the preserved nine
services/eight healthchecks and loopback bindings. Containers, volumes and stopped
backups remain. Synthetic accounts are cleaned up by each harness. Initial
sandboxed SDK checks failed on telemetry permissions; authorized runs passed.
One harness caught a source file between two edits and failed compilation; the
syntax was corrected and the complete scenario set rerun. No failed check is
counted as passing. Supabase changelog and current RPC docs were consulted; no
SDK/CLI/dependency upgrade occurred. Ignored logs/captures use `.tools/account-ordering-*`.

Next bounded 3.2 increment: atomic account tags and task/tag memberships with
exact dependency/normalized-name collision projection and real PostgreSQL parity;
then views/preferences, exact-deletion restore, bulk/undo and native materialization.
Keep native OAuth/secure persistence feasibility on the plan before activation.
Auth, recovery/export, adoption, worker/lifecycle, representation parity,
capacity/scheduling, external/native acceptance and Phase 4 remain open.
Compilation is not installed-device, notification, physical-crash or restored-
backup acceptance. Production changes, releases and store distribution remain
unauthorized.

Resume by refreshing Git/GitHub, preserving newer work and checking this PR's final
timeline. Reuse this branch/PR until independent review, applicable checks and
expected-head guarded merge finish. Follow AGENTS.md, sync-protocol,
database-migrations, Supabase and finish-task. Preserve snapshots, all 26 backend
migrations and containers/volumes; start only through the guarded helper.

## Previous handoff — bounded account commands, updated 12 November 2026

Resumed PR25 at unchanged clean head `a2fcc2be34a646a661d895e1066a28a7060fae69`
and unchanged PR24 base. Hosted Quality/Android/Windows had all passed. The
interrupted independent review reported two concrete projection defects: a local
equivalent value invented a pending revision and blocked a subsequent valid edit;
the missing-milestone guard ran before predecessor binding, turning transitive
held edits/deletes into recovery. Both were reproduced with failing tests before
the fixes. Equivalence now preserves the accepted revision, and missing-child
predecessors bind first while successful/absent-base comparisons still cannot
manufacture a child. The existing downloaded-conflict chain expectation now
retains `held`, matching server semantics.

The real SQLite-to-PostgreSQL harness adds `--scenario equivalent` (two commands,
one pull page) and `--scenario held` (five commands, three pull pages). Both pass,
comparing local previews to server field outcomes **before** storing receipts.
The original seven-command/four-page chain also passes again. All three retain
original bytes, duplicate receipts and snapshot-equivalent downloads. Docker was
stopped on resume; the installed engine was launched and only the guarded starter
started/verified the preserved services. No migration/container/volume was replaced.
The revised full quality/build results, completed independent review and exact-head
hosted checks must be recorded in PR25 before guarded merge. Its final timeline
supersedes pending notes here. The initial implementation evidence follows.

The fresh full review of `cdee13f259f783005aa602bfab7802e68d77791c` cleared
those two findings and identified one adjacent equivalence issue: equivalent
pending edits replaced the original predecessor source, so a later valid reference
to that original became held. Two more failing-before tests cover references to
either equivalent operation and invalidation by a subsequent applied write. The
fix tracks ephemeral causal identities separately from the displayed pending
source: equivalent operations share one identity, while applied writes replace
it and accepted receipts carry their real revisions. These identities are never
serialized or exposed as server revisions. The focused command/pull/store/schema/
local-database/domain suite now passes **82 tests**. The real harness additionally
supports `--scenario causal` to compare all four pre-acknowledgement field outcomes
against PostgreSQL. Final re-review and final-head check results belong in PR25.

Refreshed clean local/remote main at PR24 merge
`2cf59e9c2416858799d5c9a2375f1988a8d59f1e`; read its
[final handoff](https://github.com/ipar569/DoUrStuff/pull/24#issuecomment-6703812247)
and created `codex/account-command-projection`. PR24's timeline supersedes its
older pending notes below. No newer checkout work was discarded.

This bounded 3.2 increment implements seven local command names: task
create/edit/status/delete and milestone create/edit/delete. `commitCommand`
accepts explicit original bases/dependencies and a stable caller operation UUID.
Envelope, contiguous sequence, original identity, before/after local intent
history and kind-qualified reminder-dirty intent commit together. Retry is
idempotent; changed intent cannot reuse the UUID. There is no network or OS
action inside the transaction, guest translation or app account activation.

SQLite v3 adds two account tables. Both supported v1/v2 upgrades retain existing
tables/bytes, including opaque journals, receipts, candidate archives, cursor and
snapshot staging. A WAL-consistent backup precedes transactional DDL/version
advancement. Failure preserves the source; no reset/recreation is used. The
retained v1/v2 snapshots/helpers, lockfile and all 26 backend migrations are
unchanged; v3 has a new snapshot/helper and the CI dump target advances to v3.

Complete task/milestone creates project all-or-nothing, with exact dependency
and accepted-receipt binding. Parent pending state is evaluated before the
child's sequence; final visibility uses current parent state. Independent child
deletes survive hidden parents. Older observed/predecessor bases cannot overwrite
intervening pending fields. Receipt values bridge download lag without inventing
revisions or rewriting original envelopes. Invalid whole creates and uncertain
receipts remain recoverable. See the [storage contract](../architecture/account-local-storage-v2.md).

Validation performed using the pinned `.tools/flutter/bin` SDK:

- `flutter pub get --enforce-lockfile`, `dart run build_runner build`,
  `dart format --output=none --set-exit-if-changed lib test tool`,
  `flutter analyze`, `flutter test --reporter expanded`: passed. Final analysis
  and full test rerun after the older-predecessor regression: **200 tests passed**.
- Focused command/pull/store/schema/local-database/domain run passed **76 tests**
  before that final extra regression; the full rerun includes it. Coverage includes
  injected history/dirty failure rollback, restart, idempotent UUID retries,
  collisions, parent conflict/missing/expired receipts, stale generation/recovery,
  literal escapes versus NUL/unpaired Unicode and retained v1/v2 migration data.
- `dart run drift_dev schema dump lib/data/local/database.dart
  drift_schemas/drift_schema_v3.json` and `dart run drift_dev schema generate
  drift_schemas test/generated`: passed after inspecting the pinned CLI help.
- `python tool/test_backend_http.py`, `python tool/test_local_backend.py`,
  `python tool/test_retention_runner.py`: passed **3 / 3 / 4** checks.
- `flutter build windows --release`: passed in **37.6 seconds**.
  `$env:JAVA_HOME='D:/Projects/DoUrStuff/.tools/jdk/jdk-21.0.12.1+1';
  android/gradlew.bat -p android assembleDebug -Ptarget-platform=android-arm64
  --no-daemon`: passed in **1m 9s**, with existing Gradle deprecation warnings.
  This uses the documented process-only JDK override, not a global setting change.
- `python tool/test_backend_local_commands.py --supabase
  .tools/supabase/supabase.exe --dart .tools/flutter/bin/dart.bat --output
  .tools/account-commands-real.json`: passed. Seven SQLite-created commands
  reach real local HTTP/JWT/PostgreSQL, duplicate submission is immutable, seven
  correlated receipts survive duplicate local acknowledgement, and **four pull
  pages** match a fresh authoritative snapshot without changing original bytes.
  The synthetic fixture uses one explicit owner; credentials stay in the Python
  harness. Unique ignored SQLite files retain each run's local evidence.

Initial checks exposed a test constructor typo, an older test expecting held
rather than recovery for an invalid create, analyzer brace/printing diagnostics,
and Windows batch-path spelling in the new harness. These were corrected and
the corresponding tests/analysis/integration rerun successfully. The initial
sandboxed Git fetch/backend startup and changelog fetch were permission/network
restricted; approved execution succeeded. Supabase changelog/docs were consulted;
the pinned local CLI/stack and dependencies were not upgraded.

Only `python tool/local_backend.py --start` started/verified the preserved nine
services/eight healthchecks and loopback bindings. No migration/reset/container
or volume replacement occurred. Additional backend suites,
independent exact-head review and hosted Quality/Android/Windows checks are
recorded in this task PR's timeline; they must pass before guarded merge.
Ignored evidence uses `.tools/account-command-*` and `.tools/account-commands-*`.
Compilation and synthetic integration do not close installed-device, physical
crash or backup-restoration acceptance gates.

Next bounded 3.2 increment: account ordering, tags/memberships, views/preferences,
exact-deletion restore and remaining dependency/whole-command projection, then
bulk/undo and native materialization. Investigate native GitHub PKCE/secure
persistence feasibility before app activation. Auth, recovery/export, adoption,
worker/lifecycle, representation parity, capacity/scheduling, external/native
acceptance and Phase 4 remain open. Production changes/releases remain unauthorized.

Resume by refreshing Git/GitHub and preserving newer work; reuse this branch/PR
until review/checks/merge finish. Read AGENTS.md, the delivery plan/backlog, this
handoff, storage contract/recovery audit and the PR's final timeline. Follow
sync-protocol, database-migrations, Supabase and finish-task. Preserve every
SQLite snapshot, all backend migrations and containers/volumes; start the local
stack only through the guarded helper. App account writes remain disabled.

## Previous handoff — bounded incremental pull, updated 7 November 2026

Refreshed clean Git/GitHub at PR23 merge
`1fd12bfe1e7a4be6f80e8067028bb39b6aba25e5` and created
`codex/account-incremental-pull`. [PR23's final timeline](https://github.com/ipar569/DoUrStuff/pull/23#issuecomment-6670176876)
supersedes its older pending review/check/merge notes below.

This bounded 3.2 increment applies negotiated incremental pages atomically to
the existing SQLite v2 tables. Exact profile generation/epoch/cursor, contiguous
whole revisions, codec 4 MiB and local 10,000-record bounds prevent partial or
stale application. Shadows, histories, original identity/recovery archives,
closures and cursor commit together. Rejected stale responses require refetch
from the durable checkpoint; rolled-back pages retry safely. Snapshot staging
survives and an older capture cannot overwrite a newer pull checkpoint.

The [storage contract](../architecture/account-local-storage-v2.md) describes
pending-safe effective values, explicit pending sources, receipt lag handling,
same-field predecessor chains, conflict/held/reconciliation/closure suppression
and exact parent visibility. Unacknowledged whole creates/restores and parent
dependencies remain held pending account command validation/binding. No guest
row is repurposed and no account task UI or account write path is enabled.

Initial full pinned quality passed **172 Flutter tests**, locked dependencies,
codegen, unchanged generated/schema files, format, analysis and HTTP/startup/
retention-runner helpers. The focused SQLite/store/schema/domain/durability suite
passed **49 tests**. One new history substitution fixture initially failed at
codec validation rather than its intended storage boundary; its valid revised
event reaches that boundary and passes. The first sandboxed SDK invocation hit
an existing telemetry-cache permission error; approved SDK execution succeeded.
The deletion/history identity checks passed the final focused **49-test** and
full **172-test** quality reruns. Consult this task PR's final timeline for
exact-head review, hosted checks and final native build results.

`python tool/test_backend_local_pull.py --supabase .tools/supabase/supabase.exe
--output .tools/account-pull-real.json` and
`dart run tool/check_backend_pull.dart .tools/account-pull-real.json` passed:
**three real pages / seven records** match a fresh authoritative snapshot, with
original pending bytes and conflict preserved. Synthetic captures explicitly
correlate one owner; a shared epoch/revision is never used to guess ownership.
The six existing foundation/apply/snapshot/history/resolution/compound suites
passed **67 groups / 343 production-decoded replies**; eight real snapshots with
460 records installed in SQLite. Final pre-review builds passed in 7.7 seconds
(Windows) and 20 seconds (process-local Java21 Android); hosted Quality/Android/
Windows passed on `4cd6c6f0d955231185e78be94f0a1f4fb8421e8e`.
Only `python tool/local_backend.py --start` started/verified the existing nine
services/eight healthchecks with loopback bindings. No reset, migration, container
or volume replacement occurred. Local Windows release compiled in 26.9 seconds;
the documented process-only Java21 Gradle APK build passed in 1m54s.
Ignored logs use `.tools/account-pull-*`; actual final evidence belongs in the PR.

The first independent review attempt hit a usage limit without returning a
review. On 7 November, refreshed Git/GitHub was unchanged and the resumed
read-only review found three P2 issues: valid inherited milestone compaction
was rejected; downloaded own-device identities ahead of local sequence history
did not latch recovery; old acknowledged fields could reappear after compaction.
The fixes validate inherited deletion against accepted parent state/the complete
revision, latch recovery with the cursor without advancing local sequences or
inventing outcomes, and bridge receipts only while the applied cursor is behind.
The focused suite passes **54 tests**, including own-device history/recovery/
closure proof rollback, child-before-parent ordering and receipt compaction.

The real inherited-compaction capture (`test_backend_local_pull.py
--inherited-compaction`) passes the production SQLite consumer: **two pages /
three records** match a fresh snapshot, alongside the original three-page/seven-
record fixture. Docker was stopped on resume; after launching the installed
engine, only the guarded helper verified/started the preserved services. No
container or volume was replaced. Revised full quality, exact-head independent
re-review and hosted checks must pass before merge; see PR24's final timeline.

SQLite v1/v2 snapshots/helpers, generated schema, lockfile and all **26** backend
migrations remain unchanged. App account writes remain disabled. Next bounded
3.2 work is account-aware command transactions and whole-command/dependency
projection, including original-base and receipt binding. Keep native auth/secure
persistence feasibility on the plan. Native materialization, recovery/export,
adoption and worker/lifecycle remain unfinished; representation, capacity/
scheduling, external/native acceptance and Phase 4 stay open. Production
deployment/migrations and releases remain unauthorized.

Resume by refreshing Git/GitHub and preserving newer work; reuse this branch/PR
until review/checks/merge finish. Read AGENTS.md, delivery plan/backlog, this
handoff, storage contract, recovery audit and this PR's final timeline. Follow
sync-protocol, database-migrations, Supabase and finish-task. Preserve both SQLite
snapshots, all backend migrations and existing containers/volumes; start only
with the guarded helper. Compilation/tests are not installed-device or physical
crash/backup-restoration acceptance.

## Previous handoff — account SQLite foundation, 4 November 2026

Refreshed clean Git/GitHub at PR22 merge
`ebb3641714bfa2571dfe4d1aa74541ca74dbc020`, read its final timeline and created
`codex/account-storage-foundation`. PR22's final review/check/merge timeline
supersedes its older pending notes. This is the first bounded 3.2 increment,
described in [account local storage v2](../architecture/account-local-storage-v2.md).

SQLite v2 adds nine account tables without rebuilding or interpreting any guest
v1 table. The v1 snapshot/helper and every backend migration remain unchanged.
Explicit transactional migration and pre-migration WAL-consistent backup preserve
legacy envelopes, IDs, sequences, metadata, histories, tombstones and journals.
Account binding refuses ambiguous legacy rows. Guarded local storage preserves
operation bytes and canonical identities, separate per-field outcomes, original
proofs and recovery archives. Snapshot staging/install is resumable, bounded and
atomic; the projection read model keeps accepted state separate from proposals.
Epoch replacement and lost local sequence history latch explicit recovery.

5 November independent review of PR23 head `8512839f60501e7031ce46e683700d0d23c21aff`
found one migration boundary issue: pinned Drift writes `user_version` after the
upgrade callback, outside the DDL transaction. A new injected post-commit failure
test reproduced v1 beside committed v2 tables. The fix writes `user_version = 2`
inside the same transaction; Drift's subsequent write is idempotent. The fixture
checks reopening, all legacy rows, all nine tables and the retained v1 backup.
The corrected focused suite passed **32 tests**; the reproduction failed before
the fix with version 1 instead of 2. Logs are
`.tools/account-storage-version-before.log` and
`.tools/account-storage-review-focused.log`.
Updated-head review/check results belong in PR23's final timeline. The earlier
review attempt and schema reproducibility command were blocked by a usage limit;
on resume, schema/helper regeneration was reproducible and the review completed.

Focused real SQLite/domain tests: **31 passed**. Full pinned quality:
`flutter pub get --enforce-lockfile`, `dart run build_runner build`,
`dart format --output=none --set-exit-if-changed lib test tool`, `flutter analyze`
and `flutter test --reporter expanded` passed (**154 tests**). HTTP/startup helper
tests (three each) and retention-runner tests (four) passed. V2 snapshot/helper
generation used the pinned CLI's inspected help; v1 snapshot/helper, lockfile and
all 26 backend migrations are unchanged. Logs are ignored
`.tools/account-storage-{focused,quality-final,analyze,codegen}.log`.

Initial implementation verification exposed a generated-name import collision,
a heterogeneous migration-table list type, and misplaced test imports; these
were corrected. The injected migration collision also showed that Drift's
`CREATE TABLE IF NOT EXISTS` could silently retain an unexpected table. Explicit
name checks now reject it inside the migration transaction; the late failure
fixture proves earlier DDL and schema version roll back with the source and
pre-migration backup preserved. These tests are not physical-crash acceptance.
The first real snapshot install correctly exposed an incorrect assumption that
an original candidate could not coexist with a closure. The protocol intentionally
retains both. Installation now validates their version pairing; projection
subtracts closed IDs and retains originals. A regression fixture and real captured
snapshots verify this correction, including closure-only compacted captures.
The subsequent compound backend run timed out in a read-only `docker exec psql`
state check after six groups. Read-only session diagnostics found no blocking
transactions and the guarded starter reported healthy services; a separate retry
log preserves its disposition. No stack/container/volume reset was used.

Only `python tool/local_backend.py --start` starts/verifies the preserved nine
services/eight healthchecks/loopback bindings. No backend migration is added or
applied. Targeted real PostgreSQL foundation/apply/snapshot/history/resolution/
compound suites and production wire decoding run sequentially in
`.tools/account-storage-backend.log`. `tool/check_backend_storage.dart` installs
complete negotiated captures from those real replies into isolated SQLite stores.
Consult the task PR's final timeline for completed totals and final native build,
review, hosted-check and merge evidence; those checks remain pending at this note.
Local Windows release compilation passed in 35.8 seconds. Direct Flutter Android
selected incompatible Java 11 and failed; the documented process-only Java 21
Gradle fallback passed in 45 seconds. Logs are
`.tools/account-storage-android*.log` and `.tools/account-storage-windows.log`.
Compilation does not close native gates.

App account writes remain disabled. This read model does not implement native
materialized projection, pending replay, incremental pull, account command binding,
auth/secure persistence, adoption, recovery/export or worker/lifecycle behavior.
The next bounded 3.2 work is incremental pull transactions and native shadow/pending
projection foundations, with originals/closure proofs preserved. Keep native auth
feasibility on the plan; do not claim 3.2 complete. Representation parity,
capacity/scheduling, external/native acceptance and Phase 4 remain open.
Production deployment/migrations and releases remain unauthorized.

Resume by refreshing Git/GitHub and preserving newer work. Reuse this branch/PR
until review/checks/merge finish. Read AGENTS.md, delivery plan/backlog, this
handoff, storage contract, recovery audit and final PR timeline. Follow
sync-protocol, database-migrations, Supabase and finish-task. Preserve both SQLite
snapshots, all 26 backend migrations and existing containers/volumes; start only
with the guarded helper.

## Previous handoff — compound create/copy recovery, 3 November 2026

Refreshed Git/GitHub from PR21 merge
`ff4116ff7a26de1c12fd39ff4ecee1c0facf406b`, with a clean checkout, then created
`codex/compound-recovery`. PR21's final timeline closes its retained pending
regression/review/merge notes. Work began on 1 November; an automatic approval
review usage-limit failure prevented the first database rehearsal from executing.
The user resumed on 3 November. Refreshed origin/main was unchanged and all
in-progress task files were preserved.

Forward migration `20261101020241_compound_recovery.sql` (026) adds the restricted
`sync_resolve_create` RPC with recovery v2 negotiation. One exact original-operation
candidate set and complete source/held preview authorize a complete task, tag,
milestone or view create at an absent original identity or a distinct unoccupied
copy UUID. Canonical/history/receipt/identity changes and chosen closures commit
in one revision. Source content, original receipts/bases, kept held work and
prior closures remain immutable. The permanent reply mapping is not a UUID alias;
no relationships or late successors are redirected. Existing v1 download closure
shapes remain valid; mappings are retained in initiating decision receipts.
See the [contract](../architecture/account-protocol-v2.md#compound-create-recovery-v2--3-november-2026)
and [recovery audit](../architecture/account-recovery-audit.md).

Only `python tool/local_backend.py --start` started/verified the existing nine
pinned services, eight healthchecks and loopback-only bindings. All containers,
volumes and stopped backups remain. Pre-026 application schema/data dumps are
ignored `.tools/backend-before-compound-recovery-{schema,data}.sql`. The candidate
compound-create rollback rehearsal and eight-group foundation retained-data
rehearsal passed; six candidate replies passed production Dart decoding. These
are not backup-restoration acceptance. Pinned CLI 2.120.0 advisors were clean
before and after apply. `migration up --local --network-id dourstuff-local`
applied only 026, and `migration list --local` matched all 26 IDs. All 25 earlier
migrations are unchanged. Never rewrite applied 026 or rerun its candidate mode.

The new real PostgreSQL/HTTP suite passed **11 groups and 59 production-decoded
replies**: full task repair/copy, tag collision repair, held milestone and saved-view
create, deleted-source copy, immutable originals, explicit held choices and new
arrival invalidation, stale/occupied destination rejection, 90/180-day retry proof,
current epochs/mappings, injected late failure, concurrent duplicate requests,
late commit/download ordering, ownership and malformed/version preflight.
Commands: `python tool/test_backend_compound_recovery.py --supabase
.tools/supabase/supabase.exe --wire-output .tools/backend-compound-wire.json`, then
`dart run tool/check_backend_wire.dart .tools/backend-compound-wire.json`.
Log: `.tools/backend-compound.log`. All nineteen prior backend suites plus full
normalization parity are running sequentially in `.tools/backend-compound-regressions.log`;
consult the task PR's final timeline for their completed evidence and reviewed head.

Local pinned quality passed: `flutter pub get --enforce-lockfile`,
`dart run build_runner build`, generated-file diff, `dart format --output=none
--set-exit-if-changed lib test tool`, `flutter analyze`, `flutter test --reporter
expanded` (**137 tests**), v1 schema dump/retained snapshot/lockfile diff,
HTTP/startup helper tests (three each) and retention runner (four).
Log: `.tools/compound-quality.log`. The two recovery codec files pass eight tests;
`flutter test test/domain_test.dart test/local_database_test.dart test/schema_test.dart`
passes 14. Initial codec helper-name compile errors and analyzer missing braces
were corrected. The first executed migration rehearsal lacked the temporary
schema grant needed for restricted RPC ownership; it rolled back, and the
repository's grant/transfer/revoke pattern fixed it before apply. An initial
integration assertion compared the advancing account cursor rather than the
stable original receipt; the corrected receipt/candidate check passes.

`flutter build windows --release` passed in 12.7 seconds. `flutter build apk
--debug` failed because Flutter selected Java 11.0.15 against Gradle 9.3.1.
The documented process-only fallback `$env:JAVA_HOME='D:/Projects/DoUrStuff/.tools/jdk/jdk-21.0.12.1+1';
android/gradlew.bat -p android assembleDebug -Ptarget-platform=android-arm64
--no-daemon` passed in 50 seconds with existing Gradle deprecation warnings.
No global settings changed. Compilation does not close native acceptance.

Independent review, final hosted checks and guarded merge remain required; the
final PR timeline will supersede these pending notes. SQLite stays v1 and account
writes remain disabled. Next native increment under the delivery plan is 3.2:
retained-data account SQLite storage/staging and projection foundations. Native
auth, recovery/export UI, mapping presentation and full worker/lifecycle remain
unfinished. Representation parity, scheduling/capacity measurement, all external/
native acceptance and Phase 4 remain open. Production deployment/migrations,
releases and distribution remain unauthorized.

Resume by refreshing Git/GitHub and preserving newer work. Reuse this branch/PR
until review/checks/merge finish; read AGENTS.md, delivery plan/backlog, this
handoff, audit and final PR timeline. Follow sync-protocol, database-migrations,
Supabase and finish-task. Preserve all 26 applied migrations and existing stack;
start only with the guarded starter.

## Previous handoff — resolved-content retention, 31 October 2026

Refreshed Git/GitHub with a clean checkout at PR20 merge
`ec64ac7d7d6e67bc7afe7db2b1a9ef2435b654e1`. PR20's final timeline confirms reviewed
head `6a21e8b4f448dd99f091d877962c96b2e4a3fc9d`, successful final checks and verified
merge; its earlier pending notes below are historical. Current branch:
`codex/resolved-content-retention`.

Forward migration `20261031074053_resolved_content_retention.sql` (025) adds
operator-only, per-account bounded 90-day resolved candidate/decision payload
compaction. Permanent operation/request hashes, content-free closure replies and
same-device dependency links survive. Unresolved originals remain complete;
held-preview traversal crosses compacted intermediates and includes later held
arrivals. One empty revision prevents stale snapshot reuse when candidates are
compacted; old pages and independent log/receipt/history lifetimes remain intact.
See the [contract](../architecture/account-protocol-v2.md#resolved-content-retention--migration-025)
and [recovery audit](../architecture/account-recovery-audit.md).

Docker's Linux-engine pipe was initially absent. After the user started Desktop,
only `python tool/local_backend.py --start` started/verified the existing nine
pinned services/eight healthchecks and exact loopback bindings. No container,
volume or stopped backup was removed/recreated. Pre-025 application schema/data
dumps are ignored `.tools/backend-before-resolved-content-{schema,data}.sql`.
The new rollback-only candidate/backfill/compaction/retry rehearsal and eight-group
foundation retained-data rehearsal passed. These are not backup-restoration
acceptance. Pinned CLI 2.120.0 advisors were clean before and after apply.
`migration up --local --network-id dourstuff-local` applied only 025;
`migration list --local` matched all 25 IDs. All 24 earlier files are unchanged;
do not rewrite applied 025 or rerun its candidate mode.

The new real PostgreSQL/HTTP suite passed **9 groups and 277 production-decoded
replies**, including exact 2,160-hour microsecond boundaries across three zones,
205 candidates/decisions across frozen pages and bounded batches, unresolved
originals, transitive/late held successors, discard/replacement retries beyond
log/receipt expiry, current-epoch replay, mismatches, rollback, both lock orders,
X/Y ownership, forced RLS and private maintenance grants. Commands:
`python tool/test_backend_resolved_content.py --supabase .tools/supabase/supabase.exe
--wire-output .tools/backend-resolved-content-wire.json`, then
`dart run tool/check_backend_wire.dart .tools/backend-resolved-content-wire.json`.
Log: `.tools/backend-resolved-content.log`. Existing 18-suite regressions plus
normalization are running sequentially in `.tools/backend-resolved-regressions.log`;
consult this task's final PR timeline for their completed results and exact head.

Pinned local quality passed: `flutter pub get --enforce-lockfile`,
`dart run build_runner build`, generated diff, `dart format --output=none
--set-exit-if-changed lib test tool`, `flutter analyze`, `flutter test --reporter
expanded` (**133 tests**), v1 schema dump/retained snapshot/lockfile diff, three
HTTP-isolation tests, three guarded-start tests and four retention-runner tests.
Log: `.tools/resolved-quality.log`. `flutter test test/domain_test.dart
test/local_database_test.dart test/schema_test.dart` passed **14 tests**.

`flutter build windows --release` passed in 39.4 seconds. `flutter build apk
--debug` failed because Flutter selected Java 11.0.15 against Gradle 9.3.1.
The documented process-only fallback `$env:JAVA_HOME='D:/Projects/DoUrStuff/.tools/jdk/jdk-21.0.12.1+1';
android/gradlew.bat -p android assembleDebug -Ptarget-platform=android-arm64
--no-daemon` passed in 65 seconds with existing Gradle deprecation warnings.
No global setting changed. Compilation does not close installed-device gates.

Independent review, final hosted checks and guarded merge remain required;
consult this branch's PR timeline for their final disposition. SQLite remains v1
and account writes remain disabled. Compound create/copy-as-new recovery, native
recovery/export and account staging/projection are next unfinished work under the
delivery plan. Scheduling/capacity measurements, all representation/external/native
acceptance and Phase 4 remain open. Production deployment/migrations, releases
and distribution remain unauthorized.

Resume by refreshing Git/GitHub and preserving newer work; reuse this branch/PR
until its review/checks/merge finish. Read AGENTS.md, delivery plan/backlog, this
handoff, recovery audit and final PR timeline; follow sync-protocol,
database-migrations, Supabase and finish-task. Preserve all 25 applied migrations
and existing services/volumes; start only with the guarded starter.

## Previous handoff — explicit recovery, 31 October 2026

Refreshed Git/GitHub from PR19 merge
`0818f539d6bada38bdbf685e5658ac090c99f1db`, with a clean checkout. Its final
timeline confirms independent review, CI, 129 Flutter tests, 178 backend groups
and 1,504 replies; earlier pending PR19 notes below are historical. New branch:
`codex/explicit-conflict-resolution`.

Migration `20261030025201_explicit_conflict_resolution.sql` (023) implements
recovery v1: version-checked single-group replacement or discard, exact transitive
held-successor keep/discard choices, immutable original candidates/bases, private
decision/closure ledgers and negotiated snapshot/pull closure facts. Account
locks serialize preview checks, canonical changes, history, watermarks and
closures. Original retries remain original outcomes; replacement rejection rolls
back completely. See the [contract](../architecture/account-protocol-v2.md).

Docker Desktop initially had no Linux-engine pipe. The user started Docker;
only `python tool/local_backend.py --start` started/verified the existing nine
pinned services and eight healthchecks with exact loopback bindings. All
containers, volumes and stopped backups remain. Pre-023 schema/data dumps are
ignored `.tools/backend-before-resolution-{schema,data}.sql`. The rollback-only
candidate replacement/discard/snapshot rehearsal and eight-group retained-data
foundation rehearsal passed. These are not backup-restoration acceptance.
Pinned CLI advisors found no issues before apply. `migration up --local
--network-id dourstuff-local` applied only 023; `migration list --local` matched
all 23 IDs. All 22 earlier migrations remain unchanged; do not rewrite 023.

Local pinned quality passed: `flutter pub get --enforce-lockfile`,
`dart run build_runner build`, generated-file diff, `dart format --output=none
--set-exit-if-changed lib test tool`, `flutter analyze`, `flutter test --reporter
expanded` (**133 tests**), v1 schema dump/retained snapshot/lockfile diff,
`python tool/test_backend_http.py` and `python tool/test_local_backend.py`
(three each). Log: `.tools/resolution-quality.log`. The focused protocol/SQLite
run passed 41 tests. Initial analysis found missing braces; an initial test
assertion omitted extension failures; a subsequent format check found the
updated assertion unformatted. These were corrected before the successful suite.

The new suite's final **12 groups and 68 production-decoded replies** passed,
including 205 closures across snapshot
pages, whole-revision pull, missing collided-tag/held-membership discard,
concurrent resolutions, stale field/delete/held previews, exact retries through
receipt expiry, injected rollback, locks, ownership and legacy token binding.
All seventeen previous backend suites also passed sequentially: **178 groups
and 1,504 decoded replies**, plus 1,399 normalization cases covering all 1,112,063
PostgreSQL-representable scalars, 23 name cases and 26 whitespace boundaries.
Combined coverage is **190 backend groups and 1,572 replies** (existing regressions
on 023; final 12-group recovery suite on 024). Logs are
`.tools/backend-resolution-regressions.log`, `.tools/backend-resolution-final.log`
and corresponding wire JSON files. `python tool/test_retention_runner.py` passed
three tests. No failed or cancelled suite is included in these totals.

PR20 initial head `3821c1a05ceb298b68db284e04160a086e472ba1` passed hosted Quality
run `40996081797` and Native builds `40996081895`. Its first independent review
attempt and a local Windows build request hit a usage limit; the user resumed on
31 October. Independent review then found one P2: a retained resolution replay
returned an old server epoch after a current-epoch snapshot refresh, so production
reply correlation rejected it. A synthetic rollback-only reproduction confirmed
the bug. Forward migration `20261030231250_recovery_retry_epoch.sql` (024) changes
only the retry reply's epoch, preserving the original decision and revision.
Applied 023 is unchanged. The corrected rollback-only epoch regression passes
production Dart correlation. The full 12-group suite then passed on applied 024.
Pre-024 dumps are `.tools/backend-before-resolution-epoch-{schema,data}.sql`;
the eight-group foundation retained-data rehearsal including all 24 migrations
passed before apply. All **24 migration IDs** match and post-apply advisors are
clean. No earlier migration, container or volume changed.

Local native compilation: `flutter build windows --release` passed in 63.3s.
`flutter build apk --debug` failed because Flutter selected Android Studio's
Java 11, including after a process JAVA_HOME override. The documented project-only
fallback `$env:JAVA_HOME='D:/Projects/DoUrStuff/.tools/jdk/jdk-21.0.12.1+1';
android/gradlew.bat -p android assembleDebug -Ptarget-platform=android-arm64
--no-daemon` passed in 56s with existing Gradle deprecation warnings. No global
Flutter/Java setting changed. Builds do not close installed-device acceptance.

Corrected-head independent re-review and final-head hosted checks remain required
before the guarded merge. See [PR20's final timeline](https://github.com/ipar569/DoUrStuff/pull/20)
for the reviewed SHA, finding disposition, check runs and verified merge commit.

The server lifecycle preserves all resolved originals; 90-day cleanup is not
implemented. Next after this increment: design bounded resolved-candidate and
decision-payload retention while preserving permanent retry/identity proofs,
unresolved descendants and fixed snapshots/pull. Compound create/copy repair,
native recovery/export UX, staging/projection, scheduling/capacity measurement,
all representation/external/native acceptance and Phase 4 remain open. SQLite
stays v1 and account writes remain disabled. Production deployment/migrations,
releases and distribution remain unauthorized.

Resume by refreshing Git/GitHub and preserving newer work, reusing this branch/PR
until PR20's review/checks/guarded merge finish. Read AGENTS.md, delivery plan,
backlog, recovery audit and current PR timeline; follow sync-protocol,
database-migrations, Supabase and finish-task. Preserve all applied migrations
and the existing stack; use only the guarded starter. Do not run candidate modes
against already-applied 023 or 024.

Status: milestone **3.0 local readiness passed; 3.1 in progress**, reviewed
26 October 2026. The user accepted
the Android emulator offline/restart evidence on 12 October for local Phase 3
entry. Immutable v2 operations, six strict RPC codecs and causal/policy fixtures exist;
accounts and sync are not enabled. See the latest handoff below.

The [delivery plan](../proposals/2026-10-09-phase-3-plan.md) defines milestones,
entry requirements and exit evidence under the accepted architecture.
The [Phase 2 report](phase-2.md) remains the source for current application checks
and open installed-platform gates. Its prior test results do not verify Phase 3.

The initial planning inspected protocol, repository account guard, schema and
runbooks. Subsequent checks reached Docker's Linux daemon and the Android
emulator. Supabase CLI 2.120.0 is now installed and checksum/version/help verified
through approved escalation after the permission change. Local configuration is
initialized. The user subsequently updated Docker to Desktop 4.95.0 / Engine
29.8.2. Local services, image pins and explicit loopback bindings passed checks.
Eighteen migrations and real synthetic-account registration/pull/apply/ownership
tests ran on PostgreSQL 17.11. Apply now covers core task creation and
title/priority/status/description/estimate/due edits, task deletion, exact-deletion restore
and milestone creation/edit/deletion/order with parent dependencies, plus tag creation/edit/deletion
with frozen-name collision recovery, exact task/tag memberships, saved views and
versioned default-view selection/clearing, plus private durable status history.
Full command/representation acceptance, history download, snapshots, explicit
resolution, native OAuth and client sync remain unfinished.

| Gate | Evidence/status |
| --- | --- |
| Phase 2 entry acceptance | Accepted by user using emulator evidence; physical-device gate retained |
| Protocol and SQLite upgrade | Six RPC codecs/goldens and field/relationship/recovery policy fixtures implemented; real server enforcement and local v2 upgrade pending |
| Local backend readiness | Existing local stack verified; guarded restart and image pins recorded; fresh Windows recreation needs the documented binding repair |
| Real PostgreSQL command/RLS integration | Registration/pull, core creation and title/priority/status/description/estimate/due edits tested, including receipts/recovery/history/RLS; remaining groups/commands, snapshots and resolution unfinished |
| Android/Windows PKCE and secure session storage | Not implemented or verified |
| Full command replication/conflict recovery | Not implemented or executed |
| Adoption, bootstrap, account lifecycle/deletion | Not implemented or executed |
| Installed two-device fault/restart tests | Not executed |
| Foreground and polling latency distributions | Not measured |
| Backend recovery/deployment readiness | Not implemented or rehearsed |

Record exact commands, versions, fixtures, devices/build hashes, expected/actual
results and sanitized timing evidence here as work proceeds. No cloud resources
were provisioned. The initial planning did not rerun application tests/builds;
subsequent dated entries record local checks.
No deployment or publication occurred. Phase 4 remains gated on tested sync.

## Next-session handoff — 9 October 2026

Current milestone: before 3.0 implementation; Phase 2 Android entry acceptance
is still open. Planning deliverables are the delivery plan, the
[architecture diagrams](../architecture/phase-3-sync.md), and refreshed
[session prompts](../prompts/README.md) for Phases 3–5 and platform verification.
The prompts include milestone order, prerequisite checks and resume instructions.
Phase 2/platform prompts now reflect the latest recorded offline-app baseline.

For the prompt refresh, `git diff --check` passed. Only documentation changed;
application tests/builds were not rerun. Existing unrelated working-tree changes
were preserved. No new device, backend, auth or timing evidence was produced.

Next action: run the platform-verification prompt against an available Android
test device, record the exact APK/device and offline/restart results in Phase 2,
then use the Phase 3 prompt to start 3.0 once the entry gate is satisfied. Recheck
current code and reports first; later evidence may supersede this handoff.

## Readiness review — 10 October 2026

Reviewed clean HEAD `894766a27e7a241e5f8c8dc260e523d209220f84` and all documents
required by the Phase 3 prompt, including the full accepted proposal and both
architecture diagrams. Applied `.agents/skills/sync-protocol/SKILL.md` and
`.agents/skills/database-migrations/SKILL.md`. Existing source was preserved;
this session adds only documentation, with no commit/push/deployment/publication.

The user confirmed Android offline/restart acceptance has **not** been completed
and requested that the gate remain open. The earliest unfinished milestone is
still **3.0**, before implementation. No account code, protocol fixture, backend
migration, schema upgrade or provider dependency was introduced.

Delivered planning: [readiness inventory](../proposals/2026-10-10-phase-3-readiness.md)
maps current commands/schema gaps to required fixtures and describes a candidate
durable-held-operation approach to contiguous sequencing. It explicitly requires
executable proof after entry acceptance; a written scenario is not a passed test.
README/backlog and setup/backend/cost/recovery runbooks now reflect current gates.

| Exact readiness command/check | Result |
| --- | --- |
| `git status --short`; `git rev-parse HEAD` | Initially clean; revision above; final changes are documentation only |
| `C:/Users/ipar5/AppData/Local/Android/sdk/platform-tools/adb.exe devices -l` | No connected devices; native Android gate unverified |
| `docker version` | **Failed** daemon connection: default `docker_engine` pipe missing; client 23.0.5/API 1.42 discovered, no server readiness established |
| `Get-Command supabase -ErrorAction SilentlyContinue` | No PATH match; not a machine-wide absence claim |
| `Test-Path supabase`; `Test-Path .tools/supabase` | Both false |
| `node --version` | v24.14.0; CLI not installed/pinned/tested |
| Pinned Flutter lockfile/codegen/format/analyze/full tests/native builds | Pass; **55 tests**, Windows release and Android debug compile; exact commands/artifact hashes in the [10 October Phase 2 entry](phase-2.md#phase-3-entry-recheck--10-october-2026) |
| `git diff --exit-code -- lib test pubspec.lock drift_schemas`; `git diff --check` | Pass; no source/schema/lockfile changes |

Official provider documentation rechecked on 10 October:
[pricing](https://supabase.com/pricing),
[pausing](https://supabase.com/docs/guides/platform/free-project-pausing),
[database limits](https://supabase.com/docs/guides/platform/database-size),
[CLI setup](https://supabase.com/docs/guides/local-development/cli/getting-started),
and [Flutter auth persistence](https://github.com/supabase/supabase-flutter/blob/main/packages/supabase_flutter/README.md#custom-session-storage).
Numerical Free/Pro assumptions remain consistent; pausing restoration currently
has a one-year window and database fair-use restriction can return HTTP 402.
The moving upstream Flutter README now documents `asyncStorage`/`AuthAsyncStorage`
covering session and PKCE persistence. Recheck the chosen pinned release before
implementing; neither documentation nor host checks prove native auth behavior.
No real account configuration, credentials, endpoint or cloud resources were used.

## Next-session handoff — 10 October 2026

- **Milestone:** pre-3.0 implementation. Phase 2 Android entry acceptance is open
  by explicit user confirmation. The Phase 3 task prompt authorizes implementation
  once that gate passes; the delivery plan's historical planning-only wording
  does not require another architecture approval.
- **Delivered versus planned:** the guest Phase 2 application and v1 schema are
  unchanged. New readiness notes are planning only. All Phase 3 integration,
  auth, full replication, lifecycle, two-device latency and recovery gates in
  the ledger above remain unverified.
- **Relevant files:** this report, `docs/verification/phase-2.md`,
  `docs/proposals/2026-10-10-phase-3-readiness.md`, README/backlog, and the four
  updated runbooks. Implementation touchpoints remain `lib/domain/sync.dart`,
  `lib/data/local/task_repository.dart`, `database.dart` and `schema.drift`.
- **Evidence:** checks used the revision above with documentation-only working
  tree changes. The Phase 2 entry records exact commands, 55 passing tests,
  successful builds and APK hash. No hosted CI/native acceptance was inferred.
  Prior Java-selection failures, current Android tooling warnings and Docker
  daemon failure remain recorded; no destructive recovery was attempted.
- **External prerequisites:** an authorized Android synthetic-data test device;
  later, a running Docker-compatible backend runtime, tested/pinned Supabase CLI,
  phone-reachable restricted development endpoint and GitHub OAuth redirects.
  Secrets belong only in secure operator/provider configuration.
- **Next executable action:** connect the Android device, run `adb devices -l`,
  then complete the Phase 2 offline fresh-install/edit/force-stop/reopen/default
  checklist with the current APK and record expected/actual evidence. Once it
  passes, implement 3.0 typed protocol and dependency fixtures, then validate
  local backend readiness before 3.1. Retain separate Windows fresh-install/
  abrupt-kill, native accessibility/clock-change and secure-storage/notification
  feasibility gates. Phase 4 remains gated on completed real two-device sync.

## Milestone 3.0 foundation — 12–13 October 2026

Resumed the existing working tree at HEAD
`894766a27e7a241e5f8c8dc260e523d209220f84`; earlier documentation changes were
preserved. The [Phase 2 report](phase-2.md#android-emulator-acceptance--1012-october-2026)
records Android 11 x86_64 fresh offline launch/edit, delete/undo, query/default
view and force-stop/relaunch acceptance, APK identity, screenshot and read-only
SQLite checks. On 12 October the user explicitly replied **"Use emulator
evidence; proceed with local Phase 3"**. Local implementation is authorized;
physical-device and retained native gates remain open.

Delivered source and contracts:

- `lib/domain/account_sync.dart`: separate account protocol v2, immutable
  canonical payloads, original absent/observed/predecessor bases, kind-qualified
  composite identities, operation/batch bounds and pure field comparison.
- `lib/domain/account_sync_rpc.dart`: provider-free typed apply/pull/device/
  snapshot/resolution requests/results, failure categories, receipts versus
  expired-receipt acknowledgement, versioned recovery records and shadow data.
  Only apply has a wire encoder/golden fixture; remaining codecs and boundary
  validation are pending. These are contracts, not an operational adapter.
- `test/fixtures/account-protocol-v2-chain.json`, `test/account_sync_test.dart`
  and `test/support/account_protocol_fixture.dart`: **16 new tests** with a
  test-only field-chain model. Conflict N and held N+1 both consume their
  sequences; independent N+2 applies. Original bases/candidates remain intact,
  accepted predecessor revisions bind without changing payloads, and backward
  clocks do not order conflict resolution. Tests cover duplicate/lost responses,
  identity/sequence violations, partial groups, immutable nested values and
  representation snapshot/reload after receipt expiry without reapplying work.
- [Account protocol v2](../architecture/account-protocol-v2.md): queue states,
  field groups, tag-collision/deleted-default/delete/restore policies and minimal
  retained-data SQLite upgrade plan. Relationship/deletion/resolution policies
  still need executable fixtures; documentation is not proof of those paths.

The model only applies `task.edit` field patches. Its snapshot is an in-memory
serialization exercise, not durable SQLite/PostgreSQL recovery. No backend,
RLS, concurrency lock, HTTP transport, account profile/auth adapter, migration,
sync worker or account UI was implemented. Guest protocol/schema v1, retained
fixtures and the account-write guard are unchanged. No new dependency or paid
service was added. No commit, push, deployment or publication occurred.

### Exact local checks

Commands ran from the repository root using Flutter 3.47.6 / Dart 3.13.5.
12 October checks preceded a session interruption; final analysis/tests/builds
below completed on 13 October against the source changes in this working tree.

| Command | Result |
| --- | --- |
| `.tools/flutter/bin/flutter.bat pub get --enforce-lockfile` | Pass on 12 October; lockfile unchanged; newer package notices were not upgrades |
| `.tools/flutter/bin/dart.bat run build_runner build` | Pass on 12 October, 9s, 7 outputs; committed database/schema unchanged |
| `.tools/flutter/bin/flutter.bat test test/account_sync_test.dart test/domain_test.dart test/local_database_test.dart --reporter expanded` | **28 passed**, including 16 new protocol tests |
| `.tools/flutter/bin/dart.bat format --output=none --set-exit-if-changed lib test tool` | Pass on 13 October; 30 files, zero changed |
| `.tools/flutter/bin/flutter.bat analyze` | Pass on 13 October; no issues, 48.3s |
| `.tools/flutter/bin/flutter.bat test --reporter expanded` | **71 passed** on 13 October; domain, real SQLite, retained schema and widgets |
| `.tools/flutter/bin/flutter.bat build windows --release` | Pass on 13 October, 13.7s; no new installed Windows acceptance |
| `./android/gradlew.bat -p android assembleDebug -Ptarget-platform=android-arm64 --no-daemon` | Pass on 13 October, 59s; session-only JDK override as below |
| `git diff --exit-code -- lib/data/local/database.g.dart drift_schemas pubspec.lock test/fixtures/protocol-v1-create.json` | Pass; generated database, retained snapshots, lockfile and guest golden unchanged |
| `Get-FileHash build/app/outputs/flutter-apk/app-debug.apk,build/windows/x64/runner/Release/dourstuff.exe -Algorithm SHA256` | Artifact identities below |
| `git diff --check` | Pass |

Android used
`$env:JAVA_HOME = (Get-Content .tools/android-java-home.txt -Raw).Trim()`.
Direct `flutter build apk` Java-selection failure remains historical/unfixed;
the documented Gradle route passed. Existing AGP/Kotlin/Gradle deprecations and
SDK XML v3/v4 tooling warnings remain. The first 12 October analyzer run failed
with two `curly_braces_in_flow_control_structures` findings; both were fixed,
then analysis/full tests passed. A Windows build started before interruption
had no retrievable completion result (`Unknown process id` on resume); the
13 October successful build supersedes that unverified attempt.

13 October APK: **121,978,607 bytes**, SHA256
`854dbf2f1e18a6c4b401e812ec633e55129e2c6ae3a72a85e039209697862f40`.
This arm64-target build was not installed in the acceptance emulator; its
separate tested x86_64 artifact is retained in the Phase 2 report. Unused domain
contracts do not change the shipped guest app. Windows runner: **90,112 bytes**,
SHA256 `ddc8de4e08cb15784652ed20c7f126b0daba22ec429cb3fb36a39a00330b20ec`;
this hash identifies only the runner, not its required release DLLs/data.
No new hosted CI or preview rendering was run for these non-UI changes.

### Backend readiness and remaining gates

Starting Docker Desktop made `docker version` reach Linux server 23.0.5/API1.42
(Desktop 4.19.0, containerd 1.6.20, runc 1.1.5). The earlier missing-pipe failure
and the first startup `docker_engine_linux` failure remain historical evidence.
No Supabase stack was started, so daemon response is not backend compatibility.

Official GitHub release metadata identified Supabase CLI v2.120.0 as a candidate;
the [backend runbook](../runbooks/backend.md) records source and ZIP digest.
Automatic approval review rejected its combined download/verification/extraction/
version/help command **before execution**, reporting `blocked by policy` without
further explanation. No workaround was attempted. CLI installation, tested
dependency pins, exact installed help and stack health remain unresolved.
No credentials, provider endpoint, redirects or production resources were used.

Milestone 3.0 remains **in progress**: finish strict RPC wire codecs/goldens,
parent/ownership/normalized-tag policy fixtures, both delete/edit orderings,
restore and deleted-default preconditions, terminal rejection and resolution
races. Add the tested tool/dependency pin before claiming readiness. Real
transactional PostgreSQL/RLS proof belongs to 3.1; native auth and retained-data
migration to 3.2. All two-device, latency, recovery/deployment gates remain open.

## Next-session handoff — 13 October 2026

- **Current milestone:** 3.0 foundation implemented and locally tested, not
  complete. The emulator-based entry decision is accepted; do not ask for it again.
- **Delivered versus planned:** the source/fixture inventory above is executable;
  relationship/delete/restore rules and SQLite v2 are still plans. The guest app
  remains the only supported application mode. Account writes still fail closed.
- **Relevant files:** the two account domain files, account protocol test/fixture/
  test support, `docs/architecture/account-protocol-v2.md`, both verification
  reports, README/backlog and setup/backend/cost/recovery runbooks. Preserve the
  earlier readiness notes and emulator screenshot. `.tools` contains ignored
  local APK/profile evidence and helpers, not portable committed fixtures.
- **Results/limits:** final 71 tests, clean analyzer/format, successful Android
  and Windows builds; exact revision, commands, hashes and failures above. No
  hosted CI/server/native auth/two-device success is implied.
- **External prerequisites:** an installed approved Supabase CLI, compatible
  running Docker stack, later a restricted development endpoint reachable from
  Android/Windows and configured GitHub native redirects. Keep secrets out of
  source/chat. Physical Android and retained Windows/platform tests remain open.
- **Next executable action:** complete v2 request/result wire fixtures and strict
  validation, then executable relationship/delete/restore/resolution policies.
  When an approved CLI is available, inspect its version/help, pin it and verify
  local stack health before 3.1 migrations/RLS tests. Do not retry the blocked
  installation through another mechanism. Do not enable account writes, advance
  to Phase 4, push, publish or execute production migrations.

### Permission follow-up — 13 October 2026

The user set the desktop app to Full Access to allow the blocked CLI setup.
The session reported unrestricted filesystem/network access with approval
policy `never`. A single retry of the official v2.120.0 ZIP download, recorded
SHA256 verification, local extraction, `--version` and `start --help` was again
rejected before process creation: `blocked by policy`, with no specific reason.
Nothing was installed or executed by that attempt. The suggested `/approve`
command was unavailable in this desktop app; that guidance was incorrect for
this user's available controls. No confirmed desktop override has been found.
Full Access alone does not resolve this block. Independent 3.0 contract work
remains possible; the next action and backend integration limits above stand.

### CLI setup unblocked / updated handoff — 13 October 2026

The user changed permission mode again and requested a retry. The environment
now allowed explicit escalation requests. The same scoped official download,
checksum check, local extraction and version/help execution succeeded through
approved `require_escalated` execution. The earlier blanket restriction is no
longer a CLI-installation blocker; approval requests must still be respected.

| Executed check/action | Result |
| --- | --- |
| `Invoke-WebRequest -Uri https://github.com/supabase/cli/releases/download/v2.120.0/supabase_2.120.0_windows_amd64.zip -OutFile .tools/supabase_2.120.0_windows_amd64.zip`, `Get-FileHash -Algorithm SHA256`, `Expand-Archive` | Pass; expected SHA256 `0db5224fc5d92ae5f15e675ed65dad376967326921122ab8d9a78e790874c92e` matched before extraction/execution |
| `.tools/supabase/supabase.exe --version` | Pass: **2.120.0**; pinned in new `.supabase-version` |
| `.tools/supabase/supabase.exe start --help` | Pass; exact installed flags inspected |
| `.tools/supabase/supabase.exe init --help` | Initial sandbox failure: EPERM writing the CLI's user telemetry configuration; approved escalation retry passed |
| `Start-Process -FilePath 'C:/Program Files/Docker/Docker/Docker Desktop.exe' -WindowStyle Hidden` | Started the existing desktop runtime through approved escalation |
| `docker version` | Initially missing daemon pipe, then sandbox pipe access denied; approved escalation passed: client/server 23.0.5, API 1.42, Linux amd64 engine, Desktop 4.19.0 |
| `git diff --check` | Pass |

No project initialization, container stack health check, migrations or provider
authentication ran. CLI version/help success and a responsive engine do not
establish stack compatibility. Only tool setup, its version pin and documents
changed after the 71-test/native-build run; application tests were not repeated.
No push, publication or production change occurred.

**Next action remains milestone 3.0:** finish strict RPC wire fixtures and
relationship/delete/restore/resolution policies. The CLI installation prerequisite
is now met. Next backend prerequisite is initializing/reviewing local-only
configuration and running actual stack health checks with the pinned CLI, then
3.1 migrations/RLS tests. Preserve all existing work and open native/two-device
gates. Use normal scoped escalation when sandbox restrictions require it;
the earlier failed `/approve` guidance is not applicable to this desktop flow.

## Milestone 3.0 wire and policy checks — 13 October 2026

This entry records the completed increment that was not yet written into the
report when the session paused. It supersedes the pending wire/policy work in
the earlier handoff, while preserving its historical results and failures.

- `lib/domain/account_sync_codec.dart` and the retained
  `test/fixtures/account-protocol-v2-rpc.json` cover all six RPC requests/replies:
  registration, apply, pull, snapshot begin/page and resolution. Validation
  rejects missing/extra keys, unsupported versions, unsafe counters, invalid
  identities, contradictory receipts and inconsistent pagination. Apply/pull,
  resolution and snapshot-page correlation checks run before acknowledgement
  or staging. Raw transport body limits remain an adapter responsibility.
- `account_sync_policy.dart` and its tests specify same-owner parent acceptance,
  both delete/edit orders, conditional deleted-default clearing, tag-name
  collisions, exact restore identity/30-day expiry and resolution races.
  `account_sync.dart` includes explicit immutable restore preconditions.
- The field-chain fixture uses the production operation decoder. A terminal
  invalid-title rejection consumes its sequence once, retains repair candidates,
  routes dependent work to recovery and permits unrelated work. It remains a
  test-only `task.edit` model, not full server command validation.
- `supabase init` succeeded with CLI 2.120.0. `supabase/config.toml`, its ignore
  file and README prepare a local-only project with API object auto-exposure,
  seeds, analytics and unused edge runtime disabled. No stack was started.
  TOML syntax and those settings passed local assertions. The user replied
  **"I'll update Docker Desktop"** to the Engine 28+ runtime prerequisite.

There were **43 account tests** (17 field-chain, 20 codec, 6 policy), plus the
existing 55 application tests. No app wiring, account storage/auth, transport,
PostgreSQL migrations/RLS or local schema migration was added. SQL normalization
parity, command semantics, locking and ownership enforcement remain unverified.

| Exact command | Result on 13 October |
| --- | --- |
| `.tools/flutter/bin/flutter.bat pub get --enforce-lockfile` | Pass; lock unchanged |
| `.tools/flutter/bin/dart.bat run build_runner build` | Pass, 6s, 15 outputs written; no retained schema/generated database diff |
| `.tools/flutter/bin/dart.bat format --output=none --set-exit-if-changed lib test tool` | Pass, 34 files, zero changed |
| `.tools/flutter/bin/flutter.bat analyze` | Pass, no issues, 4.1s |
| `.tools/flutter/bin/flutter.bat test --reporter expanded` | **98 passed** |
| `.tools/flutter/bin/flutter.bat build windows --release` | Pass, 11.6s |
| `./android/gradlew.bat -p android assembleDebug -Ptarget-platform=android-arm64 --no-daemon` | Pass, 37s, with the previously documented session JDK override |
| `git diff --exit-code -- lib/data/local/database.g.dart drift_schemas pubspec.lock test/fixtures/protocol-v1-create.json` | Pass |
| `git diff --check` | Pass |

Initial sandbox formatting/tool execution hit user telemetry/cache access
restrictions; the approved escalation succeeded. Initial codec analysis reported
17 findings (two private aliases in public API, 15 missing braces), all fixed;
two policy brace findings were also fixed before the clean final analysis.
The APK and Windows runner sizes/hashes match the earlier 13 October artifact
identities above. Unused domain code does not change the guest app. No fresh
installed-device test, hosted CI or real server integration ran.

## Next-session handoff — 16 October 2026

- **Current milestone:** 3.0 remains in progress because actual backend runtime
  readiness/image verification is open. The Phase 2 emulator entry approval
  remains valid; physical-device and retained native gates remain separate.
- **Working tree:** resumed HEAD `894766a27e7a241e5f8c8dc260e523d209220f84` with all
  earlier edits/untracked files preserved. Results apply to this uncommitted
  working tree, not the unchanged HEAD alone.
- **Delivered this session:** registration and snapshot-begin reply validators
  reject mismatched server epochs; snapshot creation also rejects expired
  manifests before staging. Two regression tests exercise valid replies,
  changed epochs, the exact expiry boundary and non-UTC validation time.
  These provider-free checks do not implement the future profile/generation
  boundary or durable snapshot installation. Corrected stale report/backlog
  wording and the canonical-JSON documentation typo.
- **Runtime recheck:** `docker version` failed because the `docker_engine` pipe
  is absent; the discovered client is still 23.0.5. Reading the installed
  `C:/Program Files/Docker/Docker/Docker Desktop.exe` version reports
  **4.19.0.106363** and no Docker process was listed. This does not prove an
  update is complete or establish the current stopped server version. Asked
  whether the user's update is still pending; no Supabase service was started.
- **Remaining gates:** Engine 28+ and healthy local stack with loopback bindings
  and recorded image digests, then real 3.1 PostgreSQL command/RLS/concurrency
  tests. Full semantic validation and Dart/PostgreSQL tag normalization parity
  are still required. Native auth/secure storage, retained-data migration,
  full replication/recovery, lifecycle, physical acceptance and measured
  two-device latency remain open. Account writes remain guarded; Phase 4 waits.
- **Next executable action:** after the Docker update, recheck `docker version`,
  inspect/create the dedicated loopback network using `supabase/README.md`,
  then start the pinned CLI stack with `--network-id dourstuff-local` and its
  normal health checks. Keep credential output out of chat/source. Record
  actual bindings, health and image digests before proceeding to 3.1 migrations.
  No production configuration, migration execution, push or publication is
  authorized by this handoff.

### Local checks on 16 October

Pinned Flutter 3.47.6 / Dart 3.13.5; scoped approval allowed normal SDK/user-cache
access. No new dependency or schema change required repeating dependency
resolution or code generation after their successful 13 October checks.

| Exact command | Result |
| --- | --- |
| `.tools/flutter/bin/dart.bat format lib/domain/account_sync_codec.dart test/account_sync_codec_test.dart` | Pass; one file formatted |
| `.tools/flutter/bin/flutter.bat test test/account_sync_codec_test.dart test/account_sync_policy_test.dart test/account_sync_test.dart test/domain_test.dart test/local_database_test.dart --reporter expanded` | **57 passed**, including real SQLite invariants |
| `.tools/flutter/bin/dart.bat format --output=none --set-exit-if-changed lib test tool` | Pass, 34 files, zero changed |
| `.tools/flutter/bin/flutter.bat analyze` | Pass, no issues, 31.7s |
| `.tools/flutter/bin/flutter.bat test --reporter expanded` | **100 passed**; 45 account protocol/policy tests plus 55 existing tests |
| `git diff --exit-code -- lib/data/local/database.g.dart drift_schemas pubspec.lock test/fixtures/protocol-v1-create.json` | Pass; retained schema, generated DB, lock and guest golden unchanged |
| `.tools/flutter/bin/flutter.bat build windows --release` | Pass, 15.4s |
| `./android/gradlew.bat -p android assembleDebug -Ptarget-platform=android-arm64 --no-daemon` | Pass, 48s; 123 tasks, 20 executed, 103 up-to-date; session JDK override as above |
| `Get-FileHash build/app/outputs/flutter-apk/app-debug.apk,build/windows/x64/runner/Release/dourstuff.exe -Algorithm SHA256` | Identities below |
| `git diff --check` | Pass |

The local TOML syntax/settings assertions passed again. APK: 121,978,607 bytes,
SHA256 `854dbf2f1e18a6c4b401e812ec633e55129e2c6ae3a72a85e039209697862f40`.
Windows runner: 90,112 bytes, SHA256
`5b5bf42216fe9657c59238780ef08d3879af713a3a7397163bcefaad6b4db858`.
The runner hash covers only that file, not release DLLs/assets. Existing Android
AGP/Kotlin/Gradle deprecations and SDK XML v3/v4 warnings remain. Build success
does not add installed-device acceptance. No real backend/CI/native OAuth or
two-device run occurred; no push, publication or production change occurred.

## Real local backend foundation — 16–17 October 2026

The user confirmed the Docker update. `docker version` now verifies Desktop
4.95.0 (242831), Engine 29.8.2/API 1.56, Linux amd64, containerd 2.3.6 and runc
1.5.1. CLI 2.120.0 remains pinned; the advertised 2.121.0 update was not installed.
The nine service tags/image IDs/registry digests are recorded in
`supabase/images.lock.json`. PostgreSQL reports 17.11. No remote project exists.

The local 3.0 entry/tooling/wire-policy readiness checks have passed. Phase 3.1
has started with two versioned migrations:

- `20261016000100_account_foundation.sql`: private backend epoch, account cursor,
  device watermark and change-log tables; forced RLS and a non-login/non-bypass
  RPC role; versioned device-registration and committed-log pull functions.
  Registration is idempotent and account-qualified. Pull locks the account row,
  returns whole revision groups, bounds payloads, rejects expired cursors and
  fails closed when a retained revision is missing. There is no apply writer yet.
- `20261016000200_auth_identity_boundary.sql`: forward fix for the managed Auth
  schema boundary. Private argument-free identity/liveness helpers run as the
  migration owner; they can only inspect the caller's identity. Public RPCs run
  as the restricted role. Helpers/RPCs fix their search paths and restrict
  execute grants. Revoked accounts and stale JWTs after auth deletion are denied.

`tool/test_backend_foundation.py` exercises real PostgreSQL and local Auth/HTTP
with random synthetic X/Y accounts, then cleans them up. Eight integration
groups passed on 16 October: rollback-only empty application-schema bootstrap;
retained watermark through the forward migration; concurrent registration;
anonymous/X/Y raw REST and private-schema bypass denial; strict requests;
actual RLS/function grants; account-lock commit ordering/whole-group pull and
owner isolation; retention/missing-log behavior; revoked/deleted identities.
The reported eight groups combine related assertions, not eight total requests.
Ten captured successful replies also passed the production Dart codecs through
`tool/check_backend_wire.dart`. No privileged credential enters those fixtures.

Concurrency uses synthetic SQL writers following the account lock, not an apply
RPC. It proves the lock/read primitive on PostgreSQL, not command atomicity,
idempotent command application, field conflict resolution or client convergence.
The migration rehearsal resets only the application schema inside a transaction
that rolls back; it is not a fresh provider-cluster or disaster-recovery test.

### Failures retained and corrected

1. Initial `supabase start --network-id dourstuff-local` failed applying migration
   001: SQLSTATE 42501, must be able to SET ROLE `dourstuff_rpc`. Before successful
   application, the migration was corrected to let the migration user assign
   function ownership and temporarily grant schema CREATE, then revoke it.
2. The retry passed startup health checks, but actual bindings were `0.0.0.0`/
   `::`, despite the network's `host_binding_ipv4=127.0.0.1` option. All nine
   project containers were immediately stopped. A scoped local helper recreated
   only DB/Kong/Studio/mail containers with explicit `HostIp=127.0.0.1`, keeping
   the same image IDs, volume mounts and injected configuration. The originals
   remain stopped with `-before-loopback` suffix. No volumes, unrelated containers,
   Docker daemon settings or firewall rules were removed/changed. After repair,
   ports 54321–54324 were verified loopback-only; all eight defined healthchecks
   passed and PostgREST HTTP was exercised by integration tests.
3. The first HTTP registration test failed 403: permission denied for schema
   `auth`. Migration 002 fixes this through private identity helpers. A local
   schema/data dump was retained before the forward migration; no reset was used.
   Both migrations are recorded in `supabase_migrations.schema_migrations`.
4. Initial analysis of the new Dart wire checker reported two missing-brace
   findings; both were corrected on 17 October. Results below supersede that run.
5. On 17 October the first runtime check found Docker stopped. Docker Desktop was
   started hidden, then the existing repaired containers were resumed through
   the guarded restart helper. No fresh container initialization was requested.

### Commands and evidence

| Command/action | Recorded result |
| --- | --- |
| `docker version` | Engine 29.8.2 verified after update |
| `docker network create --driver bridge --opt com.docker.network.bridge.host_binding_ipv4=127.0.0.1 dourstuff-local` | Network created; option alone did not restrict actual ports on this host |
| `.tools/supabase/supabase.exe start --network-id dourstuff-local` | First failed migration ownership; retry passed health, then was stopped for incorrect port bindings |
| `python .tools/rebind_supabase.py` | Four stopped project containers recreated with explicit localhost bindings; originals and data preserved |
| `docker exec supabase_db_dourstuff-local pg_dump -U postgres -d postgres --schema=sync_private --schema=public --no-owner --no-privileges` | Saved to ignored `.tools/backend-before-auth-boundary.sql` before migration 002; not a tested restore artifact |
| `.tools/supabase/supabase.exe migration up --local --network-id dourstuff-local` | Migration 002 passed; no linked/remote execution |
| `python tool/local_backend.py` | Nine pinned services running; eight healthchecks healthy, PostgREST running; published ports loopback-only |
| `python tool/test_backend_foundation.py --supabase .tools/supabase/supabase.exe --wire-output .tools/backend-foundation-wire.json` | Eight integration groups passed on 16 October; synthetic account cleanup confirmed |
| `.tools/flutter/bin/dart.bat run tool/check_backend_wire.dart .tools/backend-foundation-wire.json` | Ten real backend replies passed Dart validation |

Counts after cleanup were zero application accounts and zero synthetic Auth
users matching the harness prefix. Local credentials stayed in process memory
or ignored startup logs; none were printed into chat or committed. SQLite schema
v1, guest fixtures, lockfile and app account-write guards are unchanged. The
16 October Android/Windows builds above remain the latest native compilation
evidence; this server/tool-only increment does not change the shipped app.

## Interim handoff — 17 October 2026, before command application

- **Current milestone:** 3.1 server foundation in progress; local 3.0 readiness
  passed. Phase 2 emulator entry is already accepted. Do not ask for it again.
- **Revision/worktree:** HEAD remains `894766a27e7a241e5f8c8dc260e523d209220f84`;
  tests apply to the preserved uncommitted tree, including earlier protocol/docs.
- **Delivered:** two local migrations, registration/pull and ownership tests,
  runtime/image/binding verification, and a Dart checker for actual HTTP replies.
  See `supabase/README.md`, `supabase/migrations`, `supabase/images.lock.json`,
  `tool/local_backend.py`, `tool/test_backend_foundation.py` and
  `tool/check_backend_wire.dart`. All other Phase 3 client/backend paths remain
  unfinished; the app remains guest-only.
- **Operational constraint:** restart existing repaired containers with
  `python tool/local_backend.py --start`. Do not restart the stopped originals or
  recreate services with plain CLI startup on this host. Fresh Windows startup
  still needs an explicit binding solution and verification; the local one-time
  repair is not a portable deployment workflow. Keep backups and volumes intact.
- **Next implementation:** a forward migration for atomic command application,
  canonical fields, immutable receipts, durable sequence high-water and recovery
  candidates; reproduce the conflict/dependent/unrelated fixture in PostgreSQL,
  with duplicate/lost replies, terminal rejections and receipt expiry. Preserve
  account locking and deny raw writes. Registration epoch discovery for a new
  client also remains to be integrated with the future authenticated adapter.
- **Remaining gates:** full command/relationship/normalization parity, snapshots
  and explicit resolution, local migration, secure native OAuth, client workers,
  lifecycle/adoption, real two-device/latency and recovery/deployment rehearsal.
  No push, publication or production change occurred. Phase 4 stays gated.

## Atomic task-edit server increment — 17 October 2026

Milestone 3.1 remains in progress. Migration
`supabase/migrations/20261017000100_causal_task_edits.sql` adds private task
shadows, immutable operation receipts and recovery candidates, all protected by
forced RLS and the restricted RPC role. `sync_apply` currently accepts only
existing-task `task.edit` title/priority patches without parent dependencies.
Unsupported capabilities fail whole-batch preflight without consuming sequences.
The app remains guest-only; no Flutter transport, account storage or auth was added.

Under the account row lock, canonical field changes, recovery candidates, receipt,
change-log revision and device watermark commit together. Conflicts/held edits
retain the original envelope. Accepted predecessors bind to their actual accepted
revision. Invalid supported values receive a consumed rejection with repair data;
expired detailed receipts never permit replay. No retention job is installed.

`tool/test_backend_apply.py` uses real local Auth JWTs and HTTP RPCs, with SQL
seeding only for initial canonical tasks because task creation remains unfinished.
Ten integration groups pass:

1. The committed conflict/dependent/unrelated fixture: watermark 3, revisions
   3/4/5, conflicting task unchanged, unrelated task advanced, original held
   payloads retained despite backwards provenance timestamps.
2. Lost-response retry, reordered object keys, immutable payload/sequence mismatch,
   gaps and whole-batch unsupported-capability preflight.
3. Actual predecessor revision binding, equivalent proposals, partial field merge
   and corrupt-base recovery.
4. Terminal rejection, duplicate rejection, simulated detailed-receipt expiry,
   retained held evidence and recovery when accepted predecessor evidence expired.
5. Delete/edit recovery without resurrection; X/Y reference/read/update/insert
   isolation for new tables; anonymous denial and restricted function ownership.
6. An injected log-write failure after earlier writes rolls back the entire
   operation; simultaneous identical HTTP retries produce exactly one revision.
7. Real HTTP apply waits behind an uncommitted account writer, then allocates
   the next committed revision. Another account continues independently.
8. Malformed/null/type/depth/unsafe-number/operation-count/request-size boundaries
   fail without consuming sequences.
9. Exactly 65,536 canonical UTF-8 bytes accepted, one additional byte denied;
   Unicode object keys and unnormalized strings survive immutable retry.
10. Unicode whitespace and 500 UTF-16-unit title boundaries, expired apply cursor
    and revoked-account denial.

This is local server fault injection, not process-kill, native client or two-device
acceptance. Detail expiry is a controlled deletion of synthetic receipts, not
evidence of a working scheduled retention policy. The foundation harness now
rehearses all three migrations on an empty application schema and an existing
device watermark inside a rolled-back transaction; it does not rebuild Auth or
rehearse disaster recovery.

### Commands and results

All commands ran against the preserved uncommitted working tree at HEAD
`894766a27e7a241e5f8c8dc260e523d209220f84`, using the pinned local SDK/CLI.

| Command/action | Result |
| --- | --- |
| `python tool/local_backend.py --start` | Existing repaired services resumed; explicit loopback bindings and pinned images verified |
| `docker exec supabase_db_dourstuff-local pg_dump -U postgres -d postgres --schema=sync_private --schema=public --no-owner --no-privileges` | Saved to ignored `.tools/backend-before-causal-edits.sql` before the migration; not a restore rehearsal |
| `.tools/supabase/supabase.exe migration up --local --network-id dourstuff-local` | Migration `20261017000100` applied successfully; all three migration IDs verified in local history |
| `python tool/test_backend_foundation.py --supabase .tools/supabase/supabase.exe --wire-output .tools/backend-foundation-wire.json` | Eight integration groups passed with all three migrations and new-table raw REST denial |
| `python tool/test_backend_apply.py --supabase .tools/supabase/supabase.exe --wire-output .tools/backend-apply-wire.json` | Ten integration groups passed |
| `.tools/flutter/bin/dart.bat run tool/check_backend_wire.dart .tools/backend-foundation-wire.json` | Ten real replies passed production codecs/correlation |
| `.tools/flutter/bin/dart.bat run tool/check_backend_wire.dart .tools/backend-apply-wire.json` | Thirty real replies passed codecs/correlation; title results also checked against `TaskDraft.validate()` |
| `.tools/flutter/bin/dart.bat format --output=none --set-exit-if-changed lib test tool` | 35 files checked, zero changes |
| `.tools/flutter/bin/flutter.bat analyze` | No issues, 23.1 seconds on the final run |
| `.tools/flutter/bin/flutter.bat test --reporter expanded` | All 100 tests passed, including domain/SQLite/schema/widget regressions |
| `git diff --check` | Passed |

Post-test SQL checks found zero application accounts, zero harness-prefix Auth
users and zero fault-injection triggers. The fixture export contains only synthetic
requests/replies, no credentials. Existing guest SQLite/generated files, schema v1,
guest protocol/occurrence fixtures and `pubspec.lock` have no diff. The native
builds recorded on 16 October remain the latest evidence: this increment changes
only backend/tools/docs, not native app sources. No push, publication or production
migration occurred. Historical failures above are retained.

### Remaining contract limits

Full server/client validation parity is still open. PostgreSQL JSONB cannot
represent embedded NUL and normalizes some raw numeric spellings before function
validation (direct check: `2e0` becomes `2`, whereas `2.0` retains its decimal
spelling). Exact-integer/range/depth checks operate on parsed JSONB; do not claim
strict rejection of every original floating-point spelling. Resolve these
transport representability differences with shared fixtures before enabling
account writes. Title boundary cases now have direct Dart/server comparison;
other entity/relationship/tag/query/date normalization rules remain unfinished.

## Implementation handoff — 17 October 2026, before PR review

- **Current milestone:** 3.1 server foundation in progress. Phase 3.0 local
  readiness and the user-accepted Phase 2 emulator entry remain passed; physical
  Android and other retained native gates stay open.
- **Delivered:** three local migrations; registration, ordered pull and atomic
  existing-task title/priority edits; immutable receipts/watermarks; conflict,
  held and rejected repair records; 18 real backend integration groups and 40
  Dart-validated HTTP replies. Full Flutter suite: 100 passed. All work remains
  uncommitted on the HEAD above, including earlier protocol and documentation work.
- **Relevant files:** `supabase/migrations`, `supabase/images.lock.json`,
  `tool/local_backend.py`, `tool/test_backend_foundation.py`,
  `tool/test_backend_apply.py`, `tool/check_backend_wire.dart`, the v2 domain
  files/fixtures, and `supabase/README.md`. Preserve existing work and applied
  migrations; use forward migrations for subsequent changes.
- **Next executable action:** extend 3.1 with task creation and the atomic
  status/completion group in a forward migration, deriving validation from the
  accepted domain rules. Add real HTTP tests for create collisions, replay and
  completion/edit concurrency in both orders, preserving original bases and
  all-or-nothing creation. Continue remaining command semantics, transport parity,
  snapshots/explicit resolution and retention checks before relying on the full
  backend contract. Do not enable partial account writes in the app.
- **Runtime:** services are running with ports 54321–54324 on `127.0.0.1` only.
  Restart existing repaired containers using `python tool/local_backend.py --start`.
  Keep stopped `*-before-loopback` originals and volumes intact; plain CLI
  recreation can lose explicit bindings. Fresh-host binding setup is still open.
- **External prerequisites:** native GitHub OAuth configuration, secure session/
  verifier storage and a restricted device-reachable development endpoint are
  still needed for later integration. Current tests use temporary local synthetic
  password accounts and do not prove GitHub PKCE. No hosted project is linked.
- **Remaining gates:** full commands/normalization, snapshots/resolution, retained
  local upgrade, profiles/auth, client workers, consent/adoption/lifecycle,
  installed two-device/latency, backend CI and restore/deployment rehearsal.
  Phase 4 remains gated. No additional permission is needed for the next local
  implementation/tests under the user's existing authorization.

## Delivery review — PR #2, 17 October 2026

The user explicitly authorized review and merge of the existing completed Phase 3
changes. This supersedes the earlier no-push constraint for this delivery only;
production deployment/migration and release distribution remain unauthorized.
The separate task-completion workflow was merged in PR #1 at
`e93455b9b225902fa93cd5a0caeb9ab20e4ab049`. All 37 existing changed files were
verified byte-for-byte before this delivery branch was created from that main.

[PR #2](https://github.com/ipar569/DoUrStuff/pull/2), branch
`codex/phase-3-server-foundation`, starts with commit
`09e6dfce314f0b761acfcc4bf43031dbef35e668`. Staging found an extra blank line at
the end of migration 002; only that whitespace was removed. Docker was stopped
at the first runtime recheck; Desktop and the previously repaired containers were
resumed through the guarded path. No containers or data were reset.

Independent server, domain and harness reviews found three actionable issues:

1. Native Dart's minimum signed integer overflowed `abs()` and passed the safe
   JSON integer guard. Explicit lower/upper comparisons now reject it.
2. A valid apply request at depth 16 produced a depth-20 conflict recovery reply
   which the client rejected. Reply envelopes now allow depth 24; embedded
   operations/values retain depth-16 validation and unchanged payload identity.
   Unit regressions cover pull and snapshot wrappers and reject over-deep embedded
   operations. A real apply/conflict/pull regression captures nested provenance
   and decodes it through the production Dart checker.
3. The harness's default HTTP client honored proxy environment variables and
   followed redirects with authentication headers. Its dedicated opener now
   disables proxies and rejects redirects. Two dummy-credential, loopback-only
   HTTP server tests verify that neither destination receives forwarded requests;
   these tests are included in the Quality workflow without requiring Docker.

Before fixes, both targeted Dart regressions and both HTTP isolation regressions
failed as expected; those failures are retained in ignored local logs. After
fixes, the targeted Dart suite passed 41 tests and the HTTP tests passed 2/2.
Full formatting checked 35 files with zero changes; `flutter analyze` found no
issues (8.5 seconds); `flutter test --reporter expanded` passed all 102 tests.
The final backend rerun passed 8 foundation groups and 11 apply groups, including
the real nested-recovery regression. `check_backend_wire.dart` validated all 10
foundation replies and 32 apply/pull replies. Exact harness commands are the
same as in the preceding command table, plus `python tool/test_backend_http.py`.
The production SQL migrations and guest SQLite schema were not changed by these
review fixes. The first PR head's Quality/Android/Windows jobs passed; a changed
head must pass its own CI and independent re-review before merging. Final review
SHAs, CI links and merge state belong to the PR timeline, not an assumed result.

## Next-session handoff — 17 October 2026, PR delivery

- **State:** Phase 3.0 local readiness passed; Phase 3.1 remains partial. The user
  accepted emulator entry evidence; physical/native/two-device gates stay open.
  App accounts and network transport are still disabled.
- **Source:** Phase 3 work is now committed on `codex/phase-3-server-foundation`
  in [PR #2](https://github.com/ipar569/DoUrStuff/pull/2), rather than the earlier
  uncommitted tree. Read its actual merge state and current checkout before
  resuming; do not recreate or recommit delivered work. Local checks above apply
  to the reviewed fixes committed with this section; CI/re-review identify the
  exact subsequent PR head. Preserve historical evidence and ignored local data.
- **Delivered:** v2 contracts/codecs/policies, three local server migrations,
  registration/pull and atomic existing-task title/priority edits, receipts,
  held/conflict/rejected recovery data, and real local integration harnesses.
  Review fixes add integer/depth guards and proxy/redirect isolation tests.
- **Next implementation:** task creation and atomic status/completion in a forward
  migration, with create-collision/replay and both completion/edit concurrency
  orders. Retain original bases and all-or-nothing creation. Continue remaining
  command/normalization parity, snapshots/resolution and retention before enabling
  account writes. JSONB raw-number/NUL representability remains a documented gate.
- **Runtime:** use `python tool/local_backend.py --start` for existing localhost-
  bound services. Keep stopped `*-before-loopback` originals and named volumes.
  Fresh-host binding setup, native GitHub PKCE/secure storage and a restricted
  device-reachable endpoint still need work. No hosted project is linked.
- **Remaining acceptance:** profiles/local migration, full client replication and
  recovery, consent/lifecycle, installed two-device fault/latency tests, full
  backend CI and restore/deployment rehearsal. Phase 4 remains gated. Use the
  new completion workflow subject to each task's explicit publication constraints.

## Core task creation/status increment — 18 October 2026

Started from clean `main` at merged PR #2 commit
`6b27a183fba64b04d1e4521b275e6487ed4d0720`; fetch confirmed no newer baseline.
Work is isolated on `codex/phase-3-task-create-status`. The current user request
authorizes branch push, PR review and merge, superseding the prompt's historical
no-push restriction. Production actions and release distribution remain unauthorized.

Forward migration `20261018000100_task_create_status.sql` adds core `task.create`,
`task.status` and status-group patches in `task.edit`. Creation requires exactly
title, priority, status_group and existence=true with absent bases. A collision
conflicts every group without modifying the existing task; invalid creation
receives a consumed rejection without partial rows. Unsupported draft fields
remain whole-batch capability failures. Completion/edit tests use separate device
epochs and both commit orders; edits preserve completion. Status/time validation
matches the new provider-free Dart validator, including negative/zero and native
DateTime endpoints. No clock selects conflict winners.

Private forced-RLS `task_status_history` records accepted transitions with
previous/current status, accepted field snapshot and device provenance. Reopening
retains earlier completion evidence. History, canonical state, receipts, recovery,
account cursor and device watermark share the existing account-lock transaction.
The app remains guest-only; history download/snapshots/retention and complete
Phase 2 draft creation are not implemented by this increment.

The first restart attempt failed because Docker was stopped. Docker Desktop was
started hidden and `python tool/local_backend.py --start` successfully resumed
the existing repaired containers. All nine pinned services and eight healthchecks
passed, with published ports only on loopback. No container or volume was reset;
stopped `*-before-loopback` backups remain preserved. A local schema/data dump
was saved before applying migration 004; it is not verified disaster recovery.

Checks below apply to this branch's working tree before its first commit; the PR
timeline records the exact reviewed SHA, subsequent fixes, CI and merge result.

| Exact command/action | Result |
| --- | --- |
| `docker exec supabase_db_dourstuff-local pg_dump -U postgres -d postgres --schema=sync_private --schema=public --no-owner --no-privileges` | Saved to ignored `.tools/backend-before-create-status.sql` |
| `.tools/supabase/supabase.exe migration up --local --network-id dourstuff-local` | Migration 004 applied; all four IDs verified in local migration history |
| `python tool/test_backend_foundation.py --supabase .tools/supabase/supabase.exe --wire-output .tools/backend-foundation-wire.json` | 8 integration groups passed, including rollback-only empty-schema/forward-upgrade rehearsal |
| `python tool/test_backend_apply.py --supabase .tools/supabase/supabase.exe --wire-output .tools/backend-apply-wire.json` | 11 existing apply regression groups passed |
| `python tool/test_backend_task_create.py --supabase .tools/supabase/supabase.exe --wire-output .tools/backend-create-wire.json` | 9 integration groups passed; tasks created through HTTP rather than SQL seeds |
| `python tool/test_backend_http.py` | 2 proxy/redirect isolation tests passed |
| `.tools/flutter/bin/dart.bat run tool/check_backend_wire.dart PATH` for the three wire outputs above | 10 foundation, 32 apply and 126 create/status real replies passed production codec/correlation and title/status checks |
| `.tools/flutter/bin/flutter.bat test test/account_task_validation_test.dart test/domain_test.dart test/local_database_test.dart` | 14 tests passed |
| `.tools/flutter/bin/flutter.bat pub get --enforce-lockfile`; `.tools/flutter/bin/dart.bat run build_runner build` | Passed; lockfile/generated database unchanged |
| `.tools/flutter/bin/dart.bat format --output=none --set-exit-if-changed lib test tool` | 37 files checked, zero changes |
| `.tools/flutter/bin/flutter.bat analyze` | No issues, 38.7 seconds |
| `.tools/flutter/bin/flutter.bat test --reporter expanded` | All 104 tests passed |
| `.tools/flutter/bin/flutter.bat build windows --release` | Passed, 13.5 seconds; compilation only |
| `$env:JAVA_HOME='D:\Projects\DoUrStuff\.tools\jdk\jdk-21.0.12.1+1'; android/gradlew.bat -p android assembleDebug -Ptarget-platform=android-arm64 --no-daemon` | Passed, 54 seconds; existing Kotlin/Gradle deprecation warnings, compilation only |
| `git diff --check`; unchanged SQLite/generated/lockfile diff | Passed |

Additional HTTP coverage includes competing creates, held successors, immutable
completion retry, rejected malformed groups, partial content merge with a status
conflict, batch preflight, receipt expiry, tombstone denial, same-UUID X/Y ownership
and history read/insert RLS. Injected log-write failure rolls back creation and
history as well as receipts/cursors. SQL cleanup checks found zero application
accounts, zero harness-prefix Auth users and zero fault triggers after the runs.
These are local HTTP/server fault tests, not native process-kill/two-device tests.

Official pricing/pausing/database-limit pages were rechecked on 18 October;
the free-tier assumptions remain unchanged in `docs/runbooks/costs.md`. No hosted
resource or paid dependency was introduced.

### Independent review corrections

[PR #3](https://github.com/ipar569/DoUrStuff/pull/3) initially published commit
`a6f7b67b75d9d0dbe35d33261e502a4afe258c8f`. Independent read-only review identified
three P2 issues: unchanged current-base status values appended false history
events; retained history IDs were absent from payload preflight after receipt
expiry; and the wire checker incorrectly required a particular rejection code
when several proposed groups were invalid. The new no-op HTTP regression failed
against migration 004 with `Same current-base value is not another completion
event`, before the fix. That failure is retained here.

Forward migration `20261018000200_status_history_identity.sql` preserves applied
migration 004. It compares status values for history creation and retains exact
original envelopes with history, checking them in whole-batch payload preflight.
Backfill copies only available receipts. Older events with missing receipts stay
intact with unknown originals; their IDs cannot be assigned to new operations,
while consumed original sequences still reconcile without replay. A pre-fix local
dump is retained at `.tools/backend-before-history-fix.sql`. The wire checker
now requires rejection of invalid groups and validates the reported semantic
reason without choosing an artificial priority among multiple errors.

The expanded foundation fixture verifies retained high-water and both kinds of
history across all five migrations inside a rollback-only transaction. New HTTP
checks cover unchanged todo/completed, changed old-sequence payloads, title-only
and status ID reuse across epochs, expired originals and combined invalid groups.
Analyzer/format checks passed after the checker fix (8.2 seconds, 37 files).
The initial PR head's Quality/Android/Windows CI all passed; updated-head CI and
independent re-review must also pass before merge. See the PR timeline for exact
reviewed head and merge evidence, rather than treating the earlier checks as final.

### Resume verification — 19 October 2026

Resumed the same PR/branch with the review fixes intact and no newer remote work.
The previous final-suite process handle was no longer available, so its completion
was not assumed. Docker was stopped again; it was started hidden and the guarded
helper resumed the preserved stack, confirming pinned images and loopback ports.
All five local migration IDs remain recorded; no migration was rewritten or reset.

The same three sequential backend commands above passed 8 foundation, 11 apply
and 11 create/status groups. The foundation run includes the retained-history
upgrade fixture, and create/status includes the three review regressions and
unknown-original recovery. Formatting checked 37 files with zero changes;
the Dart wire checker validated 10 foundation, 32 apply and 136 create/status
replies (178 total). Post-run account, harness-user and fault-trigger counts were zero.
analysis passed in 50.0 seconds; both HTTP isolation tests passed. No production
configuration or data was touched. The 18 October full 104-test Flutter suite and
native compilation remain valid for unchanged application code; only SQL,
integration tools and documentation changed in the review fixes.

`.tools/supabase/supabase.exe db advisors --local --type all --level warn --fail-on error`
reported no issues. Newly available Supabase skills, the official changelog and
function/RLS documentation were reviewed. The pinned backend and explicit grants
remain unchanged; these checks do not close hosted/native acceptance gates.

## Next-session handoff — 19 October 2026, core create/status delivery

- **State:** 3.0 passed; 3.1 still partial. Accepted Phase 2 emulator entry stays
  accepted; physical/native gates remain visible. App account writes stay disabled.
- **Delivered:** five local migrations, registration/pull, core create and
  title/priority/status writes, immutable receipts, contiguous watermarks,
  original recovery envelopes and durable private status history. Relevant new
  files are migrations 004/005, `tool/test_backend_task_create.py` and
  `lib/domain/account_task_validation.dart`. Inspect branch/PR/main before resuming.
- **Next executable work:** complete Phase 3.1 task fields and command validation,
  then remaining entity/relationship/delete/restore commands, snapshots,
  resolution, history transport and retention. Preserve the original bases,
  applied migrations and account-lock ordering. Resolve JSONB NUL/raw-number and
  remaining normalization parity gaps before enabling account writes.
- **Later milestones:** retained SQLite upgrade/profiles, secure native GitHub
  PKCE, real two-client workers and crash recovery, consent/adoption/lifecycle,
  installed device/latency tests, backend CI and recovery rehearsal remain open.
  This increment does not close 3.1 or justify starting Phase 4.
- **External prerequisites:** GitHub OAuth application/provider configuration
  with exact native redirects; secure session and PKCE-verifier persistence;
  a restricted development endpoint reachable from Android and Windows; installed
  two-device access. No hosted project is linked and no device evidence was added.
- **Runtime:** use `python tool/local_backend.py --start`, preserving volumes
  and stopped backup containers. Fresh-host binding setup is still unresolved.

## Description/estimate increment — 19 October 2026

PR #3 merged at `47e9e7aebaa52969260359e1539950d3772f6bf0` after independent
re-review of `f1d45bec7d31286f19499c32c57fc0bea94711f0`, with no remaining
actionable findings and successful Quality/Android/Windows CI. GitHub reported
MERGED and local main was fast-forwarded to the verified remote merge. This
increment starts from that commit on `codex/phase-3-task-description-estimate`.
Remote main was rechecked before continuing; no newer work was displaced.

Forward migration `20261019074608_task_description_estimate.sql` adds optional
description and nullable whole-minute estimate groups to core creation and
independent task edits. Four-group creation remains valid, with missing optional
groups left absent until an explicit edit; no defaults or base revisions are
invented. Supplied create groups remain all-or-nothing. Collisions never merge
optional fields. Status-only commands still reject unrelated groups. Existing
account locks, receipts, retained recovery envelopes, history and watermarks
keep their transactional boundaries. No SQLite schema or client account path
changed.

The CLI's `migration new task_description_estimate` generated the filename.
The candidate compiled and passed validator smoke checks in a rollback-only
transaction before being applied forward. An application-schema dump was saved
to ignored `.tools/backend-before-task-fields.sql`; this is not a restore test.
All six migration IDs were verified after application. Existing containers,
volumes and stopped backups remain intact.

The first task-fields run failed its Unicode preservation assertion. PostgreSQL
held the correct value, but the shared Python command runner decoded its UTF-8
output with Windows CP1252. The runner now explicitly uses UTF-8 for SQL stdin
and subprocess stdout. A regression forces the legacy locale while round-tripping
accented and supplementary characters. After the fix, all five field integration
groups passed. A later wire-check invocation incorrectly supplied three paths
to the single-path CLI and failed with `Expected a synthetic wire fixture path`;
each output was then checked individually and passed. These failures are retained
without treating either failed invocation as successful evidence.

| Exact command/action | Result |
| --- | --- |
| `docker exec supabase_db_dourstuff-local pg_dump -U postgres -d postgres --schema=sync_private --schema=public --no-owner --no-privileges` | Pre-migration dump saved locally, not committed |
| `.tools/supabase/supabase.exe migration up --local --network-id dourstuff-local` | Migration 006 applied; six IDs verified |
| `python tool/test_backend_foundation.py --supabase .tools/supabase/supabase.exe --wire-output .tools/backend-foundation-wire.json` | 8 integration groups passed, including empty/retained-data upgrade through all six migrations |
| `python tool/test_backend_apply.py --supabase .tools/supabase/supabase.exe --wire-output .tools/backend-apply-wire.json` | 11 integration groups passed |
| `python tool/test_backend_task_create.py --supabase .tools/supabase/supabase.exe --wire-output .tools/backend-create-wire.json` | 11 integration groups passed |
| `python tool/test_backend_task_fields.py --supabase .tools/supabase/supabase.exe --wire-output .tools/backend-fields-wire.json` | 5 integration groups passed |
| `.tools/flutter/bin/dart.bat run tool/check_backend_wire.dart PATH`, once per output above | 10 + 32 + 136 + 42 = 220 real replies passed production codec/correlation and semantic checks |
| `python tool/test_backend_http.py` | 3 tests passed: proxy isolation, redirect denial and UTF-8 subprocess regression |
| `.tools/flutter/bin/flutter.bat test test/account_task_validation_test.dart test/domain_test.dart test/local_database_test.dart` | 16 tests passed |
| `.tools/flutter/bin/flutter.bat pub get --enforce-lockfile`; `.tools/flutter/bin/dart.bat run build_runner build` | Passed; lockfile/generated database unchanged |
| `.tools/flutter/bin/dart.bat format --output=none --set-exit-if-changed lib test tool` | 37 files checked, zero changes |
| `.tools/flutter/bin/flutter.bat analyze` | No issues, 6.8 seconds |
| `.tools/flutter/bin/flutter.bat test --reporter expanded` | All 106 tests passed |
| `.tools/flutter/bin/flutter.bat build windows --release` | Passed, 11.8 seconds; compilation only |
| `$env:JAVA_HOME='D:\Projects\DoUrStuff\.tools\jdk\jdk-21.0.12.1+1'; android/gradlew.bat -p android assembleDebug -Ptarget-platform=android-arm64 --no-daemon` | Passed, 43 seconds; existing Kotlin/Gradle and SDK XML warnings, compilation only |
| `.tools/supabase/supabase.exe db advisors --local --type all --level warn --fail-on error` | No issues found |
| Post-run SQL account, harness Auth-user and fault-trigger counts | All zero |

The new HTTP fixtures cover whitespace/supplementary-character preservation,
create collisions and immutable retries, terminal semantic rejection without
partial creation, nullable clearing, completion/edit in both commit orders,
accepted history snapshots, partial conflicts with held successors and original
bases, and X/Y isolation. SQL and Dart tests verify the 100,000-UTF-16-unit domain
limit; HTTP tests separately verify exact 64-KiB operation acceptance and one-byte
overflow with no progress. These are distinct limits: large valid guest
descriptions cannot yet be represented in one account operation. Resolve the
transport/representation contract before enabling writes or adoption; never
truncate the guest content. JSONB NUL/raw-number parity also remains open.

Checks describe this increment's working tree. The PR timeline records exact
reviewed commits, review corrections, CI and eventual merge state. Local backend
evidence is not installed native authentication, replication or recovery evidence.

## Next-session handoff — 19 October 2026, description/estimate delivery

- **State:** 3.0 complete, 3.1 partial; accepted emulator entry is unchanged.
  The application remains guest-only and Phase 4 remains gated.
- **Delivered:** six local migrations support registration/pull, core creation,
  title/priority/status/description/estimate edits, original recovery envelopes,
  immutable receipts, durable watermarks and private status history. Inspect the
  branch/PR/main state before resuming and preserve any subsequent changes.
- **Next executable work:** remaining task due/relationship/delete/restore and
  other entity semantics; complete validation/representation parity. Continue
  account storage/secure native PKCE and the first real two-client slice in the
  delivery plan, then full snapshots/resolution/history transport/retention.
  Applied migrations stay immutable; fixes must be forward migrations.
- **Account activation blockers:** oversized valid descriptions, JSONB NUL/raw
  numeric representation, remaining normalization/command gaps, unimplemented
  client replication and recovery. No account writes or guest upload may be enabled.
- **External prerequisites:** configured GitHub OAuth provider with exact native
  redirects; tested secure session and PKCE-verifier persistence; a restricted
  development endpoint reachable from Android and Windows; installed two-device
  access. No hosted project or device evidence was added by this increment.
- **Later acceptance:** retained SQLite upgrade, crash/retry recovery,
  consent/adoption/lifecycle/deletion, installed two-device and latency results,
  real backend CI and recovery rehearsal remain open. Production execution is
  still unauthorized.
- **Runtime:** `python tool/local_backend.py --start` resumes the repaired stack.
  Preserve all volumes and stopped backup containers. Run the four backend suites
  sequentially; the foundation suite temporarily rebuilds the application schema
  in a rollback-only transaction. Use one wire-file argument per Dart check.

## Atomic due increment — 20 October 2026

Initial Git/GitHub inspection confirmed the clean description/estimate branch
at `8dc5a5b1d77e7207e527bd2efb38895ff95725e2`, PR #4 open, and remote main at
`47e9e7aebaa52969260359e1539950d3772f6bf0`. Independent review subagent
`/root/review_pr4` reviewed the actual diff and reported no actionable findings.
The [review record](https://github.com/ipar569/DoUrStuff/pull/4#issuecomment-6285306029)
records the exact SHA, scope and checks. GitHub had no unresolved threads or
blocking reviews; Quality/Android/Windows CI all passed for that head. PR #4
was squash-merged with the expected-head guard at
`5e5478f1f9bf72297d365f00e4316122556a54f1`, verified MERGED and present on
remote main. Local main was fast-forwarded before creating
`codex/phase-3-task-due`; no newer or unrelated work was displaced.

Forward migration `20261020070017_task_due.sql` adds optional due creation and
independent atomic due edits. Strict none/date/timed shapes reject hybrids,
missing/extra members, impossible civil dates, unknown zone names and mismatched
instants. Civil years are 1–9999. Timed values preserve original wall time,
zone and fixed instant, accept either fold occurrence and advance gaps by their
size. The 342-zone vocabulary is pinned to timezone 0.11.1/default data.
Four-group creation remains compatible: omitted due stays absent until an
explicit edit. Clearing uses `{kind: "none"}`. Invalid due rejects the whole
command; same-group conflicts never combine parts of two deadlines. Original
bases/immutable payloads, account locks, receipts, status history and contiguous
watermarks are preserved. SQLite schema v1 and the guest application path remain
unchanged; no account write or upload path is enabled.

The CLI generated migration 007. All 763 exported client/SQL cases agreed in a
rollback-only candidate transaction before local application. A pre-apply
application-schema/data dump is retained in ignored
`.tools/backend-before-task-due.sql`; no restore rehearsal is implied. All seven
migration IDs were verified locally. The foundation suite also verifies retained
due values, history/original payloads and device watermarks through the upgrade.
Prior applied migrations were not edited.

Failures and diagnostic limits retained:

- Initial sandbox GitHub CLI access failed to connect; authorized network
  escalation succeeded and preserved the verified branch/PR state.
- Reviewer's `python -B tool/test_backend_http.py` passed the UTF-8 regression
  but two loopback tests failed with `WinError 10013` in the sandbox. Parent
  rerun of the same command with loopback permission passed all three.
- Initial `python tool/local_backend.py --start` failed because Docker's daemon
  pipe was absent. After checking help, `docker desktop start --detach` and the
  guarded restart passed. Nine pinned services and actual loopback-only bindings
  were verified; volumes and stopped backup containers were preserved.
- The web reader could not decode the official Markdown documentation content
  type; direct `Invoke-WebRequest` retrieved the changelog and SQL function
  security guidance. No provider upgrade or hosted resource was created.
- `/usr/share/zoneinfo/tzdata.zi` was absent in the PostgreSQL image. `pg_config`
  identifies PostgreSQL's bundled data directory; no exact IANA server version
  was established. The pinned Dart package documents 2025c. Passing current
  zone/gap/fold fixtures does not prove all historical/future offset parity.
- `.tools/flutter/bin/flutter.bat build apk --debug --target-platform android-arm64`
  failed because Flutter selected Java 11.0.15 despite process `JAVA_HOME`
  pointing to the existing JDK 21. Gradle 9.3.1 requires at least Java 17.
  The documented direct Gradle route below avoids changing global Flutter/JDK
  configuration; the failed Flutter invocation remains failed evidence.

| Exact command/action | Result |
| --- | --- |
| `python tool/local_backend.py --start` after Docker startup | Nine pinned services running; eight healthchecks healthy; loopback-only publishing |
| `.tools/supabase/supabase.exe migration new task_due` | Generated migration 007 filename |
| `docker exec supabase_db_dourstuff-local pg_dump -U postgres -d postgres --schema=sync_private --schema=public --no-owner --no-privileges` | Saved local pre-apply dump; not a tested restore |
| `.tools/supabase/supabase.exe migration up --local --network-id dourstuff-local`; `.tools/supabase/supabase.exe migration list --local` | Applied only 007; all seven IDs matched |
| `.tools/flutter/bin/dart.bat run tool/export_due_fixtures.dart .tools/due-fixtures.json` | 763 cases across 342 zone names, using the pinned client resolver |
| `python tool/test_backend_task_due.py --supabase .tools/supabase/supabase.exe --fixtures .tools/due-fixtures.json --wire-output .tools/backend-due-wire.json` | 7 real integration groups passed |
| `python tool/test_backend_foundation.py --supabase .tools/supabase/supabase.exe --wire-output .tools/backend-foundation-wire.json` | 8 integration groups passed, including rollback-only empty/retained application-schema upgrade |
| `python tool/test_backend_apply.py --supabase .tools/supabase/supabase.exe --wire-output .tools/backend-apply-wire.json` | 11 integration groups passed |
| `python tool/test_backend_task_create.py --supabase .tools/supabase/supabase.exe --wire-output .tools/backend-task_create-wire.json` | 11 integration groups passed |
| `python tool/test_backend_task_fields.py --supabase .tools/supabase/supabase.exe --wire-output .tools/backend-task_fields-wire.json` | 5 integration groups passed |
| `.tools/flutter/bin/dart.bat run tool/check_backend_wire.dart PATH`, one invocation per output above | 10 + 32 + 136 + 42 + 74 = 294 real replies passed production codec/correlation/semantic validation |
| `python -B tool/test_backend_http.py` with loopback access | 3 helper tests passed |
| `.tools/flutter/bin/flutter.bat test test/account_due_validation_test.dart test/account_task_validation_test.dart test/domain_test.dart test/local_database_test.dart` | 18 tests passed |
| `.tools/flutter/bin/flutter.bat pub get --enforce-lockfile`; `.tools/flutter/bin/dart.bat run build_runner build` | Passed; generated database, lockfile and retained schema snapshots unchanged |
| `.tools/flutter/bin/dart.bat format --output=none --set-exit-if-changed lib test tool` | 39 files, no changes |
| `.tools/flutter/bin/flutter.bat analyze` | No issues, 32.3 seconds |
| `.tools/flutter/bin/flutter.bat test --reporter expanded` | All 108 tests passed |
| `.tools/flutter/bin/flutter.bat build windows --release` | Passed, 37.3 seconds; compilation only |
| `$env:JAVA_HOME='D:\Projects\DoUrStuff\.tools\jdk\jdk-21.0.12.1+1'; android/gradlew.bat -p android assembleDebug -Ptarget-platform=android-arm64 --no-daemon` | Passed, 50 seconds; existing Kotlin/Gradle deprecation and SDK XML warnings retained; compilation only |
| `.tools/supabase/supabase.exe db advisors --local --type all --level warn --fail-on error` | No issues before and after application |
| Post-suite account, harness Auth-user and fault-trigger SQL counts | All zero |

The due suite exercises optional creation/collisions/retries; invalid creation
without partial state; completion/edit in both orders and canonical history;
competing due edits in both orders and simultaneous HTTP requests; equivalence,
partial conflicts, held successors, original bases, clearing, invalid-command
atomicity, receipt expiry, X/Y isolation and injected transaction failure.
This is real local backend evidence, not installed native sync/auth acceptance.
The PR timeline records reviewed SHA, findings/fixes, CI and actual merge state.

## Next-session handoff — 20 October 2026, atomic due delivery

- **Milestone:** 3.0 complete; 3.1 partial. Emulator entry acceptance remains
  accepted; physical/native gates remain open. The app stays guest-only and
  Phase 4 stays gated.
- **Delivered:** seven forward local migrations, registration/pull, core create
  plus title/priority/status/description/estimate/due, immutable receipts,
  original recovery envelopes, watermarks and private status history. Relevant
  new files are migration 007, `tool/test_backend_task_due.py`,
  `tool/export_due_fixtures.dart` and `test/account_due_validation_test.dart`.
  Inspect Git/GitHub before resuming and reuse an open task PR if present.
- **Next executable work:** relationship/parent dependency and delete/restore
  semantics, then other Phase 2 entities/commands; history transport, snapshots,
  explicit resolution and retention remain unfinished. Preserve applied
  migrations; use forward fixes. Complete representation/normalization parity
  before enabling any account commands or adoption.
- **Representation gates:** valid 100,000-UTF-16-unit descriptions can exceed
  the 64-KiB operation cap; JSONB NUL/raw numbers and normalization remain open.
  Pin/reconcile complete client/server historical/future timezone rules beyond
  the tested due cases. Do not truncate or alter guest content/deadlines.
- **External prerequisites:** GitHub OAuth application/provider configuration
  and exact Android/Windows redirects; verified secure session and PKCE-verifier
  storage; a restricted development endpoint reachable from both installed
  clients; Android and Windows installed-device access. No hosted project is
  linked. Secrets remain outside the repo/chat/app.
- **Later milestones:** retained SQLite upgrade/profiles, native secure GitHub
  PKCE, complete two-client slice and crash/retry behavior, snapshots/conflict UI,
  consent/adoption/lifecycle/recovery export/deletion, measured two-device
  latency, backend CI and recovery rehearsal remain open.
- **Runtime:** start Docker Desktop if its daemon is unavailable, then use
  `python tool/local_backend.py --start`. Preserve volumes and stopped backup
  containers. Run all five backend suites sequentially and one wire file per
  Dart checker invocation. No production execution, release or publication was
  authorized or performed.

## Independent review correction — 21 October 2026

Resumed clean branch `codex/phase-3-task-due` at
`5937ce6764486fbc077c7427ba20f15134eb6c91`; remote main remained `5e5478f`.
Opened [PR #5](https://github.com/ipar569/DoUrStuff/pull/5). Independent reviewer
`/root/review_pr4` found one P2 issue in migration 007: the gap fallback also
accepted ordinary wall times after the gap. For example Auckland
`2026-09-27T03:30` incorrectly accepted `2026-09-26T15:30Z`, whose actual wall
time is 04:30. The correct exact instant is 14:30Z. No additional actionable
findings were reported for that head. Its Quality/Android/Windows CI passed,
but it was not merged with the finding unresolved.

Read-only SQL reproduced all four initial regression cases (Auckland, New York,
Lord Howe and Apia). Forward migration
`20261021055441_task_due_gap_validation.sql` requires that no exact wall
occurrence exists before accepting a gap-shift candidate. Applied migration
007 remains unchanged. The initial 771-case candidate passed a rollback-only
SQL check; expanding the boundary/ordinary-time matrix produced 785 agreeing
SQL/client cases after application. The pre-fix dump is retained in
`.tools/backend-before-due-gap-fix.sql`, without a restore claim.

Host runtime failure: the daemon was initially stopped. Docker Desktop startup
restored the internal services, but `python tool/local_backend.py --start` and
direct `docker start` failed to bind 54321–54324 with a socket access error.
`netsh interface ipv4 show excludedportrange protocol=tcp` showed those ports
inside exclusions 54224–54323 and 54324–54423. All nine containers run on their
existing isolated network; the four actual published binding lists are empty.
The guard's health/exposure result alone does not establish host HTTP access.
No containers were replaced, volumes removed, stopped backups restarted or
system port reservations changed.

The internal Auth health route returned HTTP 200 from the existing database
container through Kong. Ignored `.tools/run_backend_inside.py` substitutes only
the harness HTTP transport with `docker exec` curl to that fixed internal route;
it keeps real Auth/JWT/Kong/PostgREST/PostgreSQL behavior, passes credentials and
bodies through stdin, and disables proxies/redirects. This is internal-network
evidence; the normal host-loopback path remains blocked. The final migration
was applied via `.tools/apply_due_review_fix.py`: dump, then function replacement
and exact migration source record in one local psql transaction with the
migration table locked. All eight IDs and exact source retention were checked.
Normal host CLI/advisor verification must wait for the reserved ports to become
available; no production migration was executed.

Quality after the correction: 19 targeted tests passed; formatting checked 39
files unchanged; analysis found no issues (37.2 seconds); the full Flutter suite
passed 109 tests. After expanding transition-boundary cases, all three tests in
`test/account_due_validation_test.dart` passed again. Native application code
is unchanged by the review fix; the PR checks must still pass for the final head.
The initial 108-test/42-group/294-reply results above are retained as historical
evidence, not substituted for the affected review checks below.

## Review-fix verification and next-session handoff — 22 October 2026

Resumed at `5937ce6764486fbc077c7427ba20f15134eb6c91` with the migration 008
review correction and its tests/docs still uncommitted. PR #5 remained open;
its passing checks applied only to that original head. The interrupted internal
HTTP run had no retained completion result or output file, so it is not counted
as a passing suite. The first resumed attempt failed because Docker was stopped.
After `docker desktop start --detach`, `python tool/local_backend.py --start`
succeeded. Kong's actual binding was `127.0.0.1:54321` and a proxy-free request
to `/auth/v1/health` returned 200. Containers, volumes, migration history and
stopped backups were preserved; no host reservations were changed.

Affected checks on the final review-fix working tree, through normal host
loopback (no internal transport substitution):

| Command | Result |
| --- | --- |
| `python tool/test_backend_task_due.py --supabase .tools/supabase/supabase.exe --fixtures .tools/due-fixtures.json --wire-output .tools/backend-due-review-wire.json` | 7 groups passed, including 785 cases/342 zones, same-group concurrency, rollback, retained originals and X/Y isolation |
| `python tool/test_backend_foundation.py --supabase .tools/supabase/supabase.exe --wire-output .tools/backend-foundation-review-wire.json` | 8 groups passed; empty/retained-data upgrade through all 8 migrations rolled back safely; real RLS and account lifecycle denial passed |
| `dart run tool/check_backend_wire.dart .tools/backend-due-review-wire.json` | 75 real responses passed |
| `dart run tool/check_backend_wire.dart .tools/backend-foundation-review-wire.json` | 10 real responses passed |
| `.tools/supabase/supabase.exe migration list --local` | All 8 local/applied IDs matched |
| `.tools/supabase/supabase.exe db advisors --local --type all --level warn --fail-on error` | No issues found |
| `git diff --check` before staging | Passed for tracked files; did not include the new migration |
| `git diff --cached --check` after staging | Flags one extra blank line at EOF in already-applied migration 008; retained verbatim to preserve the applied source. No other whitespace errors |

These runs cleaned their synthetic accounts. Five older harness accounts from
the interrupted run remained; their exact `foundation-<32 hex>@example.invalid`
pattern and lack of other owners were verified before using the normal local
Auth cleanup path. Final counts: account rows 0, harness Auth users 0, injected
test triggers 0. No real account data was used. The CLI advertised 2.121.0;
the tested 2.120.0 pin was retained. The previous 109-test Flutter run and final
three-test boundary run remain the local quality evidence for this correction.

- **Delivery:** PR #4 merged at `5e5478f1f9bf72297d365f00e4316122556a54f1`.
  PR #5 delivers atomic none/date/timed due creation/edits and forward migrations
  007/008. The latest independent review must cover the correction's committed
  SHA; its exact SHA, disposition, final CI and merge result are recorded in the
  PR timeline. Never infer completion from the old head's passing checks.
- **Next executable action:** finish PR #5's updated independent review and
  Quality/Android/Windows checks, then merge only that reviewed head. Once merged,
  fetch main and start a fresh task branch for relationship/parent dependencies
  and delete/restore semantics, following the earliest unfinished delivery-plan
  item. Do not modify any of the eight applied migrations.
- **Activation gates:** 100,000-UTF-16-unit descriptions versus the 64-KiB
  operation cap; JSONB NUL/raw-number and normalization parity; full historical/
  future timezone-data parity. Preserve guest content and original immutable
  payloads. Account storage, secure native GitHub PKCE, complete two-client sync,
  snapshots/conflict recovery, consent/adoption/lifecycle and measured acceptance
  remain unfinished. Phase 3.1 is partial; app guest-only; Phase 4 gated.
- **External prerequisites:** GitHub OAuth/provider configuration with exact
  Android/Windows redirect allowlists; verified secure session/PKCE-verifier
  storage; a restricted development endpoint reachable from both installed
  clients; installed Android and Windows devices. No hosted project is linked.
  Restored PC loopback access does not establish device access. Physical/native,
  two-device latency and recovery gates remain open; accepted Phase 2 emulator
  entry is unchanged. No production migration, deployment or release authorized.

## Task deletion increment — 22 October 2026

PR #5 merged at `d6888063c973f6e011701da947fc6bfc868256ad` after independent
re-review of `9c31ea88a59559df39512fdd2d288c5070cf2459` and passing
Quality/Android/Windows CI. Remote and clean local main matched. This increment
started from that commit on fresh branch `codex/phase-3-task-delete`; no newer
remote work or open PR was present. The small scope is task deletion, a
visibility prerequisite for later parent/child commands.

Forward migration `20261021223308_task_delete.sql` (009) adds `task.delete`
with only an existence true-to-false patch using observed/predecessor bases.
Deletion retains canonical task content and does not fabricate status history.
Edits arriving after deletion go to recovery with original immutable envelopes;
edits arriving before deletion remain in retained canonical content. Competing
deletes keep the first accepted deletion identity. The private, forced-RLS
`task_deletions` ledger retains exact deletion operations, revisions and trusted
server timestamps; the RPC role can select/insert but cannot update/delete it.
Receipt/log expiry cannot authorize replay or reuse of a deletion operation ID.
Visibility, ledger, receipt, recovery, cursor and watermark commit atomically.
All eight earlier applied migrations remain unchanged. No SQLite/app code changed.

Local setup used `python tool/local_backend.py --start` on the preserved stack.
The pinned CLI's `migration new task_delete` generated the new filename. Before
application, the existing empty/retained-data fixture compiled all nine
migrations in a rollback-only transaction, and a real synthetic-owner deletion
RPC smoke test applied then rolled back safely. The first ignored upgrade-helper
attempt failed with a missing Python `json` import; correcting that local helper
made the check pass. This was a helper failure, not a migration reset.
`.tools/backend-before-task-delete.sql` preserves the pre-apply dump; no restore
rehearsal is claimed. `migration up --local --network-id dourstuff-local` applied
only 009, and `migration list --local` matched all nine IDs. Database advisors
reported no issues. Supabase changelog/function-security guidance was checked;
no provider/CLI upgrade occurred. The web reader rejected the Markdown changelog
content type; a direct read succeeded. Existing PostgreSQL 17.11 pins remain.

Local verification before PR review:

- `flutter test test/domain_test.dart test/local_database_test.dart test/account_sync_policy_test.dart`:
  18 tests passed; no guest behavior/schema change.
- `python tool/test_backend_task_delete.py --supabase .tools/supabase/supabase.exe --wire-output .tools/backend-delete-wire.json`:
  six groups passed on the initial run, including both delete/edit orders,
  concurrent deletes, duplicate/lost-response retries, receipt/log expiry,
  original identity reuse, invalid/stale/held/missing commands, restore gating,
  X/Y isolation and injected transaction rollback. A second run with direct
  cross-owner ledger insertion denial and no-update/delete privilege assertions
  also passed all six groups.
- `dart run tool/check_backend_wire.dart .tools/backend-delete-wire.json`:
  35 real replies passed on the initial run.
- `.tools/supabase/supabase.exe db advisors --local --type all --level warn --fail-on error`:
  no issues found after local application.

All five previous backend suites ran sequentially against migration 009:
`test_backend_foundation.py` 8 groups, `test_backend_apply.py` 11,
`test_backend_task_create.py` 11, `test_backend_task_fields.py` 5 and
`test_backend_task_due.py` 7 (785 due cases/342 zones). Each used
`--supabase .tools/supabase/supabase.exe --wire-output .tools/backend-<suite>-delete-regression-wire.json`;
the due suite also used `--fixtures .tools/due-fixtures.json`. Each output was
checked separately with `dart run tool/check_backend_wire.dart`: respectively
10, 32, 136, 42 and 75 real replies passed. With the final deletion suite,
this is **48 integration groups and 330 real response validations**.
`python tool/test_backend_http.py` passed all three tests. Final synthetic
account/Auth-user, injected-trigger and deletion-ledger row counts were zero.
Final staged diff and relative Markdown links are checked before commit.
App/native source is unchanged; applicable Quality/Android/Windows PR CI must
still pass on the independently reviewed head.

### Next-session handoff

This remains Phase 3.1 partial, with a guest-only app. The task branch must finish
independent review and Quality/Android/Windows checks before guarded merge;
record the exact reviewed SHA, findings/disposition and actual merge commit in
the PR timeline. Do not infer a merge from this pre-merge document.

Next implementation: exact-deletion restore preconditions and 30-day retained
content rules, plus parent/child relationship semantics; then remaining commands,
account storage/secure native GitHub PKCE, complete two-client sync, snapshots/
conflict recovery, consent/adoption/lifecycle and installed acceptance. Restore,
content expiry, child visibility and their device/UI paths are not implemented
by this increment. All nine applied migrations must remain unchanged.

Activation gaps remain: 100,000-UTF-16-unit descriptions versus the 64-KiB cap;
JSONB NUL/raw-number and normalization parity; historical/future timezone-data
parity. Never truncate or silently upload guest data. External prerequisites
remain GitHub OAuth/provider configuration with exact Android/Windows redirects,
verified secure session/PKCE-verifier storage, a restricted development endpoint
reachable from both installed clients, and installed Android/Windows devices.
No hosted project is linked. PC loopback is not device-access evidence. Phase 2
emulator entry remains accepted; physical/native, two-device latency and recovery
gates remain open. Phase 4 stays gated. No production deployment/migration or
release was authorized or performed.

## Exact-deletion restore increment — 22 October 2026

PR #6 merged at `e6a25eec8fba98169b75318ed86e2852369911df`, after independent
review of `21f6b3de3af9f5194669179e083d9369e1f790f4` and successful
Quality/Android/Windows CI. Remote and clean local main matched. This increment
starts from that main on `codex/phase-3-task-restore`; no open PR or newer remote
work was present at inspection.

Forward migration `20261022043755_task_restore.sql` (010) adds exact-deletion
restore only. Preconditions require the current deletion operation ID/revision,
observed false base, deleted visibility, matching same-owner deletion ledger,
retained core content and trusted server age strictly below 720 elapsed hours.
Future deletion timestamps fail closed. The window uses current server time
after the account lock, not client provenance or transaction-start time. The
helper uses an hour duration independent of session DST/calendar arithmetic.

Successful restore changes only existence. It preserves content, old deletion
identity, status history and unresolved late-edit candidates. A private forced-
RLS restoration ledger records original operation, revision, deletion link and
server timestamp atomically with shadow/receipt/log/progress. The RPC role has
no update/delete permission. Old successful retries cannot revive later deletes;
expired receipts/logs do not permit restore-ID reuse. No previous migration,
SQLite schema or app/native source was changed. Physical content purging,
parent/child visibility and account UI remain unimplemented.

`python tool/local_backend.py --start` passed on the existing preserved stack.
Pinned CLI `migration new task_restore` created 010. Candidate checks included
all ten migrations in the rollback-only empty/retained-data fixture and a
real-owner restore RPC plus ledger write rolled back safely against an existing
deleted task. `.tools/backend-before-task-restore.sql` preserves the pre-apply
local dump; this is not a restore rehearsal. `migration up --local --network-id
dourstuff-local` applied only 010. Local migration history matched all ten IDs;
`db advisors --local --type all --level warn --fail-on error` found no issues.
The previously checked Supabase changelog/function-security guidance and the
Postgres foreign-key-index/RLS skill guided this increment; pins were retained.

Retained failures: the first unprivileged `migration new --help` invocation
failed with EPERM writing the CLI telemetry temp file; approved execution of
help and migration creation succeeded. The first restore suite passed three
groups then failed its malformed-command assertion: `task.edit` plus existence
hits the existing `unsupportedProtocol` capability gate (HTTP 200), not HTTP 400.
A diagnostic confirmed all four cases left state unchanged. The structural
fixture was corrected to `task.delete` carrying an illegal restore field;
missing/extra/zero-revision preconditions and the corrected case then returned
HTTP 400 with no writes. No applied SQL was changed to mask the test failure.

Local verification for the restore increment:

- `flutter test test/domain_test.dart test/local_database_test.dart test/account_sync_policy_test.dart`:
  18 tests passed.
- `python tool/test_backend_task_restore.py --supabase .tools/supabase/supabase.exe --wire-output .tools/backend-restore-wire.json`:
  all 8 groups passed after the fixture correction. Coverage includes visibility-
  only restore, unresolved late edits, immutable retry/expiry, repeated delete/
  restore cycles, stale undo, competing restores, both restore/edit orders,
  malformed/semantic rejection, exact 30-day boundaries in three timezones,
  future/missing-content/identity denial, a real account-lock expiry race, X/Y
  raw REST and direct RLS denial, immutable ledger grants and injected rollback.
- `dart run tool/check_backend_wire.dart .tools/backend-restore-wire.json`:
  57 real responses passed.
- `python tool/test_backend_http.py`: all 3 tests passed.

All six prior backend suites also passed sequentially on migration 010:
foundation 8 groups, apply 11, task_create 11, task_fields 5, task_delete 6 and
task_due 7 (785 cases/342 zones). They used the pinned local CLI, with wire
outputs `.tools/backend-<suite>-restore-regression-wire.json`; due also used
`--fixtures .tools/due-fixtures.json`. Separate Dart wire-checker invocations
passed 10, 32, 136, 42, 35 and 75 replies respectively. With restore, the total
is **56 integration groups and 387 real response validations**. The existing
deletion harness now checks that milestone creation remains capability-gated,
since restore is supported. Final account/Auth-fixture, injected-trigger and
both lifecycle-ledger counts were zero. Relative Markdown links passed; the
staged diff is checked before commit. App/native sources are unchanged; final
Quality/Android/Windows CI is still required for the reviewed PR head.

### Next-session handoff

Finish this branch's independent review and final-head
Quality/Android/Windows CI before guarded merge; record the reviewed SHA,
findings/disposition and actual merge in its PR timeline. Preserve all ten
applied migrations. The next implementation is parent/child relationship
semantics, then remaining entities/commands and retention/snapshot integration.
Physical content purging, full recovery UI and child visibility are not delivered
by this restore slice. Account storage, secure native GitHub PKCE, two-client
replication, consent/adoption/lifecycle and installed acceptance remain open.

The app stays guest-only; Phase 3.1 remains partial and Phase 4 gated. Existing
activation gaps remain 100,000-UTF-16-unit descriptions versus the 64-KiB cap,
JSONB NUL/raw-number and normalization parity, and historical/future timezone
parity. Never truncate or silently upload guest content. External prerequisites
remain GitHub OAuth/provider configuration with exact Android/Windows redirects,
verified secure session/PKCE-verifier storage, a restricted development endpoint
reachable from both installed clients, and installed Android/Windows devices.
No hosted project is linked. PC loopback does not prove device reachability.
Accepted Phase 2 emulator entry stays accepted; physical/native, latency and
recovery gates remain open. No production migration/deployment or release occurred.

## Milestone creation and parent dependencies — 23 October 2026

PR #7 was independently reviewed at `336391f37e02b503b80fe6b2ba96047859afe838`
with no actionable findings. Quality/Android/Windows CI passed, including 109
Flutter tests. Its guarded squash merge is `587d689adf0d87efc14eeb54718645f49badaf12`,
verified on remote main and the clean local checkout. The prior handoff's
review/merge step is complete; details are retained in the PR timeline.

The next increment starts from that main commit on
`codex/phase-3-milestone-create`. Forward migration 011,
`20261022204009_milestone_create.sql`, adds only `milestone.create` and parent
relationship enforcement. All ten previously applied migrations remain unchanged.
The command requires absent bases for title, nullable completion timestamp,
existence true and immutable parent task UUID. Parent dependency receipts bind
exact owner/device/operation/sequence/entity/existence under the account lock.
Parent conflict holds every child group; missing/expired/rejected/deleted evidence
preserves every original group for recovery. Later unrelated commands advance.

Private forced-RLS `milestone_shadow` has an owner-qualified indexed parent
foreign key and retains exact creation envelopes beyond receipt/log expiry.
Whole-entity collisions cannot reparent or merge fields. The private visibility
helper requires both parent and child existence; parent delete/restore does not
rewrite child state. Pull keeps canonical records, so future account projection
must combine parent/child visibility. A SQL-only independent child tombstone
fixture proves parent restore preserves it; milestone deletion is not delivered.
No local schema, retained snapshots, production dependencies or app behavior changed.

The first `python tool/local_backend.py --start` failed because Docker Desktop's
Linux-engine named pipe did not exist. Starting the installed Docker Desktop
runtime, then rerunning the guarded command, verified nine existing pinned
services, eight Docker healthchecks and loopback-only bindings. Volumes and
stopped pre-loopback backup containers were preserved. The pinned CLI remains
2.120.0. Its `migration new --help`, `db dump --help` and `migration up --help`
were checked before use. The Supabase changelog and function-security guidance
were rechecked; no dependency/provider upgrade was made.

Before application, rollback-only checks compiled all eleven migrations,
preserved the existing watermark/history/due fixture, and exercised a real-owner
parent/child creation RPC followed by rollback. Separate pre-apply dumps are
`.tools/backend-before-milestone-create-schema.sql` and
`.tools/backend-before-milestone-create-data.sql`. These are not restore-rehearsal
evidence. `migration up --local --network-id dourstuff-local` applied only 011.
`migration list --local` matched all eleven IDs; `db advisors --local --type all
--level warn --fail-on error` reported no issues.

Retained integration failure: the first milestone run passed four groups, then
its unsupported-command check got HTTP 400 instead of `unsupportedProtocol`.
The fixture builder shared the parent's entity dictionary; an earlier malformed
child case had changed that parent too. Deep-copying the dependency entity fixed
the harness without changing applied SQL. The complete nine-group suite then
passed with 112 Dart-validated real replies. A subsequent shared golden fixture
adds one registration; the final regression totals below supersede that count.

Targeted local verification: `flutter test test/domain_test.dart
test/local_database_test.dart test/account_sync_policy_test.dart` passed 18 tests
before the new golden test. Afterwards `flutter test
test/account_sync_policy_test.dart` passed all 7 policy tests. The shared
`test/fixtures/account-protocol-v2-milestone.json` checks kind-qualified identical
UUIDs, signed completion time, exact dependency binding and immutable child
payloads in Dart and real HTTP. The wire checker also compares completion
validity against Dart's native-range timestamp rules.

Final local regression on migration 011 ran all eight suites sequentially:

- `python tool/test_backend_<suite>.py --supabase .tools/supabase/supabase.exe --wire-output .tools/backend-<suite>-milestone-regression-wire.json`
  for foundation (8 groups), apply (11), task_create (11), task_fields (5),
  task_due (7), task_delete (6), task_restore (8), milestone_create (9).
  The due invocation additionally used `--fixtures .tools/due-fixtures.json`
  and passed all 785 cases across 342 zones. **65 groups passed**.
- `dart run tool/check_backend_wire.dart` for each output validated respectively
  10, 32, 136, 42, 75, 35, 57 and 113 replies: **500 real responses passed**.
- `python tool/test_backend_http.py`: all 3 HTTP/encoding tests passed.
- `flutter pub get --enforce-lockfile`, `dart run build_runner build`, generated
  Dart diff check, `dart format --output=none --set-exit-if-changed lib test tool`,
  `flutter analyze` (no issues, 33.9 seconds), and `flutter test` all passed:
  **110 Flutter tests**. Commands used the pinned ignored `.tools/flutter/bin`
  SDK on this host. No generated schema/Dart or lockfile changes resulted.
- Changed Markdown relative links and `git diff --check` passed. Synthetic account,
  Auth-fixture, milestone and injected-trigger counts returned to zero.

Final-head Quality/Android/Windows CI and independent review remain required
before merge; record the exact reviewed SHA, findings/disposition and actual
merge in the PR timeline. Local results above precede the documentation-only
handoff update and do not claim installed-platform acceptance.

### Next-session handoff — 23 October 2026

Finish this branch's independent review, final-head CI and guarded merge first.
Preserve all eleven applied migrations and the repaired stack/backup containers.
Then start a fresh task branch from current main for milestone title/completion
edits, deletion and task milestone ordering, followed by tags/memberships and
remaining commands. Parent/child canonical data is available to pull, but native
account projection, history transport, snapshot/retention/resolution, account
storage/PKCE and the complete two-client slice remain unfinished.

The app stays guest-only, Phase 3.1 partial and Phase 4 gated. Before activation,
resolve 100,000-UTF-16-unit descriptions versus the 64-KiB operation cap, JSONB
NUL/raw-number and normalization parity, and historical/future timezone parity.
Never truncate or silently upload guest content. External prerequisites remain
GitHub OAuth/provider configuration with exact Android/Windows redirects,
verified secure session and PKCE-verifier storage, a restricted development
endpoint reachable by both installed clients, and installed Android/Windows
devices. No hosted project is linked; PC loopback does not establish device
reachability. Physical/native, latency and recovery gates remain open without
reopening accepted Phase 2 emulator entry. No production deployment/migration
or release occurred.

## Milestone edits and deletion — 23 October 2026

PR #8 merged as `09256420428e2e53045b5ff19f2ec9358cb49b91`, verified on remote
main and the clean local checkout. Its first independent review attempt hit a
usage limit and was not counted as complete. The resumed independent review
of `d99fa5ae2408ea205fc1d544e6cae20dc3c7a179` found no actionable findings;
Quality/Android/Windows CI passed, including 110 Flutter tests. The PR timeline
records exact review and merge evidence, completing the prior handoff step.

This next increment starts from that main commit on
`codex/phase-3-milestone-edit-delete`. Forward migration 012,
`20261023083413_milestone_edit_delete.sql`, adds independent milestone title/
completion edits and explicit deletion. All eleven earlier applied migrations
remain unchanged. Original creation envelopes, parent links and owner columns
remain immutable; only fields/deletion-ID columns gain update permission.

Edit comparisons retain observed revisions/values and exact same-child
predecessors. Different fields merge, same-field conflicts remain recoverable,
and invalid command mixtures reject atomically. Hidden child/parent edits go to
recovery before equivalence. A held child create may have no row; its causal
edit/delete successors remain held, while missing evidence goes to recovery
without fabricating a row. Later unrelated sequences continue.

Child deletion compares its own existence even if the parent is hidden, ensuring
that restoring the parent cannot undo an independent child delete. The new
private forced-RLS `milestone_deletions` ledger retains the original operation,
revision and server timestamp beyond receipt/log expiry. Ledger, canonical state,
receipt, recovery, log and watermark commit atomically under the account lock.
Repeated deletes cannot replace the winning identity. No milestone restore,
ordering, content purge or native account projection is enabled.

`python tool/local_backend.py --start` verified the existing nine pinned services,
eight Docker healthchecks and loopback-only bindings. The pinned CLI remains
2.120.0; `migration new --help` and version were checked before generating 012.
Supabase changelog/function-security guidance was rechecked; no provider or
package upgrade was made. No stopped backup container or volume was replaced.
Before applying, the rollback-only all-migration rehearsal passed, as did a
real-owner candidate edit/delete/ledger RPC over a retained milestone; rollback
preserved the exact preexisting child, creation envelope and surrounding state.

Separate pre-apply dumps are `.tools/backend-before-milestone-commands-schema.sql`
and `.tools/backend-before-milestone-commands-data.sql`, not recovery rehearsal
proof. `migration up --local --network-id dourstuff-local` applied only 012.
`migration list --local` matched all twelve IDs; `db advisors --local --type all
--level warn --fail-on error` reported no issues.

New checks:

- `python tool/test_backend_milestone_commands.py --supabase .tools/supabase/supabase.exe --wire-output .tools/backend-milestone-commands-wire.json`:
  all 9 integration groups passed. They cover a shared create/edit/delete batch,
  original identities, retries/expiry, independent fields/children, reopening,
  partial/conflicting/held edits, exact predecessor binding, held children with no
  row, immutable parent, semantic/preflight rejection, both delete/edit and
  parent/child deletion orders, parent restore, simultaneous races, X/Y isolation,
  forced RLS/column grants and injected batch rollback.
- `dart run tool/check_backend_wire.dart .tools/backend-milestone-commands-wire.json`:
  all 91 real responses passed. The shared
  `test/fixtures/account-protocol-v2-milestone-commands.json` also passes Dart
  request round-trip/original-base assertions without changing protocol version.
- `flutter test test/domain_test.dart test/local_database_test.dart test/account_sync_policy_test.dart`:
  all 20 targeted domain/SQLite/policy tests passed.

The existing creation and task-deletion harnesses now capability-check milestone
ordering, because edit/delete are supported. The original SQL tombstone fixture
and prior historical failures remain retained. There were no failed new integration
runs before the successful results above.

Final local regression ran the eight prior suites sequentially on migration 012:
`python tool/test_backend_<suite>.py --supabase .tools/supabase/supabase.exe
--wire-output .tools/backend-<suite>-milestone-commands-regression-wire.json`
for foundation (8 groups), apply (11), task_create (11), task_fields (5),
task_due (7), task_delete (6), task_restore (8), milestone_create (9). The due
invocation also used `--fixtures .tools/due-fixtures.json`, passing all 785 cases
across 342 zones. With the new 9 command groups, **74 integration groups passed**.
Each output passed `dart run tool/check_backend_wire.dart`: respectively 10,
32, 136, 42, 75, 35, 57 and 113 replies; with the new 91, **591 real responses
passed**. `python tool/test_backend_http.py` passed all three HTTP/encoding tests.

Full local quality passed using pinned `.tools/flutter/bin`: `flutter pub get
--enforce-lockfile`, `dart run build_runner build`, generated-Dart diff check,
`dart format --output=none --set-exit-if-changed lib test tool`, `flutter analyze`
(no issues, 41.3 seconds), and `flutter test` (**111 tests**). No generated Dart,
SQLite schema or lockfile changed. Changed Markdown relative links and
`git diff --check` passed. Synthetic account/Auth-fixture, child deletion-ledger
and injected-trigger counts returned to zero. Final-head native CI and independent
review are required before merge; record the reviewed SHA and actual merge in
the PR timeline. These results precede this documentation-only handoff update.

### Next-session handoff — milestone commands, 23 October 2026

Finish this branch's independent review and final-head Quality/Android/Windows
CI, resolve findings, then perform the guarded merge and verify remote/local
main. Preserve all twelve applied migrations and repaired local stack volumes/
stopped backups. Next implementation: task milestone ordering with concurrent
reorder/add/delete behavior, then tags/memberships and remaining commands.
Native account projection/storage, secure GitHub PKCE, complete two-client
replication, snapshot/retention/resolution, consent/adoption/lifecycle and installed
latency/recovery acceptance remain unfinished.

The app stays guest-only; Phase 3.1 remains partial and Phase 4 gated. Activation
still requires resolving 100,000-UTF-16-unit descriptions versus the 64-KiB cap,
JSONB NUL/raw-number and normalization parity, plus historical/future timezone
parity. Never truncate or silently upload guest content. External prerequisites
remain GitHub OAuth/provider configuration with exact Android/Windows redirects,
verified secure session and PKCE-verifier storage, a restricted development
endpoint reachable from both installed clients, and installed Android/Windows
devices. No hosted project is linked and PC loopback is not device reachability
evidence. Keep accepted Phase 2 emulator entry closed and retained physical/native
gates open. No production deployment/migration or release occurred.

## Atomic milestone ordering — 24 October 2026

PR #9 was independently reviewed at `1821b3d7f508ff4319f26915b7394311fac6093b`
against `09256420428e2e53045b5ff19f2ec9358cb49b91`, with no actionable findings.
This completes the previous usage-limited attempt; it is an agent review, not
approval by another GitHub account. Quality run `39927748107` and Native builds
run `39927748190` passed all three jobs for that exact head. No blocking review
or unresolved thread was present. The guarded squash merge is
`2596b662ecc9fde30d22d51b6000118c45d4cee6`, verified on remote and clean local main.
The PR timeline records review/merge evidence. The connected GitHub integration
could read PR state but returned 403 for comments; the authenticated CLI completed
the authorized review comment and guarded merge.

This increment starts from that main commit on `codex/phase-3-milestone-order`.
Forward migration 013, `20261023191045_milestone_order.sql`, enables the separate
atomic `task.milestone_order` command. Its unique canonical UUID list preserves
observed/predecessor bases, whole-list conflict candidates and exact dependencies
on task/child creation. Held child creates can hold an order without fabricating
canonical rows. Missing/expired/foreign/other-parent references require recovery.
Unrelated work continues through contiguous sequences.

Independent additions append deterministically by UUID in reference projection;
deletions filter visibility while canonical ordered IDs remain unchanged. Both
arrival orders preserve the same visible result. Parent restore preserves child
tombstones and never applies late order candidates. Private invoker helpers have
fixed search paths and restricted grants; the existing account lock includes
order, recovery, log, receipt and watermark writes. No table/public API grant,
local SQLite schema, production dependency or app behavior changed. All twelve
previously applied migrations remain unchanged.

The guarded start initially failed because Docker's Linux-engine pipe was absent.
`docker desktop start --detach`, then `python tool/local_backend.py --start`,
verified nine pinned services, eight healthchecks and loopback-only bindings.
Volumes and stopped backup containers were preserved. CLI 2.120.0 version and
`migration new`, `migration up`, `db dump` and `db advisors` help were checked.
No upgrade was made. Supabase changelog/security guidance and relevant PostgreSQL,
table-exposure and TLS notices were rechecked; no hosted resource was provisioned.

Pre-apply verification: the foundation harness compiled all thirteen migrations
and preserved watermark/history/due data in a rollback-only rehearsal. A separate
real-owner ordering/dependency/projection smoke test over retained child data
initially failed with `operator does not exist: boolean -> unknown`. Explicit
parentheses around both JSON containment operands fixed the candidate before
application. The smoke test then passed and verified exact retained-state rollback.
Local pre-apply schema/data dumps are `.tools/backend-before-milestone-order-schema.sql`
and `.tools/backend-before-milestone-order-data.sql`; these are not restore evidence.
`migration up --local --network-id dourstuff-local` applied only 013.
`migration list --local` matched all thirteen IDs; `db advisors --local --type all
--level warn --fail-on error` reported no issues.

The first formatting invocation formatted the file, then exited 1 because the
sandbox denied access to Dart's telemetry log. The authorized SDK/cache invocation
passed afterwards. Targeted `flutter test test/domain_test.dart
test/local_database_test.dart test/account_milestone_order_test.dart` passed
14 tests. Full local quality passed with pinned `.tools/flutter/bin`:
`flutter pub get --enforce-lockfile`, `dart run build_runner build`, generated-Dart
diff check, `dart format --output=none --set-exit-if-changed lib test tool`,
`flutter analyze` (no issues, 32.0 seconds), and `flutter test` (**113 tests**).
No generated Dart, SQLite snapshot or lockfile changed.

The initial regression session was unavailable after a later interruption; Docker
was then stopped. Guarded startup was repeated after `docker desktop start --detach`.
The existing services/ports remained intact, and synthetic Auth-user and injected
trigger counts were zero. The final milestone-command suite was rerun with a
retained local log: all 9 groups and 91 Dart-validated real replies passed.
The earlier eight regression suites had completed successfully; the strengthened
ordering suite subsequently passed all 10 groups and 156 real reply validations.
No interrupted process is counted
as a completed test merely because it wrote a wire-capture file.

Final backend evidence on migration 013:

- `python tool/test_backend_<suite>.py --supabase .tools/supabase/supabase.exe --wire-output .tools/backend-<suite>-order-regression-wire.json`
  for foundation (8 groups), apply (11), task_create (11), task_fields (5),
  task_due (7), task_delete (6), task_restore (8), milestone_create (9), and
  milestone_commands (9). The due command additionally used
  `--fixtures .tools/due-fixtures.json`, passing 785 cases across 342 zones.
- `python tool/test_backend_milestone_order.py --supabase .tools/supabase/supabase.exe --wire-output .tools/backend-milestone-order-wire.json`:
  **10 groups passed**, including shared SQL/Dart validity/projection cases,
  exact predecessor/dependency binding, held-before-equivalence, both reorder/
  add/delete arrival orders, a simultaneous three-device race, malformed commands,
  account/parent isolation and failure at the second log write of a batch.
  With the nine earlier suites, **84 integration groups passed**.
- `dart run tool/check_backend_wire.dart` for each output validated respectively
  10, 32, 136, 42, 75, 35, 57, 113, 91 and 156 replies: **747 real responses**.
- `python tool/test_backend_http.py`: all **3** HTTP/encoding tests passed.
  Synthetic account/Auth, milestone/deletion-ledger and injected-trigger counts
  returned to zero. Changed Markdown relative links and `git diff --check` passed.

The latest cost runbook also corrects historical 500-MB/read-only shorthand using
current official documentation: billing quota restrictions and disk-pressure
read-only mode are distinct. No paid service or hosted resource was added.
Local results precede the final documentation-only handoff update. Native CI
builds are still required on the final reviewed head and do not establish installed
Android/Windows acceptance.

### Next-session handoff — milestone ordering, 24 October 2026

PR #9 is merged and verified at `2596b66`. Current branch:
`codex/phase-3-milestone-order`, based on that commit. Ordering implementation,
fixtures, test harness and documentation pass the local checks above. Finish the
task PR's independent review and final-head Quality/Android/Windows CI before
guarded merge. Record the reviewed SHA, findings/disposition and actual merge in
the PR timeline; recheck that timeline before resuming this dated handoff.

Preserve all thirteen applied migrations and repaired volumes/stopped backups.
After this increment merges, use a fresh branch for tags/memberships and remaining
command semantics, resolving pinned client/server normalization before tag writes.
Native account projection/storage, secure GitHub PKCE, automatic two-client sync,
snapshot/retention/resolution, adoption/lifecycle and installed latency/recovery
acceptance remain unfinished.

The app stays guest-only; Phase 3.0 is complete, 3.1 partial and Phase 4 gated.
Before activation resolve valid 100,000-UTF-16-unit descriptions versus the 64-KiB
cap, JSONB NUL/raw-number and normalization parity, and historical/future timezone
parity. Never truncate or silently upload guest content. External prerequisites
remain exact GitHub OAuth Android/Windows redirects, verified secure session and
PKCE-verifier storage, a restricted development endpoint reachable by both
installed clients, and installed Android/Windows devices. No hosted project is
linked; loopback tests and native compilation do not establish device acceptance.
Keep accepted Phase 2 emulator entry closed and retained physical/native gates
open. No production deployment/migration, release or store publication occurred.

## Frozen tag-name normalization — 24 October 2026

PR #10 was refreshed at head `2f2bf924a9730c8968ce6a3e477810c8f615ed53` and base
`2596b662ecc9fde30d22d51b6000118c45d4cee6`. Its recorded independent review at
[comment 6377852545](https://github.com/ipar569/DoUrStuff/pull/10#issuecomment-6377852545)
had no actionable findings. Quality run `40047497996` and Native builds run
`40047497988` passed all three jobs for that head. No blocking submitted review,
unresolved thread or branch rule was present. The CLI guarded squash merge is
`eb128f0d2798db4c26a078737a69ab9941af848f`, confirmed on remote main and clean
local main. The connector merge call failed argument validation; the authenticated
CLI used `--match-head-commit` without bypassing protections.

This prerequisite increment starts from that merge on
`codex/phase-3-tag-normalization`. Migration 014,
`20261024083944_tag_name_normalization.sql`, freezes native Dart 3.13.5 casing,
trim and whitespace collapse, with no ambient SQL locale, NFC/NFKC or case folding.
It contains 1,023 lowercase mappings, 26 trim characters and 25 collapsing
whitespace characters. U+0085 trims at the ends but remains inside a name.
The new pure Dart helper is used for guest tag keys and account collision policy;
it preserves existing native behavior and does not rewrite any stored row.
Exact atomic `{name, normalized_name}` validation preserves proposed payloads,
uses the existing 80-UTF-16-unit name limit, and rejects unrepresentable NUL or
unpaired-surrogate account names without altering guest data. No server tag
command, UUID alias, membership redirect or client account write is enabled.

The first guarded stack check found Docker stopped. `docker desktop start --detach`
then `python tool/local_backend.py --start` verified the same nine pinned services,
eight healthchecks and loopback bindings. No volume or stopped backup was replaced.
CLI 2.120.0 and its migration/dump/advisor help were checked; no upgrade was made.
Official Supabase changelog/function security and PostgreSQL string-function
guidance were rechecked. No cloud resource or production migration was used.

Pre-apply: the real foundation suite rehearsed empty application schema and
retained watermark/history/due data through fourteen migrations, rolling back
to the existing state. The normalization candidate also passed in a rollback-only
transaction as the actual `dourstuff_rpc` role. Pre-apply dumps are
`.tools/backend-before-tag-normalization-schema.sql` and
`.tools/backend-before-tag-normalization-data.sql`; restore rehearsal is unverified.
`migration up --local --network-id dourstuff-local` applied only 014;
`migration list --local` matched all fourteen IDs and `db advisors --local --type
all --level warn --fail-on error` reported no issues. All thirteen prior migration
files remain unchanged.

Checks on the implementation working tree (before this documentation update):

- `dart run tool/export_tag_normalization.dart .tools/tag-normalization` with
  pinned native Dart exported **1,399 parity cases**: 272 chunks containing every
  one of the **1,112,063 PostgreSQL-representable Unicode scalars**, 104 whitespace
  boundary cases and 1,023 case-context strings.
- `python tool/test_backend_tag_normalization.py --candidate --fixtures .tools/tag-normalization/tag-normalization-parity.json`
  passed before application; the same command without `--candidate` passed after
  application. It also checks **23** shared/UTF-16-boundary name validations,
  **26** whitespace boundaries, null handling, fixed paths and restricted invoker
  grants. Native Dart tests independently check every scalar against the frozen
  data and preserve malformed guest strings.
- Targeted domain/SQLite/policy/normalization checks passed **23 tests**. A later
  retained-v1-tag fixture verifies original UUID and membership reuse plus
  whole-transaction rollback of a colliding rename.
- Pinned `flutter pub get --enforce-lockfile`, `dart run build_runner build` and
  generated-Dart diff passed. Initial analysis found three exporter lint issues
  (relative lib import, interpolation braces, print); these were fixed.
  `dart format --output=none --set-exit-if-changed lib test tool`, `flutter analyze`
  (no issues, 4.7 seconds), and full `flutter test` then passed (**117 tests**).
  No SQLite schema, generated database or lockfile changed.

Staged `git diff --check` reports one trailing blank line at EOF in the newly
generated, already locally applied migration 014. Its bytes are retained; this
is a whitespace warning, not a passing check or SQL/runtime failure.

Full regression on migration 014 passed **84 integration groups** using
`python tool/test_backend_<suite>.py --supabase .tools/supabase/supabase.exe
--wire-output .tools/backend-<suite>-normalization-wire.json` for foundation (8),
apply (11), task_create (11), task_fields (5), task_due (7), task_delete (6),
task_restore (8), milestone_create (9), milestone_commands (9), milestone_order (10).
The due suite additionally used `--fixtures .tools/due-fixtures.json` and passed
785 cases across 342 zones. Per-suite logs are retained beside those captures.
`dart run tool/check_backend_wire.dart` for each capture passed respectively
10/32/136/42/75/35/57/113/91/156 replies: **747 real response validations**.
`python tool/test_backend_http.py` passed all **3** helper tests. Synthetic
account/Auth-user and noninternal sync-trigger counts returned to zero.
All 49 changed-document relative links passed.

PR #11's initial independent review covered
`f259a928ce10a39717f405dabd894a6efbd5070f` against `eb128f0`, with no actionable
findings. It independently compared all 1,023 SQL/Dart mappings and confirmed
unchanged earlier migrations. This documentation-only evidence update still
requires refreshed exact-head review and final-head Quality/Android/Windows CI
before guarded merge; record final SHA/results/merge in the PR timeline.
Native compilation does not establish installed-device acceptance.

### Next-session handoff — tag normalization, 24 October 2026

Finish the normalization branch's refreshed independent review and
Quality/Android/Windows CI, then guarded merge and remote-main verification.
Record the reviewed SHA and actual merge in the PR timeline; inspect that timeline
before resuming this dated handoff. Preserve all fourteen applied migrations.
Next increment: server tag creation/edit/deletion, keeping normalized-name
collision candidates under distinct UUIDs with their immutable original bases;
then exact task/tag dependencies and versioned memberships. Never alias IDs or
silently redirect memberships. Saved views/preferences and remaining commands,
snapshot/retention/resolution, native account storage/auth and replication follow.

The app stays guest-only; Phase 3.0 complete, 3.1 partial, Phase 4 gated. Remaining
activation gaps include valid 100,000-UTF-16-unit descriptions versus the 64-KiB
operation cap, JSONB NUL/raw-number and remaining normalization/representation
parity, and historical/future timezone parity. Never truncate or silently upload
guest content. Exact GitHub OAuth Android/Windows redirects, verified secure
session/PKCE-verifier storage, a restricted endpoint reachable by both installed
clients and installed Android/Windows test devices are still external/native
prerequisites. No hosted project is linked. Retain accepted Phase 2 emulator entry
and outstanding physical/native, latency and recovery gates. No production
deployment/migration, release or store publication occurred.

## Server tag commands — 25 October 2026

PR #11 merged as `69e957214619a5b7e8bb7609399c6c735e9c6682`, verified on remote
main and fast-forwarded clean local main. Renewed independent review covered
`e5fd2e85149411eb8d756821f1e62458b40aa735` against `eb128f0` with no actionable
findings. Quality run `40079917945` and Native builds run `40079917934` passed
for that exact head. No blocking reviews/unresolved threads were present; merge
used the reviewed-head guard. Review and merge evidence are in the
[PR timeline](https://github.com/ipar569/DoUrStuff/pull/11). The connector lacks
repository write permission, so the authenticated CLI recorded evidence/merged.

This increment starts from that merge on `codex/phase-3-tag-commands`. Forward
migration 015, `20261025021609_tag_commands.sql`, enables server tag create,
rename and delete. Active normalized-name collisions retain original candidates
under their own UUIDs; neither canonical aliases nor membership redirects are
created. Name is atomic display/key data. Exact predecessors bind before
availability/equivalence, so successors of a conflicted create remain held even
without a canonical row. Unrelated sequences continue. Delete dominates visibility,
retaining content and immutable creation/deletion identities beyond receipt/log
expiry. A replacement UUID may reuse the name without reviving the old tag.
Memberships, tag restoration/purging and native account projection remain absent.

Private forced-RLS tag tables use owner-qualified keys; an active-name unique
index uses C collation and narrow column grants preserve identity. The existing
account lock covers canonical state, recovery, ledger, receipts, log and watermark.
No SQLite schema, provider dependency, new public RPC or client table grant changed.
All fourteen earlier applied migration files remain unchanged.

At resume Docker was stopped; `docker desktop start --detach` followed by
`python tool/local_backend.py --start` restored nine pinned services, eight
healthchecks and loopback-only bindings. Containers, volumes and stopped backups
were preserved. CLI 2.120.0/help and the official Supabase changelog were rechecked;
no upgrade/hosted resource was introduced. The earlier function-security and
PostgreSQL string-function review remains applicable; the partial-index/RLS
schema guidance was also read.

Before applying, `python tool/test_backend_foundation.py --supabase
.tools/supabase/supabase.exe --wire-output .tools/backend-foundation-tag-candidate-wire.json`
passed all eight groups, including empty application schema and retained-data
forward upgrades through fifteen migrations. `python tool/test_backend_tag_commands.py
--supabase .tools/supabase/supabase.exe --candidate` passed a real-owner
create/collision/held/delete batch and verified exact retained task/history/
receipt/watermark rollback. Local pre-apply schema/data dumps are
`.tools/backend-before-tag-commands-schema.sql` and
`.tools/backend-before-tag-commands-data.sql`; restore rehearsal is unverified.
`migration up --local --network-id dourstuff-local` applied only 015;
`migration list --local` matched all fifteen IDs and local advisors found no issues.

Implementation working-tree checks, before this documentation update:

- `python tool/test_backend_tag_commands.py --supabase .tools/supabase/supabase.exe --wire-output .tools/backend-tag-commands-wire.json`:
  initial 11 groups passed; the strengthened final **13 groups passed**, including
  shared atomic task/tag create/edit/delete, both collision orders, simultaneous
  creates/deletes/edits, original UUIDs/bases, held/expired chains, whole-name
  conflicts, real Unicode distinctions, malformed/semantic rejection, X/Y raw
  REST/RLS denial and a second-log-write rollback of rename/delete.
- `dart run tool/check_backend_wire.dart .tools/backend-tag-commands-wire.json`:
  **121 real replies passed** including name validation parity. Shared tag wire
  fixture round-trips through Dart with original name/existence predecessors.
- Targeted domain/SQLite/tag normalization/wire checks passed **16 tests**.
  Pinned `flutter pub get --enforce-lockfile`, `dart run build_runner build`,
  generated-Dart diff, `dart format --output=none --set-exit-if-changed lib test tool`,
  `flutter analyze` (no issues, 33.8 seconds), and full `flutter test` passed
  (**118 tests**). No lockfile/generated database/SQLite snapshot changed.

The ten prior backend suites are being rerun sequentially on migration 015,
followed by normalization parity and HTTP helpers; retained captures/logs use
`.tools/backend-<suite>-tag-regression-wire.json` and the corresponding `.log`.
Record final results, independent reviewed SHA, final-head CI and guarded merge
in this increment's PR timeline. Native compilation is not installed-device proof.

### Next-session handoff — tag commands, 25 October 2026

Inspect the task PR timeline and current Git/GitHub state first. Finish any
remaining regression/review/checks and merge only its reviewed head; confirm the
merge on remote main. If merged, create a fresh branch for task/tag membership
semantics with exact parent dependencies, independent add/remove bases and
visibility suppression by either parent's tombstone. Never redirect a membership
from a collided/deleted tag UUID to a same-name replacement. Saved views/preferences
and remaining commands follow. Preserve all fifteen applied migrations.

The app remains guest-only; Phase 3.0 complete, 3.1 partial and Phase 4 gated.
Keep the description UTF-16/64-KiB cap, JSONB NUL/raw-number/remaining representation
and historical/future timezone parity gates open. Never truncate or silently
upload guest content. Native account storage/projection, secure session and
PKCE-verifier storage, exact GitHub OAuth Android/Windows redirects, a restricted
endpoint reachable by both installed clients, and installed test devices remain
unverified prerequisites. Snapshots/retention/resolution, adoption/lifecycle,
automatic sync, latency and recovery acceptance remain unfinished. Retain accepted
Phase 2 emulator entry and outstanding physical/native gates. No production
migration/deployment, release or store publication occurred.

## Task/tag memberships — 25 October 2026

Refreshed clean `main` and `origin/main` matched `c50b106` (PR #13). PR #12's
[review/merge timeline](https://github.com/ipar569/DoUrStuff/pull/12) confirms
reviewed head `9c4428847c6c5ea46c26b5b07fa9ca8f8d5014f5`, no actionable independent
review findings, passing Quality/Android/Windows CI, and guarded squash merge
`259bd6b61d683e960ec956df4e7e693779397bcd`. Its final evidence was 118 Flutter tests,
97 backend groups and 868 real Dart response validations. This increment starts
from `c50b106` on `codex/phase-3-task-tag-memberships`.

Migration 016, `20261025080938_task_tag_memberships.sql`, adds `task.tag` through
the existing apply RPC. The boolean field is versioned per exact task/tag UUID
pair. Original absent/observed/predecessor bases and optional exact parent
existence dependencies remain immutable. Conflicted parents hold the entire
relationship while unrelated sequences advance. Additions need both live parents;
explicit removal can persist while a retained parent is hidden. Either tombstone
suppresses visibility without rewriting the pair revision, and task restore never
undoes an independent remove. Same-name replacement tags cannot redirect old pairs.

Owner-qualified foreign keys, forced RLS, restricted column grants and an
append-only accepted membership ledger preserve account/identity boundaries. The
account lock covers canonical changes, recovery, ledger, receipts, logs and device
watermarks atomically. No SQLite version, generated database, dependency, public
RPC or native account UI changed. All fifteen earlier migrations remain unchanged.
The shared Dart/SQL fixture, matching removal policy and real wire checker cover
the new command while account writes remain disabled.

The required guarded startup verified nine pinned running services, eight Docker
healthchecks and loopback bindings, preserving volumes and stopped backups. CLI
2.120.0/help and official Supabase changelog/function/RLS guidance were rechecked;
no upgrade or hosted resource was introduced. The initial sandboxed Git fetch
and CLI telemetry access failed; authorized scoped invocations succeeded. The
web reader could not render the Markdown changelog, and sandbox DNS initially
failed; an authorized read of the official source succeeded.

Pre-apply checks:

- `python tool/test_backend_foundation.py --supabase .tools/supabase/supabase.exe --wire-output .tools/backend-foundation-membership-candidate-wire.json`:
  all eight groups passed, including rollback-only empty application schema and
  retained-data forward upgrades through sixteen migrations.
- `python tool/test_backend_memberships.py --supabase .tools/supabase/supabase.exe --candidate`:
  real-owner exact dependencies/add/remove/re-add passed in a rollback-only
  transaction, preserving exact retained parent/history/receipt/watermark state.
- `db dump --local --schema public,sync_private` saved ignored schema and data-only
  dumps at `.tools/backend-before-memberships-{schema,data}.sql`; restoration is
  not rehearsed. `migration up --local --network-id dourstuff-local` applied only
  016; `migration list --local` matched all sixteen IDs; `db advisors --local
  --type all --level warn --fail-on error` reported no issues.

Implementation working-tree checks before the final documentation update:

- Pinned `.tools/flutter/bin` `flutter pub get --enforce-lockfile`, `dart run
  build_runner build`, generated-Dart diff, `dart format --output=none
  --set-exit-if-changed lib test tool`, `flutter analyze` (no issues, 40.2 seconds)
  and full `flutter test` passed: **121 tests**. Targeted domain/SQLite/schema/
  membership checks passed 16 tests; the additional matching parent-removal
  policy/fixture run passed 11 tests. No lockfile or schema snapshot changed.
- `python tool/test_backend_memberships.py --supabase .tools/supabase/supabase.exe
  --wire-output .tools/backend-memberships-wire.json`: initial **12 groups passed**.
  `dart run tool/check_backend_wire.dart .tools/backend-memberships-wire.json`
  validated **128 real replies**. An earlier checker invocation ran before the
  capture was finished and failed with a missing file; the completed capture
  subsequently passed. No incomplete capture is counted as passing evidence.
- Coverage includes opposite add/remove arrival orders and simultaneous races,
  independent pairs, exact parents, collided-tag held children, expired evidence,
  dependency-order validation, both tombstone/add orders, remove/restore,
  same-name replacement isolation, semantic/malformed rejections, X/Y raw
  REST/RLS denial and a second-log-write batch rollback. A strengthened thirteenth
  group additionally checks exact same-pair predecessor identity/value/expiry.

At the 25 October interruption, the eleven prior suites were being rerun
sequentially on migration 016. The completed results are recorded below. Captures
and logs use `.tools/backend-<suite>-membership-regression-wire.json` and matching
`.log` paths. Record final results, exact independent reviewed SHA, CI and guarded
merge in this task's PR timeline. Native CI builds remain required and are not
installed-device acceptance.

### Next-session handoff — memberships, 25 October 2026

Refresh Git/GitHub and the membership PR timeline before resuming; preserve newer
work. Finish any outstanding regression, independent review and final-head
Quality/Android/Windows CI. Merge only the reviewed head with the expected-head
guard, then verify the actual merge on remote main. Preserve all sixteen applied
migrations and repaired local volumes/backups. Once this increment is merged,
start a fresh branch for saved views/preferences: atomic query specification,
independent name edits, deletion and safe default-view reference/clearing with
exact bases, dependencies and account isolation. Remaining commands and
snapshot/retention/resolution precede native account integration.

The app stays guest-only; 3.0 complete, 3.1 partial, Phase 4 gated. Keep the
100,000-UTF-16-unit description/64-KiB operation cap, JSONB NUL/raw-number and
remaining representation parity, and historical/future timezone gates open.
Never truncate or silently upload guest data. Native account storage/projection,
secure session/PKCE storage, exact Android/Windows GitHub OAuth redirects,
restricted endpoint reachable by both installed clients, and installed devices
remain prerequisites. Automatic sync, snapshots/recovery/resolution, adoption/
lifecycle, latency and recovery acceptance are unfinished. Retain accepted
Phase 2 emulator entry and all outstanding physical/native gates. No production
deployment/migration, release or store publication was authorized or performed.

### Final local membership verification — 26 October 2026

The 25 October commit/push command did not execute: automatic approval review
hit a usage limit. On 26 October the same authorized workflow resumed; fetch
succeeded and `origin/main` remained `c50b106`, with only this task's staged
changes present and no membership PR yet. Docker was stopped. Starting the
installed Desktop runtime and then `python tool/local_backend.py --start`
verified the preserved pinned services and loopback bindings again.

All ten earlier suites completed on migration 016 before the interruption:
foundation 8, apply 11, task_create 11, task_fields 5, task_due 7, task_delete 6,
task_restore 8, milestone_create 9, milestone_commands 9 and milestone_order 10
(**84 groups**). Due checks included 785 cases across 342 zones. Their retained
captures passed `dart run tool/check_backend_wire.dart` individually:
10/32/136/42/75/35/57/113/91/156 replies (**747 real responses**).

The tag regression stopped at an obsolete assertion that `task.tag` was still
unsupported (`KeyError: 'code'`). The capability check now uses the still-disabled
`view.create` command. Its complete rerun passed all **13 groups**, with **121**
real Dart-validated replies. No applied migration changed to fix that test.
`python tool/test_backend_memberships.py --supabase .tools/supabase/supabase.exe
--wire-output .tools/backend-memberships-final-wire.json` then passed the
strengthened **13 groups**; Dart validated all **138** real replies. Final totals:
**110 backend integration groups and 1,006 real response validations**.

`python tool/test_backend_tag_normalization.py --fixtures
.tools/tag-normalization/tag-normalization-parity.json` passed 1,399 normalization
cases covering all 1,112,063 PostgreSQL-representable scalars plus context,
23 name cases, 26 whitespace boundaries and private helper grants. An earlier
invocation incorrectly supplied `--supabase`; argument parsing rejected it and
the corrected command above passed. `python tool/test_backend_http.py` passed
all three tests. Synthetic sync accounts, fixture Auth users and injected sync
triggers all returned to zero. The 121-test Flutter quality result above remains
applicable: subsequent implementation changes only updated Python regression
coverage and documentation. All fifteen prior migrations and 53 relative Markdown
links were verified; working/staged `git diff --check` passed.

Retained final logs: `.tools/backend-tag_commands-membership-regression-final.log`,
`.tools/backend-memberships-final.log` and
`.tools/backend-membership-normalization-final.log`. The original failed tag log
remains retained. These results precede the final documentation-only update.
Record exact-head independent review, final Quality/Android/Windows CI and actual
guarded merge in the task PR timeline, then refresh that timeline on resume.
The next implementation increment after merge remains saved views/preferences
as described in the handoff above; all activation/representation/external/native
gates and production/release boundaries remain unchanged.

## Saved views and preferences — 26 October 2026

Refreshed clean `main`/`origin/main` matched PR #14's verified merge
`87f8dc02575ba8a80b4100aec0e5abca51ed30d0`. Its
[review/merge timeline](https://github.com/ipar569/DoUrStuff/pull/14) confirms
independent review at `bd7388667a21bce2153ac93759a43a53aabf384c`, no actionable
findings, 121 Flutter tests, 110 backend groups, 1,006 real Dart-validated replies
and passing Quality/Android/Windows CI. This increment starts on fresh branch
`codex/phase-3-saved-views-preferences` from that merge.

Migration 017, `20261026071200_saved_views_preferences.sql`, implements
`view.create/edit/delete` and `preference.set` under the existing account lock.
Queries are complete canonical version-1 TaskQuery objects with atomic conflicts;
names merge independently. Same-name views can coexist. Deletion retains content
and immutable creation/deletion identity. A matching default is conditionally
cleared at the deletion revision with both records in one pull group; another
selected view is preserved. Default choices/explicit clears retain absent,
observed and exact predecessor bases. Optional exact view-create dependencies
hold conflicted children while unrelated sequences advance. Missing/deleted/
foreign references receive consumed rejections with immutable recovery candidates.

Private forced-RLS tables use owner-qualified keys, narrow column grants and
append-only deletion/preference ledgers. An implicit clear retains its source
deletion operation, never fabricates a preference predecessor. Entity, preference,
recovery, ledger, receipt, log and watermark writes commit together. No new public
RPC, API table grant, provider dependency, generated SQLite source or schema version
changed. The guest app/account-write guard is unchanged. All sixteen prior
migrations remain byte-for-byte unchanged.

`python tool/local_backend.py --start` verified nine pinned running services,
eight healthchecks and loopback-only bindings, preserving repaired containers,
volumes and stopped backups. CLI 2.120.0/help and the official Supabase changelog,
function-security and relevant breaking-change notices were rechecked. No upgrade
or hosted resource was introduced. Git fetch initially lacked sandbox access to
`.git`; its scoped authorized retry succeeded. The web reader could not render
the Markdown changelog/functions guide; official HTTPS reads succeeded.

Pre-apply checks:

- `python tool/test_backend_foundation.py --supabase .tools/supabase/supabase.exe
  --wire-output .tools/backend-foundation-views-candidate-wire.json` passed all
  **8 groups**, including empty application schema and retained-data forward
  upgrades. Its first attempt caught a candidate SQL syntax error; the transaction
  rolled back, the unapplied candidate was corrected and the complete rerun passed.
- `python tool/test_backend_saved_views.py --supabase .tools/supabase/supabase.exe
  --candidate` passed real-owner create/select/rename/delete in a rollback-only
  transaction and verified exact retained task/history/receipt/watermark state.
- `db dump --local --schema public,sync_private` saved ignored schema/data-only
  backups at `.tools/backend-before-saved-views-{schema,data}.sql`. Restoration
  is not rehearsed. Advisors found no issues. `migration up --local --network-id
  dourstuff-local` applied only 017 and `migration list --local` matched 17 IDs.

The first complete saved-view suite passed its first nine groups but exposed an
empty-name validator bug: PostgreSQL splits an empty string into one empty row,
which the UTF-16 length sum counted as one. Synthetic accounts were cleaned up.
Forward migration 018, `20261026072100_saved_view_empty_name.sql`, explicitly
requires nonempty text. Applied 017 was preserved. The full eight-group foundation
rehearsal passed through 018 before its local application; advisors again reported
no issues. No production migration or reset was performed.

Implementation working-tree verification before this documentation update:

- Targeted `flutter test test/domain_test.dart test/local_database_test.dart
  test/schema_test.dart test/account_saved_views_test.dart`: **17 passed**.
- Pinned `flutter pub get --enforce-lockfile`, `dart run build_runner build`,
  generated-Dart diff, `dart format --output=none --set-exit-if-changed lib test
  tool`, `flutter analyze` (**no issues**, 39.4 seconds) and full `flutter test
  --reporter expanded`: **124 passed**. `dart run drift_dev schema dump
  lib/data/local/database.dart drift_schemas/drift_schema_v1.json` and snapshot/
  lockfile diff passed. An earlier formatter completed but exited on denied
  telemetry-file access; the scoped full quality run above passed.
- Corrected `python tool/test_backend_saved_views.py --supabase
  .tools/supabase/supabase.exe --wire-output .tools/backend-saved-views-final-wire.json`
  passed **13 groups**. `dart run tool/check_backend_wire.dart
  .tools/backend-saved-views-final-wire.json` passed **150 real responses**.
  These include atomic queries, independent edits, held chains, both delete/edit
  and default/delete orders, simultaneous races, exact/expired dependencies,
  validation, RLS/REST isolation and injected batch rollback including default
  clearing. Two added groups strengthen partial-field/original-base checks and
  competing default choices; adversarial RLS insert/update coverage is strengthened.

All thirteen backend suites are being rerun sequentially on 018, followed by
normalization parity and HTTP helpers. Captures/logs use
`.tools/backend-<suite>-views-regression-wire.json` and matching `.log` paths.
Earlier unsupported-capability fixtures now use still-unsupported `view.restore`.
Record final totals, independent reviewed SHA, final-head CI and guarded merge
in this task's PR timeline. Native compilation is not installed-device proof.

### Next-session handoff — saved views/preferences, 26 October 2026

Refresh Git/GitHub and this task's PR timeline first; preserve newer work. Finish
any outstanding regression/review/checks and merge only the reviewed head with
the expected-head guard. Verify the merge on remote main. Preserve all eighteen
applied migrations and repaired local volumes/backups. Once merged, audit the
remaining Phase 2 command/representation gaps, then implement the earliest
unfinished server snapshot/retention/explicit-resolution increment under the
delivery plan before native account integration. Use AGENTS.md and the
sync-protocol, database-migrations, Supabase and finish-task skills.

The app stays guest-only; 3.0 complete, 3.1 partial, Phase 4 gated. The
100,000-UTF-16-unit description/64-KiB operation cap, JSONB NUL/raw-number/remaining
representation parity and historical/future timezone gates stay open. Never
truncate or silently upload guest content. Native account storage/projection,
secure session/PKCE storage, exact Android/Windows OAuth redirects, a restricted
endpoint reachable by both installed clients and installed-device tests remain
prerequisites. Automatic sync, snapshots/recovery/resolution, adoption/lifecycle,
latency and recovery acceptance remain unfinished. Retain accepted Phase 2
emulator entry and all physical/native gates. Production deployment/migrations,
release and store publication remain unauthorized and were not performed.

### Server snapshot increment — 27 October 2026

Refreshed Git/GitHub and PR #15's final timeline: reviewed head
`ce0c52dd43ec9341a76c995160b0f564300c40c4` merged at
`4ac3a9e029eb0ccb054ed72f327b08a6727de64b`, with independent review,
Quality/Android/Windows CI, 124 Flutter tests, 125 backend groups and 1,178
Dart-validated replies. Started `codex/phase-3-server-snapshots` from that clean
remote main. Preserve the final reviewed head/checks/merge in this task's PR
timeline; the evidence below describes the implementation checks before review.

The restart diagnosis found Windows IPv4 TCP exclusion **54227–54326** covering
all four configured local ports, with no listening process. Docker reported
WSAEACCES when binding 127.0.0.1:54321–54324. The initial non-administrator
WinNAT stop failed without changing the service. After explicit user approval,
an elevated script stopped WinNAT, invoked only
`python tool/local_backend.py --start`, and restored WinNAT in `finally`.
All nine existing containers recovered; eight healthchecks were healthy and
PostgREST was running. A subsequent guard check verified exact saved versus
actual loopback mappings. All original volumes/containers/stopped backups remain;
there was no reset/recreation or permanent Windows networking configuration
change. This repair may need diagnosis again if Windows reallocates exclusions.

The guard previously accepted an empty actual binding list because `all([])`
is true. It now compares normalized saved/actual mappings and rejects missing,
changed or public bindings. Docker start errors are shown, while inspect/status
output remains suppressed. Three portable regression tests are added to Quality
CI. A temporary automatic approval review usage-limit failure prevented one edit;
the user resumed and the normal reviewed tool path subsequently succeeded.

The [command/recovery audit](../architecture/account-recovery-audit.md) inventories
all 17 current v2 command handlers and their remaining boundaries. New forward
migration `20261026212133_consistent_snapshots.sql` (019) implements private,
forced-RLS immutable captures and two restricted fixed-search-path RPCs:
`sync_snapshot_begin` and `sync_snapshot_page`. The account lock freezes revision,
device watermarks, six shadow kinds including deletion identities, and original
unresolved recovery payloads. Pages are stable across later commits/receipt expiry;
24-hour tokens bind owner/epoch/page and live account identity. Per-page counts,
3 MiB content, three active captures and 64 MiB per capture bound storage/replies.
Same-revision/watermark begin retries reuse the token. Capacity and injected
failures roll back partial captures; only expired caller-owned snapshots are
cleaned up. No task/history/receipt/tombstone retention policy runs yet.

Before local apply, ignored schema/data backups were saved at
`.tools/backend-before-snapshots-{schema,data}.sql`. The eight-group foundation
fixture rebuilt all nineteen migrations inside a rollback-only transaction with
retained task/history/watermark data; the new snapshot harness's `--candidate`
mode proved a real owner's snapshot and exact retained-state rollback. Only 019
was applied using `supabase migration up --local --network-id dourstuff-local`.
`migration list --local` matched all 19 IDs and `db advisors --local --type all
--level warn --fail-on error` reported no issues. All eighteen earlier files are
unchanged. Official Supabase changelog/RLS guidance and pinned CLI help were
checked; no image, CLI, dependency or hosted resource was upgraded/provisioned.

Implementation verification:

- `python tool/test_backend_snapshots.py --supabase .tools/supabase/supabase.exe
  --wire-output .tools/backend-snapshots-wire.json`: **14 groups passed**.
  These cover empty snapshots/TTL, concurrent/lost begin replies, all six kinds,
  original conflict/held candidates, deletion IDs, receipt/log expiry, stable
  pages and pull continuation, same-revision new devices, late commits, 205-shadow
  and 205-candidate pagination, byte limits, X/Y/anonymous/raw REST/RLS isolation,
  malformed pages, revoked/deleted identities, expiry/quota cleanup, injected
  rollback, oversized records and aggregate 64 MiB pressure. Capacity pressure
  fixtures use privileged synthetic rows and are not command-validation evidence.
- `dart run tool/check_backend_wire.dart .tools/backend-snapshots-wire.json`:
  **84 real responses passed** production decoding/correlation, including
  snapshot manifests and pages with captured validation times.
- Pinned `flutter pub get --enforce-lockfile`, `dart run build_runner build`,
  generated-source diff, `dart format --output=none --set-exit-if-changed lib test
  tool`, `flutter analyze` (**no issues**, 37.1 seconds), full
  `flutter test --reporter expanded` (**124 passed**, including real SQLite/domain/
  schema tests), and schema-v1 dump/diff all passed. Generated Dart, schema and
  lockfile remain unchanged. Output is in `.tools/snapshots-quality.log`.
- `python tool/test_local_backend.py`: **3 passed**. The test is now in Quality CI.
  Existing backend regressions run sequentially on 019 with captures/logs at
  `.tools/backend-<suite>-snapshots-wire.json` and matching `.log` files. Final
  regression totals, normalization/HTTP checks and final-head CI are recorded in
  the PR timeline, along with the independent review and guarded merge.

Two test-harness failures were corrected: the late-writer probe initially
searched query text that psql had already replaced with `pg_sleep`; it now uses
the synthetic session's application name. After 019 was applied, the foundation
rehearsal also needed to drop both new public RPCs inside its rollback-only
transaction before recreating them. Neither failure changed applied migrations
or discarded retained data. Native builds are CI evidence only, not installed
Android/Windows or latency/recovery acceptance.

### Next-session handoff — snapshots, 27 October 2026

Refresh Git/GitHub and this task's final PR timeline; preserve newer work. Finish
any remaining review/check/merge steps on the same branch/PR before starting a
new increment. Use the reviewed-head guard and verify remote main. Preserve all
**19 applied migrations**, existing containers/volumes and stopped backups;
start only with `python tool/local_backend.py --start`. WinNAT is running after
the authorized repair; do not silently repeat machine-wide service changes.

Earliest unfinished representation increment: define a versioned status-history
download contract and extend codecs/fixtures plus server pull/snapshot transport
for retained events (including unknown legacy originals), with fixed-revision,
duplicate/page interruption, concurrent status and owner-isolation tests. Current
v2 shadows cannot reconstruct history. Then continue retention scheduling and
explicit conflict resolution before native account integration, following the
delivery plan and [audit](../architecture/account-recovery-audit.md). Preserve
original candidate bases and durable deletion/sequence identities throughout.

Follow AGENTS.md and sync-protocol, database-migrations, Supabase and finish-task.
Account writes remain disabled; SQLite remains v1. Representation parity,
history/full bootstrap, durable native staging, PKCE/secure storage/redirects,
reachable restricted endpoint, installed two-device behavior, latency/recovery
acceptance and Phase 4 remain open. Production deployment/migrations, releases
and store publication remain unauthorized.

### Versioned status-history transport — 28 October 2026

Refreshed Git/GitHub and PR #16's final timeline, confirming merge
`b885fda4d09ad9f48cbf2528d427d2e84e03a1df` with independent review, passing
Quality/Android/Windows CI, 124 Flutter tests, 139 backend groups and 1,262 real
response validations. Created `codex/phase-3-status-history-transport` from clean
remote main. A usage-limit failure in automatic approval review prevented the
initial implementation edit; it was retried through the normal approval path
after the user resumed on 28 October. No rejected action was bypassed.

On resume Docker Desktop was stopped. Starting the runtime and then invoking
only `python tool/local_backend.py --start` recovered all nine preserved services,
eight healthchecks and exact loopback bindings. No WinNAT change, container/volume
replacement, database reset or migration rewrite was needed in this increment.
Official Supabase changelog/RLS guidance and pinned CLI migration help were
checked. No CLI/image/dependency upgrade or hosted provisioning was performed.

Forward migration `20261027100646_status_history_transport.sql` (020) adds
explicit `history_version: 1` negotiation to the existing pull/snapshot RPCs.
Successful results echo that version and include history arrays. Legacy v2
requests/replies and existing captures keep their shapes. Capture version is
checked on reuse/read; old tokens cannot claim complete historical data. All
versions share the existing expiry/storage quotas. All nineteen prior migration
files remain unchanged. SQLite stays v1; generated source and lockfile are unchanged.

History records preserve owner-qualified operation/task identity, accepted
revision/status transition, historical fields, provenance and original operation
where known. Unknown original envelopes remain null. Trusted recording time is
serialized to canonical UTC milliseconds without modifying stored microseconds;
revision, not either timestamp, orders events. Pull joins retained events into
whole committed revision groups under the account lock. Snapshots freeze all
events through R with shadows/recovery and device watermarks. Byte/count bounds
include history; known/null originals survive receipt/log expiry. No-op/retried
status updates add no events; losing concurrent changes remain recovery.

Pre-apply verification saved ignored schema/data backups at
`.tools/backend-before-history-{schema,data}.sql`. The eight-group foundation
rehearsal rebuilt all twenty migrations in a rollback-only transaction while
preserving task/history/original-payload/watermark fixtures. The new harness's
`--candidate` mode additionally checked a real owner's known/unknown history and
exact preexisting legacy-capture/state rollback. Only 020 was applied with
`migration up --local --network-id dourstuff-local`. The subsequent local migration
list matched 20 IDs; `db advisors --local --type all --level warn --fail-on error`
reported no issues. These checks are not a backup-restoration rehearsal.

Implementation checks before independent review:

- `flutter test test/account_history_test.dart test/domain_test.dart
  test/local_database_test.dart test/schema_test.dart --reporter expanded`:
  **19 passed**. The new five-test shared golden suite checks version negotiation,
  strict legacy boundaries, known/null originals, defensive provenance copying,
  forged identity/value/revision/time rejection, duplicates, group/page bounds
  and expired/fixed-revision page correlation.
- Pinned locked pub get, build_runner, generated-Dart diff, format, analysis
  (**no issues**, 5.2 seconds), full Flutter tests (**129 passed**), schema-v1 dump
  and schema/lockfile diff all passed. An initial analyze run found two missing
  control-flow braces; they were fixed before the complete quality run above.
  Evidence: `.tools/history-quality.log`.
- `python tool/test_backend_history.py --supabase .tools/supabase/supabase.exe
  --wire-output .tools/backend-history-wire.json`: **11 groups passed**. Coverage
  includes shared event goldens, backwards provenance, stable known/unknown
  originals, legacy compatibility, token version binding, frozen pages and pull
  continuation, deleted-task history, no-op/retry/receipt expiry, late commits,
  competing status changes, 206-event pagination and interrupted reverse-page
  reads, large historical content byte limits, X/Y/anonymous/raw REST/RLS checks,
  revoked/deleted identities, expiry/shared quotas and injected page rollback.
- `dart run tool/check_backend_wire.dart .tools/backend-history-wire.json`:
  **90 real replies passed** production decoding/correlation. Existing fourteen
  suites run sequentially on 020 with captures/logs at
  `.tools/backend-<suite>-history-wire.json` and matching `.log` files. Final totals,
  normalization/helpers, reviewed head, final-head CI and guarded merge are in
  this task's PR timeline. Native compilation remains distinct from installed
  platform or two-device/latency/recovery acceptance.

### Next-session handoff — status history, 28 October 2026

Refresh Git/GitHub and this task's final PR timeline; preserve newer work. Finish
any remaining checks/review/guarded merge on this branch/PR before starting a
new increment. Preserve all **20 applied migrations**, existing containers,
volumes and stopped backups; start only with `python tool/local_backend.py --start`.

Next implement a bounded local server retention increment beginning with the
180-day change-log/detailed-receipt cutoff, under the account row lock. Prove
exact time boundaries, concurrent apply/pull/snapshot behavior, expired-cursor
bootstrap and missing-predecessor recovery. Preserve device high-water marks,
minimal deletion/operation identities, retained status events and unresolved
original candidates. Deleted-content/resolved-conflict policies and explicit
resolution/held-successor choices remain separate unfinished increments. Read
the updated protocol contract, recovery audit, delivery plan and backlog.

Follow AGENTS.md and sync-protocol, database-migrations, Supabase and finish-task.
Account writes stay disabled; no native staging/install or pending-work recovery
is claimed. Representation parity (description limits, JSONB NUL/raw numbers and
remaining timezone/value cases), external/native identity/configuration,
installed-device/latency/recovery acceptance and Phase 4 remain open. Production
deployment/migrations, releases and store publication remain unauthorized.

### Bounded log/receipt retention — 28 October 2026

Refreshed Git/GitHub and PR #17's final timeline, confirming merge
`e4492f707cbd531e01068f7168c048792249fda2` from independently reviewed head
`bef7ee02f54ccaf9ab9340bb96d7c76b8ff8e659`, with passing CI, 129 Flutter tests,
150 backend groups and 1,352 validated replies. Started the clean
`codex/phase-3-log-receipt-retention` branch from refreshed remote main.

Initial sandboxed Git/CLI/Docker commands failed on filesystem/pipe permissions;
the normal authorized escalation succeeded. Only `python tool/local_backend.py
--start` started/verified the existing stack: nine services, eight healthchecks,
exact loopback bindings. No runtime/service repair, replacement, reset or volume
deletion occurred. The official Supabase changelog/RLS guidance and PostgreSQL 17
SHA-256 documentation were checked, along with pinned CLI 2.120.0 help. The web
tool could not render the Markdown docs; official HTML pages were used. No tool,
image, dependency or hosted resource was upgraded/provisioned.

Forward migration `20261028062241_log_receipt_retention.sql` (021) adds:

- Private, forced-RLS compact operation identities (owner/device/sequence/ID
  plus SHA-256 of accepted JSONB), backfilled from available receipts and written
  atomically with future receipts. Existing v2 apply checks these before any batch
  entry consumes a sequence. All existing content-specific identity checks stay.
- An operator-only invoker pruning function with no API role execution grant.
  It locks one account, samples trusted time after the lock, expires records at
  age **4320 elapsed hours or greater**, and removes only a contiguous expired
  log prefix while atomically advancing `retained_after`. Receipt deletion is
  separately bounded and requires matching durable identity proof. Defaults are
  200 logs/receipts per call; maximum 1,000 each. Legacy nonmonotonic timestamps
  or missing revisions cannot cause skipped logs or conceal corruption.
- A guarded local runner, `tool/run_backend_retention.py --owner <local-owner-uuid>
  --batch-size 200 --batches 1`, with one transaction per batch, 2-second lock and
  10-second statement timeouts and a maximum 100 batches per invocation. It has
  no remote endpoint/startup option and installs no schedule.

Canonical content, all deletion/restore/mutation ledgers, watermarks, status
history, unresolved original candidates and frozen captures remain unchanged.
Compact identities cannot substitute for accepted predecessor/parent revisions;
expired evidence requires recovery and held chains stay held. Wire shapes and
history negotiation stay compatible; `already_processed`, `cursorExpired` and
`payloadMismatch` use the existing v2 contract. SQLite stays v1 and native account
writes stay disabled. Already-missing old receipts cannot be reconstructed.

Before local apply, schema/data dumps were saved at ignored
`.tools/backend-before-retention-{schema,data}.sql`. The real-owner candidate
backfill/capture rollback and eight-group foundation rehearsal through all 21
migrations passed. Only 021 was applied using `migration up --local --network-id
dourstuff-local`; `migration list --local` matched all 21 IDs. Advisors before
and after apply (`db advisors --local --type all --level warn --fail-on error`)
reported no issues. All twenty earlier migrations are unchanged. These checks
are retained-data/transaction evidence, not backup-restoration acceptance.

Implementation verification before independent review:

- `python tool/test_backend_retention.py --supabase .tools/supabase/supabase.exe
  --wire-output .tools/backend-retention-retention-wire.json`: **16 groups passed**.
  Exact minus/equal/plus-microsecond boundaries in three timezones, bounded and
  repeated passes, legacy timestamp inversion/gaps, cursor bootstrap, immutable
  captures, every populated identity/content ledger, expired field/parent evidence,
  held/unrelated progress, identity reuse, whole-batch preflight, concurrent
  apply/pull/snapshot/pruners in both orders, expiry during lock wait, raw REST/RLS/
  grant isolation, injected apply/prune rollback and local runner commits passed.
- `dart run tool/check_backend_wire.dart .tools/backend-retention-retention-wire.json`:
  **65 real replies passed** production decoding/correlation. Failure codes are
  asserted by the backend suite. A boundary fixture initially omitted a separator
  after `pg_get_functiondef`; that rollback-only test was fixed before this run.
- Pinned `flutter pub get --enforce-lockfile`, `dart run build_runner build`,
  generated-source diff, `dart format --output=none --set-exit-if-changed lib test
  tool`, `flutter analyze` (**no issues**, 31.6 seconds), full `flutter test
  --reporter expanded` (**129 passed**, including real SQLite/domain/schema tests),
  schema-v1 dump and schema/lockfile diff all passed. Evidence:
  `.tools/retention-quality.log`. No generated source/schema/lockfile changed.
- `python tool/test_backend_http.py` and `python tool/test_local_backend.py`:
  **3 tests each passed**. Existing fifteen backend suites plus the retention
  suite run sequentially on 021, followed by normalization parity. Captures and
  logs are `.tools/backend-<suite>-retention-wire.json` and matching `.log` files;
  aggregate output is `.tools/backend-retention-regressions.log`. Final totals,
  independent reviewed SHA, final-head CI and guarded merge belong in this PR's
  timeline. Native builds are CI evidence, not installed-device acceptance.

### Next-session handoff — bounded retention, 28 October 2026

Independent review of initial head `54c618c010d477edd0befacdceac601c356b25cd`
identified overly strong rollback wording in the local runner after a failed
Docker/psql transport. The runner now reports an unconfirmed current-batch outcome
(COMMIT may have succeeded), preserves earlier confirmed results and recommends
safe repetition. `python tool/test_retention_runner.py` adds two portable lost-
acknowledgement/timeout regressions to Quality CI. No applied migration changes.
Record final review/check results for the updated head in PR #18's timeline.

Refresh Git/GitHub and this task's PR timeline first; preserve newer work. Finish
any outstanding regression/review/check/guarded-merge steps on this branch/PR
before starting a new increment. Verify the merged commit on remote main. Keep
all **21 applied migrations**, containers, volumes and stopped backups; start
only with `python tool/local_backend.py --start`. Never rewrite applied migrations.

Next in the Phase 3 delivery plan: audit and implement bounded 30-day deleted-
content cleanup. Separate minimal durable identities from purgeable shadow/ledger
payloads; retain status history and unresolved originals, keep restore fail-closed
after expiry, and explicitly handle snapshot revision/reuse when representation
changes. Follow with version-checked explicit resolution/held-successor choices
and 90-day resolved-candidate cleanup. Automatic scheduling, capacity and lock-
duration measurements remain open. Use the [recovery audit](../architecture/account-recovery-audit.md),
protocol contract, backlog and delivery plan.

Follow AGENTS.md and sync-protocol, database-migrations, Supabase and finish-task.
Account writes remain disabled; no native staging/install or pending-work
recovery is claimed. Description/JSONB NUL/raw-number/timezone representation
gaps, native PKCE/secure storage/redirects, a restricted reachable endpoint,
installed two-device/latency/recovery acceptance and Phase 4 remain open.
Production deployment/migrations, releases and store publication remain unauthorized.

### Deleted-content cleanup candidate — 29 October 2026

Refreshed Git/GitHub and PR #18's final timeline: merge
`b0b7f130109b3126158b587abc148d43b61027fc` is unchanged on remote main, with
independently reviewed head `be5d9d74f97800f23f7459f402a993d83c2952f9` and the
previously recorded 129 Flutter tests, 166 backend groups and 1,417 validated
replies. Began clean branch `codex/phase-3-deleted-content-retention`.

Candidate migration `20261029002956_deleted_content_retention.sql` (022) adds
bounded operator-only 720-hour canonical/ledger compaction. Each call changes
at most 200 shadows and 200 payload rows by default (maximum 1,000 each), under
one account lock. Permanent entity/deletion/operation identities, history and
unresolved originals remain. Each changed shadow receives a new log revision;
frozen captures remain readable and pull continuation carries the compact state.
Inherited milestone visibility preserves its own existence and parent. Nullable
ledger originals require matching compact identity proof before removal. The
local runner requires explicit `--policy deleted-content` and keeps uncertain
commit-acknowledgement reporting, separate transactions and timeout bounds.

This is not account erasure: existing logs/receipts, retained historical content
and frozen captures retain their independent policies. SQLite stays v1, no
native account guard changes, no dependency upgrades or scheduling. The official
Supabase changelog and database-function guidance, pinned CLI 2.120.0 query/pull
help and applicable skills were read. This is a forward SQL candidate preserving
all 21 earlier migration files; no schema diff/startup that creates replacement
containers was run.

Checks completed:

- Pinned `flutter pub get --enforce-lockfile`, `dart run build_runner build`,
  `dart format --output=none --set-exit-if-changed lib test tool` (49 files,
  no changes), `flutter analyze` (no issues, 33.9 seconds),
  `flutter test --reporter expanded` (**129 passed**),
  `dart run drift_dev schema dump lib/data/local/database.dart drift_schemas/drift_schema_v1.json`
  and generated Dart/schema/lockfile diff all passed. Log:
  `.tools/deleted-content-quality.log`.
- `python tool/test_retention_runner.py`: **3 passed**; default log policy and
  lost-ack/timeout behavior retained, explicit content-policy selection/empty
  pass verified. `python tool/test_local_backend.py`: **3 passed**.
  `python tool/test_backend_http.py`: **3 passed** after approved escalation.
  Initial sandbox attempts blocked Flutter/CLI telemetry and loopback sockets;
  the successful runs used ordinary authorized escalation.
- `python -m py_compile tool/test_backend_deleted_content.py tool/run_backend_retention.py`
  and `git diff --check` passed. Compilation is not PostgreSQL execution evidence.

Blocked backend checks: `python tool/local_backend.py --start` failed before any
container operation because Docker's Linux-engine pipe
`//./pipe/dockerDesktopLinuxEngine` does not exist. Elevated `docker version`
confirmed the same missing daemon, not a port-binding failure. The user was
asked to start Docker Desktop. No service repair, container/volume replacement,
reset, migration application or backend data change occurred. New real backend
suite, rollback candidate/foundation rehearsals, pre-apply backups, advisors,
22-ID migration comparison and all regression/wire checks remain unrun.

### Next-session handoff — deleted-content candidate

Refresh Git/GitHub and this task's PR timeline; preserve newer work. Reuse
`codex/phase-3-deleted-content-retention` and its PR. Finish this candidate before
starting another increment. Once Docker Desktop's engine is available, start
only with `python tool/local_backend.py --start`; preserve all 21 applied
migrations, containers, volumes and stopped backups. Save local pre-022 dumps,
run the rollback-only content candidate and foundation migration rehearsal,
address failures before applying the new forward migration, and never rewrite
an applied migration. Run advisors, confirm migration IDs, all seventeen real
backend suites sequentially, production Dart wire decoding and normalization
parity. Complete independent review, applicable CI and guarded merge only after
these required checks pass. Update this handoff and PR with actual evidence.

Follow AGENTS.md and sync-protocol, database-migrations, Supabase and finish-task.
Account writes remain disabled. All representation, external/native identity,
staging/install, two-device/latency/recovery acceptance and Phase 4 gates remain
open. Production deployment/migrations, releases and distribution remain
unauthorized. After this increment, the next planned work is version-checked
explicit resolution/held-successor choices, then 90-day resolved cleanup;
automatic scheduling and capacity/lock measurements remain open.

PR #19 is open as a draft. Independent review of initial head
`dac54176599dcf5450cd2191a033c706d5d207f8` found one P2 test assertion: a valid
create against a deleted tag UUID returns a recoverable conflict, not a rejection.
The assertion now checks conflict, unchanged tombstone and retained original.
Additional pending backend coverage exercises 205 deleted entities across
multiple snapshot/pull pages and payload-only capture reuse. The un-applied
candidate filename was generated with pinned `supabase migration new
 deleted_content_retention`; SQL content is unchanged and all 21 applied files
remain untouched. Review found no other concrete SQL/identity/restore/snapshot
or authorization defect by inspection; this does not replace backend execution.
The updated head requires re-review. GitHub connector PR creation returned 403;
the authorized authenticated CLI successfully created draft PR #19 instead.

### Deleted-content backend verification — 29 October 2026

The user started Docker Desktop, resolving the missing-engine blocker above.
Only `python tool/local_backend.py --start` started/verified the existing stack:
nine pinned services, eight healthy checks and exact loopback bindings. All
containers, volumes and stopped backups remain; no runtime repair was needed.
Saved local pre-022 schema/data dumps at ignored
`.tools/backend-before-deleted-content-{schema,data}.sql` using `pg_dump` in the
existing DB container. Candidate cleanup/retained-data rollback passed, as did
the eight-group foundation rehearsal including all 22 migrations. This does not
constitute a backup-restoration rehearsal.

Pinned `db advisors --local --type all --level warn --fail-on error` passed before
and after `migration up --local --network-id dourstuff-local`, which applied only
`20261029002956_deleted_content_retention.sql`. `migration list --local` matched
all **22 IDs**. All 21 earlier migration files remain unchanged. No remote or
production target was used. Never edit 022 now that it is applied.

`python tool/test_backend_deleted_content.py --supabase .tools/supabase/supabase.exe
--wire-output .tools/backend-deleted-content-wire.json`: **12 integration groups
passed**. Exact microsecond/DST cutoff, pre/post-expiry restore and backward-clock
fail-closed behavior, fixed old/new captures and continuation, 205-entity multiple
pages/batches, payload-only reuse, all ledger kinds and inherited child visibility,
legacy identity proof/reuse, corruption and injected rollback, both lock orders,
expiry during a reader lock, private/RLS/REST boundaries and the local runner passed.
`dart run tool/check_backend_wire.dart .tools/backend-deleted-content-wire.json`:
**87 real replies passed** production decoding/correlation. Logs/captures are
ignored `.tools/backend-deleted-content*`. No SQL changes were needed after apply.

All sixteen previous backend suites are running sequentially on 022, followed
by normalization parity; logs/captures are `.tools/backend-<suite>-content*` and
aggregate `.tools/backend-content-regressions.log`. Report final totals in PR #19.
Current code head `59a84c7fc33721e5161fc60924421003aa007342` passed hosted Quality,
Android and Windows checks. These native builds do not close installed acceptance.

The initial independent review's P2 is fixed, but re-review could not run: the
review agent reported a usage limit. Updated-head independent review remains a
required merge gate. Do not substitute passing tests or the earlier review for
that review. Final docs/head/check/review results belong in PR #19's timeline.

Updated continuation: refresh Git/GitHub and preserve newer work; reuse PR #19
and `codex/phase-3-deleted-content-retention`. Preserve all **22 applied migrations**
and the existing stack; use only the guarded starter if needed. Complete any
remaining sequential regressions/normalization, obtain final independent review
when available, check final-head CI and merge with expected-head protection.
Do not rerun candidate mode or reapply/rewrite 022. Keep account writes disabled,
all representation/external/native/Phase 4 gates open, and production/release
execution unauthorized. Next planned increment after this PR is explicit
version-checked resolution and held-successor choices, then 90-day resolved cleanup.
