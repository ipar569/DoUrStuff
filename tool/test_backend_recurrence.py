"""Real local account protocol v3: series, occurrences, reminders, snooze.

Synthetic owners only. With --dart also runs two SQLite clients with the app's
sync worker through repeating tasks, reminders, snooze and the guest copy.
"""
import argparse
from concurrent.futures import ThreadPoolExecutor
from copy import deepcopy
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

from test_backend_apply import observed, predecessor, uid
from test_backend_foundation import Backend, require, sql
from test_backend_memberships import dependency
from test_backend_task_create import TaskFixture, status

RULE = dict(frequency='daily', interval=1, weekdays=[], month_day=None, until=None, count=None)
REMINDER = dict(unit='minutes', value=30, time='09:00', zone='UTC')
ABSENT = {'kind': 'absent'}


def captured(backend, name, token, request):
    """A snapshot reply with its read time, which Dart needs to judge its expiry."""
    reply = backend.rpc(name, token, request)
    if reply['status'] == 'success':
        backend.wire[-1]['checked_at_utc'] = datetime.now(timezone.utc).isoformat().replace('+00:00', 'Z')
    return reply


def schedule(rule=RULE, start='2027-01-01', time=None, zone=None):
    return dict(rule=dict(rule), start=start, time=time, zone=zone)


class V3(TaskFixture):
    """The same helpers, speaking version 3."""

    def register(self, device):
        self.backend.rpc('register_device', self.token, dict(
            protocol_version=3, device_epoch=device, server_epoch=self.epoch))

    def request(self, *ops, version=3):
        return dict(protocol_version=version, server_epoch=self.epoch, after_revision=0, operations=list(ops))

    def pull(self, after=0):
        return self.backend.rpc('pull', self.token, dict(protocol_version=3, history_version=1, resolution_version=1,
            after=dict(server_epoch=self.epoch, revision=after), limit=200))['result']

    def command(self, seq, command, key, values, bases=None, parents=(), device=None):
        op = self.op(seq, None)
        op.update(protocol_version=3, command=command,
                  entity=dict(kind=command.split('.')[0], key=key if isinstance(key, list) else [key]),
                  patches={g: dict(base=(bases or {}).get(g, ABSENT), value=v) for g, v in values.items()},
                  dependencies=[dependency(p) for p in parents])
        if device:
            op['device_epoch'] = device
        return op

    def series(self, seq, key=None, first=None, rule=RULE):
        return self.command(seq, 'series.create', key or uid(), dict(
            existence=True, description='Every day', schedule=dict(
                segment_id=uid(), first_task_id=first or uid(), schedule=schedule(rule),
                engine_version=1, tzdata_version='2026a'),
            template=dict(title='Water', priority=2, estimate_minutes=None, tag_ids=[], milestones=['Fill'])))

    def occurrence(self, series, ordinal=1):
        s = series['patches']['schedule']['value']
        return dict(series_id=series['entity']['key'][0], segment_id=s['segment_id'], ordinal=ordinal,
                    slot=f'2027-01-{ordinal + 1:02}', schedule=s['schedule'])

    def generate(self, seq, series, task, title='Water', device=None, **more):
        return self.command(seq, 'task.generate', task, dict(
            existence=True, title=title, priority='medium', status_group=status(),
            occurrence=self.occurrence(series)) | more, device=device)

    def reminder(self, seq, parent, key=None, command='reminder.create', rule=REMINDER, device=None):
        return self.command(seq, command, key or uid(), dict(
            existence=True, rule=rule, parent=parent['entity']['key'][0]), parents=[parent], device=device)

    def results(self, *ops):
        return self.apply(*ops)['result']['results']

    def outcome(self, *ops):
        return [r['disposition'] for r in self.results(*ops)]

    def judged(self, op):
        reply = self.results(op)[0]
        return {p['disposition'] for p in reply['fields']}

    def shadow(self, kind, key):
        found = sql(f"select fields from sync_private.{kind}_shadow where owner_id='{self.owner}' and {kind}_id='{key}';")
        return json.loads(found) if found else None

    def revision(self):
        return int(sql(f"select revision from sync_private.account_state where owner_id='{self.owner}';"))

    def everything(self):
        return self.state(), [sql(f"select coalesce(jsonb_agg(to_jsonb(t) order by to_jsonb(t)::text),'[]') "
                                  f"from sync_private.{t} t where owner_id='{self.owner}';")
                              for t in ('series_shadow', 'reminder_shadow', 'milestone_shadow', 'membership_shadow')]


def two_clients(backend, epoch, dart):
    owner, token = backend.create_user()
    # The synthetic session reaches the child only through its environment.
    env = dict(os.environ, DOURSTUFF_SYNC_URL=backend.url, DOURSTUFF_SYNC_KEY=backend.anon,
               DOURSTUFF_SYNC_TOKEN=token, DOURSTUFF_SYNC_OWNER=owner, DOURSTUFF_SYNC_EPOCH=epoch)
    with tempfile.TemporaryDirectory(prefix='dourstuff-recurrence-', ignore_cleanup_errors=True) as work:
        subprocess.run([dart, 'run', 'tool/check_backend_recurrence.dart', work], env=env, check=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--supabase', default='supabase')
    parser.add_argument('--dart')
    parser.add_argument('--wire-output', type=Path)
    args = parser.parse_args()
    subprocess.run([sys.executable, str(Path(__file__).with_name('local_backend.py'))], check=True)
    backend = Backend(args.supabase)
    epoch = sql('select server_epoch from sync_private.backend_state;')
    passed = 0

    def check(label):
        nonlocal passed
        passed += 1
        print('PASS: ' + label, flush=True)

    try:
        # One device: every new command, retries and what a pull returns.
        f = V3(backend, epoch)
        task = f.create()
        series = f.series(2, first=f.task)
        place = f.command(3, 'task.occurrence', f.task, dict(occurrence=f.occurrence(series, 0)))
        reminder = f.reminder(4, task)
        snooze = f.command(5, 'task.snooze', f.task, dict(snooze=1800000000000))
        clear = f.command(6, 'task.snooze', f.task, dict(snooze=None), dict(snooze=predecessor(snooze, 1800000000000)))
        edit = f.command(7, 'series.edit', series['entity']['key'], dict(description='Changed'),
                         dict(description=predecessor(series, 'Every day')))
        later = REMINDER | dict(value=60)
        change = f.command(8, 'reminder.edit', reminder['entity']['key'], dict(rule=later),
                           dict(rule=predecessor(reminder, REMINDER)))
        ops = [task, series, place, reminder, snooze, clear, edit, change]
        with ThreadPoolExecutor(max_workers=2) as pool:
            replies = list(pool.map(lambda _: f.apply(*ops), range(2)))
        require(replies[0] == replies[1] and replies[0]['protocol_version'] == 3, 'One receipt for concurrent sends')
        require([r['disposition'] for r in replies[0]['result']['results']] == ['applied'] * 8, 'All commands apply')
        key, alarm = series['entity']['key'][0], reminder['entity']['key'][0]
        require(f.shadow('series', key)['description'] == dict(revision=7, value='Changed') and
                f.shadow('series', key)['template']['revision'] == 2, 'Series groups have their own revisions')
        require(f.shadow('reminder', alarm)['rule'] == dict(revision=8, value=later), 'Reminder rule')
        require(f.fields()['snooze'] == dict(revision=6, value=None) and
                f.fields()['occurrence']['revision'] == 3, 'Task groups')
        before = f.everything()
        require(f.apply(*ops) == replies[0] and f.everything() == before, 'Lost answer retry changes nothing')
        changed = deepcopy(series); changed['patches']['description']['value'] = 'Other'
        require(f.apply(changed)['code'] == 'payloadMismatch', 'Payload identity')
        kinds = [r['entity']['kind'] for g in f.pull()['groups'] for r in g['records']]
        require(kinds == ['task', 'series', 'task', 'reminder', 'task', 'task', 'series', 'reminder'], 'Pull order')
        check('every v3 command, concurrent and lost-answer retries, field revisions and pull records')

        # Version negotiation. An account without v3 content still serves v2.
        old = V3(backend, epoch)
        require(backend.rpc('apply', old.token, old.request(old.create(), version=2))['protocol_version'] == 2, 'v2 kept')
        before = old.everything()
        require(backend.rpc('apply', old.token, old.request(old.series(2), version=2))['code'] == 'unsupportedProtocol',
                'A v3 operation needs a v3 message')
        require(old.everything() == before, 'Refusal consumes nothing')
        require(old.outcome(old.op(2, 'Y')) == ['applied'],
                'A v2 operation in a v3 message')
        requests = dict(
            apply=f.request(version=2) | dict(operations=[f.op(9, 'Y')]),
            pull=dict(protocol_version=2, after=dict(server_epoch=epoch, revision=0), limit=10),
            snapshot_begin=dict(protocol_version=2, server_epoch=epoch),
            register_device=dict(protocol_version=2, device_epoch=uid(), server_epoch=epoch))
        before = f.everything()
        for name, request in requests.items():
            require(backend.rpc(name, f.token, request).get('code') == 'unsupportedProtocol', name + ' refuses an old client')
        require(f.everything() == before, 'An old client changes nothing')
        require(len(old.pull()['groups']) == 2, 'The other account is unaffected')
        check('version 2 kept without v3 content; refused, unchanged, once the account holds it')

        # Two devices close the same occurrence and generate the next one.
        f = V3(backend, epoch); second = uid(); f.register(second)
        tag = f.op(1, None); tag.update(command='tag.create', entity=dict(kind='tag', key=[uid()]), patches=dict(
            existence=dict(base=ABSENT, value=True),
            name=dict(base=ABSENT, value=dict(name='Home', normalized_name='home'))))
        series = f.series(2)
        nxt, step, alarm = uid(), uid(), uid()

        def generated(start, device=None, **more):
            t = f.generate(start, series, nxt, device=device, milestone_order=dict(ordered_ids=[step]), **more)
            return [t,
                    f.command(start + 1, 'milestone.generate', step, dict(existence=True, title='Fill', completion=None,
                              parent=nxt), parents=[t], device=device),
                    f.command(start + 2, 'membership.generate', [nxt, tag['entity']['key'][0]], dict(membership=True),
                              parents=[t], device=device),
                    f.reminder(start + 3, t, alarm, 'reminder.generate', device=device)]
        require(f.outcome(tag, series, *generated(3)) == ['applied'] * 6, 'First device generates')
        fields = f.fields(nxt)
        results = f.results(*generated(1, second))
        require({p['disposition'] for r in results for p in r['fields']} == {'equivalent'}, 'Same occurrence is one task')
        require(f.fields(nxt) == fields, 'Nothing is written twice')
        check('two devices generating one occurrence with its step, tag and reminder converge')

        # Changed since it was generated: the change stands.
        require(f.outcome(f.op(7, 'Renamed', observed(3, 'Water'), task=nxt)) == ['applied'], 'Rename')
        third = uid(); f.register(third)
        title = {p['group']: p for p in f.results(*generated(1, third))[0]['fields']}['title']
        require(title['disposition'] == 'equivalent' and f.fields(nxt)['title']['value'] == 'Renamed',
                'A later rename is kept')
        # Generated differently and nobody changed it: a choice, not a merge.
        fourth = uid(); f.register(fourth)
        other = f.generate(1, series, nxt, device=fourth, estimate_minutes=15)
        other['patches']['priority']['value'] = 'high'
        reply = f.results(other)[0]
        found = {p['group']: p['disposition'] for p in reply['fields']}
        require(reply['disposition'] == 'partial' and found['priority'] == 'conflict' and
                found['estimate_minutes'] == 'conflict' and found['title'] == 'equivalent', 'Different templates conflict')
        require(f.fields(nxt)['priority']['value'] == 'medium', 'The first value stays')
        # Deleted meanwhile: stays deleted.
        gone = f.op(8, False, observed(3, True), task=nxt, group='existence'); gone['command'] = 'task.delete'
        require(f.outcome(gone) == ['applied'], 'Delete')
        fifth = uid(); f.register(fifth)
        again = f.results(generated(1, fifth)[0])[0]
        require({p['disposition'] for p in again['fields']} == {'equivalent'} and
                f.fields(nxt)['existence']['value'] is False, 'A deleted occurrence is not revived')
        check('a changed occurrence keeps the change, different templates conflict, a deleted one stays deleted')

        # Values are judged with a receipt; malformed envelopes roll back.
        f = V3(backend, epoch); f.apply(f.create())
        seq = 2
        good = f.series(1)['patches']
        bad = [('series.create', dict(schedule=good['schedule']['value'] | dict(schedule=schedule(RULE | dict(interval=0))))),
               ('series.create', dict(schedule=good['schedule']['value'] | dict(schedule=schedule(RULE | dict(count=3, until='2027-02-01'))))),
               ('series.create', dict(schedule=good['schedule']['value'] | dict(schedule=schedule(start='2027-02-30')))),
               ('series.create', dict(schedule=good['schedule']['value'] | dict(schedule=schedule(time='25:00', zone='UTC')))),
               ('series.create', dict(schedule=good['schedule']['value'] | dict(engine_version=0))),
               ('series.create', dict(template=good['template']['value'] | dict(title=' '))),
               ('series.create', dict(template=good['template']['value'] | dict(tag_ids=['x']))),
               ('series.create', dict(description='x' * 8001)),
               ('task.occurrence', dict(occurrence=dict(series_id=uid(), segment_id=uid(), ordinal=-1, slot='2027-01-01', schedule=schedule()))),
               ('task.occurrence', dict(occurrence=dict(series_id=uid(), segment_id=uid(), ordinal=0, slot='2027-01-01T09:00', schedule=schedule()))),
               ('task.snooze', dict(snooze='soon')), ('task.snooze', dict(snooze=8640000000000001)),
               ('reminder.create', dict(rule=REMINDER | dict(value=40321))),
               ('reminder.create', dict(rule=REMINDER | dict(unit='weeks'))),
               ('reminder.create', dict(rule=REMINDER | dict(extra=1)))]
        for command, wrong in bad:
            values = {k: v['value'] for k, v in good.items()} if command == 'series.create' else \
                dict(existence=True, rule=REMINDER, parent=f.task) if command == 'reminder.create' else {}
            key = f.task if command.startswith('task') else uid()
            reply = f.results(f.command(seq, command, key, values | wrong))[0]
            require((reply['rejection_code'] or '').startswith('invalid_'), f'{command} {wrong} is refused with a receipt')
            seq += 1
        require(sql(f"select count(*) from sync_private.series_shadow where owner_id='{f.owner}';") == '0' and
                sql(f"select count(*) from sync_private.reminder_shadow where owner_id='{f.owner}';") == '0' and
                set(f.fields()) == {'title', 'priority', 'existence', 'status_group'}, 'Refused values are not stored')
        before = f.everything()
        wrong = [f.command(seq, 'series.create', uid(), dict(existence=True, title='x')),
                 f.command(seq, 'task.snooze', f.task, dict(snooze=1, title='x')),
                 f.command(seq, 'series.unknown', uid(), dict(existence=True)),
                 f.command(seq, 'reminder.create', uid(), dict(existence=True, rule=REMINDER, parent='x')),
                 f.command(seq, 'task.snooze', f.task, dict(snooze=1)) | dict(protocol_version=2),
                 f.op(seq, 'Y') | dict(protocol_version=3)]
        for op in wrong:
            code, reply = backend.request('POST', '/rest/v1/rpc/sync_apply', f.token, dict(request=f.request(op)))
            # An unknown command is answered; a wrong shape is refused outright.
            require(code == 400 or (op['command'] == 'series.unknown' and reply.get('status') == 'failure'),
                    f"Malformed envelope {op['command']} got {code} {reply.get('status')}")
        require(f.everything() == before, 'Malformed envelopes roll back')
        check('invalid values are kept for recovery with a receipt; malformed envelopes change nothing')

        # Reminders follow their task; accounts are apart.
        f = V3(backend, epoch); other = V3(backend, epoch)
        task = f.create(); reminder = f.reminder(2, task)
        f.apply(task, reminder); other.apply(other.create())
        foreign = other.reminder(2, task); foreign['dependencies'] = []
        found = other.judged(foreign)
        require(found == {'recovery'}, f"{found}: another account's task is no parent")
        same = other.reminder(3, dict(task, entity=dict(kind='task', key=[other.task])), reminder['entity']['key'][0])
        same['dependencies'] = []
        require(other.outcome(same) == ['applied'], 'The same ID in another account')
        before = f.everything()
        gone = f.op(3, False, observed(1, True), group='existence'); gone['command'] = 'task.delete'
        hidden = f.command(4, 'reminder.edit', reminder['entity']['key'], dict(rule=REMINDER | dict(value=5)),
                           dict(rule=observed(2, REMINDER)))
        require(f.outcome(gone) == ['applied'] and f.judged(hidden) == {'recovery'}, 'A hidden reminder is not edited')
        for table in ('series_shadow', 'reminder_shadow'):
            for token in (f.token, None):
                code, _ = backend.request('GET', f'/rest/v1/{table}', token)
                require(code in (401, 404, 406), 'No REST access')
            for role in ('anon', 'authenticated', 'service_role'):
                require(sql(f"select has_table_privilege('{role}','sync_private.{table}','select');") == 'f', 'No grant')
            require(sql(f"select relrowsecurity and relforcerowsecurity from pg_class where oid='sync_private.{table}'::regclass;")
                    == 't', 'Forced row security')
        for name in ('apply', 'pull', 'snapshot_begin', 'snapshot_page', 'register_device', 'resolve_recovery', 'resolve_create'):
            require(sql(f"select has_function_privilege('authenticated','public.sync_{name}(jsonb)','execute') and "
                        f"not has_function_privilege('anon','public.sync_{name}(jsonb)','execute') and "
                        f"not has_function_privilege('authenticated','sync_private.core_{name}(jsonb)','execute');") == 't',
                    'Only the public functions, only for a signed-in user')
        check('task visibility, account isolation, forced row security and private functions')

        # A conflict on a series is settled like any other, and captured.
        f = V3(backend, epoch); second = uid(); f.register(second)
        series = f.series(1); key = series['entity']['key']
        base = dict(description=observed(1, 'Every day'))
        require(f.outcome(series, f.command(2, 'series.edit', key, dict(description='One'), base)) == ['applied'] * 2, 'First edit')
        lost = f.command(1, 'series.edit', key, dict(description='Two'), base, device=second)
        require(f.outcome(lost) == ['conflict'], 'Second edit conflicts')
        candidate = json.loads(sql(f"select record from sync_private.recovery_candidates where owner_id='{f.owner}';"))
        mine = f.command(2, 'series.edit', key, dict(description='Two'), dict(description=observed(2, 'One')), device=second)
        reply = backend.rpc('resolve_recovery', f.token, dict(
            protocol_version=3, resolution_version=1, cursor=dict(server_epoch=epoch, revision=f.revision()),
            operation_id=mine['operation_id'], device_epoch=second, sequence=2, conflict_id=candidate['id'],
            expected_conflict_revision=candidate['revision'], observed_fields=f.shadow('series', key[0]),
            choice='replace', replacement=mine, held_choices=[]))
        require(reply['status'] == 'success' and f.shadow('series', key[0])['description']['value'] == 'Two', 'Keep mine')
        task = f.create(3); f.apply(task, f.reminder(4, task))
        begin = captured(backend, 'snapshot_begin', f.token, dict(protocol_version=3, history_version=1, resolution_version=1,
                                                             server_epoch=epoch))['result']
        page = captured(backend, 'snapshot_page', f.token, dict(protocol_version=3, history_version=1, resolution_version=1,
                                                           server_epoch=epoch, token=begin['token'], page=0))['result']
        require(sorted(r['entity']['kind'] for r in page['records']) == ['reminder', 'series', 'task'], 'Snapshot kinds')
        check('a series conflict is resolved with a v3 replacement; snapshots hold series and reminders')

        # Thirty days after deletion only the identity is left.
        f = V3(backend, epoch)
        task = f.create(); series = f.series(2); own = f.reminder(3, task); lone = f.create(4, uid()); child = f.reminder(5, lone)
        f.apply(task, series, own, lone, child)
        drop = f.op(8, False, observed(4, True), task=lone['entity']['key'][0], group='existence'); drop['command'] = 'task.delete'
        require(f.outcome(
            f.command(6, 'series.delete', series['entity']['key'], dict(existence=False), dict(existence=observed(2, True))),
            f.command(7, 'reminder.delete', own['entity']['key'], dict(existence=False), dict(existence=observed(3, True))),
            drop) == ['applied'] * 3, 'Deletions')
        prune = lambda: json.loads(sql(f"select sync_private.prune_deleted_content('{f.owner}',200);"))['shadows_compacted']
        require(prune() == 0, 'Recent deletions keep their content')
        past = f"=clock_timestamp()-interval '721 hours' where owner_id='{f.owner}'"
        sql(f"update sync_private.series_shadow set deleted_at{past} and deleted_at is not null; "
            f"update sync_private.reminder_shadow set deleted_at{past} and deleted_at is not null; "
            f"update sync_private.task_deletions set deleted_at{past};")
        require(prune() == 4, 'Series, reminder, task and its reminder are cleared')
        require(set(f.shadow('series', series['entity']['key'][0])) == {'existence'} and
                set(f.shadow('reminder', own['entity']['key'][0])) == {'existence', 'parent'} and
                set(f.shadow('reminder', child['entity']['key'][0])) == {'existence', 'parent'}, 'Only identity is left')
        # The log keeps earlier values until its own retention, as for tasks.
        capture = captured(backend, 'snapshot_begin', f.token, dict(protocol_version=3, history_version=1, resolution_version=1,
                                                               server_epoch=epoch))['result']
        page = captured(backend, 'snapshot_page', f.token, dict(protocol_version=3, history_version=1, resolution_version=1,
                                                           server_epoch=epoch, token=capture['token'], page=0))['result']
        require('Every day' not in json.dumps(page), 'A new device is not given the content')
        require(prune() == 0, 'Cleaning again finds nothing')
        check('deleted series and reminders lose their content after 30 days')

        if args.wire_output:
            args.wire_output.write_text(json.dumps(backend.wire), encoding='utf-8')
        if args.dart:
            two_clients(backend, epoch, args.dart)
            passed += 1
        print(f'{passed} recurrence integration groups passed.')
    finally:
        backend.cleanup()


if __name__ == '__main__':
    main()
