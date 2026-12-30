-- A new copy of an account must not be locked out (30 December 2026).
--
-- An account keeps at most three unexpired captures. A fourth distinct one
-- was refused for up to 24 hours, and an account's file takes no edits before
-- its first capture. The oldest capture now makes room instead. One begun in
-- the last five minutes may still be downloading and is never removed: only
-- when all three are that new is a fourth refused, for minutes. A slower
-- download that loses its capture gets snapshotExpired and begins again.
-- Every capture expires 24 hours after it was begun, so its age is known.
drop policy own_expired on sync_private.snapshots;
create policy own_replaceable on sync_private.snapshots for delete to dourstuff_rpc
  using (owner_id=(select sync_private.request_owner())
    and expires_at<=clock_timestamp()+interval '23 hours 55 minutes');

do $do$
declare
  body text := replace(pg_get_functiondef('sync_private.core_snapshot_begin(jsonb)'::regprocedure),E'\r\n',E'\n');
  anchor constant text := '  if (select count(*) from sync_private.snapshots where owner_id=caller)>=3 then';
begin
  if (length(body)-length(replace(body,anchor,'')))<>length(anchor) then
    raise exception 'sync_private.core_snapshot_begin does not hold its limit exactly once';
  end if;
  -- Under the account lock taken above. A later failure rolls this back too.
  execute replace(body,anchor,$b$  delete from sync_private.snapshots s using (
      select o.token from sync_private.snapshots o where o.owner_id=caller
        order by o.expires_at desc,o.token offset 2) surplus
    where s.owner_id=caller and s.token=surplus.token
      and s.expires_at<=clock_timestamp()+interval '23 hours 55 minutes';
$b$||anchor);
end
$do$;
