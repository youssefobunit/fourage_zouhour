begin;

alter table public.forage_stock_consumptions add column if not exists beneficiary text;
alter table public.forage_stock_consumptions drop constraint if exists forage_consumption_beneficiary_check;
alter table public.forage_stock_consumptions add constraint forage_consumption_beneficiary_check
  check (beneficiary is null or (
    machine_id is null and char_length(btrim(beneficiary)) between 1 and 80
    and beneficiary !~ '[[:cntrl:]]'
    and strpos(beneficiary, chr(8232)) = 0 and strpos(beneficiary, chr(8233)) = 0
  ));

-- Keep the current stock lock, permission checks, photo validation and unit
-- handling. The extra argument opts into a required, exclusive destination.
do $$
declare
  definition text := pg_get_functiondef('public.record_forage_stock_consumption(text,text,text,text,integer,jsonb)'::regprocedure);
  splice text[];
  replacements text[][] := array[
    array['p_photos jsonb)', 'p_photos jsonb, p_beneficiary text)'],
    array[$old$  if p_id is null$old$,
          $new$  p_beneficiary := nullif(btrim(p_beneficiary), '');
  if (p_machine is null) = (p_beneficiary is null)
     or char_length(p_beneficiary) > 80 or p_beneficiary ~ '[[:cntrl:]]'
     or strpos(p_beneficiary, chr(8232)) > 0 or strpos(p_beneficiary, chr(8233)) > 0 then
    raise exception 'Select one valid consumption destination' using errcode = '22023';
  end if;
  if p_id is null$new$],
    array[$old$       or receipt.pieces is distinct$old$,
          $new$       or receipt.beneficiary is distinct from p_beneficiary
       or receipt.pieces is distinct$new$],
    array[$old$depot_name, machine_id, machine_name,$old$,
          $new$depot_name, machine_id, machine_name, beneficiary,$new$],
    array[$old$machine->>'name',$old$,
          $new$machine->>'name', p_beneficiary,$new$],
    array[$old$      'machine_id', p_machine,$old$,
          $new$      'machine_id', p_machine,
      'beneficiary', receipt.beneficiary,$new$],
    array[$old$receipt.depot_name, receipt.machine_name, receipt.photo_count$old$,
          $new$receipt.depot_name, coalesce(receipt.machine_name, 'Bénéficiaire : ' || receipt.beneficiary), receipt.photo_count$new$]
  ];
begin
  foreach splice slice 1 in array replacements loop
    if position(splice[1] in definition) = 0 then
      raise exception 'Consumption recorder definition is missing a required section';
    end if;
    definition := replace(definition, splice[1], splice[2]);
  end loop;
  execute definition;

  -- Older SQLite clients cannot insert unrecognized columns.
  definition := pg_get_functiondef('public.read_forage_sync(uuid,uuid)'::regprocedure);
  if position($new$(to_jsonb(c) - 'beneficiary')$new$ in definition) = 0 then
    if position('to_jsonb(c) ||' in definition) = 0 then
      raise exception 'Consumption sync projection is missing';
    end if;
    execute replace(definition, 'to_jsonb(c) ||', $new$(to_jsonb(c) - 'beneficiary') ||$new$);
  end if;
end;
$$;

create or replace function public.forage_sync_with_consumption_beneficiaries(p_result jsonb)
returns jsonb language sql stable set search_path = '' as $$
  select case when p_result ? 'snapshot' then
    jsonb_set(p_result, '{snapshot,stock_consumptions}', (
      select coalesce(jsonb_agg(
        (case when permission.can_read then to_jsonb(c)
         else to_jsonb(c) - 'beneficiary' end) || '{"images":"[]"}'::jsonb
        order by c.created_at desc, c.id desc), '[]'::jsonb)
      from public.forage_stock_consumptions c
      cross join (
        select public.is_admin() or exists (
          select 1 from public.profiles p where p.id = auth.uid()
            and to_jsonb(p.allowed_pages) @> '["stock"]'::jsonb
        ) as can_read
      ) permission
    ))
  else p_result end;
$$;

create or replace function public.read_forage_sync(
  p_account uuid, p_known_revision uuid, p_include_depot_notes boolean,
  p_include_consumption_beneficiaries boolean
)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  result jsonb := public.read_forage_sync(p_account, p_known_revision, p_include_depot_notes);
begin
  if p_include_consumption_beneficiaries then
    return public.forage_sync_with_consumption_beneficiaries(result);
  end if;
  return result;
end;
$$;

create or replace function public.write_forage_sync(
  p_account uuid, p_expected_revision uuid, p_snapshot jsonb, p_include_depot_notes boolean,
  p_include_consumption_beneficiaries boolean
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  result jsonb := public.write_forage_sync(p_account, p_expected_revision, p_snapshot, p_include_depot_notes);
begin
  if p_include_consumption_beneficiaries then
    return public.forage_sync_with_consumption_beneficiaries(result);
  end if;
  return result;
end;
$$;

revoke all on function public.forage_sync_with_consumption_beneficiaries(jsonb),
  public.record_forage_stock_consumption(text,text,text,text,integer,jsonb,text),
  public.read_forage_sync(uuid,uuid,boolean,boolean),
  public.write_forage_sync(uuid,uuid,jsonb,boolean,boolean)
  from public, anon, authenticated;
grant execute on function public.record_forage_stock_consumption(text,text,text,text,integer,jsonb,text),
  public.read_forage_sync(uuid,uuid,boolean,boolean),
  public.write_forage_sync(uuid,uuid,jsonb,boolean,boolean) to authenticated;

notify pgrst, 'reload schema';
commit;
