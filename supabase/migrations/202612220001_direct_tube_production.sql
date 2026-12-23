begin;

-- One sheet and stock depot per tube and process. Each child montage
-- has an explicit number of whole sheets per finished tube.
create table if not exists public.forage_tube_links (
  process text not null references public.forage_production_category_rules(process),
  tube_id text not null,
  sheet_id text not null,
  source_id text not null,
  sheet_counts jsonb not null check (jsonb_typeof(sheet_counts) = 'object' and sheet_counts <> '{}'::jsonb),
  revision uuid not null unique default gen_random_uuid(),
  primary key (process, tube_id)
);
alter table public.forage_tube_links enable row level security;
revoke all on public.forage_tube_links from public, anon, authenticated;
drop trigger if exists advance_forage_production_revision on public.forage_tube_links;
create trigger advance_forage_production_revision
  after insert or update or delete on public.forage_tube_links
  for each statement execute function public.advance_forage_production_revision();

-- Reuse the finished-production ledger, stock checks and team payroll.
-- Prior work keeps its original state, movements, tickets and photos.
alter table public.forage_production_orders
  add column if not exists tube_id text,
  add column if not exists sheets_per_tube integer,
  add column if not exists link_revision uuid;

create or replace function public.forage_tube_link_valid(
  workshop jsonb, p_process text, p_tube text, p_sheet text, p_source text
) returns boolean language sql stable set search_path = '' as $$
  select exists (
    select 1 from public.forage_production_category_rules r
    where r.process = p_process
      and public.forage_product_matches_order_categories(workshop, p_sheet, r.input_category_ids)
      and public.forage_product_matches_order_categories(workshop, p_tube, r.output_category_ids)
  ) and exists (
    select 1 from jsonb_array_elements(workshop->'products') t
    where t->>'id' = p_tube and t->>'parent_product_id' is null
      and t->>'catalog_type' in ('trsTube','pvcTube')
  ) and exists (
    select 1 from jsonb_array_elements(workshop->'products') s
    where s->>'id' = p_sheet and public.forage_production_stock_unit(s) = 'piece'
      and (s->>'catalog_type' in ('sheet','perforatedSheet')
        or (s->>'catalog_type' is null and s->>'kind' = 'standard'))
  ) and exists (
    select 1 from jsonb_array_elements(workshop->'depots') d
    where d->>'id' = p_source and coalesce(d->>'depot_type','stock') = 'stock'
  );
$$;

create or replace function public.save_forage_tube_link(
  p_process text, p_tube text, p_sheet text, p_source text, p_counts jsonb
) returns void language plpgsql security definer set search_path = '' as $$
declare workshop jsonb;
begin
  if public.has_forage_app_access() is not true or public.is_admin() is not true then
    raise exception 'Administrator required' using errcode = '42501';
  end if;
  perform pg_advisory_xact_lock(710170002);
  if p_sheet is null and p_source is null and p_counts = '{}'::jsonb then
    delete from public.forage_tube_links where process = p_process and tube_id = p_tube;
    return;
  end if;
  select snapshot into workshop from public.workshop_snapshots where id = 'main' for update;
  if not public.forage_tube_link_valid(workshop,p_process,p_tube,p_sheet,p_source)
      or jsonb_typeof(p_counts) is distinct from 'object' or p_counts = '{}'::jsonb then
    raise exception 'Invalid tube link' using errcode = '22023';
  end if;
  if exists (
    select 1 from jsonb_each(p_counts) c
    where jsonb_typeof(c.value) <> 'number' or c.value::text !~ '^[1-9][0-9]{0,9}$'
      or c.value::text::numeric > 2147483647
      or not exists (
        select 1 from jsonb_array_elements(workshop->'products') m
        where m->>'id' = c.key and m->>'parent_product_id' = p_tube
          and starts_with(c.key, p_tube || '-montage-') and m->>'kind' = 'manufactured'
          and (m->>'width')::numeric > 0
      )
  ) then
    raise exception 'Invalid tube link' using errcode = '22023';
  end if;
  insert into public.forage_tube_links(process,tube_id,sheet_id,source_id,sheet_counts)
    values(p_process,p_tube,p_sheet,p_source,p_counts)
    on conflict (process,tube_id) do update
    set sheet_id = excluded.sheet_id, source_id = excluded.source_id,
        sheet_counts = excluded.sheet_counts, revision = gen_random_uuid();
end;
$$;

create or replace function public.record_forage_tube_production(
  p_id text, p_machine text, p_link_revision uuid, p_montage text, p_tubes integer, p_scrap integer
) returns void language plpgsql security definer set search_path = '' set statement_timeout = '30s' as $$
declare
  actor public.profiles%rowtype;
  previous public.forage_production_orders%rowtype;
  machine public.forage_order_machines%rowtype;
  team public.forage_production_teams%rowtype;
  link public.forage_tube_links%rowtype;
  workshop jsonb;
  sheet jsonb;
  montage jsonb;
  source jsonb;
  production jsonb;
  sheet_count integer;
  needed bigint;
  available bigint;
  meters numeric;
  output_label text;
begin
  select * into actor from public.profiles where id = auth.uid();
  if public.has_forage_app_access() is not true or public.forage_machine_manager_eligible(actor) is not true then
    raise exception 'Production permission required' using errcode = '42501';
  end if;
  if coalesce(p_id,'') !~ '^[0-9a-f]{32}$' or coalesce(p_tubes,0) <= 0
     or coalesce(p_scrap,-1) < 0 or p_link_revision is null or p_montage is null then
    raise exception 'Invalid tube production' using errcode = '22023';
  end if;
  perform pg_advisory_xact_lock(710170002);
  select * into previous from public.forage_production_orders where id = p_id;
  if found then
    if previous.finished_by_id is distinct from actor.id or previous.machine_id is distinct from p_machine
       or previous.link_revision is distinct from p_link_revision or previous.output_id is distinct from p_montage
       or previous.output_quantity is distinct from p_tubes or previous.scrap_quantity is distinct from p_scrap then
      raise exception 'Production identifier already used' using errcode = '23505';
    end if;
    return;
  end if;

  select snapshot into workshop from public.workshop_snapshots where id = 'main' for update;
  select * into machine from public.forage_order_machines where id = p_machine and not archived;
  select * into team from public.forage_production_teams where id = machine.team_id and not archived;
  select * into link from public.forage_tube_links where revision = p_link_revision and process = machine.process;
  if machine.id is null or team.id is null or link.tube_id is null or not (link.sheet_counts ? p_montage)
     or not public.forage_tube_link_valid(workshop,machine.process,link.tube_id,link.sheet_id,link.source_id) then
    raise exception 'Tube link changed' using errcode = '22023';
  end if;
  if exists (select 1 from public.forage_production_orders where machine_id = p_machine and state = 'picked_up') then
    raise exception 'Machine already has an order in production' using errcode = '22023';
  end if;
  select value into sheet from jsonb_array_elements(workshop->'products') where value->>'id' = link.sheet_id;
  select value into montage from jsonb_array_elements(workshop->'products')
    where value->>'id' = p_montage and value->>'parent_product_id' = link.tube_id
      and starts_with(p_montage,link.tube_id || '-montage-') and value->>'kind' = 'manufactured';
  select value into source from jsonb_array_elements(workshop->'depots') where value->>'id' = link.source_id;
  select value into production from jsonb_array_elements(workshop->'depots')
    where value->>'id' = machine.depot_id and value->>'depot_type' = 'production';
  sheet_count := (link.sheet_counts->>p_montage)::integer;
  needed := p_tubes::bigint * sheet_count + p_scrap;
  meters := (montage->>'width')::numeric * p_tubes;
  if production is null or coalesce(meters,0) <= 0 or meters > 1000000000 or needed > 2147483647 then
    raise exception 'Invalid tube production' using errcode = '22023';
  end if;
  select coalesce((select s.pieces from public.forage_snapshot_stock(workshop) s
    where s.product_id = link.sheet_id and s.depot_id = link.source_id),0) - coalesce(sum(c.pieces),0)
    into available from public.forage_stock_consumptions c
    where c.product_id = link.sheet_id and c.depot_id = link.source_id;
  if needed > available then
    raise exception 'Insufficient stock' using errcode = '23514';
  end if;

  output_label := coalesce(nullif(montage->>'reference',''),montage->>'name');
  insert into public.forage_production_orders(
    id,machine_id,machine_name,process,team_id,team_name,meter_rate,
    tube_id,sheets_per_tube,link_revision,input_id,input_name,input_unit,input_quantity,
    source_id,source_name,production_depot_id,production_depot_name,
    output_id,output_name,output_unit,output_length,output_quantity,remainder_quantity,
    scrap_quantity,produced_meters,state,picked_up_at,finished_at,finished_by_id,finished_by_name
  ) values (
    p_id,machine.id,machine.name,machine.process,team.id,team.name,team.meter_rate,
    link.tube_id,sheet_count,link.revision,link.sheet_id,coalesce(nullif(sheet->>'reference',''),sheet->>'name'),
    'piece',needed::integer,link.source_id,source->>'name',machine.depot_id,production->>'name',
    p_montage,output_label,'piece',(montage->>'width')::numeric,p_tubes,0,
    p_scrap,meters,'completed',statement_timestamp(),statement_timestamp(),actor.id,actor.full_name
  );
  insert into public.forage_inventory_notifications(kind,product_name,quantity,unit)
    values('stock_increased',output_label,p_tubes,'piece');
  update public.workshop_snapshots set sync_revision = gen_random_uuid() where id = 'main';
end;
$$;

revoke all on function public.forage_tube_link_valid(jsonb,text,text,text,text),
  public.save_forage_tube_link(text,text,text,text,jsonb),
  public.record_forage_tube_production(text,text,uuid,text,integer,integer) from public, anon, authenticated;
grant execute on function public.save_forage_tube_link(text,text,text,text,jsonb),
  public.record_forage_tube_production(text,text,uuid,text,integer,integer) to authenticated;

-- Direct scrap is already included in the withdrawal. Only legacy work
-- routed scrap to a separate depot.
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
  select id, input_id, scrap_depot_id, scrap_quantity, finished_at, 'Déchets de production'
  from public.forage_production_orders where state = 'completed' and scrap_quantity > 0 and scrap_depot_id is not null;

-- Retire new pending orders, including on older clients. Previously taken
-- material can still be closed through the existing finish RPC.
create or replace function public.guard_forage_order_categories()
returns trigger language plpgsql set search_path = '' as $$
declare
  rules public.forage_production_category_rules%rowtype;
  workshop jsonb;
begin
  if new.tube_id is null or new.state <> 'completed' then
    raise exception 'Use direct tube production' using errcode = '0A000';
  end if;
  select * into rules from public.forage_production_category_rules where process = new.process;
  if not found then
    raise exception 'Production categories not configured' using errcode = '22023';
  end if;

  select snapshot into workshop from public.workshop_snapshots where id = 'main';
  if not public.forage_product_matches_order_categories(workshop,new.input_id,rules.input_category_ids)
    or not public.forage_product_matches_order_categories(workshop,new.output_id,rules.output_category_ids) then
    raise exception 'Production products outside configured categories' using errcode = '22023';
  end if;
  return new;
end;
$$;

create or replace function public.read_forage_production(p_account uuid, p_known_revision uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  actor public.profiles%rowtype;
  administrator boolean;
  machine_access boolean;
  stock_access boolean;
  current_revision uuid;
begin
  if auth.uid() is null or auth.uid() is distinct from p_account or public.has_forage_app_access() is not true then
    raise exception 'Approved account required' using errcode = '42501';
  end if;
  select * into actor from public.profiles where id=auth.uid();
  select revision into current_revision from public.forage_production_revision where singleton;
  if current_revision is not distinct from p_known_revision then
    return jsonb_build_object('revision',current_revision,'unchanged',true);
  end if;
  administrator := actor.role='admin';
  machine_access := administrator or 'machines' = any(actor.allowed_pages);
  stock_access := administrator or actor.allowed_pages && array['stock','products'];
  return jsonb_build_object(
    'revision', current_revision,
    -- Older clients require strings in the former assignee fields.
    'machines', coalesce((select jsonb_agg(to_jsonb(m) || jsonb_build_object(
      'team_name',t.name,'responsible_id','','responsible_name','Responsables machine') order by m.name,m.id)
      from public.forage_order_machines m join public.forage_production_teams t on t.id=m.team_id
      where machine_access), '[]'::jsonb),
    'orders', coalesce((select jsonb_agg(
      (to_jsonb(o) - array['output_photo','scrap_photo','accepted_by_id','picked_up_by_id','finished_by_id']
        - case when administrator then array[]::text[] else array['meter_rate'] end)
        || jsonb_build_object('responsible_id',coalesce(o.responsible_id::text,''),
          'responsible_name',coalesce(o.responsible_name,'Responsables machine')) order by o.created_at desc,o.id)
      from public.forage_production_orders o
      where administrator or (machine_access and (actor.role='machineManager' or o.responsible_id=actor.id))
        or (stock_access and o.state='picked_up')), '[]'::jsonb),
    'movements', coalesce((select jsonb_agg(to_jsonb(m) order by m.occurred_at desc)
      from public.forage_order_stock_movements m where stock_access or machine_access), '[]'::jsonb),
    'tube_links', coalesce((select jsonb_agg(to_jsonb(l) order by l.tube_id)
      from public.forage_tube_links l
      where administrator or (machine_access and actor.role='machineManager'
        and public.forage_tube_link_valid(
          (select snapshot from public.workshop_snapshots where id = 'main'),
          l.process,l.tube_id,l.sheet_id,l.source_id))), '[]'::jsonb),
    'category_rules', coalesce((select jsonb_agg(to_jsonb(r) order by r.process)
      from public.forage_production_category_rules r where administrator), '[]'::jsonb),
    'teams', coalesce((select jsonb_agg(to_jsonb(t) order by t.name) from public.forage_production_teams t where administrator and not t.archived), '[]'::jsonb),
    'payments', coalesce((select jsonb_agg(to_jsonb(p) order by p.paid_at desc) from public.forage_team_payments p where administrator), '[]'::jsonb)
  );
end;
$$;

alter function public.read_forage_production(uuid,uuid) set statement_timeout to '15s';

update public.forage_production_revision set revision = gen_random_uuid() where singleton;
notify pgrst, 'reload schema';
commit;
