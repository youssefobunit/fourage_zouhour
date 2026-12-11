begin;

create table if not exists public.forage_production_teams (
  id text primary key,
  name text not null,
  meter_rate numeric(10,2) not null check (meter_rate > 0)
);
create unique index if not exists forage_production_teams_name on public.forage_production_teams(lower(name));

create table if not exists public.forage_order_machines (
  id text primary key,
  legacy_machine_id text unique,
  name text not null,
  process text not null check (process in ('crepinage','roulage','filetage')),
  depot_id text not null,
  responsible_id uuid not null references public.profiles(id),
  team_id text not null references public.forage_production_teams(id),
  photo text not null
);

create table if not exists public.forage_production_orders (
  id text primary key,
  machine_id text not null references public.forage_order_machines(id),
  machine_name text not null,
  process text not null,
  responsible_id uuid not null references public.profiles(id),
  responsible_name text not null,
  team_id text not null references public.forage_production_teams(id),
  team_name text not null,
  meter_rate numeric(10,2) not null,
  input_id text not null,
  input_name text not null,
  input_unit text not null,
  input_quantity integer not null check (input_quantity > 0),
  source_id text not null,
  source_name text not null,
  production_depot_id text not null,
  production_depot_name text not null,
  output_id text not null,
  output_name text not null,
  output_unit text not null,
  output_length numeric not null,
  output_quantity integer,
  remainder_quantity integer,
  scrap_quantity integer,
  scrap_depot_id text,
  scrap_depot_name text,
  output_photo text,
  scrap_photo text,
  produced_meters numeric(16,3),
  state text not null default 'pending' check (state in ('pending','accepted','picked_up','completed','cancelled')),
  created_at timestamptz not null default statement_timestamp(),
  accepted_at timestamptz,
  picked_up_at timestamptz,
  finished_at timestamptz
);
create unique index if not exists forage_one_order_in_production
  on public.forage_production_orders(machine_id) where state = 'picked_up';
create index if not exists forage_orders_responsible on public.forage_production_orders(responsible_id, created_at desc);

create table if not exists public.forage_team_payments (
  id text primary key,
  team_id text not null references public.forage_production_teams(id),
  amount numeric(12,2) not null check (amount > 0),
  paid_at timestamptz not null default statement_timestamp()
);

create table if not exists public.forage_production_revision (
  singleton boolean primary key default true check (singleton),
  revision uuid not null default gen_random_uuid()
);
insert into public.forage_production_revision default values on conflict do nothing;

alter table public.forage_production_teams enable row level security;
alter table public.forage_order_machines enable row level security;
alter table public.forage_production_orders enable row level security;
alter table public.forage_team_payments enable row level security;
alter table public.forage_production_revision enable row level security;
revoke all on public.forage_production_teams, public.forage_order_machines,
  public.forage_production_orders, public.forage_team_payments, public.forage_production_revision from public, anon, authenticated;

create or replace function public.advance_forage_production_revision()
returns trigger language plpgsql set search_path = '' as $$
begin
  update public.forage_production_revision set revision = gen_random_uuid();
  return null;
end;
$$;
do $$
declare relation_name text;
begin
  foreach relation_name in array array['forage_production_teams','forage_order_machines','forage_production_orders','forage_team_payments'] loop
    execute format('drop trigger if exists advance_forage_production_revision on public.%I', relation_name);
    execute format('create trigger advance_forage_production_revision after insert or update or delete on public.%I for each statement execute function public.advance_forage_production_revision()', relation_name);
  end loop;
end;
$$;

-- Material in a picked-up order is visible as work in progress. It is already
-- withdrawn from available stock and cannot be issued a second time.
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
  from public.forage_production_orders where state = 'completed' and scrap_quantity > 0;
revoke all on public.forage_order_stock_movements from public, anon, authenticated;

do $$
declare definition text;
begin
  if to_regprocedure('public.forage_base_snapshot_stock(jsonb)') is null then
    definition := pg_get_functiondef('public.forage_snapshot_stock(jsonb)'::regprocedure);
    execute replace(definition, 'public.forage_snapshot_stock(', 'public.forage_base_snapshot_stock(');
  end if;
end;
$$;
revoke all on function public.forage_base_snapshot_stock(jsonb) from public, anon, authenticated;

create or replace function public.forage_snapshot_stock(p_snapshot jsonb)
returns table(product_id text, depot_id text, pieces bigint)
language sql stable security definer set search_path = '' as $$
  select movement.product_id, movement.depot_id, sum(movement.pieces)::bigint
  from (
    select * from public.forage_base_snapshot_stock(p_snapshot)
    union all
    select m.product_id, m.depot_id, m.pieces from public.forage_order_stock_movements m
  ) movement group by movement.product_id, movement.depot_id;
$$;

create or replace function public.guard_forage_order_stock()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.snapshot is not distinct from old.snapshot then return new; end if;
  if new.snapshot->'operations' is distinct from old.snapshot->'operations' and exists (
    select 1 from jsonb_array_elements(new.snapshot->'operations') op(value)
    join public.forage_order_machines m on m.legacy_machine_id = op.value->>'machine_id'
    where not exists (select 1 from jsonb_array_elements(old.snapshot->'operations') prior(value)
      where prior.value->>'id' = op.value->>'id')
  ) then
    raise exception 'Use a production order for this machine' using errcode = '22023';
  end if;

  if new.snapshot->'products' is distinct from old.snapshot->'products'
     or new.snapshot->'depots' is distinct from old.snapshot->'depots' then
    if exists (
      select 1 from public.forage_production_orders o
      where o.state <> 'cancelled' and (
        not exists (select 1 from jsonb_array_elements(new.snapshot->'products') p where p->>'id' = o.input_id)
        or not exists (select 1 from jsonb_array_elements(new.snapshot->'products') p where p->>'id' = o.output_id)
        or not exists (select 1 from jsonb_array_elements(new.snapshot->'depots') d where d->>'id' = o.source_id
          and (o.state = 'completed' or coalesce(d->>'depot_type','stock') = 'stock'))
        or not exists (select 1 from jsonb_array_elements(new.snapshot->'depots') d where d->>'id' = o.production_depot_id
          and (o.state = 'completed' or d->>'depot_type' = 'production'))
        or (o.scrap_depot_id is not null and not exists (
          select 1 from jsonb_array_elements(new.snapshot->'depots') d where d->>'id' = o.scrap_depot_id
        ))
      )
    ) or exists (
      select 1 from public.forage_order_machines m where not exists (
        select 1 from jsonb_array_elements(new.snapshot->'depots') d
        where d->>'id' = m.depot_id and d->>'depot_type' = 'production'
      )
    ) then
      raise exception 'Product or depot linked to production orders' using errcode = '22023';
    end if;
  end if;

  if exists (select 1 from public.forage_production_orders where picked_up_at is not null) and exists (
    select 1 from unnest(array['products','stock_additions','sales','sale_returns','stock_transfers','operations','machines']) related(key)
    where new.snapshot->related.key is distinct from old.snapshot->related.key
  ) and exists (
    with affected as (
      select distinct product_id, depot_id from public.forage_order_stock_movements
    ), used as (
      select product_id, depot_id, sum(pieces) as pieces
      from public.forage_stock_consumptions group by product_id, depot_id
    )
    select 1 from affected a
    left join public.forage_snapshot_stock(new.snapshot) n using (product_id, depot_id)
    left join public.forage_snapshot_stock(old.snapshot) o using (product_id, depot_id)
    left join used u using (product_id, depot_id)
    where coalesce(n.pieces, 0) < coalesce(u.pieces, 0)
      and coalesce(n.pieces, 0) < coalesce(o.pieces, 0)
  ) then
    raise exception 'Available stock has changed' using errcode = '23514';
  end if;
  return new;
end;
$$;
drop trigger if exists zz_guard_forage_order_stock on public.workshop_snapshots;
create trigger zz_guard_forage_order_stock before update on public.workshop_snapshots
  for each row execute function public.guard_forage_order_stock();

create or replace function public.forage_production_photo_valid(p_photo text)
returns boolean language sql immutable set search_path = '' as $$
  select coalesce(length(p_photo) between 4 and 163840 and length(p_photo) % 4 = 0
    and p_photo ~ '^[A-Za-z0-9+/]+={0,2}$', false);
$$;

create or replace function public.forage_production_stock_unit(p_product jsonb)
returns text language sql immutable set search_path = '' as $$
  select case when p_product->>'catalog_type' = 'other' then coalesce(p_product->>'stock_unit','piece')
    when p_product->>'kind' = 'hose' and p_product->>'hose_unit' = 'meter' then 'meter' else 'piece' end;
$$;

create or replace function public.save_forage_production_team(p_id text, p_name text, p_rate numeric)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if public.has_forage_app_access() is not true or public.is_admin() is not true then
    raise exception 'Administrator required' using errcode = '42501';
  end if;
  if coalesce(p_id,'') !~ '^[0-9a-f]{32}$' or coalesce(length(btrim(p_name)),0) not between 1 and 100
    or p_name ~ '[[:cntrl:]]' or coalesce(p_rate,0) not between 0.01 and 100000 then
    raise exception 'Invalid team name or rate' using errcode = '22023';
  end if;
  insert into public.forage_production_teams(id,name,meter_rate) values(p_id,btrim(p_name),p_rate)
  on conflict(id) do update set name = excluded.name, meter_rate = excluded.meter_rate;
end;
$$;

create or replace function public.save_forage_order_machine(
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
    or not exists (select 1 from public.forage_production_teams t where t.id = p_team)
    or not exists (select 1 from public.profiles p where p.id = p_responsible and p.status = 'active'
      and (p.role = 'admin' or (p.role = 'operator' and 'machines' = any(p.allowed_pages)
        and 'machines' = any(p.writable_pages)))) then
    raise exception 'Invalid machine or responsible account' using errcode = '22023';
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

  insert into public.forage_order_machines(id,legacy_machine_id,name,process,depot_id,responsible_id,team_id,photo)
  values(p_id,p_legacy_id,btrim(p_name),p_process,p_depot,p_responsible,p_team,p_photo)
  on conflict(id) do update set name=excluded.name, process=excluded.process, depot_id=excluded.depot_id,
    responsible_id=excluded.responsible_id, team_id=excluded.team_id, photo=excluded.photo;
end;
$$;

create or replace function public.change_forage_production_order(p_id text, p_action text, p_values jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare
  actor public.profiles%rowtype;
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
  if actor.role is distinct from 'admin' and (actor.role is distinct from 'operator'
    or not ('machines' = any(actor.allowed_pages) and 'machines' = any(actor.writable_pages))) then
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
    select * into actor from public.profiles where id = machine.responsible_id and status = 'active'
      and (role = 'admin' or (role = 'operator' and 'machines' = any(allowed_pages) and 'machines' = any(writable_pages)));
    if not found then raise exception 'Responsible account unavailable' using errcode = '22023'; end if;
    insert into public.forage_production_orders(
      id,machine_id,machine_name,process,responsible_id,responsible_name,team_id,team_name,meter_rate,
      input_id,input_name,input_unit,input_quantity,source_id,source_name,production_depot_id,production_depot_name,
      output_id,output_name,output_unit,output_length
    ) values (
      p_id,machine.id,machine.name,machine.process,actor.id,actor.full_name,team.id,team.name,team.meter_rate,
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
     or (p_action <> 'cancel' and job.responsible_id <> auth.uid()) then
    raise exception 'Production order unavailable' using errcode = '42501';
  end if;

  if p_action = 'accept' then
    if job.state in ('accepted','picked_up','completed') then return; end if;
    if job.state <> 'pending' then raise exception 'Order is no longer pending' using errcode = '22023'; end if;
    update public.forage_production_orders set state='accepted', accepted_at=now_at where id=p_id;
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
    update public.forage_production_orders set state='picked_up', picked_up_at=now_at where id=p_id;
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

create or replace function public.record_forage_team_payment(p_id text, p_team text, p_amount numeric)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if public.has_forage_app_access() is not true or public.is_admin() is not true then
    raise exception 'Administrator required' using errcode = '42501';
  end if;
  if coalesce(p_id,'') !~ '^[0-9a-f]{32}$' or coalesce(p_amount,0) not between 0.01 and 100000000
    or not exists (select 1 from public.forage_production_teams where id=p_team) then
    raise exception 'Invalid team payment' using errcode = '22023';
  end if;
  insert into public.forage_team_payments(id,team_id,amount) values(p_id,p_team,p_amount)
    on conflict(id) do nothing;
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
    'machines', coalesce((select jsonb_agg(to_jsonb(m) || jsonb_build_object('team_name',t.name,'responsible_name',p.full_name)
      order by m.name,m.id) from public.forage_order_machines m join public.forage_production_teams t on t.id=m.team_id
      join public.profiles p on p.id=m.responsible_id where machine_access), '[]'::jsonb),
    'orders', coalesce((select jsonb_agg(
      case when administrator then to_jsonb(o) - array['output_photo','scrap_photo']
      else to_jsonb(o) - array['output_photo','scrap_photo','meter_rate'] end order by o.created_at desc,o.id)
      from public.forage_production_orders o
      where administrator or (machine_access and o.responsible_id=auth.uid()) or (stock_access and o.state='picked_up')), '[]'::jsonb),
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
    from public.forage_production_orders o where id=p_id and (public.is_admin() or (
      o.responsible_id=auth.uid() and exists (select 1 from public.profiles p where p.id=auth.uid()
        and 'machines'=any(p.allowed_pages))));
  if result is null then raise exception 'Production order unavailable' using errcode = '42501'; end if;
  return result;
end;
$$;

revoke all on function public.forage_snapshot_stock(jsonb), public.guard_forage_order_stock(),
  public.advance_forage_production_revision(),
  public.forage_production_photo_valid(text), public.forage_production_stock_unit(jsonb),
  public.save_forage_production_team(text,text,numeric), public.save_forage_order_machine(text,text,text,text,uuid,text,text,text),
  public.change_forage_production_order(text,text,jsonb), public.record_forage_team_payment(text,text,numeric),
  public.read_forage_production(uuid,uuid), public.read_forage_production_photos(text) from public, anon, authenticated;
grant execute on function public.save_forage_production_team(text,text,numeric),
  public.save_forage_order_machine(text,text,text,text,uuid,text,text,text),
  public.change_forage_production_order(text,text,jsonb), public.record_forage_team_payment(text,text,numeric),
  public.read_forage_production(uuid,uuid), public.read_forage_production_photos(text) to authenticated;

alter function public.change_forage_production_order(text,text,jsonb) set statement_timeout to '30s';
alter function public.save_forage_order_machine(text,text,text,text,uuid,text,text,text) set statement_timeout to '30s';
alter function public.read_forage_production(uuid,uuid) set statement_timeout to '15s';

notify pgrst, 'reload schema';
commit;
