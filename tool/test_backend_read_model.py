"""Two SQLite clients, each reading and writing through the account read model; synthetic user only."""
import argparse
import os
from pathlib import Path
import subprocess
import sys
import tempfile

from test_backend_foundation import Backend, sql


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
        owner, token = backend.create_user()
        epoch = sql('select server_epoch from sync_private.backend_state;')
        # The synthetic session reaches the child only through its
        # environment: never a file, an argument or output.
        env = dict(os.environ, DOURSTUFF_SYNC_URL=backend.url, DOURSTUFF_SYNC_KEY=backend.anon,
                   DOURSTUFF_SYNC_TOKEN=token, DOURSTUFF_SYNC_OWNER=owner, DOURSTUFF_SYNC_EPOCH=epoch)
        with tempfile.TemporaryDirectory(prefix='dourstuff-read-model-', ignore_cleanup_errors=True) as work:
            subprocess.run([args.dart, 'run', 'tool/check_backend_read_model.dart', work], check=True, env=env)
    finally:
        backend.cleanup()


if __name__ == '__main__':
    main()
