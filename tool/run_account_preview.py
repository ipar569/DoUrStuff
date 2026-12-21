"""Manual run of the account preview on an Android device or emulator.

start   creates one synthetic account on the local test backend, builds a
        debug package pointed at it, installs and launches it.
peer    acts as a second device on the same account (tool/preview_peer.dart).
stop    deletes the synthetic account and the session directory.

Development only. The session directory holds the synthetic account's access
token until stop, and the debug package built by start embeds it: do not keep
or share either. The token is for the local stack only and expires within the
hour. Nothing here accepts a remote backend. No token is printed.
"""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from test_backend_foundation import Backend, require, sql

PACKAGE = 'app.dourstuff.dourstuff'
PORT = '54321'


def run(args, **kwargs):
    # Never echo the command: some carry the path of the session file.
    result = subprocess.run(args, **kwargs)
    require(result.returncode == 0, f'{Path(args[0]).name} {args[1] if len(args) > 1 else ""} failed')
    return result


def tool(path):
    return str(Path(path).resolve()) if Path(path).is_file() else path


def start(args):
    subprocess.run([sys.executable, 'tool/local_backend.py'], check=True)
    backend = Backend(args.supabase)
    work = Path(tempfile.mkdtemp(prefix='dourstuff-preview-'))
    try:
        owner, token = backend.create_user()
        epoch = sql('select server_epoch from sync_private.backend_state;')
        session = {'DOURSTUFF_SYNC_URL': backend.url, 'DOURSTUFF_SYNC_KEY': backend.anon,
                   'DOURSTUFF_SYNC_TOKEN': token, 'DOURSTUFF_SYNC_EPOCH': epoch}
        (work / 'defines.json').write_text(json.dumps(session), encoding='utf-8')
        (work / 'owner').write_text(owner, encoding='utf-8')
        adb = [tool(args.adb), '-s', args.device]
        run([tool(args.flutter), 'build', 'apk', '--debug', '--dart-define-from-file', str(work / 'defines.json')])
        # The app reaches the stack on its own loopback; plain http stays local.
        run(adb + ['reverse', 'tcp:' + PORT, 'tcp:' + PORT])
        run(adb + ['install', '-r', 'build/app/outputs/flutter-apk/app-debug.apk'])
        run(adb + ['shell', 'am', 'start', '-n', PACKAGE + '/.MainActivity'])
    except BaseException:
        backend.cleanup()
        shutil.rmtree(work, ignore_errors=True)
        raise
    print(f'Preview started. Session directory: {work}')


def load(work):
    session = json.loads((work / 'defines.json').read_text(encoding='utf-8'))
    require(session['DOURSTUFF_SYNC_URL'] == 'http://127.0.0.1:' + PORT, 'Only the local test backend is allowed')
    return session, (work / 'owner').read_text(encoding='utf-8')


def peer(args):
    session, owner = load(args.session)
    env = dict(os.environ, DOURSTUFF_SYNC_OWNER=owner, **session)
    run([tool(args.dart), 'run', 'tool/preview_peer.dart', str(args.session / 'peer.sqlite'), *args.action], env=env)


def stop(args):
    _, owner = load(args.session)
    backend = Backend(args.supabase)
    backend.users.append(owner)
    backend.cleanup()
    shutil.rmtree(args.session, ignore_errors=True)
    print('Synthetic account and session directory deleted. '
          'The installed package still embeds the expired token: reinstall a normal build.')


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
    two.add_argument('action', nargs='+')
    two.add_argument('--dart', default='dart')
    two.set_defaults(run=peer)
    three = commands.add_parser('stop')
    three.add_argument('session', type=Path)
    three.add_argument('--supabase', default='supabase')
    three.set_defaults(run=stop)
    args = parser.parse_args()
    args.run(args)


if __name__ == '__main__':
    main()
