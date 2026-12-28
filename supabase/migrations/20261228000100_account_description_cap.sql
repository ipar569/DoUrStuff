-- Cap account descriptions so that every valid edit fits one 64-KiB operation
-- (B2, 28 December 2026). This replaces the 100,000-unit domain limit, which
-- some operations could never carry, and the representation-parity gate.
--
-- At most 8,000 UTF-16 units, and no control character other than tab, line
-- feed and carriage return. With NUL and unpaired surrogates already
-- unrepresentable in JSONB, every remaining unit encodes in at most 3 bytes
-- of JSON, so an edit carrying both its base and its new value stays near
-- 48 KB. Applies to new decisions only: accepted receipts, originals and
-- canonical values are unchanged, and a retry still returns its original
-- result.
create or replace function sync_private.valid_description(value jsonb)
returns boolean language plpgsql immutable set search_path = '' as $$
declare body text; units bigint;
begin
  if jsonb_typeof(value) is distinct from 'string' then return false; end if;
  body := value #>> '{}';
  if length(body) > 8000 then return false; end if;
  if body ~ '[\x01-\x08\x0b\x0c\x0e-\x1f]' then return false; end if;
  -- PostgreSQL counts code points; the client limit counts UTF-16 units.
  select coalesce(sum(case when ascii(c)>65535 then 2 else 1 end),0) into units
    from unnest(string_to_array(body,null)) as chars(c);
  return units <= 8000;
end
$$;
revoke all on function sync_private.valid_description(jsonb)
  from public, anon, authenticated, service_role;
grant execute on function sync_private.valid_description(jsonb) to dourstuff_rpc;
