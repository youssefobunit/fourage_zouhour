begin;

create table if not exists public.forage_stock_consumptions (
  id text primary key check (id ~ '^[0-9a-f]{32}$'),
  product_id text not null,
  product_name text not null,
  depot_id text not null,
  depot_name text not null,
  machine_id text,
  machine_name text,
  actor_id uuid not null,
  actor_name text not null,
  pieces integer not null check (pieces > 0),
  unit text not null check (unit in ('piece', 'meter')),
  created_at bigint not null,
  photo_count integer not null check (photo_count between 1 and 4),
  images text not null
);
alter table public.forage_stock_consumptions enable row level security;
revoke all on public.forage_stock_consumptions from public, anon, authenticated;
create index if not exists forage_stock_consumptions_stock_idx
  on public.forage_stock_consumptions(product_id, depot_id);

alter table public.forage_stock_consumptions
  alter column machine_id drop not null,
  alter column machine_name drop not null;

-- Reconstruct the same stock amounts shown in the app from validated movements.
create or replace function public.forage_snapshot_stock(p_snapshot jsonb)
returns table(product_id text, depot_id text, pieces bigint)
language sql immutable set search_path = '' as $$
  with production as (
    select entry
    from jsonb_array_elements(p_snapshot->'operations') as op(entry)
  ),
  completed as (
    select entry from production
    where entry->>'finished_at' is not null
      and coalesce(entry->>'completion_draft', '0') = '0'
  ),
  changes(product_id, depot_id, pieces) as (
    select p->>'id', p->>'initial_depot_id', (p->>'initial_stock')::bigint
    from jsonb_array_elements(p_snapshot->'products') p
    union all
    select p->>'product_id', p->>'depot_id', (p->>'pieces')::bigint
    from jsonb_array_elements(p_snapshot->'stock_additions') p where p->>'draft' = '0'
    union all
    select p->>'product_id', p->>'depot_id', -(p->>'pieces')::bigint
    from jsonb_array_elements(p_snapshot->'sales') p where p->>'draft' = '0'
    union all
    select p->>'product_id', p->>'depot_id', (p->>'pieces')::bigint
    from jsonb_array_elements(p_snapshot->'sale_returns') p where p->>'status' = 'approved'
    union all
    select p->>'product_id', p->>'source_depot_id', -(p->>'pieces')::bigint
    from jsonb_array_elements(p_snapshot->'stock_transfers') p where p->>'draft' = '0'
    union all
    select p->>'product_id', p->>'destination_depot_id', (p->>'pieces')::bigint
    from jsonb_array_elements(p_snapshot->'stock_transfers') p where p->>'draft' = '0'
    union all
    select entry->>'product_id', entry->>'source_depot_id', -(entry->>'pieces')::bigint
    from production where coalesce(entry->>'external_production', '0') = '0'
       or coalesce(entry->>'completion_draft', '0') = '0'
    union all
    select coalesce(entry->>'output_product_id', machine->>'output'),
      coalesce(entry->>'output_depot_id', 'general-depot'), (entry->>'output_pieces')::bigint
    from completed left join jsonb_array_elements(p_snapshot->'machines') machine
      on machine->>'id' = entry->>'machine_id'
    union all
    select entry->>'product_id', entry->>'remainder_depot_id', (entry->>'remainder_pieces')::bigint
    from completed
    union all
    select entry->>'scrap_product_id', entry->>'scrap_depot_id', (entry->>'scrap_pieces')::bigint
    from completed
  )
  select c.product_id, c.depot_id, sum(c.pieces)::bigint
  from changes c where c.product_id is not null and c.depot_id is not null
  group by c.product_id, c.depot_id;
$$;

create or replace function public.forage_guard_consumed_stock()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.snapshot is distinct from old.snapshot
     and exists (select 1 from public.forage_stock_consumptions) then
    if exists (
      with used as (
        select c.product_id, c.depot_id, sum(c.pieces) as pieces
        from public.forage_stock_consumptions c group by c.product_id, c.depot_id
      )
      select 1 from used u
      left join public.forage_snapshot_stock(new.snapshot) n using(product_id, depot_id)
      left join public.forage_snapshot_stock(old.snapshot) o using(product_id, depot_id)
      where coalesce(n.pieces, 0) < u.pieces
        and coalesce(n.pieces, 0) < coalesce(o.pieces, 0)
        and exists (select 1 from jsonb_array_elements(new.snapshot->'products') p where p->>'id' = u.product_id)
        and exists (select 1 from jsonb_array_elements(new.snapshot->'depots') d where d->>'id' = u.depot_id)
    ) then
      raise exception 'Available stock has changed' using errcode = '23514';
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists zz_guard_forage_consumed_stock on public.workshop_snapshots;
create trigger zz_guard_forage_consumed_stock
  before update on public.workshop_snapshots
  for each row execute function public.forage_guard_consumed_stock();

-- An appended consumption advances the same revision as normal stock edits.
create or replace function public.advance_forage_sync_revision()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.snapshot is distinct from old.snapshot then
    new.sync_revision := gen_random_uuid();
  end if;
  return new;
end;
$$;

create or replace function public.read_forage_sync(p_account uuid, p_known_revision uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  current_revision uuid;
  workshop jsonb;
  consumptions jsonb;
begin
  if auth.uid() is null or auth.uid() is distinct from p_account
      or public.has_forage_app_access() is not true then
    raise exception 'Approved account required' using errcode = '42501';
  end if;
  select sync_revision into current_revision from public.workshop_snapshots where id = 'main';
  if current_revision is not distinct from p_known_revision then
    return jsonb_build_object('revision', current_revision, 'unchanged', true);
  end if;
  workshop := public.get_forage_workshop(true, true, true, true);
  select coalesce(jsonb_agg(
    to_jsonb(c) || '{"images":"[]"}'::jsonb
    order by c.created_at desc, c.id desc
  ), '[]'::jsonb) into consumptions
  from public.forage_stock_consumptions c;
  return jsonb_build_object(
    'revision', current_revision,
    'snapshot', workshop || jsonb_build_object('stock_consumptions', consumptions)
  );
end;
$$;

create or replace function public.record_forage_stock_consumption(
  p_id text, p_product text, p_depot text, p_machine text,
  p_pieces integer, p_photos jsonb
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  actor public.profiles%rowtype;
  receipt public.forage_stock_consumptions%rowtype;
  workshop jsonb;
  product jsonb;
  depot jsonb;
  machine jsonb;
  available bigint;
  used bigint;
begin
  if auth.uid() is null or public.has_forage_app_access() is not true then
    raise exception 'Approved account required' using errcode = '42501';
  end if;
  select * into actor from public.profiles where id = auth.uid();
  if not found or actor.role = 'visitor' or (
    actor.role is distinct from 'admin' and
    (coalesce(to_jsonb(actor.allowed_pages) @> '["stock"]'::jsonb, false) is not true
      or coalesce(to_jsonb(actor.writable_pages) @> '["stock"]'::jsonb, false) is not true)
  ) then
    raise exception 'Stock write permission required' using errcode = '42501';
  end if;

  if p_id is null or p_id !~ '^[0-9a-f]{32}$' or coalesce(p_pieces, 0) <= 0 or
     jsonb_typeof(p_photos) is distinct from 'array' then
    raise exception 'Invalid consumption request' using errcode = '22023';
  end if;
  if jsonb_array_length(p_photos) not between 1 and 4
     or exists (select 1 from jsonb_array_elements(p_photos) photo
       where jsonb_typeof(photo) is distinct from 'string'
         or length(photo #>> '{}') not between 4 and 163840
         or (photo #>> '{}') !~ '^[A-Za-z0-9+/]+={0,2}$'
         or length(photo #>> '{}') % 4 <> 0) then
    raise exception 'One to four valid photos required' using errcode = '22023';
  end if;

  -- Match the lock order of the snapshot writer and the validation RPC.
  perform pg_advisory_xact_lock(710170002);
  select snapshot into workshop from public.workshop_snapshots where id = 'main' for update;
  select * into receipt from public.forage_stock_consumptions where id = p_id;
  if found then
    if receipt.actor_id is distinct from actor.id or receipt.product_id is distinct from p_product
       or receipt.depot_id is distinct from p_depot or receipt.machine_id is distinct from p_machine
       or receipt.pieces is distinct from p_pieces or receipt.images::jsonb is distinct from p_photos then
      raise exception 'Consumption reference already used' using errcode = '22023';
    end if;
  else
    select p into product from jsonb_array_elements(workshop->'products') p where p->>'id' = p_product;
    select d into depot from jsonb_array_elements(workshop->'depots') d where d->>'id' = p_depot;
    if p_machine is not null then
      select m into machine from jsonb_array_elements(workshop->'machines') m
      where m->>'id' = p_machine and coalesce(m->>'temporary', '0') = '0';
    end if;
    if product is null or depot is null or (p_machine is not null and machine is null) then
      raise exception 'Product, depot or machine unavailable' using errcode = '22023';
    end if;
    select s.pieces into available from public.forage_snapshot_stock(workshop) s
      where s.product_id = p_product and s.depot_id = p_depot;
    select coalesce(sum(c.pieces), 0) into used from public.forage_stock_consumptions c
      where c.product_id = p_product and c.depot_id = p_depot;
    if p_pieces > coalesce(available, 0) - used then
      raise exception 'Insufficient stock' using errcode = '23514';
    end if;

    insert into public.forage_stock_consumptions(
      id, product_id, product_name, depot_id, depot_name, machine_id, machine_name,
      actor_id, actor_name, pieces, unit, created_at, photo_count, images
    ) values (
      p_id, p_product, product->>'name', p_depot, depot->>'name', p_machine, machine->>'name',
      actor.id, actor.full_name, p_pieces,
      case when product->>'kind' = 'hose' and product->>'hose_unit' = 'meter' then 'meter' else 'piece' end,
      floor(extract(epoch from statement_timestamp()) * 1000)::bigint,
      jsonb_array_length(p_photos), p_photos::text
    ) returning * into receipt;
    insert into public.forage_security_events(actor_id, event, target, details)
    values (actor.id, 'stock_consumption', 'CON-' || upper(left(p_id, 8)), jsonb_build_object(
      'actor_name', receipt.actor_name,
      'product_id', p_product,
      'depot_id', p_depot,
      'machine_id', p_machine,
      'pieces', p_pieces,
      'unit', receipt.unit,
      'photo_count', receipt.photo_count,
      'record', format('%s · %s %s · %s → %s · %s photo(s)',
        receipt.product_name, receipt.pieces, case when receipt.unit = 'meter' then 'm' else 'pièce(s)' end,
        receipt.depot_name, receipt.machine_name, receipt.photo_count)
    ));
    update public.workshop_snapshots set sync_revision = gen_random_uuid() where id = 'main';
  end if;
  return to_jsonb(receipt) || '{"images":"[]"}'::jsonb;
end;
$$;

-- Older clients may include the mirrored ledger when merging a snapshot.
-- Only the dedicated consumption RPC can add an authoritative ledger entry.
create or replace function public.write_forage_sync(
  p_account uuid, p_expected_revision uuid, p_snapshot jsonb
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare current_revision uuid;
begin
  if auth.uid() is null or auth.uid() is distinct from p_account
      or public.has_forage_app_access() is not true then
    raise exception 'Approved account required' using errcode = '42501';
  end if;
  perform pg_advisory_xact_lock(710170002);
  select sync_revision into current_revision from public.workshop_snapshots where id = 'main' for update;
  if current_revision is distinct from p_expected_revision then
    return null;
  end if;
  perform public.save_forage_workshop(p_snapshot - 'stock_consumptions');
  return public.read_forage_sync(p_account, null);
end;
$$;

create or replace function public.get_forage_stock_consumption_photos(p_id text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare photos jsonb;
begin
  if auth.uid() is null or public.has_forage_app_access() is not true or public.is_admin() is not true then
    raise exception 'Administrator permission required' using errcode = '42501';
  end if;
  select images::jsonb into photos from public.forage_stock_consumptions where id = p_id;
  return coalesce(photos, '[]'::jsonb);
end;
$$;

revoke all on function public.forage_snapshot_stock(jsonb),
  public.forage_guard_consumed_stock(), public.advance_forage_sync_revision(),
  public.get_forage_stock_consumption_photos(text),
  public.record_forage_stock_consumption(text,text,text,text,integer,jsonb)
  from public, anon, authenticated;
grant execute on function public.get_forage_stock_consumption_photos(text),
  public.record_forage_stock_consumption(text,text,text,text,integer,jsonb)
  to authenticated;
notify pgrst, 'reload schema';
commit;
