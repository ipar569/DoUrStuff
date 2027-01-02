# Builds, signing and releases

| Output | Made by | Meaning |
| --- | --- | --- |
| Debug APK | CI, `flutter build apk --debug` | Developer build with the debug key |
| Unsigned release APK, unpackaged Windows ZIP | A `v*` tag's workflow | Review files. The APK cannot be installed |
| Signed APK and MSIX, Windows ZIP, public certificate | `tool/build_release.py`, on the owner's PC | The files that are installed, tested and, when authorized, published |
| AAB, store packages | Not made | Store distribution is a separate decision |

CI holds no signing key and no store or production secret. It signs only with
throwaway keys, to check that signing works and that a missing or wrong key
stops the build. There is no debug-key fallback anywhere.

## One-time setup: the signing keys

The owner does this; no agent or script creates, sees or stores a password.
Android and Windows accept an update only from the same key, and only for the
same application ID (`app.dourstuff.dourstuff`) and package name and publisher
(`App.DoUrStuff.DoUrStuff`, `CN=DoUrStuff`). Losing a key means users must
remove the app and install it again. Keep a copy of both keys and their
passwords outside this PC.

**Android.** Create a keystore outside the repository. `keytool` asks for the
password; use the same one for the key.

```powershell
keytool -genkeypair -v -keystore "$HOME\dourstuff-release.jks" -alias dourstuff -keyalg RSA -keysize 4096 -validity 10000 -dname "CN=DoUrStuff"
```

Then write `android/key.properties`, which Git ignores, with forward slashes
in the path:

```
storeFile=C:/Users/<you>/dourstuff-release.jks
storePassword=<password>
keyAlias=dourstuff
keyPassword=<password>
```

**Windows.** Create a certificate in your own certificate store and note the
thumbprint it prints:

```powershell
New-SelfSignedCertificate -Type CodeSigningCert -Subject "CN=DoUrStuff" -CertStoreLocation Cert:\CurrentUser\My -NotAfter (Get-Date).AddYears(10)
```

Back it up from `certmgr.msc` (Personal, Certificates, DoUrStuff, Export,
with the private key). Windows installs the package only when it trusts the
certificate. On each PC, from an administrator PowerShell, with the exported
certificate **without** its private key:

```powershell
Import-Certificate -FilePath .\dourstuff.cer -CertStoreLocation Cert:\LocalMachine\TrustedPeople
```

That makes the PC trust anything signed with this key, so keep the key safe
and remove the certificate when the app is gone.

## Building

1. Set the version in `pubspec.yaml` and its `CHANGELOG.md` entry. Raise the
   number after `+` for every build that is installed: Android and Windows
   refuse an older one, and the MSIX version is `MAJOR.MINOR.PATCH.BUILD`.
   Then run `flutter pub get` in `development/callback_receiver` and commit
   its lockfile, which names the app's version.
2. Put the backend's public values in `config/local.json`
   ([setup](setup.md#sync-backend-values)), or build with `--guest-only`.
3. From a clean checkout of the commit:

   ```powershell
   python tool/build_release.py --thumbprint <thumbprint> --sync config/local.json --flutter .tools/flutter/bin/flutter.bat
   ```

The files land in `build/release/<version>-<commit>/`: the APK, the MSIX, the
same Windows build as a ZIP, `DoUrStuff.cer` (the certificate without its
private key), `SHA256SUMS.txt` and `build.json` (commit, versions, last migration, backend origin, signers).
The script stops on uncommitted changes, unusable backend values, a missing
key, the debug key, or a certificate with another subject. It never builds
the same commit twice: test and publish those exact files.

The Windows package keeps its data in `%APPDATA%\app.dourstuff`, like the
unpackaged build. The program in the ZIP is
not signed. It has no manifest to claim the sign-in link, so it registers
itself for the current user when a sign-in starts. Each ZIP copy replaces
the previous unpackaged registration. Windows may still send the link
to an installed MSIX. The entry stays after the ZIP folder is deleted
(`HKCU\Software\Classes\app.dourstuff.dourstuff`).
**Removing the app leaves the tasks in `%APPDATA%\app.dourstuff`.**
Both distributions use that folder. Deleting it removes their local data.

## Checking sign-in before publication

Use synthetic tasks and a test account. Check the hosted project's
[provider setup](backend.md#google-sign-in) and record the audience status
shown for the correct Google Cloud project. A redirect to Google or a
successful sign-in by a test user does not establish public access.
Check the Auth Site URL too. An expired attempt should lead to a page
that tells the user how to start again. For a read-only check, request
`GET /auth/v1/callback` without a code or state, with redirects disabled.
Record the status and destination host only. Keep callback parameters,
credentials and task contents out of the evidence.

Check the two Windows distributions separately:

1. On a Windows user profile without the MSIX registered, extract the
   release ZIP, start it and sign in. Check that the browser returns to
   that copy, that the account opens there and that sync finishes. A
   second launch with a synthetic callback tests forwarding inside the
   app only. It skips Windows' choice of handler and the code exchange.
2. On the PC with the MSIX, check a fresh sign-in during the
   [device session](two-device-testing.md). Record session retention on
   upgrade separately. If both copies are present, Windows can send the
   ZIP's sign-in to the installed app. Check which process actually
   received it. Keep the existing installation and use a separate test
   profile or PC for the ZIP check.

## Publishing

Only with the owner's authorization for that release, after the
[device session](two-device-testing.md) passed on those files.

1. Check `dart run tool/verify_release.dart vMAJOR.MINOR.PATCH`, and that
   `.github/RELEASE_TEMPLATE.md` (the release notes) and the
   [privacy page](../privacy.md) are still true for these files: the emulator
   build of the same commit was tested, and a sign-in from an extracted ZIP.
   Remove "Not released yet" from `CHANGELOG.md` and say in `README.md` where
   the release is.
2. Push the tag. Its workflow runs every check and makes a **draft** with the
   unsigned files.
3. Replace the draft's files with the APK, the MSIX, the ZIP, `DoUrStuff.cer`
   and `SHA256SUMS.txt` from `build/release/…` (not `build.json`), correct the title, and compare the hashes after upload.
4. Publish the draft. The files contain the backend's public values, so a
   build for a personal backend lets anyone reach its sign-in page.

An upgrade must be tested from the previous published files, with its data.
Compile success proves no installed behaviour.
