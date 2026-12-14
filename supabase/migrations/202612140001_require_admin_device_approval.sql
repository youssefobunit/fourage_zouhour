begin;

-- Device approvals belong to a specific account. Existing trusted devices
-- remain usable, including administrator devices recorded by earlier versions.
create or replace function public.is_admin()
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.profiles p
    join public.trusted_devices d on d.user_id = p.id
    where p.id = auth.uid() and p.role = 'admin' and p.status = 'active'
      and d.device_id = public.current_forage_device_id()
      and d.access_status = 'active'
  );
$$;

create or replace function public.has_forage_device_access()
returns boolean language sql stable security definer set search_path = '' as $$
  select public.is_within_login_schedule(auth.uid()) and exists (
    select 1 from public.trusted_devices d
    where d.user_id = auth.uid()
      and d.device_id = public.current_forage_device_id()
      and d.access_status = 'active'
  );
$$;

-- Keep all validation, locking, rate limits, and audit behavior in the
-- existing request function while removing the administrator bypass.
do $$
declare
  definition text := pg_get_functiondef('public.request_device_access(text,text,text)'::regprocedure);
  bypass constant text := '  if public.is_admin() then return jsonb_build_object(''status'',''approved''); end if;';
begin
  if strpos(definition, bypass) = 0 then
    raise exception 'Unexpected device approval function; migration aborted';
  end if;
  execute replace(definition, bypass, '');
end;
$$;

notify pgrst, 'reload schema';
commit;
