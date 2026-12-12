begin;

create table if not exists public.forage_phone_photo_requests (
  id uuid primary key default gen_random_uuid(),
  account_id uuid not null references auth.users(id) on delete cascade,
  receiver_session uuid not null,
  receiver_device text not null,
  purpose text not null check (purpose in ('sale', 'purchase', 'product')),
  expires_at timestamptz not null default (now() + interval '3 minutes'),
  photo bytea check (octet_length(photo) between 4 and 122880),
  unique (account_id, receiver_session, receiver_device)
);

create index if not exists forage_phone_photo_expiry_idx
  on public.forage_phone_photo_requests (expires_at);
alter table public.forage_phone_photo_requests enable row level security;
revoke all on public.forage_phone_photo_requests from public, anon, authenticated;

create or replace function public.can_forage_capture_photo(p_purpose text)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce(public.has_forage_app_access(), false)
    and exists (
      select 1 from public.profiles p
      where p.id = auth.uid() and (
        p.role = 'admin'
        or (
          to_jsonb(p.allowed_pages) @> jsonb_build_array(
            case when p_purpose = 'product' then 'products' else 'stock' end
          )
          and to_jsonb(p.writable_pages) @> jsonb_build_array(
            case when p_purpose = 'product' then 'products' else 'stock' end
          )
        )
        or (p_purpose in ('sale', 'purchase') and public.can_correct_forage_drafts())
      )
    );
$$;

create or replace function public.start_forage_phone_photo(p_purpose text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  actor uuid := auth.uid();
  receiver uuid := (auth.jwt()->>'session_id')::uuid;
  device text := public.current_forage_device_id();
  request_id uuid;
begin
  if actor is null or receiver is null or length(device) not between 20 and 128
    or p_purpose is null or p_purpose not in ('sale', 'purchase', 'product')
    or not public.can_forage_capture_photo(p_purpose) then
    raise exception 'Photo capture unavailable' using errcode = '42501';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('forage_phone_photo:' || actor::text, 0));
  delete from public.forage_phone_photo_requests where expires_at <= now();
  delete from public.forage_phone_photo_requests
    where account_id = actor and receiver_session = receiver and receiver_device = device;
  if (select count(*) from public.forage_phone_photo_requests where account_id = actor) >= 6 then
    raise exception 'Too many pending photo requests' using errcode = '54000';
  end if;

  insert into public.forage_phone_photo_requests (account_id, receiver_session, receiver_device, purpose)
    values (actor, receiver, device, p_purpose) returning id into request_id;
  return request_id;
end;
$$;

-- With no image this checks the QR before opening the camera. With an image
-- the same checks and the write run together under a row lock.
create or replace function public.send_forage_phone_photo(p_id uuid, p_photo text)
returns text language plpgsql security definer set search_path = '' as $$
declare
  sender uuid := (auth.jwt()->>'session_id')::uuid;
  device text := public.current_forage_device_id();
  request public.forage_phone_photo_requests%rowtype;
  bytes bytea;
begin
  if auth.uid() is null or sender is null or length(device) not between 20 and 128 then
    return null;
  end if;
  select * into request from public.forage_phone_photo_requests
    where id = p_id and account_id = auth.uid() and receiver_session <> sender
      and receiver_device <> device and expires_at > now()
    for update;
  if not found or not public.can_forage_capture_photo(request.purpose) then
    return null;
  end if;
  if p_photo is null then
    return case when request.photo is null then request.purpose end;
  end if;
  if length(p_photo) not between 8 and 163840 then
    raise exception 'Invalid photo size' using errcode = '22023';
  end if;
  bytes := decode(p_photo, 'base64');
  if octet_length(bytes) not between 4 and 122880
    or substring(bytes from 1 for 3) <> decode('ffd8ff', 'hex') then
    raise exception 'Invalid JPEG photo' using errcode = '22023';
  end if;
  if request.photo is not null then
    return case when request.photo = bytes then request.purpose end;
  end if;
  update public.forage_phone_photo_requests set photo = bytes where id = p_id;
  return request.purpose;
end;
$$;

create or replace function public.read_forage_phone_photo(p_id uuid, p_close boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  receiver uuid := (auth.jwt()->>'session_id')::uuid;
  device text := public.current_forage_device_id();
  request public.forage_phone_photo_requests%rowtype;
begin
  if p_close then
    delete from public.forage_phone_photo_requests
      where id = p_id and account_id = auth.uid() and receiver_session = receiver
        and receiver_device = device;
    return null;
  end if;
  select * into request from public.forage_phone_photo_requests
    where id = p_id and account_id = auth.uid() and receiver_session = receiver
      and receiver_device = device and expires_at > now();
  if not found or not public.can_forage_capture_photo(request.purpose) then
    return jsonb_build_object('status', 'unavailable');
  end if;
  if request.photo is null then return jsonb_build_object('status', 'waiting'); end if;
  return jsonb_build_object('status', 'ready', 'photo', replace(encode(request.photo, 'base64'), chr(10), ''));
end;
$$;

revoke all on function public.can_forage_capture_photo(text),
  public.start_forage_phone_photo(text), public.send_forage_phone_photo(uuid,text),
  public.read_forage_phone_photo(uuid,boolean) from public, anon, authenticated;
grant execute on function public.start_forage_phone_photo(text),
  public.send_forage_phone_photo(uuid,text), public.read_forage_phone_photo(uuid,boolean) to authenticated;

notify pgrst, 'reload schema';
commit;
