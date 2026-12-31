"""Page for the local Auth server's browser errors, development only.

The local Auth server sends the browser to its site URL,
http://127.0.0.1:3000, when it cannot finish a sign-in itself: for example
when the attempt ran out while the user was on GitHub (bad_oauth_state).
Nothing served that address, so the browser showed a connection error. Run
this next to the local stack while testing sign-in:

    python tool/local_auth_page.py

It serves one page on 127.0.0.1:3000, for any path, telling the user to go
back to the app. The site URL stays as it is: changing it means recreating
the Auth container (see supabase/README.md). The page shows only a known
error code, never the rest of the address. Requests are logged by method
and status only, since the address could carry a code or other values.
Stop it with Ctrl+C. tool/run_development_sign_in.py maps the port for the
Android emulator.
"""
import argparse
import html
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import re
import sys
import urllib.parse

HOST = '127.0.0.1'
PORT = 3000

# What the user is told for the codes the local Auth server is known to
# send here. Any other code is shown as it is, if it looks like one.
MESSAGES = {
    'bad_oauth_state': 'This sign-in ran out or was already used.',
    'bad_oauth_callback': 'The sign-in provider did not return a usable answer.',
    'access_denied': 'Sign-in was cancelled or refused.',
}
CODE = re.compile(r'[a-z0-9_]{1,64}')


def error_code(path):
    """The error code from the address's query, if it looks like one."""
    query = urllib.parse.urlsplit(path).query
    try:
        values = urllib.parse.parse_qs(query, max_num_fields=16)
    except ValueError:  # Too many fields: show the page without a code.
        return None
    for name in ('error_code', 'error'):
        for value in values.get(name, []):
            if CODE.fullmatch(value):
                return value
    return None


def page(code):
    reason = MESSAGES.get(code, 'Sign-in did not finish.')
    detail = (f'<p class="detail">Error code: <code>{html.escape(code)}</code></p>'
              if code else '')
    return f'''<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>DoUrStuff sign-in did not finish</title>
<style>
body {{ background: #121212; color: #e6e6e6; font: 1.1rem/1.5 system-ui, sans-serif;
       margin: 0; padding: 2rem; }}
main {{ max-width: 34rem; margin: 0 auto; }}
h1 {{ font-size: 1.5rem; }}
.detail {{ color: #a0a0a0; font-size: 0.95rem; }}
</style>
</head>
<body>
<main>
<h1>Sign-in did not finish</h1>
<p>{html.escape(reason)}</p>
<p>Go back to DoUrStuff and choose <strong>Sign in</strong> to try again.
Nothing was changed on your device. You can close this page.</p>
{detail}
<p class="detail">Local development server for DoUrStuff sign-in.</p>
</main>
</body>
</html>
'''


class Handler(BaseHTTPRequestHandler):
    server_version = 'DoUrStuffLocalAuthPage'
    sys_version = ''

    def _send(self, status, body=b''):
        self.send_response(status)
        if status == 405:
            self.send_header('Allow', 'GET, HEAD')
        if body:
            self.send_header('Content-Type', 'text/html; charset=utf-8')
        self.send_header('Content-Length', str(len(body)))
        self.send_header('Cache-Control', 'no-store')
        self.send_header('Referrer-Policy', 'no-referrer')
        self.send_header('X-Content-Type-Options', 'nosniff')
        self.send_header('Content-Security-Policy',
                         "default-src 'none'; style-src 'unsafe-inline'; "
                         "base-uri 'none'; form-action 'none'; frame-ancestors 'none'")
        self.end_headers()
        return body

    def do_GET(self):
        self.wfile.write(self._send(200, page(error_code(self.path)).encode('utf-8')))

    def do_HEAD(self):
        self._send(200, page(error_code(self.path)).encode('utf-8'))

    def _refuse(self):
        self._send(405)

    do_POST = do_PUT = do_DELETE = do_PATCH = _refuse

    def log_request(self, code='-', size='-'):
        # Never the path: it could carry a code or other values.
        sys.stderr.write(f'{self.command} {code}\n')

    def log_message(self, format, *args):
        pass


class Server(ThreadingHTTPServer):
    # On Windows SO_REUSEADDR would let a second server take the same port
    # silently; fail instead.
    allow_reuse_address = sys.platform != 'win32'


def make_server(port=PORT):
    return Server((HOST, port), Handler)


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--port', type=int, default=PORT,
                        help='only for tests; the local Auth server sends browsers to 3000')
    args = parser.parse_args()
    server = make_server(args.port)
    print(f'Serving the sign-in error page on http://{HOST}:{server.server_port}. '
          'Ctrl+C stops it.', flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == '__main__':
    main()
