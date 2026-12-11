-- Controlled maintenance access for the designated FORAGE administrator.
-- The flag is intentionally not writable by the mobile application.
begin;

alter table public.profiles
  add column if not exists developer_access boolean not null default false;

alter table public.profiles
  drop constraint if exists profiles_developer_access_requires_admin;
alter table public.profiles
  add constraint profiles_developer_access_requires_admin
  check (not developer_access or (role = 'admin' and status = 'active'));

create or replace function public.can_forage_maintain()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.is_forage_owner() or exists (
    select 1
    from public.profiles
    where id = auth.uid()
      and developer_access
      and role = 'admin'
      and status = 'active'
  );
$$;
revoke all on function public.can_forage_maintain() from public, anon, authenticated;
grant execute on function public.can_forage_maintain() to authenticated;

create or replace function public.audit_forage_change()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into public.forage_security_events(actor_id,event,target,details)
    values(auth.uid(),tg_table_name || ':' || lower(tg_op),new.id::text,
      case when tg_table_name='profiles' then jsonb_build_object(
             'role',to_jsonb(new)->>'role',
             'status',to_jsonb(new)->>'status',
             'developer_access',coalesce((to_jsonb(new)->>'developer_access')::boolean,false)
           )
           when tg_table_name='trusted_devices' then jsonb_build_object(
             'status',to_jsonb(new)->>'access_status'
           )
           else '{}'::jsonb
      end);
  return new;
end;
$$;
revoke all on function public.audit_forage_change() from public, anon, authenticated;

create or replace function public.guard_forage_owner_maintenance()
returns trigger language plpgsql security definer set search_path='' as $$
declare t text; old_row jsonb;
begin
  if not public.is_admin() or public.can_forage_maintain() then return new; end if;
  foreach t in array array['products','categories','machines','operations','stock_additions','suppliers','clients','sales','competitors','transaction_payments','stock_transfers','sale_returns','operator_payments','depots'] loop
    for old_row in select value from jsonb_array_elements(coalesce(old.snapshot->t,'[]'::jsonb)) loop
      if not exists (
        select 1 from jsonb_array_elements(coalesce(new.snapshot->t,'[]'::jsonb)) current_row
        where current_row->>'id'=old_row->>'id'
      ) then
        raise exception 'Only the workshop owner or a developer may permanently delete workshop records'
          using errcode='42501';
      end if;
    end loop;
  end loop;
  return new;
end;
$$;
revoke all on function public.guard_forage_owner_maintenance() from public,anon,authenticated;

do $$
declare developer_id uuid;
begin
  select id into developer_id
  from public.profiles
  where lower(email) = 'soussurbainef@gmail.com'
    and role = 'admin'
    and status = 'active';
  if developer_id is null then
    raise exception 'The active administrator soussurbainef@gmail.com was not found';
  end if;

  update public.profiles
  set developer_access = true
  where id = developer_id;
end;
$$;

notify pgrst, 'reload schema';
commit;
