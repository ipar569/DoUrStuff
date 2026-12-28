"""Two SQLite clients, each with the app's sync worker; synthetic user only."""
import argparse
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import uuid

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
    epoch = sql('select server_epoch from sync_private.backend_state;')
    try:
        owner, token = backend.create_user()
        # The synthetic session reaches the child only through its
        # environment: never a file, an argument or output.
        env = dict(os.environ, DOURSTUFF_SYNC_URL=backend.url, DOURSTUFF_SYNC_KEY=backend.anon,
                   DOURSTUFF_SYNC_TOKEN=token, DOURSTUFF_SYNC_OWNER=owner, DOURSTUFF_SYNC_EPOCH=epoch)
        with tempfile.TemporaryDirectory(prefix='dourstuff-worker-', ignore_cleanup_errors=True) as work:
            child = subprocess.Popen([args.dart, 'run', 'tool/check_backend_worker.dart', work], env=env,
                                     stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
            try:
                for line in child.stdout:
                    if not line.startswith('STEP '):
                        print(line, end='', flush=True)
                        continue
                    step = line[5:].strip()
                    if step == 'expire':
                        # As retention does: the account's log and receipts
                        # are gone and readers below the floor must bootstrap.
                        sql(f"delete from sync_private.operation_receipts where owner_id='{owner}'; "
                            f"delete from sync_private.change_log where owner_id='{owner}'; "
                            f"update sync_private.account_state set retained_after=revision where owner_id='{owner}';")
                        answer = 'ok'
                    elif step == 'epoch':
                        # As after a restore. Put back in the finally block.
                        answer = str(uuid.uuid4())
                        # Captures of the earlier epoch can no longer be read.
                        # Freed so the three-capture cap is not what this
                        # checks: the account has made three already.
                        sql(f"update sync_private.backend_state set server_epoch='{answer}'; "
                            f"delete from sync_private.snapshots where owner_id='{owner}';")
                    else:
                        raise AssertionError('Unknown step')
                    child.stdin.write(answer + '\n')
                    child.stdin.flush()
            finally:
                child.stdin.close()
                if child.wait() != 0:
                    raise SystemExit(child.returncode)
    finally:
        if sql('select server_epoch from sync_private.backend_state;') != epoch:
            sql(f"update sync_private.backend_state set server_epoch='{epoch}';")
        backend.cleanup()


if __name__ == '__main__':
    main()
