-- Account protocol v3: repeating series, occurrence identity, reminders and
-- snooze (B3, 29 December 2026). See docs/architecture/account-protocol-v3.md.
--
-- Version 2 keeps its exact behaviour. The existing RPC bodies become private
-- core functions; the public functions only negotiate the version. An account
-- that holds version 3 content answers a version 2 client unsupportedProtocol,
-- because that client would reject or lose the content.
--
-- Existing function bodies change through patch(), which requires each anchor
-- to occur exactly once and otherwise aborts the migration. All earlier
-- migrations, receipts, originals and canonical values are unchanged.
alter table sync_private.account_state add column protocol_floor smallint
  not null default 2 check (protocol_floor in (2,3));

create table sync_private.series_shadow (
  owner_id uuid not null references sync_private.account_state on delete cascade,
  series_id uuid not null,
  fields jsonb not null check (jsonb_typeof(fields)='object' and fields ? 'existence'),
  delete_operation_id uuid,
  deleted_at timestamptz,
  primary key (owner_id,series_id),
  check ((delete_operation_id is null)=(deleted_at is null))
);
create table sync_private.reminder_shadow (
  owner_id uuid not null references sync_private.account_state on delete cascade,
  reminder_id uuid not null,
  task_id uuid not null,
  fields jsonb not null check (jsonb_typeof(fields)='object' and fields ?& array['existence','parent']),
  delete_operation_id uuid,
  deleted_at timestamptz,
  primary key (owner_id,reminder_id),
  check ((delete_operation_id is null)=(deleted_at is null)),
  foreign key (owner_id,task_id) references sync_private.task_shadow(owner_id,task_id) on delete cascade
);
create index reminder_shadow_task on sync_private.reminder_shadow(owner_id,task_id);
do $$ declare name text; begin
  foreach name in array array['series_shadow','reminder_shadow'] loop
    execute format('alter table sync_private.%I enable row level security',name);
    execute format('alter table sync_private.%I force row level security',name);
    execute format('create policy own_rows on sync_private.%I to dourstuff_rpc using (owner_id=(select sync_private.request_owner())) with check (owner_id=(select sync_private.request_owner()))',name);
    execute format('revoke all on sync_private.%I from public,anon,authenticated,service_role',name);
    execute format('grant select,insert,update on sync_private.%I to dourstuff_rpc',name);
  end loop;
end $$;

create function sync_private.integer_between(value jsonb, low bigint, high bigint)
returns boolean language sql immutable set search_path='' as $$
  select coalesce(case when jsonb_typeof(value)='number' and value::text ~ '^-?[0-9]{1,16}$'
    then value::text::numeric between low and high else false end,false)
$$;

create function sync_private.valid_recurrence_schedule(value jsonb)
returns boolean language plpgsql immutable set search_path='' as $$
declare rule jsonb; frequency text;
begin
  if not sync_private.exact_keys(value,array['rule','start','time','zone']) then return false; end if;
  rule := value->'rule';
  if not sync_private.exact_keys(rule,array['frequency','interval','weekdays','month_day','until','count']) then return false; end if;
  frequency := rule->>'frequency';
  if jsonb_typeof(rule->'frequency')<>'string' or frequency not in ('daily','weekly','monthly')
    or not sync_private.integer_between(rule->'interval',1,999)
    or jsonb_typeof(rule->'weekdays')<>'array' then return false; end if;
  if jsonb_array_length(rule->'weekdays')>(case when frequency='weekly' then 7 else 0 end)
    or exists(select 1 from jsonb_array_elements(rule->'weekdays') e(v) where not sync_private.integer_between(v,1,7))
    or (select count(*)<>count(distinct v) from jsonb_array_elements(rule->'weekdays') e(v)) then return false; end if;
  if rule->'month_day'<>'null' and (frequency<>'monthly' or not sync_private.integer_between(rule->'month_day',1,31)) then return false; end if;
  if rule->'count'<>'null' and (rule->'until'<>'null' or not sync_private.integer_between(rule->'count',1,10000)) then return false; end if;
  if rule->'until'<>'null' and (jsonb_typeof(rule->'until')<>'string' or not sync_private.valid_civil_date(rule->>'until')) then return false; end if;
  if jsonb_typeof(value->'start')<>'string' or not sync_private.valid_civil_date(value->>'start') then return false; end if;
  if value->'time'='null' and value->'zone'='null' then return true; end if;
  return jsonb_typeof(value->'time')='string' and value->>'time' ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
    and jsonb_typeof(value->'zone')='string' and length(value->>'zone') between 1 and 64;
end $$;

create function sync_private.valid_series_schedule(value jsonb)
returns boolean language sql stable set search_path='' as $$
  select coalesce(sync_private.exact_keys(value,array['segment_id','first_task_id','schedule','engine_version','tzdata_version'])
    and sync_private.is_uuid(value->'segment_id') and sync_private.is_uuid(value->'first_task_id')
    and sync_private.integer_between(value->'engine_version',1,1000)
    and jsonb_typeof(value->'tzdata_version')='string' and length(value->>'tzdata_version') between 1 and 64
    and sync_private.valid_recurrence_schedule(value->'schedule'),false)
$$;

create function sync_private.valid_series_template(value jsonb)
returns boolean language plpgsql stable set search_path='' as $$
begin
  return coalesce(sync_private.exact_keys(value,array['title','priority','estimate_minutes','tag_ids','milestones'])
    and sync_private.valid_title(value->'title') and sync_private.integer_between(value->'priority',0,3)
    and sync_private.valid_estimate(value->'estimate_minutes')
    and sync_private.valid_milestone_order(jsonb_build_object('ordered_ids',value->'tag_ids'))
    and jsonb_typeof(value->'milestones')='array'
    and not exists(select 1 from jsonb_array_elements(case when jsonb_typeof(value->'milestones')='array'
      then value->'milestones' else '[]' end) e(v) where not sync_private.valid_title(v)),false);
end $$;

create function sync_private.valid_occurrence(value jsonb)
returns boolean language plpgsql stable set search_path='' as $$
begin
  return coalesce(sync_private.exact_keys(value,array['series_id','segment_id','ordinal','slot','schedule'])
    and sync_private.is_uuid(value->'series_id') and sync_private.is_uuid(value->'segment_id')
    and sync_private.integer_between(value->'ordinal',0,10000000)
    and jsonb_typeof(value->'slot')='string'
    and value->>'slot' ~ (case when value->'schedule'->'time'='null' then '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
      else '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}$' end)
    and sync_private.valid_civil_date(left(value->>'slot',10))
    and sync_private.valid_recurrence_schedule(value->'schedule'),false);
end $$;

create function sync_private.valid_reminder_rule(value jsonb)
returns boolean language sql immutable set search_path='' as $$
  select coalesce(sync_private.exact_keys(value,array['unit','value','time','zone'])
    and case value->>'unit' when 'minutes' then sync_private.integer_between(value->'value',0,40320)
      when 'days' then sync_private.integer_between(value->'value',1,365) else false end
    and jsonb_typeof(value->'time')='string' and value->>'time' ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
    and jsonb_typeof(value->'zone')='string' and length(value->>'zone') between 1 and 64,false)
$$;

create function sync_private.is_v3_command(command text)
returns boolean language sql immutable set search_path='' as $$
  select coalesce(command in ('task.generate','task.occurrence','task.snooze','milestone.generate','membership.generate',
    'series.create','series.edit','series.delete','reminder.create','reminder.edit','reminder.delete','reminder.generate'),false)
$$;

-- Structure only; values are judged at apply and rejected with a receipt.
create function sync_private.valid_v3_envelope(op jsonb)
returns boolean language plpgsql immutable set search_path='' as $$
declare command text := op->>'command'; kind text := split_part(op->>'command','.',1); allowed text[]; parents integer := 0;
begin
  if not sync_private.is_v3_command(command) or (op->'protocol_version')::text is distinct from '3'
    or op->'entity'->>'kind' is distinct from kind
    or jsonb_typeof(op->'entity'->'key') is distinct from 'array'
    or jsonb_array_length(op->'entity'->'key')<>(case when kind='membership' then 2 else 1 end)
    or (kind='membership' and not sync_private.is_uuid(op->'entity'->'key'->1)) then return false; end if;
  -- Identity, counters, bases, dependencies and exact keys as in version 2.
  if not sync_private.exact_keys(op->'entity',array['kind','key'])
    or not coalesce(sync_private.valid_task_envelope(op||jsonb_build_object('protocol_version',2,'command','task.edit',
      'entity',jsonb_build_object('kind','task','key',jsonb_build_array(op->'entity'->'key'->0)))),false) then return false; end if;
  case command
    when 'task.generate' then allowed := array['title','description','priority','estimate_minutes','due','status_group','existence','occurrence','milestone_order'];
    when 'task.occurrence' then allowed := array['occurrence'];
    when 'task.snooze' then allowed := array['snooze'];
    when 'milestone.generate' then allowed := array['existence','title','completion','parent']; parents := 1;
    when 'membership.generate' then allowed := array['membership']; parents := 2;
    when 'series.create' then allowed := array['template','description','schedule','existence'];
    when 'series.edit' then allowed := array['template','description','schedule'];
    when 'series.delete' then allowed := array['existence'];
    when 'reminder.create' then allowed := array['rule','parent','existence']; parents := 1;
    when 'reminder.generate' then allowed := array['rule','parent','existence']; parents := 1;
    when 'reminder.edit' then allowed := array['rule'];
    when 'reminder.delete' then allowed := array['existence'];
  end case;
  if exists(select 1 from jsonb_object_keys(op->'patches') g where not g=any(allowed))
    or jsonb_array_length(op->'dependencies')>parents then return false; end if;
  if command in ('milestone.generate','reminder.create','reminder.generate')
    and not sync_private.is_uuid(op->'patches'->'parent'->'value') then return false; end if;
  if command='membership.generate' and op->'patches'->'membership' is distinct from
    '{"base":{"kind":"absent"},"value":true}'::jsonb then return false; end if;
  return true;
end $$;

create function sync_private.reminder_visible(reminder uuid)
returns boolean language sql stable set search_path='' as $$
  select exists(select 1 from sync_private.reminder_shadow r join sync_private.task_shadow t
    on t.owner_id=r.owner_id and t.task_id=r.task_id
    where r.owner_id=sync_private.request_owner() and r.reminder_id=reminder
      and r.fields->'existence'->'value'='true'::jsonb and t.fields->'existence'->'value'='true'::jsonb)
$$;
revoke all on function sync_private.integer_between(jsonb,bigint,bigint), sync_private.valid_recurrence_schedule(jsonb),
  sync_private.valid_series_schedule(jsonb), sync_private.valid_series_template(jsonb), sync_private.valid_occurrence(jsonb),
  sync_private.valid_reminder_rule(jsonb), sync_private.is_v3_command(text), sync_private.valid_v3_envelope(jsonb),
  sync_private.reminder_visible(uuid) from public,anon,authenticated,service_role;
grant execute on function sync_private.integer_between(jsonb,bigint,bigint), sync_private.valid_recurrence_schedule(jsonb),
  sync_private.valid_series_schedule(jsonb), sync_private.valid_series_template(jsonb), sync_private.valid_occurrence(jsonb),
  sync_private.valid_reminder_rule(jsonb), sync_private.is_v3_command(text), sync_private.valid_v3_envelope(jsonb),
  sync_private.reminder_visible(uuid) to dourstuff_rpc;

create function pg_temp.patch(target regprocedure, old text, new text)
returns void language plpgsql as $$
declare body text := replace(pg_get_functiondef(target),E'\r\n',E'\n');
  before text := replace(old,E'\r\n',E'\n');
begin
  if (length(body)-length(replace(body,before,'')))<>length(before) then
    raise exception 'Function % does not hold this anchor exactly once: %',target,left(before,80);
  end if;
  execute replace(body,before,replace(new,E'\r\n',E'\n'));
end $$;

-- Apply: the new commands.
do $do$ declare apply regprocedure := 'public.sync_apply(jsonb)'; begin
perform pg_temp.patch(apply,$a$saved_view boolean; preference boolean; cleared_fields jsonb;$a$,
$b$saved_view boolean; preference boolean; cleared_fields jsonb;
  series boolean; reminder boolean; generating boolean; creation_revision bigint; uses_v3 boolean := false;$b$);
perform pg_temp.patch(apply,$a$    if saved_view or preference then
      if (saved_view and op->'dependencies'<>'[]')$a$,
$b$    if sync_private.is_v3_command(op->>'command') then
      if not sync_private.valid_v3_envelope(op) then
        raise exception using errcode='22023', message='Invalid account protocol message.';
      end if;
      uses_v3 := true;
    elsif saved_view or preference then
      if (saved_view and op->'dependencies'<>'[]')$b$);
perform pg_temp.patch(apply,$a$    if saved_view then
      shadow := null;$a$,
$b$    series := op->>'command' in ('series.create','series.edit','series.delete');
    reminder := op->>'command' in ('reminder.create','reminder.edit','reminder.delete','reminder.generate');
    generating := op->>'command' in ('task.generate','milestone.generate','membership.generate','reminder.generate');
    milestone := milestone or op->>'command'='milestone.generate';
    membership := membership or op->>'command'='membership.generate';
    if series then
      shadow := null;
      select s.fields,s.delete_operation_id into shadow.fields,shadow.delete_operation_id
        from sync_private.series_shadow s where s.owner_id=caller and s.series_id=task;
      identity_exists := found;
    elsif reminder then
      shadow := null;
      select s.fields,s.delete_operation_id into shadow.fields,shadow.delete_operation_id
        from sync_private.reminder_shadow s where s.owner_id=caller and s.reminder_id=task;
      identity_exists := found;
    elsif saved_view then
      shadow := null;$b$);
perform pg_temp.patch(apply,$a$    creating := op->>'command' in ('task.create','milestone.create','tag.create','view.create');$a$,
$b$    creating := op->>'command' in ('task.create','milestone.create','tag.create','view.create','series.create','reminder.create')
      or (generating and not membership and not identity_exists);$b$);
perform pg_temp.patch(apply,$a$    if creating then
      -- Core groups$a$,$b$    if creating or (generating and not membership) then
      -- Core groups$b$);
perform pg_temp.patch(apply,$a$?& case when saved_view then$a$,
$b$?& case when series then array['existence','template','description','schedule']
          when reminder then array['existence','rule','parent']
          when generating and not milestone then array['existence','title','priority','status_group','occurrence']
          when saved_view then$b$);
perform pg_temp.patch(apply,$a$and not saved_view and not preference then rejection := 'entity_missing';$a$,
$b$and not saved_view and not preference and not series and not reminder then rejection := 'entity_missing';$b$);
perform pg_temp.patch(apply,$a$in ('task.delete','milestone.delete','tag.delete','view.delete') and ($a$,
$b$in ('task.delete','milestone.delete','tag.delete','view.delete','series.delete','reminder.delete') and ($b$);
perform pg_temp.patch(apply,$a$      rejection := 'invalid_due';
    end if;$a$,$b$      rejection := 'invalid_due';
    end if;
    if op->'patches' ? 'occurrence' and not sync_private.valid_occurrence(op->'patches'->'occurrence'->'value') then
      rejection := 'invalid_occurrence';
    end if;
    if op->'patches' ? 'snooze' and op->'patches'->'snooze'->'value'<>'null'::jsonb
      and not sync_private.integer_between(op->'patches'->'snooze'->'value',-8640000000000000,8640000000000000) then
      rejection := 'invalid_snooze';
    end if;
    if op->'patches' ? 'template' and not sync_private.valid_series_template(op->'patches'->'template'->'value') then
      rejection := 'invalid_series_template';
    end if;
    if op->'patches' ? 'schedule' and not sync_private.valid_series_schedule(op->'patches'->'schedule'->'value') then
      rejection := 'invalid_series_schedule';
    end if;
    if op->'patches' ? 'rule' and not sync_private.valid_reminder_rule(op->'patches'->'rule'->'value') then
      rejection := 'invalid_reminder';
    end if;
    if reminder then
      if creating and rejection is null then parent_decision := sync_private.milestone_parent_decision(op);
      -- Hidden parent content is recoverable, as for milestones.
      elsif op->>'command'='reminder.edit' and identity_exists and not sync_private.reminder_visible(task) then parent_decision := 'recovery'; end if;
    end if;$b$);
perform pg_temp.patch(apply,$a$    elsif op->'patches' ? 'milestone_order' then$a$,
$b$    elsif generating and op->'patches' ? 'milestone_order' then
      -- The steps follow in later operations. Projection ignores an ID
      -- without a visible step, so nothing is invented here.
      if not sync_private.valid_milestone_order(op->'patches'->'milestone_order'->'value') then rejection := 'invalid_milestone_order'; end if;
    elsif op->'patches' ? 'milestone_order' then$b$);
perform pg_temp.patch(apply,$a$    next_revision := account.revision+1;
$a$,$b$    next_revision := account.revision+1;
    -- Every group of a new entity gets one revision, so the lowest one left
    -- belongs to a value nobody changed since the entity was created.
    creation_revision := null;
    if generating and identity_exists then
      select min((f.value->>'revision')::bigint) into creation_revision from jsonb_each(shadow.fields) f;
    end if;
$b$);
perform pg_temp.patch(apply,$a$      if rejection is not null or (shadow.fields->'existence'->'value'='false'::jsonb and not restoring) then$a$,
$b$      if rejection is null and generating and identity_exists then
        -- Another device generated the same occurrence first. The same value,
        -- or one changed since, stands; the accepted value is the current
        -- one. A different generated value is a conflict like any other.
        decision := case
          when current_field is null then
            case when shadow.fields->'existence'->'value'='false'::jsonb then 'recovery' else 'conflict' end
          when membership or shadow.fields->'existence'->'value'='false'::jsonb
            or current_field->'value'=item.v->'value'
            or (current_field->>'revision')::bigint>creation_revision then 'equivalent'
          else 'conflict' end;
      elsif rejection is not null or (shadow.fields->'existence'->'value'='false'::jsonb and not restoring) then$b$);
perform pg_temp.patch(apply,$a$if (milestone or tag or saved_view) and not creating and not identity_exists$a$,
$b$if (milestone or tag or saved_view or series or reminder) and not creating and not identity_exists$b$);
perform pg_temp.patch(apply,$a$      elsif saved_view then
        if creating then$a$,$b$      elsif series then
        if creating then
          insert into sync_private.series_shadow(owner_id,series_id,fields) values(caller,task,shadow.fields);
        else
          if op->>'command'='series.delete' then shadow.delete_operation_id := op_id; end if;
          update sync_private.series_shadow s set fields=shadow.fields,delete_operation_id=shadow.delete_operation_id,
            deleted_at=case when op->>'command'='series.delete' then clock_timestamp() else s.deleted_at end
            where s.owner_id=caller and s.series_id=task;
        end if;
      elsif reminder then
        if creating then
          insert into sync_private.reminder_shadow(owner_id,reminder_id,task_id,fields)
            values(caller,task,(op->'patches'->'parent'->>'value')::uuid,shadow.fields);
        else
          if op->>'command'='reminder.delete' then shadow.delete_operation_id := op_id; end if;
          update sync_private.reminder_shadow s set fields=shadow.fields,delete_operation_id=shadow.delete_operation_id,
            deleted_at=case when op->>'command'='reminder.delete' then clock_timestamp() else s.deleted_at end
            where s.owner_id=caller and s.reminder_id=task;
        end if;
      elsif saved_view then
        if creating then$b$);
perform pg_temp.patch(apply,$a$and not milestone and not tag and shadow.fields->'status_group'$a$,
$b$and not milestone and not tag and not series and not reminder and shadow.fields->'status_group'$b$);
perform pg_temp.patch(apply,$a$  update sync_private.account_state set revision=account.revision where owner_id=caller;$a$,
$b$  -- From here on only clients that read version 3 are served.
  update sync_private.account_state set revision=account.revision,
    protocol_floor=case when uses_v3 then 3 else protocol_floor end where owner_id=caller;$b$);

-- An order may name steps that this device generated and has not sent yet.
perform pg_temp.patch('sync_private.milestone_order_decision(jsonb)',$a$source->>'command' is distinct from 'milestone.create'$a$,
$b$coalesce(source->>'command','') not in ('milestone.create','milestone.generate')$b$);

-- Captures and conflict previews include the new entities.
perform pg_temp.patch('public.sync_snapshot_begin(jsonb)',$a$      union all select 'membership',jsonb_build_array(task_id,tag_id)$a$,
$b$      union all select 'series',jsonb_build_array(series_id),fields,delete_operation_id
        from sync_private.series_shadow where owner_id=caller
      union all select 'reminder',jsonb_build_array(reminder_id),fields,delete_operation_id
        from sync_private.reminder_shadow where owner_id=caller
      union all select 'membership',jsonb_build_array(task_id,tag_id)$b$);
perform pg_temp.patch('sync_private.recovery_fields(jsonb)',$a$    union all select 'membership',$a$,
$b$    union all select 'series',jsonb_build_array(series_id),fields from sync_private.series_shadow where owner_id=sync_private.request_owner()
    union all select 'reminder',jsonb_build_array(reminder_id),fields from sync_private.reminder_shadow where owner_id=sync_private.request_owner()
    union all select 'membership',$b$);

-- Deleted series and reminders lose their content after 30 days like other
-- entities; a reminder also when its task was deleted that long ago.
perform pg_temp.patch('sync_private.prune_deleted_content(uuid,integer)',$a$('milestone')) as v(kind)$a$,
$b$('milestone'),('series'),('reminder')) as v(kind)$b$);
perform pg_temp.patch('sync_private.prune_deleted_content(uuid,integer)',$a$($2=''milestone'' and k=''parent'')$a$,
$b$($2 in (''milestone'',''reminder'') and k=''parent'')$b$);
perform pg_temp.patch('sync_private.prune_deleted_content(uuid,integer)',$a$(spec.kind='milestone' and k='parent')$a$,
$b$(spec.kind in ('milestone','reminder') and k='parent')$b$);

-- A decision applies its replacement through the core, below negotiation.
perform pg_temp.patch('public.sync_resolve_recovery(jsonb)','public.sync_apply(','sync_private.core_apply(');
perform pg_temp.patch('public.sync_resolve_create(jsonb)','public.sync_apply(','sync_private.core_apply(');
end $do$;

create or replace view sync_private.deleted_content with (security_invoker=true) as
select s.owner_id,'task'::text kind,s.task_id entity_id,d.deleted_at
  from sync_private.task_shadow s join sync_private.task_deletions d
    on d.owner_id=s.owner_id and d.task_id=s.task_id and d.operation_id=s.delete_operation_id
  where s.fields->'existence'->'value'='false'::jsonb
union all
select s.owner_id,'tag'::text kind,s.tag_id entity_id,d.deleted_at
  from sync_private.tag_shadow s join sync_private.tag_deletions d
    on d.owner_id=s.owner_id and d.tag_id=s.tag_id and d.operation_id=s.delete_operation_id
  where s.fields->'existence'->'value'='false'::jsonb
union all
select s.owner_id,'view'::text kind,s.view_id entity_id,d.deleted_at
  from sync_private.view_shadow s join sync_private.view_deletions d
    on d.owner_id=s.owner_id and d.view_id=s.view_id and d.operation_id=s.delete_operation_id
  where s.fields->'existence'->'value'='false'::jsonb
union all
select s.owner_id,'milestone'::text kind,s.milestone_id entity_id,d.deleted_at
  from sync_private.milestone_shadow s join sync_private.milestone_deletions d
    on d.owner_id=s.owner_id and d.milestone_id=s.milestone_id and d.operation_id=s.delete_operation_id
  where s.fields->'existence'->'value'='false'::jsonb
union all
select m.owner_id,'milestone',m.milestone_id,d.deleted_at
  from sync_private.milestone_shadow m join sync_private.task_shadow t
    on (t.owner_id,t.task_id)=(m.owner_id,m.task_id)
  join sync_private.task_deletions d
    on d.owner_id=t.owner_id and d.task_id=t.task_id and d.operation_id=t.delete_operation_id
  where t.fields->'existence'->'value'='false'::jsonb
union all
select s.owner_id,'series',s.series_id,s.deleted_at from sync_private.series_shadow s
  where s.fields->'existence'->'value'='false'::jsonb
union all
select s.owner_id,'reminder',s.reminder_id,s.deleted_at from sync_private.reminder_shadow s
  where s.fields->'existence'->'value'='false'::jsonb
union all
select r.owner_id,'reminder',r.reminder_id,d.deleted_at
  from sync_private.reminder_shadow r join sync_private.task_shadow t
    on (t.owner_id,t.task_id)=(r.owner_id,r.task_id)
  join sync_private.task_deletions d
    on d.owner_id=t.owner_id and d.task_id=t.task_id and d.operation_id=t.delete_operation_id
  where t.fields->'existence'->'value'='false'::jsonb;
revoke all on sync_private.deleted_content from public,anon,authenticated,service_role,dourstuff_rpc;

-- The bodies above become private. Clients reach them only by negotiation.
grant create on schema sync_private to dourstuff_rpc;
do $$ declare name text; begin
  foreach name in array array['register_device','apply','pull','snapshot_begin','snapshot_page','resolve_recovery','resolve_create'] loop
    execute format('alter function public.sync_%s(jsonb) set schema sync_private',name);
    execute format('alter function sync_private.sync_%s(jsonb) rename to core_%s',name,name);
    execute format('revoke all on function sync_private.core_%s(jsonb) from public,anon,authenticated,service_role',name);
  end loop;
end $$;
revoke create on schema sync_private from dourstuff_rpc;

-- For a version 2 request: null when it may proceed, else the refusal. The
-- core speaks version 2; a version 3 request is stated to it as version 2 and
-- its reply restated. Embedded operations keep their own immutable version.
create function sync_private.refuse_v2(request jsonb)
returns jsonb language plpgsql stable set search_path='' as $$
begin
  if (request->'protocol_version')::text is distinct from '2' then return null; end if;
  if exists(select 1 from sync_private.account_state a
      where a.owner_id=sync_private.request_owner() and a.protocol_floor>2)
    or (request->'replacement'->'protocol_version')::text='3'
    or exists(select 1 from jsonb_array_elements(case when jsonb_typeof(request->'operations')='array'
      then request->'operations' else '[]' end) e(v) where (v->'protocol_version')::text='3') then
    return sync_private.failure('unsupportedProtocol');
  end if;
  return null;
end $$;
revoke all on function sync_private.refuse_v2(jsonb) from public,anon,authenticated,service_role;
grant execute on function sync_private.refuse_v2(jsonb) to dourstuff_rpc;

grant create on schema public to dourstuff_rpc;
do $$ declare name text; begin
  foreach name in array array['register_device','apply','pull','snapshot_begin','snapshot_page','resolve_recovery','resolve_create'] loop
    execute format($f$create function public.sync_%1$s(request jsonb)
returns jsonb language plpgsql security definer set search_path='' as $body$
begin
  if jsonb_typeof(request)='object' and (request->'protocol_version')::text='3' then
    return sync_private.core_%1$s(request||'{"protocol_version":2}'::jsonb)||'{"protocol_version":3}'::jsonb;
  end if;
  return coalesce(sync_private.refuse_v2(request),sync_private.core_%1$s(request));
end
$body$ $f$,name);
    execute format('alter function public.sync_%s(jsonb) owner to dourstuff_rpc',name);
    execute format('revoke all on function public.sync_%s(jsonb) from public,anon,authenticated,service_role',name);
    execute format('grant execute on function public.sync_%s(jsonb) to authenticated',name);
  end loop;
end $$;
revoke create on schema public from dourstuff_rpc;
