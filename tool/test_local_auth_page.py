"""Tests for the local Auth error page; loopback only, no Docker."""
import contextlib
import io
import threading
import unittest
import urllib.error
import urllib.request

from local_auth_page import error_code, make_server, page


class PageTests(unittest.TestCase):
    def test_known_and_unknown_codes(self):
        self.assertEqual(error_code('/?error=server_error&error_code=bad_oauth_state'),
                         'bad_oauth_state')
        self.assertEqual(error_code('/?error=access_denied'), 'access_denied')
        self.assertIn('ran out or was already used', page('bad_oauth_state'))
        self.assertIn('did not finish.', page('something_else'))
        self.assertIn('did not finish.', page(None))

    def test_nothing_but_a_plain_code_is_shown(self):
        for path in ('/?error_code=%3Cscript%3E', '/?error_code=' + 'a' * 65,
                     '/?error_description=%3Cb%3Ehello%3C%2Fb%3E', '/?code=secret-code',
                     '/', '/?' + '&'.join(f'f{i}=x' for i in range(40)) + '&error_code=e'):
            with self.subTest(path=path):
                self.assertIsNone(error_code(path))
                body = page(error_code(path))
                self.assertNotIn('<script>', body)
                self.assertNotIn('hello', body)
                self.assertNotIn('secret-code', body)


class ServerTests(unittest.TestCase):
    def setUp(self):
        self.server = make_server(0)
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        self.base = f'http://127.0.0.1:{self.server.server_port}'

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join()

    def test_serves_the_page_on_loopback_and_logs_no_address(self):
        self.assertEqual(self.server.server_address[0], '127.0.0.1')
        log = io.StringIO()
        with contextlib.redirect_stderr(log):
            with urllib.request.urlopen(
                    self.base + '/?error=server_error&error_code=bad_oauth_state'
                    '&code=secret-code') as response:
                body = response.read().decode('utf-8')
                headers = response.headers
        self.assertIn('Sign-in did not finish', body)
        self.assertIn('bad_oauth_state', body)
        self.assertNotIn('secret-code', body)
        self.assertIn("default-src 'none'", headers['Content-Security-Policy'])
        self.assertEqual(headers['Cache-Control'], 'no-store')
        self.assertEqual(headers['Referrer-Policy'], 'no-referrer')
        self.assertIn('GET 200', log.getvalue())
        self.assertNotIn('secret-code', log.getvalue())
        self.assertNotIn('bad_oauth_state', log.getvalue())

    def test_other_methods_are_refused(self):
        request = urllib.request.Request(self.base + '/', data=b'x', method='POST')
        with contextlib.redirect_stderr(io.StringIO()):
            with self.assertRaises(urllib.error.HTTPError) as refused:
                urllib.request.urlopen(request)
        self.assertEqual(refused.exception.code, 405)
        self.assertEqual(refused.exception.headers['Allow'], 'GET, HEAD')


if __name__ == '__main__':
    unittest.main()
