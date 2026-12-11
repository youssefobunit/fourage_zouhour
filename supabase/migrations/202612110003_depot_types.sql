begin;

do $$
declare
  definition text;
begin
  definition := pg_get_functiondef('public.validate_workshop_snapshot()'::regprocedure);
  if position('Invalid depot type' in definition) = 0 then
    if position($old$when 'depots' then 'id,name,image,note'$old$ in definition) = 0
       or position($old$elsif t = 'depots' and k = 'note' then$old$ in definition) = 0 then
      raise exception 'Depot validation definition is missing';
    end if;
    definition := replace(definition,
      $old$when 'depots' then 'id,name,image,note'$old$,
      $new$when 'depots' then 'id,name,image,note,depot_type'$new$);
    definition := replace(definition,
      $old$elsif t = 'depots' and k = 'note' then$old$,
      $new$elsif t = 'depots' and k = 'depot_type' then
            if row_new->>k not in ('stock', 'production') then
              raise exception 'Invalid depot type' using errcode='22023';
            end if;
          elsif t = 'depots' and k = 'note' then$new$);
    execute definition;
  end if;

  definition := pg_get_functiondef('public.get_forage_workshop_catalog(boolean,boolean)'::regprocedure);
  if position($new$value - array['note', 'depot_type']$new$ in definition) = 0 then
    if position($old$value - 'note'$old$ in definition) = 0 then
      raise exception 'Legacy depot projection is missing';
    end if;
    execute replace(definition, $old$value - 'note'$old$, $new$value - array['note', 'depot_type']$new$);
  end if;
end;
$$;

-- Keep depot fields when they are omitted by a client that predates them.
create or replace function public.keep_forage_depot_notes()
returns trigger language plpgsql set search_path = '' as $$
begin
  if jsonb_typeof(new.snapshot->'depots') = 'array'
     and jsonb_typeof(old.snapshot->'depots') = 'array'
     and new.snapshot->'depots' is distinct from old.snapshot->'depots' then
    new.snapshot := jsonb_set(new.snapshot, '{depots}', (
      select coalesce(jsonb_agg(
        case when jsonb_typeof(incoming.value) = 'object' then
          incoming.value
          || case when not (incoming.value ? 'note') and prior.value ? 'note'
             then jsonb_build_object('note', prior.value->'note') else '{}'::jsonb end
          || case when incoming.value->>'depot_type' is null and prior.value->>'depot_type' is not null
             then jsonb_build_object('depot_type', prior.value->'depot_type') else '{}'::jsonb end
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

create or replace function public.forage_sync_with_depot_fields(
  p_result jsonb, p_notes boolean, p_types boolean
)
returns jsonb language sql stable set search_path = '' as $$
  select case when p_result ? 'snapshot' then
    jsonb_set(p_result, '{snapshot,depots}', (
      select coalesce(jsonb_agg(
        value
          - (case when p_notes is true then array[]::text[] else array['note'] end)
          - (case when p_types is true then array[]::text[] else array['depot_type'] end)
        order by position
      ), '[]'::jsonb)
      from public.workshop_snapshots workshop
      cross join jsonb_array_elements(workshop.snapshot->'depots') with ordinality as depot(value, position)
      where workshop.id = 'main'
    ))
  else p_result end;
$$;

create or replace function public.forage_sync_with_depot_notes(p_result jsonb)
returns jsonb language sql stable set search_path = '' as $$
  select public.forage_sync_with_depot_fields(p_result, true, false);
$$;

create or replace function public.read_forage_sync(
  p_account uuid, p_known_revision uuid, p_include_depot_notes boolean,
  p_include_consumption_beneficiaries boolean, p_include_depot_types boolean
)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  result jsonb := public.read_forage_sync(
    p_account, p_known_revision, false, p_include_consumption_beneficiaries
  );
begin
  if p_include_depot_types or p_include_depot_notes then
    return public.forage_sync_with_depot_fields(result, p_include_depot_notes, p_include_depot_types);
  end if;
  return result;
end;
$$;

create or replace function public.write_forage_sync(
  p_account uuid, p_expected_revision uuid, p_snapshot jsonb, p_include_depot_notes boolean,
  p_include_consumption_beneficiaries boolean, p_include_depot_types boolean
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  result jsonb := public.write_forage_sync(
    p_account, p_expected_revision, p_snapshot, false, p_include_consumption_beneficiaries
  );
begin
  if p_include_depot_types or p_include_depot_notes then
    return public.forage_sync_with_depot_fields(result, p_include_depot_notes, p_include_depot_types);
  end if;
  return result;
end;
$$;

revoke all on function public.forage_sync_with_depot_fields(jsonb,boolean,boolean),
  public.read_forage_sync(uuid,uuid,boolean,boolean,boolean),
  public.write_forage_sync(uuid,uuid,jsonb,boolean,boolean,boolean)
  from public, anon, authenticated;
grant execute on function public.read_forage_sync(uuid,uuid,boolean,boolean,boolean),
  public.write_forage_sync(uuid,uuid,jsonb,boolean,boolean,boolean) to authenticated;

notify pgrst, 'reload schema';
commit;
