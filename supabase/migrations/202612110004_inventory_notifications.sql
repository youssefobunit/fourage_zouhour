begin;

create table if not exists public.forage_inventory_notifications (
  id bigint generated always as identity primary key,
  kind text not null check (kind in ('product_added', 'stock_increased')),
  product_name text not null,
  quantity bigint check (quantity > 0),
  unit text not null,
  created_at timestamptz not null default statement_timestamp(),
  check (kind = 'product_added' or quantity is not null)
);
alter table public.forage_inventory_notifications enable row level security;
revoke all on public.forage_inventory_notifications from public, anon, authenticated;
create index if not exists forage_inventory_notifications_created_at_idx
  on public.forage_inventory_notifications(created_at);

create or replace function public.record_forage_inventory_notifications()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  previous jsonb := '{}'::jsonb;
begin
  if tg_op = 'UPDATE' then
    previous := old.snapshot;
    if not exists (
      select 1
      from unnest(array['products', 'stock_additions', 'sales', 'sale_returns',
        'stock_transfers', 'operations', 'machines']) as related(key)
      where new.snapshot->related.key is distinct from previous->related.key
    ) then
      return new;
    end if;
  end if;

  -- Compare the committed stock across all depots. A transfer between depots
  -- leaves the total unchanged, and drafts do not add stock.
  with old_products as (
    select value->>'id' as id from jsonb_array_elements(previous->'products')
  ), old_stock as (
    select product_id, sum(pieces) as quantity
    from public.forage_snapshot_stock(previous) group by product_id
  ), new_stock as (
    select product_id, sum(pieces) as quantity
    from public.forage_snapshot_stock(new.snapshot) group by product_id
  ), changed_products as (
    select product.value, prior.id is null as added,
      coalesce(new_total.quantity, 0) - coalesce(old_total.quantity, 0) as increase
    from jsonb_array_elements(new.snapshot->'products') product(value)
    left join old_products prior on prior.id = product.value->>'id'
    left join old_stock old_total on old_total.product_id = product.value->>'id'
    left join new_stock new_total on new_total.product_id = product.value->>'id'
  )
  insert into public.forage_inventory_notifications(kind, product_name, quantity, unit)
  select case when added then 'product_added' else 'stock_increased' end,
    coalesce(nullif(value->>'reference', ''), value->>'name'),
    nullif(greatest(increase, 0), 0)::bigint,
    case
      when value->>'catalog_type' = 'other' then coalesce(value->>'stock_unit', 'piece')
      when value->>'kind' = 'hose' and value->>'hose_unit' = 'meter' then 'meter'
      else 'piece'
    end
  from changed_products
  where added or increase > 0;

  if found then
    delete from public.forage_inventory_notifications
    where created_at < statement_timestamp() - interval '30 days';
  end if;
  return new;
end;
$$;

drop trigger if exists record_forage_inventory_notifications on public.workshop_snapshots;
create trigger record_forage_inventory_notifications
  after insert or update on public.workshop_snapshots
  for each row execute function public.record_forage_inventory_notifications();

create or replace function public.read_forage_inventory_notifications(
  p_account uuid, p_after_id bigint
)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if auth.uid() is null or auth.uid() is distinct from p_account
     or public.has_forage_app_access() is not true
     or not exists (
       select 1 from public.profiles profile
       where profile.id = auth.uid() and profile.status = 'active'
         and (profile.role = 'admin' or profile.allowed_pages && array['stock', 'products'])
     ) then
    raise exception 'Stock or product access required' using errcode = '42501';
  end if;

  if p_after_id is null then
    return jsonb_build_object(
      'cursor', (select coalesce(max(id), 0) from public.forage_inventory_notifications),
      'events', '[]'::jsonb
    );
  end if;

  return (
    select jsonb_build_object(
      'cursor', coalesce(max(event.id), p_after_id),
      'events', coalesce(jsonb_agg(to_jsonb(event) order by event.id), '[]'::jsonb)
    )
    from (
      select id, kind, product_name, quantity, unit
      from public.forage_inventory_notifications
      where id > p_after_id and created_at >= statement_timestamp() - interval '30 days'
      order by id limit 50
    ) event
  );
end;
$$;

revoke all on function public.record_forage_inventory_notifications(),
  public.read_forage_inventory_notifications(uuid,bigint) from public, anon, authenticated;
grant execute on function public.read_forage_inventory_notifications(uuid,bigint) to authenticated;

notify pgrst, 'reload schema';
commit;
