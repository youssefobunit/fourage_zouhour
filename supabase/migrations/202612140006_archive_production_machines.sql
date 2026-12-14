begin;

alter table public.forage_order_machines
  add column archived boolean not null default false;

create or replace function public.archive_forage_order_machine(p_id text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  machine public.forage_order_machines%rowtype;
  workshop jsonb;
begin
  if auth.uid() is null or public.has_forage_app_access() is not true
      or public.is_admin() is not true or public.can_forage_maintain() is not true then
    raise exception 'Developer access required' using errcode = '42501';
  end if;
  -- Production order creation and snapshot updates use the same lock.
  perform pg_advisory_xact_lock(710170002);
  select * into machine from public.forage_order_machines where id = p_id for update;
  if not found or machine.archived then return; end if;
  if exists (select 1 from public.forage_production_orders
      where machine_id = p_id and state in ('pending', 'accepted', 'picked_up')) then
    raise exception 'Machine has an open production order' using errcode = '23503';
  end if;
  if machine.legacy_machine_id is not null then
    select snapshot into workshop from public.workshop_snapshots where id = 'main';
    if exists (select 1 from jsonb_array_elements(workshop->'operations') operation
      where operation->>'machine_id' = machine.legacy_machine_id
        and (operation->>'finished_at' is null or operation->>'completion_draft' = '1')) then
      raise exception 'Machine has an open legacy operation' using errcode = '23503';
    end if;
  end if;
  update public.forage_order_machines set archived = true where id = p_id;
end;
$$;

-- Reject orders created by old clients that still display an archived machine.
create or replace function public.validate_forage_order_machine_active()
returns trigger language plpgsql security definer set search_path = '' as $$
declare machine_archived boolean;
begin
  select archived into machine_archived from public.forage_order_machines
    where id = new.machine_id for key share;
  if machine_archived is distinct from false then
    raise exception 'Production machine unavailable' using errcode = '23503';
  end if;
  return new;
end;
$$;
create trigger validate_forage_order_machine_active
  before insert or update of machine_id on public.forage_production_orders
  for each row execute function public.validate_forage_order_machine_active();

-- Archived machines do not keep a team assigned, but their order history stays.
create or replace function public.archive_forage_production_team(p_id text)
returns void language plpgsql security definer set search_path = '' as $$
declare team public.forage_production_teams%rowtype;
begin
  if auth.uid() is null or public.has_forage_app_access() is not true
      or public.is_admin() is not true or public.can_forage_maintain() is not true then
    raise exception 'Developer access required' using errcode = '42501';
  end if;
  select * into team from public.forage_production_teams where id = p_id for update;
  if not found or team.archived then return; end if;
  if exists (select 1 from public.forage_order_machines where team_id = p_id and not archived) then
    raise exception 'Team is assigned to a machine' using errcode = '23503';
  end if;
  update public.forage_production_teams set archived = true where id = p_id;
end;
$$;

revoke all on function public.archive_forage_order_machine(text), public.validate_forage_order_machine_active()
  from public, anon, authenticated;
grant execute on function public.archive_forage_order_machine(text) to authenticated;
notify pgrst, 'reload schema';
commit;
