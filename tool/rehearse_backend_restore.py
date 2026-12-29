"""Rehearses the restore in docs/runbooks/backend.md on a CI machine's stack.

One synthetic account writes a task. The data is dumped, the database is made
again from the migrations alone, and the dump is loaded into it under a new
server epoch. Then the same sign-in must work, a client with the old epoch
must be refused, and one with the new epoch must get the task.

It empties the database, so it runs on a disposable CI machine only.
"""
import argparse
import json
import os
from pathlib import Path
import secrets
import subprocess
import sys
import tempfile
import uuid

from test_backend_foundation import Backend, require, sql
from test_backend_resolution import begin, page
from test_backend_task_create import TaskFixture

ROOT = Path(__file__).resolve().parents[1]
EPOCH = 'select server_epoch from sync_private.backend_state;'


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--supabase', default='supabase')
    args = parser.parse_args()
    require(os.environ.get('GITHUB_ACTIONS') == 'true', 'For a disposable CI machine only')

    def cli(*command):
        result = subprocess.run([args.supabase, *command], cwd=ROOT, capture_output=True, text=True)
        # The dump and the CLI's output can hold credentials: name the step only.
        require(result.returncode == 0, f'supabase {" ".join(command[:2])} failed')

    backend = Backend(args.supabase)
    old = sql(EPOCH)
    f = TaskFixture(backend, old)
    require(f.apply(f.create(title='Kept'))['status'] == 'success', 'Task before the dump')
    password = secrets.token_urlsafe(32)
    status, user = backend.request('PUT', '/auth/v1/admin/users/' + f.owner, backend.admin, {'password': password})
    require(status == 200, 'Synthetic password')

    with tempfile.TemporaryDirectory() as work:
        dump = Path(work) / 'data.sql'
        cli('db', 'dump', '--local', '--data-only', '--use-copy', '--schema', 'auth,sync_private', '--file', str(dump))
        cli('db', 'reset', '--local', '--no-seed')
        require(sql('select count(*) from auth.users;') == '0', 'The new database is empty')
        # The migrations made one row, the epoch. The restored server gets one
        # of its own at the end, so no client mixes the two histories.
        sql('begin;\nset local session_replication_role = replica;\ndelete from sync_private.backend_state;\n'
            + dump.read_text(encoding='utf-8')
            + '\nupdate sync_private.backend_state set server_epoch = gen_random_uuid();\ncommit;')
    new = sql(EPOCH)
    require(new != old, 'New server epoch')

    status, session = backend.request('POST', '/auth/v1/token?grant_type=password',
                                      body={'email': user['email'], 'password': password})
    require(status == 200, 'The restored account signs in')
    f.token = session['access_token']
    device = str(uuid.uuid4())
    refused = backend.rpc('register_device', f.token, {
        'protocol_version': 2, 'device_epoch': device, 'server_epoch': old})
    require(refused['status'] != 'success', 'The old epoch is refused')
    f.epoch, f.device = new, device
    f.register(device)
    shot = begin(f)
    pages = [page(f, shot, i) for i in range(shot['page_count'])]
    require('"Kept"' in json.dumps(pages), 'The task is in the restored account')
    backend.cleanup()
    print('Restore rehearsal passed.')


if __name__ == '__main__':
    main()
