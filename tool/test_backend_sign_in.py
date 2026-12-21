"""Sign-in to sync against the local stack: real Auth sessions and refresh, the profile manager's
worker and real PostgreSQL. A synthetic password account stands in for the GitHub browser step."""
import argparse
import os
from pathlib import Path
import secrets
import subprocess
import sys
import tempfile
import uuid

from test_backend_foundation import Backend, require, sql


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--supabase', default='supabase')
    parser.add_argument('--dart', default='dart')
    args = parser.parse_args()
    if Path(args.dart).is_file():
        args.dart = str(Path(args.dart).resolve())
    subprocess.run([sys.executable, 'tool/local_backend.py'], check=True)
    backend = Backend(args.supabase)
    try:
        email = 'sign-in-' + uuid.uuid4().hex + '@example.invalid'
        password = secrets.token_urlsafe(32)
        status, user = backend.request('POST', '/auth/v1/admin/users', backend.admin,
                                       {'email': email, 'password': password, 'email_confirm': True})
        require(status == 200, 'Synthetic Auth user creation')
        owner = str(uuid.UUID(user['id']))
        backend.users.append(owner)
        epoch = sql('select server_epoch from sync_private.backend_state;')
        # The synthetic login reaches the child only through its environment:
        # never a file, an argument or output.
        env = dict(os.environ, DOURSTUFF_SYNC_URL=backend.url, DOURSTUFF_SYNC_KEY=backend.anon,
                   DOURSTUFF_SYNC_EMAIL=email, DOURSTUFF_SYNC_PASSWORD=password,
                   DOURSTUFF_SYNC_OWNER=owner, DOURSTUFF_SYNC_EPOCH=epoch)
        with tempfile.TemporaryDirectory(prefix='dourstuff-sign-in-', ignore_cleanup_errors=True) as work:
            subprocess.run([args.dart, 'run', 'tool/check_backend_sign_in.dart', work], check=True, env=env)
    finally:
        backend.cleanup()


if __name__ == '__main__':
    main()
