begin;

create table public.forage_roulage_settings (
  singleton boolean primary key default true check (singleton),
  waste_depot_id text not null
);
alter table public.forage_roulage_settings enable row level security;
revoke all on public.forage_roulage_settings from public, anon, authenticated;

alter table public.forage_production_orders add column scrap_product_id text;

-- Prepare catalog entries under the administrator's existing snapshot permissions.
create function public.ensure_forage_roulage_waste_products()
returns void language plpgsql set search_path = '' as $$
declare
  workshop jsonb;
  additions jsonb;
begin
  select snapshot into workshop from public.workshop_snapshots where id = 'main' for update;
  select jsonb_agg((sheet - array[
      'catalog_type','note','diameter','meters_per_piece'
    ]) || jsonb_build_object(
      'id', 'scrap-' || (sheet->>'id'),
      'name', left('Déchets · ' || (sheet->>'name'), 2000),
      'reference', left('Déchets · ' || coalesce(nullif(sheet->>'reference',''), sheet->>'name'), 2000),
      'parent_product_id', sheet->>'id',
      'kind', 'standard', 'manufactured', 0, 'production_input', 0,
      'production_output', 0, 'stock_unit', 'piece', 'hose_unit', 'piece',
      'diameter_calculated_from_dimensions', 0, 'initial_stock', 0
    )) into additions
  from jsonb_array_elements(workshop->'products') sheet
  where exists (
    select 1 from public.forage_tube_links link where link.process = 'roulage'
      and link.sheet_id = sheet->>'id'
  ) and not exists (
    select 1 from jsonb_array_elements(workshop->'products') existing
    where existing->>'id' = 'scrap-' || (sheet->>'id')
  );
  if additions is not null then
    perform public.save_forage_workshop(
      jsonb_set(workshop, '{products}', (workshop->'products') || additions)
    );
  end if;
end;
$$;

create function public.save_forage_roulage_waste_depot(p_depot text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  workshop jsonb;
begin
  if public.has_forage_app_access() is not true or public.is_admin() is not true then
    raise exception 'Administrator required' using errcode = '42501';
  end if;
  perform pg_advisory_xact_lock(710170002);
  select snapshot into workshop from public.workshop_snapshots where id = 'main' for update;
  if not exists (
    select 1 from jsonb_array_elements(workshop->'depots') depot
    where depot->>'id' = p_depot and coalesce(depot->>'depot_type','stock') = 'stock'
  ) or exists (
    select 1 from public.forage_tube_links where process = 'roulage' and source_id = p_depot
  ) then
    raise exception 'Invalid Roulage waste depot' using errcode = '22023';
  end if;
  insert into public.forage_roulage_settings(singleton,waste_depot_id) values (true,p_depot)
    on conflict (singleton) do update set waste_depot_id = excluded.waste_depot_id;
  perform public.ensure_forage_roulage_waste_products();
  update public.forage_production_revision set revision = gen_random_uuid() where singleton;
end;
$$;

-- Old clients still use the single-link RPC. It must respect the new depot
-- and prepare the same waste catalog entry when it creates a Roulage link.
do $$
declare
  definition text := pg_get_functiondef('public.save_forage_tube_link(text,text,text,text,jsonb)'::regprocedure);
  marker text := '  insert into public.forage_tube_links(process,tube_id,sheet_id,source_id,sheet_counts)';
begin
  if strpos(definition, marker) = 0 then raise exception 'Tube link writer is missing'; end if;
  definition := replace(definition, marker, $change$
  if p_process = 'roulage' and exists (
    select 1 from public.forage_roulage_settings where waste_depot_id = p_source
  ) then
    raise exception 'Invalid Roulage waste depot' using errcode = '22023';
  end if;
  $change$ || ltrim(marker));
  execute replace(definition, 'sheet_counts = excluded.sheet_counts, revision = gen_random_uuid();', $change$
        sheet_counts = excluded.sheet_counts, revision = gen_random_uuid();
  if p_process = 'roulage' and exists (select 1 from public.forage_roulage_settings) then
    perform public.ensure_forage_roulage_waste_products();
  end if;$change$);
end;
$$;

create function public.save_forage_roulage_tube_links(
  p_sheet text, p_source text, p_tubes jsonb, p_expected jsonb
) returns void language plpgsql security definer set search_path = ''
set statement_timeout = '30s' as $$
declare
  current_revisions jsonb;
  tube record;
begin
  if public.has_forage_app_access() is not true or public.is_admin() is not true then
    raise exception 'Administrator required' using errcode = '42501';
  end if;
  if nullif(p_sheet,'') is null or nullif(p_source,'') is null
    or jsonb_typeof(p_tubes) is distinct from 'object' then
    raise exception 'Invalid tube link' using errcode = '22023';
  end if;
  perform pg_advisory_xact_lock(710170002);
  select coalesce(jsonb_object_agg(tube_id,revision),'{}'::jsonb) into current_revisions
    from public.forage_tube_links
    where process = 'roulage' and sheet_id = p_sheet and source_id = p_source;
  if current_revisions is distinct from p_expected then
    raise exception 'Tube link changed' using errcode = '22023';
  end if;
  if exists (
    select 1 from public.forage_tube_links link where link.process = 'roulage'
      and p_tubes ? link.tube_id and (link.sheet_id <> p_sheet or link.source_id <> p_source)
  ) then
    raise exception 'Tube already linked to another sheet or depot' using errcode = '22023';
  end if;
  delete from public.forage_tube_links where process = 'roulage' and sheet_id = p_sheet
    and source_id = p_source and not (p_tubes ? tube_id);
  for tube in select key, value from jsonb_each(p_tubes) loop
    if not exists (
      select 1 from public.forage_tube_links link where link.process = 'roulage'
        and link.tube_id = tube.key and link.sheet_counts = tube.value
    ) then
      perform public.save_forage_tube_link('roulage',tube.key,p_sheet,p_source,tube.value);
    end if;
  end loop;
  if p_tubes <> '{}'::jsonb and exists (select 1 from public.forage_roulage_settings) then
    perform public.ensure_forage_roulage_waste_products();
  end if;
end;
$$;

-- The ledger writes the withdrawal, finished tubes and waste in one transaction.
do $$
declare
  definition text := pg_get_functiondef(
    'public.record_forage_tube_production(text,text,uuid,text,integer,integer)'::regprocedure
  );
begin
  if strpos(definition, '  output_label :=') = 0 then raise exception 'Tube production writer is missing'; end if;
  definition := replace(definition, '  production jsonb;', '  production jsonb; waste jsonb; waste_id text;');
  definition := replace(definition, '  output_label :=', $change$
  if machine.process = 'roulage' and p_scrap > 0 then
    select depot into waste from public.forage_roulage_settings settings
      cross join jsonb_array_elements(workshop->'depots') depot
      where depot->>'id' = settings.waste_depot_id
        and coalesce(depot->>'depot_type','stock') = 'stock'
        and depot->>'id' <> link.source_id;
    select product->>'id' into waste_id from jsonb_array_elements(workshop->'products') product
      where product->>'id' = 'scrap-' || link.sheet_id and product->>'parent_product_id' = link.sheet_id;
    if waste is null or waste_id is null then
      raise exception 'Roulage waste depot required' using errcode = '22023';
    end if;
  end if;
  output_label :=$change$);
  definition := replace(definition, 'scrap_quantity,produced_meters,state,picked_up_at',
    'scrap_quantity,scrap_product_id,scrap_depot_id,scrap_depot_name,produced_meters,state,picked_up_at');
  definition := replace(definition, $old$p_scrap,meters,'completed'$old$,
    $new$p_scrap,waste_id,waste->>'id',waste->>'name',meters,'completed'$new$);
  execute definition;
end;
$$;

create or replace view public.forage_order_stock_movements as
  select id as order_id, input_id as product_id, source_id as depot_id,
    -input_quantity as pieces, picked_up_at as occurred_at, 'Prélèvement production'::text as label
  from public.forage_production_orders where picked_up_at is not null
  union all
  select id, output_id, production_depot_id, output_quantity, finished_at, 'Production terminée'
  from public.forage_production_orders where state = 'completed' and output_quantity > 0
  union all
  select id, input_id, source_id, remainder_quantity, finished_at, 'Retour de matière'
  from public.forage_production_orders where state = 'completed' and remainder_quantity > 0
  union all
  select id, coalesce(scrap_product_id,input_id), scrap_depot_id, scrap_quantity, finished_at, 'Déchets de production'
  from public.forage_production_orders where state = 'completed' and scrap_quantity > 0 and scrap_depot_id is not null;

do $$
declare
  definition text := pg_get_functiondef('public.forage_tube_link_valid(jsonb,text,text,text,text)'::regprocedure);
  marker text := $old$where s->>'id' = p_sheet and public.forage_production_stock_unit(s) = 'piece'$old$;
begin
  if strpos(definition, marker) = 0 then raise exception 'Tube link validation is missing'; end if;
  execute replace(definition, marker, marker || $new$
      and (s->>'id') is distinct from ('scrap-' || (s->>'parent_product_id'))$new$);
end;
$$;

create function public.guard_forage_roulage_waste_catalog()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.snapshot->'depots' is distinct from old.snapshot->'depots' and exists (
    select 1 from public.forage_roulage_settings s where not exists (
      select 1 from jsonb_array_elements(new.snapshot->'depots') depot
      where depot->>'id' = s.waste_depot_id and coalesce(depot->>'depot_type','stock') = 'stock'
    )
  ) then
    raise exception 'Invalid Roulage waste depot' using errcode = '22023';
  end if;
  if new.snapshot->'products' is distinct from old.snapshot->'products' and exists (
    select 1 from public.forage_production_orders o where o.scrap_product_id is not null and not exists (
      select 1 from jsonb_array_elements(new.snapshot->'products') p
      where p->>'id' = o.scrap_product_id and p->>'parent_product_id' = o.input_id
    )
  ) then
    raise exception 'Waste product linked to production orders' using errcode = '22023';
  end if;
  return new;
end;
$$;
create trigger zz_guard_forage_roulage_waste_catalog before update on public.workshop_snapshots
  for each row execute function public.guard_forage_roulage_waste_catalog();

do $$
declare
  definition text := pg_get_functiondef('public.read_forage_production(uuid,uuid)'::regprocedure);
begin
  if strpos(definition, $marker$    'category_rules',$marker$) = 0 then
    raise exception 'Production settings projection is missing';
  end if;
  execute replace(definition, $marker$    'category_rules',$marker$, $change$
    'roulage_waste_depot_id', (select waste_depot_id from public.forage_roulage_settings where machine_access),
    'category_rules',$change$);
end;
$$;

revoke all on function public.ensure_forage_roulage_waste_products(),
  public.guard_forage_roulage_waste_catalog(),
  public.save_forage_roulage_waste_depot(text), public.save_forage_roulage_tube_links(text,text,jsonb,jsonb)
  from public, anon, authenticated;
grant execute on function public.save_forage_roulage_waste_depot(text),
  public.save_forage_roulage_tube_links(text,text,jsonb,jsonb) to authenticated;

update public.forage_production_revision set revision = gen_random_uuid() where singleton;
notify pgrst, 'reload schema';
commit;
