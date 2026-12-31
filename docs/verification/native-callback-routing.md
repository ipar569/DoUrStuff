# Repeat the development callback routing checks

## Maintained development receiver

From the repository root run `python development/callback_receiver/prepare.py receiver-test`.
Choose an unused directory name for each staging run. The script copies the
tracked platform runners and current credential implementation to
`.tools/receiver-test`, applies the development receiver sources, and uses
the root Dart package through a path dependency. In the staged directory run
`flutter pub get --enforce-lockfile` with the pinned SDK. Build Windows with
`flutter build windows --debug --no-pub` and Android with
`flutter build apk --debug --no-pub --target-platform android-x64` for the
x86_64 emulator. Android builds require JDK 21 on the verified host.

The receiver uses the loopback Auth origin and the existing development
redirect below. Put **only the local public client key** in a file named
`public-client-key` in the fixture directory. On Windows this directory
is `development-callback` next to the staged executable. Follow the per-user
registration and restoration procedure below, pointing the scheme at that
exact executable. For the separate automated startup and failed-forward
check, run `python ../../development/callback_receiver/test_windows_routing.py`
from a freshly built staging directory before creating its fixture. This
check uses an unused placeholder key and needs no registration.

On a disposable unlocked API 28+ Android emulator, enroll a secure screen
lock, install the debug APK, and select the emulator explicitly for every
ADB command. Use `adb -s SERIAL reverse tcp:54321 tcp:54321` to reach the
host's loopback service from both Chrome and the receiver. Under
`run-as app.dourstuff.callbackprobe` create `files/development-callback`
and supply the key file there. Start the app, tap **Start a new sign-in**,
complete GitHub sign-in in the synthetic account's browser, and allow the
browser to open the receiver. Each press prepares a fresh protected verifier.
A cold callback uses the pending verifier already in the journal.

For a repeat run, record the starting event count and PID before pressing
the button. Leave the receiver open until you check the result. A new press
creates a new pending attempt even after a successful sign-out. On Windows,
close the test window before restoring the original scheme registration.
If a fresh attempt was left pending, let its ten-minute deadline pass and
reopen the same fixture to exercise expiry. Check the journal again.

Read the fixture's `events` file. A successful warm exchange has one
`Receiver started`, then `Committed exact=true replay=ignored` and
`Local sign-out=true` in the original PID. Verify the final journal state
with a read-only SQLite query that returns only the phase and null checks:

```sql
SELECT phase, generation IS NULL, owner IS NULL, secret IS NULL
FROM auth_slot WHERE singleton=1;
```

Expect `guest,1,1,1`. Keep the raw redirect, OAuth code, launch URL and
credentials out of diagnostics. Remove the run's reverse mapping when
finished. The receiver uses only its dedicated sign-in journal.

## Main app with development sign-in

The app itself now routes the same redirect in a debug build with
the three sync values
([development sign-in](../architecture/phase-3-sync.md#development-sign-in)).
Uninstall the receiver package first, or Android offers a chooser for the
scheme. On an emulator against the local stack,
`python tool/run_development_sign_in.py start --device SERIAL` builds,
installs and launches it; after **Sign in** and **Continue with GitHub**,
`complete <session>` stands in for the GitHub page with a magic link for
the same PKCE challenge (`--replay SECONDS` delivers the callback again),
and `stop <session>` deletes the synthetic users. Android needs a screen
lock for the credential store. On Windows register the scheme for the
app's executable as below; a callback launch then goes to the open window.

## Historical disposable probe

Use a disposable checkout of the revision named in the [Phase 3 handoff](phase-3.md).
The procedure uses the existing DoUrStuff native runners, the pinned Flutter SDK,
and an alternate entry point. The Windows browser exchange uses the synthetic
GitHub account, the loopback Supabase stack and its public client key. Keep the
provider secret in the local Auth service. Keep callback URIs, codes, launch
URLs and credentials out of console output and verification records.

## Build the receivers

1. In the disposable copy, add `app_links: 7.2.2` to the existing Flutter
   dependencies. Run `flutter pub get` and retain the scratch lockfile. The
   application lockfile and distributed entry point are independent of this build.
2. On Windows include `<app_links/app_links_plugin_c_api.h>` in
   `windows/runner/main.cpp`. Put the following at the beginning of `wWinMain`,
   before COM and Flutter initialization. The primary keeps the handle for
   its process lifetime. A secondary that cannot deliver exits with a failure.

   ```cpp
   HANDLE gate = CreateMutexW(nullptr, FALSE, L"Local\\DoUrStuff.CallbackProbe.1");
   if (!gate) return EXIT_FAILURE;
   if (GetLastError() == ERROR_ALREADY_EXISTS) {
     return SendAppLinkToInstance() ? EXIT_SUCCESS : EXIT_FAILURE;
   }
   ```

3. On Android give the scratch app the distinct application ID
   `app.dourstuff.callbackprobe`. Keep the Kotlin namespace and the existing
   `singleTop` MainActivity. Inside that activity add the following alongside
   its existing launcher filter.

   ```xml
   <meta-data android:name="flutter_deeplinking_enabled" android:value="false" />
   <intent-filter>
       <action android:name="android.intent.action.VIEW" />
       <category android:name="android.intent.category.DEFAULT" />
       <category android:name="android.intent.category.BROWSABLE" />
       <data android:scheme="app.dourstuff.probe" android:host="auth" android:path="/callback" />
   </intent-filter>
   ```

4. Save the Dart entry point below as `lib/callback_delivery_probe.dart`. Build
   with `flutter build windows --debug --no-pub -t lib/callback_delivery_probe.dart`
   and `flutter build apk --debug --no-pub --target-platform android-x64 -t lib/callback_delivery_probe.dart`.
   Use JDK 21 for Android. Install the APK on disposable x86_64 userdata.

## Exercise the receivers

Use a fresh `route-fixture` directory next to the Windows probe executable
or under the Android probe's private `files/` directory. For each routing
check write a fresh synthetic URI, without a trailing newline, to `expected`
in that directory. Use `app.dourstuff.probe://auth/callback?attempt=<fresh-uuid>&code=synthetic%2froute%2Bonly`.
The comparison includes the original case of the escapes. The event file
records only PIDs, counts through appended events, and outcomes.

- **Windows.** Check the effective `HKEY_CLASSES_ROOT\app.dourstuff.probe`
  registration and its per-user counterpart under
  `HKEY_CURRENT_USER\Software\Classes`. If both are absent, create the
  per-user scheme key with a default string of `URL:DoUrStuff local callback probe`,
  an empty `REG_SZ` named `URL Protocol`, and the default string of
  `shell\open\command` set to `"<absolute probe executable>" "%1"`.
  For an existing per-user probe, save its open command and replace it only
  after confirming its exact executable and argument template. Stop on a
  partial registration, a different owner or an overriding user association.
  On cleanup, compare the installed values before restoring the saved
  command. If the scheme was absent, remove only the values and empty keys
  created by this run. Use the Windows shell to open the first URI with
  the app stopped, then open the second URI with the first receiver running.
  Start the same executable directly with a third URI and wait for that
  process to exit. Require exit 0, one `engine` event, a single original PID
  and one `route exact=true` event per invocation.
- **Windows failure controls.** In a separate test instance namespace, hold
  the named mutex without starting a receiving window. A callback launch
  should exit 1 with no Dart entry. Release the mutex. Start the provider
  fixture described below and forward a synthetic callback with
  `attempt=%FF&error=access_denied`. Require `exact=false result=ignored`.
  Follow it with a denial for the original pending attempt and require
  `exact=true result=reauthenticate` in the same engine.
- **Android.** After force-stop, verify that `pidof app.dourstuff.callbackprobe`
  is empty. Send `am start -W -a android.intent.action.VIEW -c android.intent.category.BROWSABLE -d '<uri>'`
  in the device shell, with the URI quoted there to preserve the ampersand.
  Repeat while the first PID is alive. Use an implicit intent without a
  package or component. Require successful resolution, the same PID and
  exactly two raw-string matches in the single Dart engine.
- **Warm Windows Auth.** In a new Windows probe process, enable provider mode
  by placing an empty `provider` file and the local public client key in
  `public-client-key` in the fixture before launch. The probe stores a new
  browser URL only after the pending verifier commits. Open that URL in a
  browser signed in to the synthetic account and allow the callback to open
  the already-running receiver. For the denial control, use the state from
  the local authorize redirect to return a simulated `access_denied` to the
  loopback GoTrue callback. Deliver its complete redirect with the Windows
  shell. Use a fresh attempt for each control. Check the outcome in the
  primary's event file.

## Probe entry point

```dart
import 'dart:io';

import 'package:app_links/app_links.dart';
import 'package:dourstuff/data/auth/supabase_sign_in.dart';
import 'package:dourstuff/data/auth/native_credential_protection.dart';
import 'package:dourstuff/data/local/sign_in_coordinator.dart';
import 'package:dourstuff/domain/sign_in.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

bool matchesAttempt(String raw, String? pending) {
  if (pending == null || raw.length > 8192) return false;
  try {
    final values = Uri.tryParse(raw)?.queryParametersAll['attempt'];
    return values != null && values.length == 1 && values.single == pending;
  } on FormatException {
    return false;
  } on ArgumentError {
    return false;
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SizedBox.shrink());
  final dir = Platform.isWindows
      ? Directory.fromUri(
          File(Platform.resolvedExecutable).parent.uri
              .resolve('route-fixture/'),
        )
      : Directory.fromUri(
          (await getApplicationSupportDirectory()).uri.resolve(
            'route-fixture/',
          ),
        );
  await dir.create(recursive: true);
  File file(String name) => File.fromUri(dir.uri.resolve(name));
  final events = file('events');
  void mark(String event) => events.writeAsStringSync(
    '$pid $event\n',
    mode: FileMode.append,
    flush: true,
  );
  mark('engine');
  SignInCoordinator? auth;
  if (Platform.isWindows && file('provider').existsSync()) {
    auth = SignInCoordinator.open(
      dir,
      SupabaseSignIn(
        Uri.parse('http://127.0.0.1:54321'),
        file('public-client-key').readAsStringSync().trim(),
      ),
      const NativeCredentialProtection(),
      Uri.parse('app.dourstuff.probe://auth/callback'),
    );
    final launch = await auth.begin(SignInMethod.github);
    if (launch == null) {
      mark('prepare failed');
      return;
    }
    file('launch').writeAsStringSync(launch.browserUrl.toString(), flush: true);
  }
  mark('ready');
  await for (final raw in AppLinks().stringLinkStream) {
    if (auth == null) {
      mark('route exact=${raw == file('expected').readAsStringSync()}');
    } else {
      final exact = matchesAttempt(raw, auth.pendingGeneration);
      final result = await auth.callback(raw);
      mark('provider exact=$exact result=${result.name}');
      if (result == SignInResult.committed) {
        final replay = await auth.callback(raw);
        final cleared = auth.signOut(auth.retainedSession!.generation);
        mark('replay=${replay.name} cleared=$cleared');
      }
    }
  }
}
```
