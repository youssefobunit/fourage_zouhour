begin;

alter table public.forage_production_teams
  add column archived boolean not null default false;

drop index if exists public.forage_production_teams_name;
create unique index forage_production_teams_name
  on public.forage_production_teams(lower(name)) where not archived;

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
  if exists (select 1 from public.forage_order_machines where team_id = p_id) then
    raise exception 'Team is assigned to a machine' using errcode = '23503';
  end if;
  update public.forage_production_teams set archived = true where id = p_id;
end;
$$;

-- Serialize assignment against archiving so another device cannot attach a
-- machine to a team while it is being archived.
create or replace function public.validate_forage_machine_team()
returns trigger language plpgsql security definer set search_path = '' as $$
declare is_archived boolean;
begin
  select archived into is_archived from public.forage_production_teams
    where id = new.team_id for key share;
  if is_archived is distinct from false then
    raise exception 'Production team unavailable' using errcode = '23503';
  end if;
  return new;
end;
$$;

create trigger validate_forage_machine_team
  before insert or update of team_id on public.forage_order_machines
  for each row execute function public.validate_forage_machine_team();

-- Preserve the rest of the production response and its existing permissions.
do $$
declare
  definition text := pg_get_functiondef('public.read_forage_production(uuid,uuid)'::regprocedure);
  old_clause constant text := 'from public.forage_production_teams t where administrator';
begin
  if strpos(definition, old_clause) = 0 then
    raise exception 'Unexpected production reader; migration aborted';
  end if;
  execute replace(definition, old_clause, old_clause || ' and not t.archived');
end;
$$;

revoke all on function public.archive_forage_production_team(text), public.validate_forage_machine_team()
  from public, anon, authenticated;
grant execute on function public.archive_forage_production_team(text) to authenticated;
notify pgrst, 'reload schema';
commit;
