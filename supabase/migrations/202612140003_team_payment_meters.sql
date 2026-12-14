begin;

-- The old payment records contain no rate, so their paid metres cannot be
-- recovered accurately. Refuse automatic conversion if any exist.
lock table public.forage_team_payments in share row exclusive mode;
do $$
begin
  if exists (select 1 from public.forage_team_payments) then
    raise exception 'Existing team payments require reconciliation before the new metre ledger';
  end if;
end;
$$;

alter table public.forage_team_payments
  add column meter_rate numeric(10,2) not null check (meter_rate > 0),
  add column meters_paid numeric not null check (meters_paid > 0),
  add column paid_by uuid references auth.users(id) on delete set null;

create or replace function public.record_forage_team_payment_at_rate(
  p_id text, p_team text, p_amount numeric, p_rate numeric
) returns void language plpgsql security definer set search_path = '' as $$
declare existing public.forage_team_payments%rowtype;
begin
  if auth.uid() is null or public.has_forage_app_access() is not true
      or public.is_admin() is not true then
    raise exception 'Administrator required' using errcode = '42501';
  end if;
  if coalesce(p_id,'') !~ '^[0-9a-f]{32}$'
      or coalesce(p_amount,0) not between 0.01 and 100000000
      or coalesce(p_rate,0) not between 0.01 and 100000
      or p_amount <> round(p_amount,2) or p_rate <> round(p_rate,2) then
    raise exception 'Invalid payment or rate' using errcode = '22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(p_id, 0));
  select * into existing from public.forage_team_payments where id = p_id;
  if found then
    if existing.team_id is distinct from p_team or existing.amount <> p_amount
        or existing.meter_rate <> p_rate then
      raise exception 'Payment identifier already used' using errcode = '23505';
    end if;
    return;
  end if;
  if not exists (select 1 from public.forage_production_teams where id = p_team) then
    raise exception 'Team does not exist' using errcode = '22023';
  end if;
  insert into public.forage_team_payments(id, team_id, amount, meter_rate, meters_paid, paid_by)
    values(p_id, p_team, p_amount, p_rate, p_amount / p_rate, auth.uid());
end;
$$;

-- Older clients cannot provide the rate needed for the metre ledger.
create or replace function public.record_forage_team_payment(p_id text, p_team text, p_amount numeric)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if public.has_forage_app_access() is not true or public.is_admin() is not true then
    raise exception 'Administrator required' using errcode = '42501';
  end if;
  raise exception 'Update the application to record a team payment' using errcode = '0A000';
end;
$$;

revoke all on function public.record_forage_team_payment_at_rate(text,text,numeric,numeric)
  from public, anon, authenticated;
grant execute on function public.record_forage_team_payment_at_rate(text,text,numeric,numeric)
  to authenticated;
notify pgrst, 'reload schema';
commit;
