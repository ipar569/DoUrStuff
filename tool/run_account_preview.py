"""Manual run of the account preview on an Android device or emulator.

start   creates one synthetic account on the local test backend, builds a
        debug package pointed at it, installs and launches it.
peer    acts as a second device on the same account (tool/preview_peer.dart).
        Put its action last: peer <session> [--dart <dart>] add "A title"
stop    stops the app, deletes the synthetic account, the session directory
        and the built package.

Development only. Until stop, the synthetic account's access token is in the
session directory, in the debug package and build intermediates under build/
and .dart_tool/, in the package installed on the device, and may appear on the
command line of the build's own child processes. It is for the local stack
only and expires within the hour; stop does not make it expire sooner. Do not
keep or share any of those. After stop, reinstall a normal build on the
device. Nothing here accepts a remote backend, and no token is printed.
"""
import argparse
import base64
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import uuid

from test_backend_foundation import Backend, require, sql

ROOT = Path(__file__).resolve().parents[1]
PACKAGE = 'app.dourstuff.dourstuff'
PORT = '54321'
APK = ROOT / 'build/app/outputs/flutter-apk/app-debug.apk'
PREFIX = 'dourstuff-preview-'


def tool(name):
    """A path as given, or the program of that name (flutter.bat on Windows)."""
    return str(Path(name).resolve()) if Path(name).is_file() else shutil.which(name) or name


def run(label, args, **kwargs):
    # Never echo the command or its output: some carry session values.
    result = subprocess.run(args, cwd=ROOT, **kwargs)
    require(result.returncode == 0, label + ' failed')


def start(args):
    run('Local backend check', [sys.executable, 'tool/local_backend.py'])
    backend = Backend(args.supabase)
    work = Path(tempfile.mkdtemp(prefix=PREFIX))
    adb = [tool(args.adb), '-s', args.device]
    installed = False
    try:
        owner, token = backend.create_user()
        epoch = sql('select server_epoch from sync_private.backend_state;')
        session = {'DOURSTUFF_SYNC_URL': backend.url, 'DOURSTUFF_SYNC_KEY': backend.anon,
                   'DOURSTUFF_SYNC_TOKEN': token, 'DOURSTUFF_SYNC_EPOCH': epoch}
        (work / 'defines.json').write_text(json.dumps(session), encoding='utf-8')
        (work / 'device.json').write_text(json.dumps({'adb': adb}), encoding='utf-8')
        run('Debug build', [tool(args.flutter), 'build', 'apk', '--debug',
                            '--dart-define-from-file', str(work / 'defines.json')])
        # The app reaches the stack on its own loopback; plain http stays local.
        run('Port forward', adb + ['reverse', 'tcp:' + PORT, 'tcp:' + PORT])
        installed = True
        run('Install', adb + ['install', '-r', str(APK)])
        run('Launch', adb + ['shell', 'am', 'start', '-n', PACKAGE + '/.MainActivity'])
    except BaseException:
        try:
            backend.cleanup()
        finally:
            shutil.rmtree(work, ignore_errors=True)
            APK.unlink(missing_ok=True)
            if installed:
                print('The device may hold a package that embeds the synthetic token: '
                      'reinstall a normal build.')
        raise
    print(f'Preview started. Session directory: {work}')


def subject(token):
    payload = token.split('.')[1]
    claims = json.loads(base64.urlsafe_b64decode(payload + '=' * (-len(payload) % 4)))
    return str(uuid.UUID(claims['sub']))


def load(work):
    require(work.is_dir() and work.name.startswith(PREFIX), 'Not a preview session directory')
    session = json.loads((work / 'defines.json').read_text(encoding='utf-8'))
    require(session['DOURSTUFF_SYNC_URL'] == 'http://127.0.0.1:' + PORT, 'Only the local test backend is allowed')
    # The account is the one the session's own token names, nothing else.
    return session, subject(session['DOURSTUFF_SYNC_TOKEN'])


def peer(args):
    # The peer runs from the repository root, so the path must not depend on
    # the caller's directory.
    args.session = args.session.resolve()
    session, owner = load(args.session)
    env = dict(os.environ, DOURSTUFF_SYNC_OWNER=owner, **session)
    run('Second device', [tool(args.dart), 'run', 'tool/preview_peer.dart',
                          str(args.session / 'peer.sqlite'), *args.action], env=env)


def stop(args):
    args.session = args.session.resolve()
    _, owner = load(args.session)
    adb = json.loads((args.session / 'device.json').read_text(encoding='utf-8'))['adb']
    # Best effort: the device may be gone. The app must not keep syncing an
    # account that is about to be deleted.
    for step in (['shell', 'am', 'force-stop', PACKAGE], ['reverse', '--remove', 'tcp:' + PORT]):
        try:
            subprocess.run(adb + step, capture_output=True, timeout=30)
        except (OSError, subprocess.TimeoutExpired):
            pass
    backend = Backend(args.supabase)
    backend.users.append(owner)
    backend.cleanup()
    APK.unlink(missing_ok=True)
    shutil.rmtree(args.session)
    print('Synthetic account, session directory and built package deleted. '
          'The package installed on the device and build intermediates still embed the '
          'token until it expires: reinstall a normal build.')


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest='command', required=True)
    one = commands.add_parser('start')
    one.add_argument('--device', required=True, help='adb serial, for example emulator-5556')
    one.add_argument('--supabase', default='supabase')
    one.add_argument('--flutter', default='flutter')
    one.add_argument('--adb', default='adb')
    one.set_defaults(run=start)
    two = commands.add_parser('peer')
    two.add_argument('session', type=Path)
    two.add_argument('--dart', default='dart')
    two.add_argument('action', nargs=argparse.REMAINDER,
                     help='list | add <title> | rename <title> <new> | complete <title> | reopen <title>')
    two.set_defaults(run=peer)
    three = commands.add_parser('stop')
    three.add_argument('session', type=Path)
    three.add_argument('--supabase', default='supabase')
    three.set_defaults(run=stop)
    args = parser.parse_args()
    args.run(args)


if __name__ == '__main__':
    main()
