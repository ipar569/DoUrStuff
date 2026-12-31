# Privacy

Draft for DoUrStuff 0.2.0. It takes effect when the owner publishes that
release.

## Without an account

Your tasks stay in a file on your device. The app sends nothing anywhere: no
analytics, no advertising, no crash reports.

## With an account

Signing in is optional. Then these are stored in a database that the
developer of DoUrStuff runs at [Supabase](https://supabase.com/privacy):

- **From Google or GitHub**, when you sign in there: your email address and
  basic profile, such as your name and picture. The app asks for nothing
  else, never sees your password and cannot reach your other data there.
- **Your account's tasks** and what belongs to them: descriptions, dates,
  tags, steps, reminders, saved views and changes made to them.
- **Technical records** needed to sync, such as an identifier for each
  device's copy of the app, and Supabase's sign-in records and access logs,
  which can include IP addresses and the kind of browser.

This is used only to sign you in and to keep your devices in step. It is not
sold or used for advertising. Supabase stores it for the developer. The
connection is encrypted, but the tasks are not end-to-end encrypted: the
developer could technically read them.

The developer may keep backup copies of this database to be able to restore
it.

Tasks you made before signing in are uploaded only if you choose to copy them
into the account.

## Deleting your data

- **On the device:** sign out with "Remove the account's tasks from this
  device". Uninstalling the Windows app leaves its files in
  `%APPDATA%\app.dourstuff`; delete that folder to remove them.
  Entries for reminders and the sign-in link can stay in your Windows user
  account; they hold no tasks.
- **On the server:** deleting a task removes it from your devices. The server
  keeps the content of deleted tasks, and earlier versions of changed ones,
  until the developer cleans it up; there is no fixed time for that yet. To
  delete the whole account, ask on
  the [project's issue page](https://github.com/ipar569/DoUrStuff/issues). It
  is public, so leave out your email address and your tasks; you will be told
  how to show that the account is yours, and when backup copies that still
  hold it are gone. The app cannot delete the account itself yet.

You can save a copy of your tasks at any time with **Backup** in the app.

## Changes

Changes to this page are visible in its history in this repository.
