begin;

create table if not exists public.forage_device_presence (
  device_id uuid primary key references public.trusted_devices(id) on delete cascade,
  login_nonce text not null,
  last_seen_at timestamptz not null default now()
);
alter table public.forage_device_presence enable row level security;
revoke all on public.forage_device_presence from public, anon, authenticated;

create or replace function public.heartbeat_forage_device()
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  trusted_id uuid;
  nonce text := public.current_forage_login_nonce();
begin
  if auth.uid() is null or public.is_within_login_schedule(auth.uid()) is not true then
    return false;
  end if;
  select d.id into trusted_id from public.trusted_devices d
  where d.user_id = auth.uid() and d.device_id = public.current_forage_device_id()
    and d.access_status = 'active';
  if trusted_id is null then return false; end if;
  if nonce is null or not exists (
    select 1 from public.forage_device_sessions s
    where s.user_id = auth.uid() and s.device_id = public.current_forage_device_id()
      and s.login_nonce = nonce and s.logged_out_at is null
  ) then
    return false;
  end if;
  insert into public.forage_device_presence(device_id, login_nonce, last_seen_at)
    values (trusted_id, nonce, clock_timestamp())
    on conflict (device_id) do update set
      login_nonce = excluded.login_nonce, last_seen_at = excluded.last_seen_at;
  return true;
end;
$$;

create or replace function public.list_forage_device_presence()
returns table(device_id uuid, user_id uuid, online boolean)
language sql stable security definer set search_path = '' as $$
  select d.id, d.user_id,
    d.access_status = 'active' and coalesce(p.last_seen_at > now() - interval '2 minutes', false)
    and exists (select 1 from public.forage_device_sessions s
      where s.user_id = d.user_id and s.device_id = d.device_id
        and s.login_nonce = p.login_nonce and s.logged_out_at is null)
  from public.trusted_devices d
  left join public.forage_device_presence p on p.device_id = d.id
  where public.is_admin() and public.has_forage_device_access();
$$;

revoke all on function public.heartbeat_forage_device(), public.list_forage_device_presence()
  from public, anon, authenticated;
grant execute on function public.heartbeat_forage_device(), public.list_forage_device_presence()
  to authenticated;
notify pgrst, 'reload schema';
commit;
