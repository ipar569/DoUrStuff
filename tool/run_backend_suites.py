"""Runs every backend suite against the local stack, one at a time.

One at a time because some suites add database-wide test triggers. Captured
replies are checked with the Dart wire rules. The suites create and delete
synthetic users only. All suites run even when one fails.
"""
import argparse
from pathlib import Path
import shutil
import subprocess
import sys
import time

import local_bulk_scenarios
import local_order_scenarios
import local_restore_scenarios
import local_tag_scenarios
import local_view_scenarios

ROOT = Path(__file__).resolve().parents[1]
WIRE = ['foundation', 'apply', 'task_create', 'task_fields', 'task_due', 'task_delete', 'task_restore',
        'milestone_create', 'milestone_commands', 'milestone_order', 'tag_commands', 'memberships',
        'saved_views', 'snapshots', 'history', 'retention', 'deleted_content', 'resolution',
        'resolved_content', 'compound_recovery', 'recurrence']
DART = ['transport', 'worker', 'read_model', 'sign_in']
SCENARIOS = ['chain', 'equivalent', 'held', 'causal', *local_order_scenarios.SCENARIOS,
             *local_tag_scenarios.SCENARIOS, *local_view_scenarios.SCENARIOS,
             *local_restore_scenarios.SCENARIOS, *local_bulk_scenarios.SCENARIOS]


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--supabase', default='supabase')
    parser.add_argument('--dart', default='dart')
    parser.add_argument('--part', choices=['server', 'client'], help='only the server suites, or only '
                        'those with the app\'s SQLite client')
    args = parser.parse_args()
    # Absolute: Windows does not start a program from a relative path here.
    dart, supabase = (str(Path(found).resolve()) if (found := shutil.which(name)) else sys.exit(f'{name} not found')
                      for name in (args.dart, args.supabase))
    out = ROOT / '.tools/backend-suites'
    out.mkdir(parents=True, exist_ok=True)
    cli = ['--supabase', supabase]
    failed = []

    def run(name, *commands):
        started = time.monotonic()
        ok = all(subprocess.run([str(a) for a in command], cwd=ROOT).returncode == 0 for command in commands)
        print(f'{"PASS" if ok else "FAIL"} {name} ({time.monotonic() - started:.0f} s)', flush=True)
        if not ok:
            failed.append(name)

    def suite(name, *extra):
        return [sys.executable, f'tool/test_backend_{name}.py', *extra]

    if args.part != 'client':
        due, tags = out / 'due-fixtures.json', out / 'tag-normalization'
        run('fixtures', [dart, 'run', 'tool/export_due_fixtures.dart', due],
            [dart, 'run', 'tool/export_tag_normalization.dart', tags])
        run('tag_normalization',
            suite('tag_normalization', '--fixtures', tags / 'tag-normalization-parity.json'))
        for name in WIRE:
            wire = out / f'{name}-wire.json'
            wire.unlink(missing_ok=True)
            extra = ['--fixtures', due] if name == 'task_due' else ['--dart', dart] if name == 'recurrence' else []
            run(name, suite(name, *cli, *extra, '--wire-output', wire),
                [dart, 'run', 'tool/check_backend_wire.dart', wire])
    if args.part != 'server':
        for name in DART:
            run(name, suite(name, *cli, '--dart', dart))
        for name, extra in (('local_pull', []), ('local_pull_compaction', ['--inherited-compaction'])):
            pull = out / f'{name}.json'
            run(name, suite('local_pull', *cli, *extra, '--output', pull),
                [dart, 'run', 'tool/check_backend_pull.dart', pull])
        for scenario in SCENARIOS:
            run('local_commands ' + scenario,
                suite('local_commands', *cli, '--dart', dart, '--scenario', scenario,
                      '--output', out / f'commands-{scenario}.json'))
    if failed:
        sys.exit('Failed: ' + ', '.join(failed))
    print('All backend suites passed.')


if __name__ == '__main__':
    main()
