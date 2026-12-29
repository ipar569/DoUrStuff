"""Manual run of development sign-in on an Android emulator, local stack only.

start     builds a debug package with the local stack's three sync values,
          installs and launches it.
complete  stands in for the GitHub page in the browser: after you choose
          Sign in in the app, it reads the app's sign-in URL from the
          emulator's Chrome, has the local Auth server issue a code for that
          same PKCE challenge and redirect through a magic link sent to a new
          synthetic user, and opens the resulting callback with an implicit
          VIEW intent, as the browser would. With --second-device it also
          writes the four values a Windows preview of the same synthetic
          account needs to second-device.json in the session directory (for
          flutter run --dart-define-from-file); that file holds the user's
          access token, for the local stack only, until stop deletes it.
stop      stops the app, removes the port mappings and deletes the synthetic
          users and the session directory.

The emulator's Chrome can hold a real GitHub session, and then GitHub signs
the app in with that account before complete runs. Take the emulator off the
internet for the sign-in (adb shell svc wifi disable; svc data disable); the
local stack stays reachable through adb. The app needs a screen lock.

start also maps port 3000, where tool/local_auth_page.py serves the page for
the local Auth server's browser errors; run that alongside to see it.

The installed package embeds only the local URL, the local publishable key and the
server epoch: no token. Nothing here accepts a remote backend. The callback,
code and sign-in URL are never printed. The real GitHub step is the S1 check
in the phase 3 report and is not done here.
"""
import argparse
import json
from pathlib import Path
import re
import secrets
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid

from test_backend_foundation import Backend, require, sql

ROOT = Path(__file__).resolve().parents[1]
PACKAGE = 'app.dourstuff.dourstuff'
RECEIVER = 'app.dourstuff.callbackprobe'
PORT = '54321'
ERROR_PAGE = '3000'  # The local Auth server's site URL; see local_auth_page.py.
DEVTOOLS = '9333'
MAIL = 'http://127.0.0.1:54324'
APK = ROOT / 'build/app/outputs/flutter-apk/app-debug.apk'
PREFIX = 'dourstuff-sign-in-'
REDIRECT = 'app.dourstuff.probe://auth/callback'


def tool(name):
    """A path as given, or the program of that name (flutter.bat on Windows)."""
    return str(Path(name).resolve()) if Path(name).is_file() else shutil.which(name) or name


def run(label, args, **kwargs):
    # Never echo the command or its output.
    result = subprocess.run(args, cwd=ROOT, **kwargs)
    require(result.returncode == 0, label + ' failed')
    return result


def adb_for(args):
    return [tool(args.adb), '-s', args.device]


def start(args):
    run('Local backend check', [sys.executable, 'tool/local_backend.py'])
    backend = Backend(args.supabase)
    adb = adb_for(args)
    packages = run('Package list', adb + ['shell', 'pm', 'list', 'packages'],
                   capture_output=True, text=True).stdout
    # Two packages for one scheme would put a chooser in front of the callback.
    require('package:' + RECEIVER + '\n' not in packages + '\n',
            'Uninstall the development callback receiver first')
    work = Path(tempfile.mkdtemp(prefix=PREFIX))
    try:
        epoch = sql('select server_epoch from sync_private.backend_state;')
        values = {'DOURSTUFF_SYNC_URL': backend.url, 'DOURSTUFF_SYNC_KEY': backend.anon,
                  'DOURSTUFF_SYNC_EPOCH': epoch}
        (work / 'defines.json').write_text(json.dumps(values), encoding='utf-8')
        (work / 'session.json').write_text(json.dumps({'adb': adb, 'users': []}), encoding='utf-8')
        run('Debug build', [tool(args.flutter), 'build', 'apk', '--debug',
                            '--dart-define-from-file', str(work / 'defines.json')])
        # The app reaches the stack on its own loopback; plain http stays local.
        run('Port forward', adb + ['reverse', 'tcp:' + PORT, 'tcp:' + PORT])
        run('Error page port forward',
            adb + ['reverse', 'tcp:' + ERROR_PAGE, 'tcp:' + ERROR_PAGE])
        run('Install', adb + ['install', '-r', str(APK)])
        run('Launch', adb + ['shell', 'am', 'start', '-n', PACKAGE + '/.MainActivity'])
    except BaseException:
        shutil.rmtree(work, ignore_errors=True)
        raise
    print(f'Started. Session directory: {work}')


def load(work):
    work = work.resolve()
    require(work.is_dir() and work.name.startswith(PREFIX), 'Not a sign-in session directory')
    return work, json.loads((work / 'session.json').read_text(encoding='utf-8'))


def sign_in_url(adb):
    """The PKCE challenge and redirect of the app's pending sign-in.

    Read from the tab Chrome opened for it: the local authorize URL, or the
    GitHub page it was sent on to, whose state names the local Auth server's
    flow record for the same request.
    """
    run('DevTools forward', adb + ['forward', 'tcp:' + DEVTOOLS, 'localabstract:chrome_devtools_remote'])
    try:
        with urllib.request.urlopen(f'http://127.0.0.1:{DEVTOOLS}/json/list', timeout=10) as answer:
            tabs = json.load(answer)
    finally:
        subprocess.run(adb + ['forward', '--remove', 'tcp:' + DEVTOOLS], capture_output=True)
    # The newest tab is listed first.
    for tab in tabs:
        url = urllib.parse.urlsplit(tab.get('url', ''))
        query = urllib.parse.parse_qs(url.query)
        if (url.scheme, url.netloc, url.path) == ('http', '127.0.0.1:' + PORT, '/auth/v1/authorize'):
            require(query.get('code_challenge_method') == ['s256'], 'Expected an S256 PKCE challenge')
            challenge, redirect = query['code_challenge'][0], query['redirect_to'][0]
        elif (url.scheme, url.netloc, url.path) == ('https', 'github.com', '/login/oauth/authorize'):
            state = str(uuid.UUID(query['state'][0]))
            row = sql("select code_challenge_method || '|' || code_challenge || '|' || referrer "
                      f"from auth.flow_state where id = '{state}'::uuid;")
            require(row.count('|') >= 2, 'No flow record for the GitHub page')
            method, challenge, redirect = row.split('|', 2)
            require(method == 's256', 'Expected an S256 PKCE challenge')
        else:
            continue
        require(redirect.startswith(REDIRECT + '?attempt='), 'Not the development redirect')
        return challenge, redirect
    require(False, 'No sign-in page open in Chrome: choose Sign in in the app first')


def magic_link(email):
    """The link in the newest message to [email] in the local mail service."""
    search = urllib.parse.quote(f'to:"{email}"')
    for _ in range(50):
        with urllib.request.urlopen(f'{MAIL}/api/v1/search?query={search}', timeout=10) as answer:
            messages = json.load(answer).get('messages', [])
        if messages:
            with urllib.request.urlopen(f'{MAIL}/api/v1/message/{messages[0]["ID"]}', timeout=10) as answer:
                text = json.load(answer).get('Text', '')
            links = re.findall(r'http://127\.0\.0\.1:54321/auth/v1/verify\?[^\s)\]"]+', text)
            require(len(links) == 1, 'Expected one sign-in link in the message')
            return links[0]
        time.sleep(0.2)
    require(False, 'No message arrived')


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


def complete(args):
    work, session = load(args.session)
    adb = session['adb']
    backend = Backend(args.supabase)
    challenge, redirect = sign_in_url(adb)
    email = 'sign-in-' + uuid.uuid4().hex + '@example.invalid'
    password = secrets.token_urlsafe(32)
    status, user = backend.request('POST', '/auth/v1/admin/users', backend.admin,
                                   {'email': email, 'password': password, 'email_confirm': True})
    require(status == 200, 'Synthetic user creation')
    session['users'].append(str(uuid.UUID(user['id'])))
    (work / 'session.json').write_text(json.dumps(session), encoding='utf-8')
    if args.second_device:
        status, other = backend.request('POST', '/auth/v1/token?grant_type=password',
                                        body={'email': email, 'password': password})
        require(status == 200, 'Second session')
        values = {'DOURSTUFF_SYNC_URL': backend.url, 'DOURSTUFF_SYNC_KEY': backend.anon,
                  'DOURSTUFF_SYNC_TOKEN': other['access_token'],
                  'DOURSTUFF_SYNC_EPOCH': sql('select server_epoch from sync_private.backend_state;')}
        (work / 'second-device.json').write_text(json.dumps(values), encoding='utf-8')
    status, _ = backend.request(
        'POST', '/auth/v1/otp?redirect_to=' + urllib.parse.quote(redirect, safe=''), body={
            'email': email, 'create_user': False,
            'code_challenge': challenge, 'code_challenge_method': 's256'})
    require(status == 200, 'Magic link request')
    opener = urllib.request.build_opener(NoRedirect)
    try:
        opener.open(magic_link(email), timeout=10)
        require(False, 'Expected a redirect')
    except urllib.error.HTTPError as answer:
        require(answer.code in (302, 303), 'Expected a redirect')
        callback = answer.headers['Location']
    # The Auth server sends the browser back to the exact redirect, with the
    # app's attempt and a code for the app's own challenge.
    require(callback.startswith(redirect + '&code='), 'Callback differs from the attempt')
    deliver = adb + ['shell', 'am', 'start', '-W', '-a', 'android.intent.action.VIEW',
                     '-c', 'android.intent.category.BROWSABLE', '-d', "'" + callback + "'"]
    run('Callback', deliver, capture_output=True)
    print('Callback delivered to the app.')
    if args.replay:
        # The same callback again, after the app has used it: it must be ignored.
        time.sleep(args.replay)
        run('Replay', deliver, capture_output=True)
        print('The same callback delivered again.')


def stop(args):
    work, session = load(args.session)
    adb = session['adb']
    for step in (['shell', 'am', 'force-stop', PACKAGE], ['reverse', '--remove', 'tcp:' + PORT],
                 ['reverse', '--remove', 'tcp:' + ERROR_PAGE]):
        try:
            subprocess.run(adb + step, capture_output=True, timeout=30)
        except (OSError, subprocess.TimeoutExpired):
            pass
    backend = Backend(args.supabase)
    backend.users.extend(session['users'])
    backend.cleanup()
    shutil.rmtree(work)
    print('Synthetic users and the session directory deleted. The installed package holds '
          'no token; its sign-in record names a deleted user until signed out.')


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest='command', required=True)
    one = commands.add_parser('start')
    one.add_argument('--device', required=True, help='adb serial, for example emulator-5554')
    one.add_argument('--supabase', default='supabase')
    one.add_argument('--flutter', default='flutter')
    one.add_argument('--adb', default='adb')
    one.set_defaults(run=start)
    two = commands.add_parser('complete')
    two.add_argument('session', type=Path)
    two.add_argument('--supabase', default='supabase')
    two.add_argument('--replay', type=float, metavar='SECONDS',
                     help='deliver the same callback again after this many seconds')
    two.add_argument('--second-device', action='store_true',
                     help='also write the values for a preview of the same account')
    two.set_defaults(run=complete)
    three = commands.add_parser('stop')
    three.add_argument('session', type=Path)
    three.add_argument('--supabase', default='supabase')
    three.set_defaults(run=stop)
    args = parser.parse_args()
    args.run(args)


if __name__ == '__main__':
    main()
