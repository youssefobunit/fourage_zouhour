begin;

alter table public.profiles
  drop constraint if exists profiles_role_check,
  add constraint profiles_role_check
    check (role in ('admin', 'operator', 'visitor', 'validation', 'machineManager', 'accountant'));

update public.profiles
set role = 'accountant', allowed_pages = '{}', writable_pages = '{}', can_export = false
where role = 'operator';

alter table public.profiles
  alter column role set default 'visitor',
  drop constraint if exists profiles_role_check,
  add constraint profiles_role_check
    check (role in ('admin', 'visitor', 'validation', 'machineManager', 'accountant')),
  drop constraint if exists profiles_accountant_scope,
  add constraint profiles_accountant_scope check (
    role <> 'accountant' or (
      to_jsonb(allowed_pages) = '[]'::jsonb and
      to_jsonb(writable_pages) = '[]'::jsonb and not can_export
    )
  );

-- Preserve device approval for signing in, while restricting all the existing
-- workshop RPCs to users who have workshop access.
create or replace function public.has_forage_device_access()
returns boolean language sql stable security definer set search_path = '' as $$
  select public.is_within_login_schedule(auth.uid()) and (
    public.is_admin() or exists (
      select 1 from public.trusted_devices d
      where d.user_id = auth.uid() and d.device_id = public.current_forage_device_id()
        and d.access_status = 'active'
    )
  );
$$;

create or replace function public.has_forage_app_access()
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce(public.has_forage_device_access(), false) and exists (
    select 1 from public.profiles p where p.id = auth.uid() and p.role <> 'accountant'
  );
$$;

do $$
declare
  definition text := pg_get_functiondef('public.record_forage_device_login(text,text)'::regprocedure);
begin
  if strpos(definition, 'public.has_forage_app_access()') > 0 then
    execute replace(definition, 'public.has_forage_app_access()', 'public.has_forage_device_access()');
  elsif strpos(definition, 'public.has_forage_device_access()') = 0 then
    raise exception 'Unexpected device login function';
  end if;
end;
$$;

create or replace function public.can_forage_account()
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce(public.has_forage_device_access(), false) and exists (
    select 1 from public.profiles p
    where p.id = auth.uid() and p.role in ('admin', 'accountant') and p.status = 'active'
  );
$$;

-- Accounting is stored independently of the stock snapshot so that saving
-- or validating stock on another device cannot overwrite a payment.
create table if not exists public.forage_accounting_payments (
  kind text not null check (kind in ('sale', 'purchase')),
  operation_id text not null,
  operation_created_at bigint not null,
  allocations jsonb not null,
  paid_at timestamptz not null default now(),
  actor_id uuid,
  primary key (kind, operation_id, operation_created_at)
);
alter table public.forage_accounting_payments enable row level security;
revoke all on public.forage_accounting_payments from public, anon, authenticated;

create or replace function public.get_forage_accounting_payments(p_paid boolean, p_offset integer)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  workshop jsonb;
  operations jsonb;
  competitors jsonb;
begin
  if not public.can_forage_account() then
    raise exception 'Accounting permission required' using errcode = '42501';
  end if;
  if p_paid is null or p_offset is null or p_offset < 0 then
    raise exception 'Invalid payment filter' using errcode = '22023';
  end if;
  select snapshot into workshop from public.workshop_snapshots where id = 'main';

  with records as (
    select 'sale' as kind, r from jsonb_array_elements(workshop->'sales') r
    union all
    select 'purchase', r from jsonb_array_elements(workshop->'stock_additions') r
    where r->>'return_purchase_id' is null and (r->>'pieces')::numeric > 0
      and r->>'receipt_number' is distinct from 'Correction développeur'
  ), legacy as (
    select
      case when l->>'sale_id' is not null then 'sale' else 'purchase' end as kind,
      coalesce(l->>'sale_id', l->>'stock_addition_id') as operation_id,
      jsonb_agg(jsonb_build_object(
        'source', l->>'source', 'mode', l->>'payment_mode', 'amount', l->'amount',
        'competitor', competitor.c->>'name'
      ) order by l->>'id') as allocations
    from jsonb_array_elements(workshop->'transaction_payments') l
    left join lateral (
      select c from jsonb_array_elements(workshop->'competitors') c
      where c->>'id' = l->>'competitor_id' limit 1
    ) competitor on true
    group by 1, 2
  ), page as (
    select records.*, coalesce(payment.allocations, legacy.allocations) as allocations,
      payment.paid_at
    from records
    left join public.forage_accounting_payments payment
      on payment.kind = records.kind and payment.operation_id = r->>'id'
      and payment.operation_created_at = (r->>'created_at')::bigint
    left join legacy on legacy.kind = records.kind and legacy.operation_id = r->>'id'
    where (coalesce(payment.allocations, legacy.allocations) is not null) = p_paid
    order by (r->>'created_at')::bigint desc, records.kind, r->>'id'
    limit 61 offset p_offset
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'kind', page.kind, 'id', r->>'id', 'created_at', r->'created_at',
    'operation_date', r->>'operation_date', 'draft', r->>'draft' = '1',
    'quantity', coalesce(r->'quantity', r->'pieces'), 'unit', r->>'unit',
    'receipt', r->>'receipt_number',
    'product', coalesce(nullif(product.p->>'name', ''), nullif(product.p->>'reference', ''), 'Produit'),
    'partner', coalesce(nullif(partner.p->>'company', ''), nullif(partner.p->>'name', ''), '—'),
    'allocations', allocations, 'paid_at', paid_at
  ) order by (r->>'created_at')::bigint desc, page.kind, r->>'id'), '[]'::jsonb)
  into operations
  from page
  left join lateral (
    select p from jsonb_array_elements(workshop->'products') p
    where p->>'id' = r->>'product_id' limit 1
  ) product on true
  left join lateral (
    select p from jsonb_array_elements(workshop->(
      case when page.kind = 'sale' then 'clients' else 'suppliers' end
    )) p where p->>'id' = coalesce(r->>'client_id',r->>'supplier_id') limit 1
  ) partner on true;

  select coalesce(jsonb_agg(name order by name), '[]'::jsonb) into competitors
  from (
    select c->>'name' as name from jsonb_array_elements(workshop->'competitors') c
    union
    select l->>'competitor' from public.forage_accounting_payments p
    cross join lateral jsonb_array_elements(p.allocations) l
    where l->>'source' = 'competitor'
  ) names where nullif(btrim(name), '') is not null;
  return jsonb_build_object('operations', operations, 'competitors', competitors);
end;
$$;

create or replace function public.save_forage_accounting_payment(
  p_kind text, p_id text, p_created_at bigint, p_allocations jsonb
) returns void language plpgsql security definer set search_path = '' as $$
declare
  workshop jsonb;
  operation jsonb;
  item jsonb;
  existing jsonb;
begin
  if not public.can_forage_account() then
    raise exception 'Accounting permission required' using errcode = '42501';
  end if;
  if p_kind is null or p_kind not in ('sale', 'purchase') or coalesce(length(p_id),0) not between 1 and 160
    or p_created_at is null or jsonb_typeof(p_allocations) is distinct from 'array'
    or octet_length(p_allocations::text) > 32768 then
    raise exception 'Invalid payment' using errcode = '22023';
  end if;
  if jsonb_array_length(p_allocations) not between 1 and 20 then
    raise exception 'Invalid payment lines' using errcode = '22023';
  end if;
  for item in select value from jsonb_array_elements(p_allocations) loop
    if jsonb_typeof(item) is distinct from 'object'
       or coalesce(item->>'source', '') not in ('forageZouhour', 'sousseUrban', 'competitor')
       or jsonb_typeof(item->'mode') is distinct from 'string'
       or coalesce(length(btrim(item->>'mode')),0) not between 1 and 120
       or item->>'mode' ~ '[<>[:cntrl:]]'
       or jsonb_typeof(item->'amount') is distinct from 'number'
       or (item->>'amount')::numeric not between 0.01 and 1000000000
       or (item->>'source' = 'competitor' and (
         jsonb_typeof(item->'competitor') is distinct from 'string'
         or coalesce(length(btrim(item->>'competitor')),0) not between 1 and 120
         or item->>'competitor' ~ '[<>[:cntrl:]]'
       ))
       or (item->>'source' <> 'competitor' and item ? 'competitor')
       or (item - array['source','mode','amount','competitor']) <> '{}'::jsonb then
      raise exception 'Invalid payment allocation' using errcode = '22023';
    end if;
  end loop;
  select snapshot into workshop from public.workshop_snapshots where id = 'main' for share;
  select r into operation from jsonb_array_elements(workshop->(
    case when p_kind = 'sale' then 'sales' else 'stock_additions' end
  )) r where r->>'id' = p_id and (r->>'created_at')::bigint = p_created_at;
  if operation is null or (p_kind = 'purchase' and (
    operation->>'return_purchase_id' is not null or (operation->>'pieces')::numeric <= 0
    or operation->>'receipt_number' = 'Correction développeur'
  )) then
    raise exception 'Operation no longer exists' using errcode = 'P0002';
  end if;
  if exists (select 1 from jsonb_array_elements(workshop->'transaction_payments') p
    where (p_kind = 'sale' and p->>'sale_id' = p_id)
       or (p_kind = 'purchase' and p->>'stock_addition_id' = p_id)) then
    raise exception 'Payment already completed' using errcode = '23505';
  end if;
  insert into public.forage_accounting_payments(kind,operation_id,operation_created_at,allocations,actor_id)
    values(p_kind,p_id,p_created_at,p_allocations,auth.uid()) on conflict do nothing;
  if not found then
    select allocations into existing from public.forage_accounting_payments
    where kind = p_kind and operation_id = p_id and operation_created_at = p_created_at;
    if existing is distinct from p_allocations then
      raise exception 'Payment already completed' using errcode = '23505';
    end if;
    return;
  end if;
  insert into public.forage_security_events(actor_id,event,target,details)
    values(auth.uid(),'accounting_payment',p_id,jsonb_build_object('kind',p_kind));
end;
$$;

revoke all on function public.has_forage_device_access(), public.can_forage_account(),
  public.get_forage_accounting_payments(boolean,integer),
  public.save_forage_accounting_payment(text,text,bigint,jsonb) from public, anon, authenticated;
grant execute on function public.get_forage_accounting_payments(boolean,integer),
  public.save_forage_accounting_payment(text,text,bigint,jsonb) to authenticated;
notify pgrst, 'reload schema';
commit;
