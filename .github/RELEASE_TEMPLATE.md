DoUrStuff is a task manager for Windows and Android that works without a
connection and without an account. Sign in only if you want the same tasks on
several devices.

## Download

| File | For |
| --- | --- |
| `DoUrStuff-…-windows.zip` | Windows 10 (2004) or 11, without installing |
| `DoUrStuff-….msix` and `DoUrStuff.cer` | Windows 10 (2004) or 11, installed; needs an administrator once |
| `DoUrStuff-….apk` | Phones with Android 7 or newer and a 64-bit ARM processor (most phones) |
| `SHA256SUMS.txt` | Checksums of the files |

**Windows ZIP.** Extract the whole ZIP, then start `dourstuff.exe` in the
folder. Windows may warn that the publisher is unknown, because the program is
not signed. The app adds entries to your Windows user account for reminders
and, when you sign in, so that the browser can return to this copy.

**Windows installer.** The package is signed with the developer's own
certificate, which Windows does not know. In PowerShell **as administrator**,
in the download folder:

```powershell
Import-Certificate -FilePath .\DoUrStuff.cer -CertStoreLocation Cert:\LocalMachine\TrustedPeople
```

Then open the `.msix` file. Importing means that this PC trusts everything
signed with that certificate. If you would rather not do that, use the ZIP.
Use one of the two, not both: they share their tasks, and the browser may
return to the wrong one. To change from the ZIP to the installer, first turn
reminders off in the ZIP copy, close it and delete its folder. If you had
signed in with it, also run this in PowerShell:

```powershell
reg delete HKCU\Software\Classes\app.dourstuff.dourstuff /f
```

Then turn reminders on again in the installed app.

**Android.** Open the APK and allow your browser or file manager to install
apps when asked.

## Good to know

- **The Android file has not been run on a phone.** The same code was tested
  on an Android emulator with a build for the emulator's processor.
- **A new sign-in has not been completed with exactly these files.** A Google
  sign-in on Windows was finished by an earlier test version, and this one kept
  it and synced. Without signing in, everything except sync works.
- **Google may refuse your sign-in for now**, because sign-in through Google
  may not be open to everyone yet. Use GitHub in that case.
- This is an early version. Keep a copy of your tasks with **Backup**.
- Sync uses a small free server without automatic backups. It can pause or
  reach its limits; your tasks stay usable on the device.
- Your account's tasks are stored on that server and are not end-to-end
  encrypted. The app cannot delete an account by itself yet. See
  [privacy](https://github.com/ipar569/DoUrStuff/blob/main/docs/privacy.md).

What is in this version: see the
[changelog](https://github.com/ipar569/DoUrStuff/blob/main/CHANGELOG.md).
