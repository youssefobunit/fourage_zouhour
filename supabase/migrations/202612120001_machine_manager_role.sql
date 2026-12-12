-- Production orders are shared by the machine managers. Keep existing assignments
-- so that legacy assignees can still finish their open orders.
begin;

alter table public.profiles
  drop constraint profiles_role_check,
  add constraint profiles_role_check
    check (role in ('admin', 'operator', 'visitor', 'validation', 'machineManager'));

alter table public.forage_order_machines alter column responsible_id drop not null;
alter table public.forage_production_orders
  alter column responsible_id drop not null,
  alter column responsible_name drop not null,
  add column if not exists accepted_by_id uuid,
  add column if not exists accepted_by_name text,
  add column if not exists picked_up_by_id uuid,
  add column if not exists picked_up_by_name text,
  add column if not exists finished_by_id uuid,
  add column if not exists finished_by_name text;

create or replace function public.forage_machine_manager_eligible(p public.profiles)
returns boolean language sql immutable set search_path = '' as $$
  select p.role = 'machineManager' and p.status = 'active'
    and 'machines' = any(p.allowed_pages) and 'machines' = any(p.writable_pages);
$$;
revoke all on function public.forage_machine_manager_eligible(public.profiles) from public, anon, authenticated;

create or replace function public.save_forage_order_machine(
  -- Retain the old RPC parameter for clients that still send it.
  p_id text, p_name text, p_process text, p_depot text, p_responsible uuid,
  p_team text, p_photo text, p_legacy_id text
) returns void language plpgsql security definer set search_path = '' as $$
declare workshop jsonb;
begin
  if public.has_forage_app_access() is not true or public.is_admin() is not true then
    raise exception 'Administrator required' using errcode = '42501';
  end if;
  if coalesce(p_id,'') !~ '^[0-9a-f]{32}$' or coalesce(length(btrim(p_name)),0) not between 1 and 100
    or p_name ~ '[[:cntrl:]]' or coalesce(p_process,'') not in ('crepinage','roulage','filetage')
    or not public.forage_production_photo_valid(p_photo)
    or not exists (select 1 from public.forage_production_teams t where t.id = p_team) then
    raise exception 'Invalid machine configuration' using errcode = '22023';
  end if;

  perform pg_advisory_xact_lock(710170002);
  select snapshot into workshop from public.workshop_snapshots where id = 'main' for update;
  if not exists (select 1 from jsonb_array_elements(workshop->'depots') d
    where d->>'id' = p_depot and d->>'depot_type' = 'production') then
    raise exception 'Select a production depot' using errcode = '22023';
  end if;
  if p_legacy_id is not null and not exists (select 1 from public.forage_order_machines where id=p_id) and (not exists (
    select 1 from jsonb_array_elements(workshop->'machines') m where m->>'id' = p_legacy_id and m->>'temporary' = '0'
  ) or exists (
    select 1 from jsonb_array_elements(workshop->'operations') o where o->>'machine_id' = p_legacy_id
      and (o->>'finished_at' is null or o->>'completion_draft' = '1')
  )) then
    raise exception 'Finish open operations before converting the machine' using errcode = '22023';
  end if;

  insert into public.forage_order_machines(id,legacy_machine_id,name,process,depot_id,team_id,photo)
  values(p_id,p_legacy_id,btrim(p_name),p_process,p_depot,p_team,p_photo)
  on conflict(id) do update set name=excluded.name, process=excluded.process, depot_id=excluded.depot_id,
    team_id=excluded.team_id, photo=excluded.photo;
end;
$$;

create or replace function public.change_forage_production_order(p_id text, p_action text, p_values jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare
  actor public.profiles%rowtype;
  manager_can_act boolean;
  job public.forage_production_orders%rowtype;
  machine public.forage_order_machines%rowtype;
  team public.forage_production_teams%rowtype;
  workshop jsonb;
  material jsonb;
  output jsonb;
  source jsonb;
  production jsonb;
  waste jsonb;
  quantity integer;
  output_count integer;
  remainder integer;
  scrap integer;
  meters numeric;
  available bigint;
  now_at timestamptz := statement_timestamp();
begin
  if auth.uid() is null or public.has_forage_app_access() is not true then
    raise exception 'Approved account required' using errcode = '42501';
  end if;
  select * into actor from public.profiles where id = auth.uid();
  manager_can_act := public.forage_machine_manager_eligible(actor) is true;
  -- Operators can finish existing orders assigned before the dedicated role.
  if actor.role is distinct from 'admin' and not manager_can_act
    and (actor.role = 'operator' and 'machines' = any(actor.allowed_pages)
      and 'machines' = any(actor.writable_pages)) is not true then
    raise exception 'Production permission required' using errcode = '42501';
  end if;

  perform pg_advisory_xact_lock(710170002);
  select snapshot into workshop from public.workshop_snapshots where id = 'main' for update;
  select * into job from public.forage_production_orders where id = p_id;

  if p_action = 'create' then
    if actor.role <> 'admin' then raise exception 'Administrator required' using errcode = '42501'; end if;
    if job.id is not null then return; end if;
    select * into machine from public.forage_order_machines where id = p_values->>'machine_id';
    select * into team from public.forage_production_teams where id = machine.team_id;
    select value into material from jsonb_array_elements(workshop->'products') where value->>'id' = p_values->>'input_id';
    select value into output from jsonb_array_elements(workshop->'products') where value->>'id' = p_values->>'output_id';
    select value into source from jsonb_array_elements(workshop->'depots') where value->>'id' = p_values->>'source_id'
      and coalesce(value->>'depot_type','stock') = 'stock';
    select value into production from jsonb_array_elements(workshop->'depots') where value->>'id' = machine.depot_id
      and value->>'depot_type' = 'production';
    quantity := (p_values->>'quantity')::integer;
    if coalesce(p_id,'') !~ '^[0-9a-f]{32}$' or machine.id is null or material is null or output is null
       or source is null or production is null or coalesce(quantity,0) <= 0 then
      raise exception 'Invalid production order' using errcode = '22023';
    end if;
    insert into public.forage_production_orders(
      id,machine_id,machine_name,process,team_id,team_name,meter_rate,
      input_id,input_name,input_unit,input_quantity,source_id,source_name,production_depot_id,production_depot_name,
      output_id,output_name,output_unit,output_length
    ) values (
      p_id,machine.id,machine.name,machine.process,team.id,team.name,team.meter_rate,
      material->>'id',coalesce(nullif(material->>'reference',''),material->>'name'),
      public.forage_production_stock_unit(material),quantity,source->>'id',source->>'name',production->>'id',production->>'name',
      output->>'id',coalesce(nullif(output->>'reference',''),output->>'name'),
      public.forage_production_stock_unit(output),
      coalesce(case when output->>'catalog_type' in ('trsTube','pvcTube')
        or (output->>'parent_product_id' is not null and starts_with(output->>'id', (output->>'parent_product_id') || '-montage-'))
        then (output->>'width')::numeric else (output->>'length_meters')::numeric end,0)
    );
    return;
  end if;

  if job.id is null or (p_action = 'cancel' and actor.role <> 'admin')
     or (p_action <> 'cancel' and not manager_can_act and job.responsible_id is distinct from actor.id) then
    raise exception 'Production order unavailable' using errcode = '42501';
  end if;

  if p_action = 'accept' then
    if job.state in ('accepted','picked_up','completed') then return; end if;
    if job.state <> 'pending' then raise exception 'Order is no longer pending' using errcode = '22023'; end if;
    update public.forage_production_orders set state='accepted', accepted_at=now_at,
      accepted_by_id=actor.id, accepted_by_name=actor.full_name where id=p_id;
  elsif p_action = 'cancel' then
    if job.state = 'cancelled' then return; end if;
    if job.state not in ('pending','accepted') then
      raise exception 'Material already collected' using errcode = '22023';
    end if;
    update public.forage_production_orders set state='cancelled' where id=p_id;
  elsif p_action = 'pickup' then
    if job.picked_up_at is not null then return; end if;
    if job.state <> 'accepted' then raise exception 'Accept the order first' using errcode = '22023'; end if;
    if exists (select 1 from public.forage_production_orders o where o.machine_id=job.machine_id and o.state='picked_up') then
      raise exception 'Machine already has an order in production' using errcode = '22023';
    end if;
    select coalesce((select s.pieces from public.forage_snapshot_stock(workshop) s
      where s.product_id=job.input_id and s.depot_id=job.source_id),0) - coalesce(sum(c.pieces),0)
    into available from public.forage_stock_consumptions c where c.product_id=job.input_id and c.depot_id=job.source_id;
    if job.input_quantity > available then raise exception 'Insufficient stock' using errcode = '23514'; end if;
    update public.forage_production_orders set state='picked_up', picked_up_at=now_at,
      picked_up_by_id=actor.id, picked_up_by_name=actor.full_name where id=p_id;
  elsif p_action = 'finish' then
    if job.state = 'completed' then return; end if;
    if job.state <> 'picked_up' then raise exception 'Collect the material first' using errcode = '22023'; end if;
    output_count := (p_values->>'output_quantity')::integer;
    remainder := (p_values->>'remainder_quantity')::integer;
    scrap := (p_values->>'scrap_quantity')::integer;
    if output_count is null or remainder is null or scrap is null or least(output_count,remainder,scrap) < 0
      or remainder::bigint + scrap > job.input_quantity
      or ((remainder::bigint + scrap < job.input_quantity) is distinct from (output_count > 0)) then
      raise exception 'Unbalanced production quantities' using errcode = '22023';
    end if;
    if scrap > 0 then
      select value into waste from jsonb_array_elements(workshop->'depots') where value->>'id' = p_values->>'scrap_depot_id'
        and value->>'id' <> job.source_id and coalesce(value->>'depot_type','stock') = 'stock';
    end if;
    if (output_count > 0 and not public.forage_production_photo_valid(p_values->>'output_photo'))
      or (scrap > 0 and (waste is null or not public.forage_production_photo_valid(p_values->>'scrap_photo'))) then
      raise exception 'Production or scrap photo and depot required' using errcode = '22023';
    end if;
    meters := case when output_count = 0 then 0 when job.output_unit = 'meter' then output_count
      when job.output_unit = 'centimeter' then output_count::numeric / 100
      when job.output_unit = 'piece' and job.output_length > 0 then output_count * job.output_length
      else (p_values->>'produced_meters')::numeric end;
    if meters is null or meters < 0 or meters > 1000000000 or (output_count > 0 and meters <= 0) then
      raise exception 'Enter the produced length' using errcode = '22023';
    end if;
    update public.forage_production_orders set state='completed', finished_at=now_at,
      finished_by_id=actor.id, finished_by_name=actor.full_name,
      output_quantity=output_count, remainder_quantity=remainder, scrap_quantity=scrap,
      produced_meters=meters, scrap_depot_id=waste->>'id', scrap_depot_name=waste->>'name',
      output_photo=case when output_count > 0 then p_values->>'output_photo' end,
      scrap_photo=case when scrap > 0 then p_values->>'scrap_photo' end where id=p_id;
    if output_count > 0 then
      insert into public.forage_inventory_notifications(kind,product_name,quantity,unit)
      values('stock_increased',job.output_name,output_count,job.output_unit);
    end if;
  else
    raise exception 'Invalid production action' using errcode = '22023';
  end if;

  if p_action in ('pickup','finish') then
    update public.workshop_snapshots set sync_revision=gen_random_uuid() where id='main';
  end if;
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
    'teams', coalesce((select jsonb_agg(to_jsonb(t) order by t.name) from public.forage_production_teams t where administrator), '[]'::jsonb),
    'payments', coalesce((select jsonb_agg(to_jsonb(p) order by p.paid_at desc) from public.forage_team_payments p where administrator), '[]'::jsonb)
  );
end;
$$;

create or replace function public.read_forage_production_photos(p_id text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare result jsonb;
begin
  if auth.uid() is null or public.has_forage_app_access() is not true then
    raise exception 'Approved account required' using errcode = '42501';
  end if;
  select jsonb_build_object('output',o.output_photo,'scrap',o.scrap_photo) into result
    from public.forage_production_orders o where id=p_id and (public.is_admin() or exists (
      select 1 from public.profiles p where p.id=auth.uid() and 'machines'=any(p.allowed_pages)
        and (p.role='machineManager' or o.responsible_id=p.id)));
  if result is null then raise exception 'Production order unavailable' using errcode = '42501'; end if;
  return result;
end;
$$;

alter function public.change_forage_production_order(text,text,jsonb) set statement_timeout to '30s';
alter function public.read_forage_production(uuid,uuid) set statement_timeout to '15s';

update public.forage_production_revision set revision = gen_random_uuid();

commit;
