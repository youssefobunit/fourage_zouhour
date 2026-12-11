begin;

do $$
declare
  definition text := pg_get_functiondef('public.validate_workshop_snapshot()'::regprocedure);
  previous text;
begin
  if position('Invalid depot note' in definition) = 0 then
    previous := definition;
    definition := replace(definition,
      $old$when 'depots' then 'id,name,image'$old$,
      $new$when 'depots' then 'id,name,image,note'$new$);
    if definition = previous then raise exception 'Depot field list is missing'; end if;

    previous := definition;
    definition := replace(definition,
      $old$elsif k = 'note' then$old$,
      $new$elsif t = 'depots' and k = 'note' then
            if char_length(row_new->>k) > 60
              or (row_new->>k) ~ '[[:cntrl:]]'
              or strpos(row_new->>k, chr(8232)) > 0
              or strpos(row_new->>k, chr(8233)) > 0 then
              raise exception 'Invalid depot note' using errcode='22023';
            end if;
          elsif k = 'note' then$new$);
    if definition = previous then raise exception 'Note validator is missing'; end if;
    execute definition;
  end if;

  -- Legacy clients insert the entire depot row into SQLite. Keep the new
  -- field out of their responses, including calls to the oldest read RPC.
  definition := pg_get_functiondef('public.get_forage_workshop_catalog(boolean,boolean)'::regprocedure);
  if position('depot_without_note' in definition) = 0 then
    previous := definition;
    definition := replace(definition, 'return result;',
      $new$if result is not null then
    result := jsonb_set(result, '{depots}', (
      select coalesce(jsonb_agg(value - 'note' order by position), '[]'::jsonb)
      from jsonb_array_elements(result->'depots') with ordinality as depot_without_note(value, position)
    ));
  end if;
  return result;$new$);
    if definition = previous then raise exception 'Legacy workshop projection is missing'; end if;
    execute definition;
  end if;
end;
$$;

-- Treat a missing note as a legacy write. An empty string is an explicit clear.
create or replace function public.keep_forage_depot_notes()
returns trigger language plpgsql set search_path = '' as $$
begin
  if jsonb_typeof(new.snapshot->'depots') = 'array'
     and jsonb_typeof(old.snapshot->'depots') = 'array'
     and new.snapshot->'depots' is distinct from old.snapshot->'depots' then
    new.snapshot := jsonb_set(new.snapshot, '{depots}', (
      select coalesce(jsonb_agg(
        case when jsonb_typeof(incoming.value) = 'object'
          and not (incoming.value ? 'note') and prior.value ? 'note'
          then incoming.value || jsonb_build_object('note', prior.value->'note')
          else incoming.value end
        order by incoming.position
      ), '[]'::jsonb)
      from jsonb_array_elements(new.snapshot->'depots') with ordinality incoming(value, position)
      left join jsonb_array_elements(old.snapshot->'depots') prior(value)
        on prior.value->>'id' = incoming.value->>'id'
    ));
  end if;
  return new;
end;
$$;
drop trigger if exists keep_forage_depot_notes on public.workshop_snapshots;
create trigger keep_forage_depot_notes before update on public.workshop_snapshots
  for each row execute function public.keep_forage_depot_notes();

create or replace function public.forage_sync_with_depot_notes(p_result jsonb)
returns jsonb language sql stable set search_path = '' as $$
  select case when p_result ? 'snapshot' then
    jsonb_set(p_result, '{snapshot,depots}', coalesce(
      (select snapshot->'depots' from public.workshop_snapshots where id = 'main'),
      '[]'::jsonb
    ))
  else p_result end;
$$;

create or replace function public.read_forage_sync(
  p_account uuid, p_known_revision uuid, p_include_depot_notes boolean
)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  result jsonb := public.read_forage_sync(p_account, p_known_revision);
begin
  if p_include_depot_notes then return public.forage_sync_with_depot_notes(result); end if;
  return result;
end;
$$;

create or replace function public.write_forage_sync(
  p_account uuid, p_expected_revision uuid, p_snapshot jsonb, p_include_depot_notes boolean
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  result jsonb := public.write_forage_sync(p_account, p_expected_revision, p_snapshot);
begin
  if p_include_depot_notes then return public.forage_sync_with_depot_notes(result); end if;
  return result;
end;
$$;

revoke all on function public.keep_forage_depot_notes(), public.forage_sync_with_depot_notes(jsonb),
  public.read_forage_sync(uuid,uuid,boolean), public.write_forage_sync(uuid,uuid,jsonb,boolean)
  from public, anon, authenticated;
grant execute on function public.read_forage_sync(uuid,uuid,boolean),
  public.write_forage_sync(uuid,uuid,jsonb,boolean) to authenticated;

notify pgrst, 'reload schema';
commit;
