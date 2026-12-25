begin;

create table public.forage_operation_payment_statuses (
  kind text not null check (kind in ('sale', 'purchase')),
  operation_id text not null,
  operation_created_at bigint not null,
  paid boolean not null,
  primary key (kind, operation_id, operation_created_at)
);
alter table public.forage_operation_payment_statuses enable row level security;
revoke all on public.forage_operation_payment_statuses from public, anon, authenticated;

create or replace function public.get_forage_accounting_payments(p_paid boolean, p_offset integer)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  workshop jsonb;
  operations jsonb;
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
    select distinct
      case when line->>'sale_id' is not null then 'sale' else 'purchase' end as kind,
      coalesce(line->>'sale_id', line->>'stock_addition_id') as operation_id
    from jsonb_array_elements(workshop->'transaction_payments') line
  ), states as (
    select records.*,
      coalesce(status.paid, coalesce(payment.allocations <> '[]'::jsonb, false)
        or legacy.operation_id is not null) as paid,
      coalesce(status.paid = false, payment.allocations = '[]'::jsonb
        and legacy.operation_id is null, false) as confirmed_unpaid
    from records
    left join public.forage_operation_payment_statuses status
      on status.kind = records.kind and status.operation_id = r->>'id'
      and status.operation_created_at = (r->>'created_at')::bigint
    left join public.forage_accounting_payments payment
      on payment.kind = records.kind and payment.operation_id = r->>'id'
      and payment.operation_created_at = (r->>'created_at')::bigint
    left join legacy on legacy.kind = records.kind and legacy.operation_id = r->>'id'
  ), page as (
    select * from states where paid = p_paid
    order by (r->>'created_at')::bigint desc, kind, r->>'id'
    limit 61 offset p_offset
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'kind', page.kind, 'id', r->>'id', 'created_at', r->'created_at',
    'operation_date', r->>'operation_date', 'draft', r->>'draft' = '1',
    'quantity', coalesce(r->'quantity', r->'pieces'), 'unit', r->>'unit',
    'receipt', r->>'receipt_number',
    'product', coalesce(nullif(product.p->>'name', ''), nullif(product.p->>'reference', ''), 'Produit'),
    'partner', coalesce(nullif(partner.p->>'company', ''), nullif(partner.p->>'name', ''), '—'),
    'paid', page.paid, 'confirmed_unpaid', page.confirmed_unpaid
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

  -- Older clients can still display the lists without receiving legacy details.
  return jsonb_build_object('operations', operations, 'competitors', '[]'::jsonb);
end;
$$;

create function public.save_forage_accounting_payment_status(
  p_kind text, p_id text, p_created_at bigint, p_paid boolean
) returns void language plpgsql security definer set search_path = '' as $$
declare
  workshop jsonb;
  operation jsonb;
begin
  if not public.can_forage_account() then
    raise exception 'Accounting permission required' using errcode = '42501';
  end if;
  if p_kind is null or p_kind not in ('sale', 'purchase')
    or coalesce(length(p_id),0) not between 1 and 160
    or p_created_at is null or p_paid is null then
    raise exception 'Invalid payment status' using errcode = '22023';
  end if;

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

  insert into public.forage_operation_payment_statuses as saved
    (kind, operation_id, operation_created_at, paid)
    values (p_kind, p_id, p_created_at, p_paid)
  on conflict (kind, operation_id, operation_created_at)
    do update set paid = excluded.paid where saved.paid is distinct from excluded.paid;
  if found then
    insert into public.forage_security_events(actor_id,event,target,details)
      values(auth.uid(),'accounting_payment',p_id,jsonb_build_object('kind',p_kind,'paid',p_paid));
  end if;
end;
$$;

revoke all on function public.save_forage_accounting_payment(text,text,bigint,jsonb),
  public.save_forage_accounting_payment_status(text,text,bigint,boolean)
  from public, anon, authenticated;
grant execute on function public.save_forage_accounting_payment_status(text,text,bigint,boolean)
  to authenticated;

notify pgrst, 'reload schema';
commit;
