begin;

-- Accountants see only the information needed to pay production teams.
create or replace function public.read_forage_team_payroll()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if public.can_forage_account() is not true then
    raise exception 'Accounting permission required' using errcode = '42501';
  end if;

  return jsonb_build_object(
    'revision', (select revision::text from public.forage_production_revision where singleton),
    'machines', '[]'::jsonb,
    'movements', '[]'::jsonb,
    'teams', coalesce((
      select jsonb_agg(jsonb_build_object('id', t.id, 'name', t.name, 'meter_rate', t.meter_rate) order by t.name)
      from public.forage_production_teams t where not t.archived
    ), '[]'::jsonb),
    'orders', coalesce((
      select jsonb_agg(jsonb_build_object('team_id', o.team_id, 'state', 'completed', 'produced_meters', o.meters))
      from (
        select team_id, sum(coalesce(produced_meters, 0)) as meters
        from public.forage_production_orders where state = 'completed' group by team_id
      ) o
    ), '[]'::jsonb),
    'payments', coalesce((
      select jsonb_agg(jsonb_build_object(
        'team_id', p.team_id, 'amount', p.amount, 'meter_rate', p.meter_rate,
        'meters_paid', p.meters_paid, 'paid_at', p.paid_at
      ) order by p.paid_at desc) from public.forage_team_payments p
    ), '[]'::jsonb)
  );
end;
$$;

-- Retain the existing validation and idempotency, extending payment only to
-- active, device-approved accountants and administrators.
create or replace function public.record_forage_team_payment_at_rate(
  p_id text, p_team text, p_amount numeric, p_rate numeric
) returns void language plpgsql security definer set search_path = '' as $$
declare existing public.forage_team_payments%rowtype;
begin
  if public.can_forage_account() is not true then
    raise exception 'Accounting permission required' using errcode = '42501';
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

revoke all on function public.read_forage_team_payroll() from public, anon, authenticated;
grant execute on function public.read_forage_team_payroll() to authenticated;
notify pgrst, 'reload schema';
commit;
