begin;

alter table public.forage_phone_photo_requests
  add column if not exists receipt_scan boolean not null default false;

alter table public.forage_phone_photo_requests
  drop constraint if exists forage_phone_photo_requests_photo_check;
alter table public.forage_phone_photo_requests
  add constraint forage_phone_photo_requests_photo_check
    check (photo is null or octet_length(photo) between 4 and 2097152);

create or replace function public.start_forage_receipt_photo()
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  request_id uuid;
begin
  request_id := public.start_forage_phone_photo('purchase');
  update public.forage_phone_photo_requests
    set receipt_scan = true, expires_at = now() + interval '10 minutes'
    where id = request_id;
  return request_id;
end;
$$;

create or replace function public.send_forage_phone_photo(p_id uuid, p_photo text)
returns text language plpgsql security definer set search_path = '' as $$
declare
  sender uuid := (auth.jwt()->>'session_id')::uuid;
  device text := public.current_forage_device_id();
  request public.forage_phone_photo_requests%rowtype;
  bytes bytea;
  max_bytes integer;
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
  max_bytes := case when request.receipt_scan then 2097152 else 122880 end;
  if p_photo is null then return case when request.photo is null then request.purpose end; end if;
  if length(p_photo) not between 8 and ceil(max_bytes * 4.0 / 3.0)::integer + 4 then
    raise exception 'Invalid photo size' using errcode = '22023';
  end if;
  bytes := decode(p_photo, 'base64');
  if octet_length(bytes) not between 4 and max_bytes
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

create or replace function public.send_forage_phone_photo_batch(p_id uuid, p_photos text[])
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  sender uuid := (auth.jwt()->>'session_id')::uuid;
  device text := public.current_forage_device_id();
  request public.forage_phone_photo_requests%rowtype;
  encoded text;
  photo_bytes bytea;
  batch bytea[] := array[]::bytea[];
  details jsonb;
begin
  if auth.uid() is null or sender is null or length(device) not between 20 and 128 then
    return null;
  end if;
  select * into request from public.forage_phone_photo_requests
    where id = p_id and account_id = auth.uid() and receiver_session <> sender
      and receiver_device <> device and expires_at > now() for update;
  if not found or not public.can_forage_capture_photo(request.purpose) then return null; end if;
  details := jsonb_build_object(
    'purpose', request.purpose, 'limit', request.photo_limit,
    'receipt_scan', request.receipt_scan
  );
  if p_photos is null then
    return case when request.photo is null and request.photo_batch is null then details end;
  end if;
  if request.photo_limit = 1 or request.photo is not null then return null; end if;
  if cardinality(p_photos) not between 1 and request.photo_limit then
    raise exception 'Invalid photo count' using errcode = '22023';
  end if;
  foreach encoded in array p_photos loop
    if encoded is null or length(encoded) not between 8 and 163840 then
      raise exception 'Invalid photo size' using errcode = '22023';
    end if;
    photo_bytes := decode(encoded, 'base64');
    if octet_length(photo_bytes) not between 4 and 122880
      or substring(photo_bytes from 1 for 3) <> decode('ffd8ff', 'hex') then
      raise exception 'Invalid JPEG photo' using errcode = '22023';
    end if;
    batch := array_append(batch, photo_bytes);
  end loop;
  if request.photo_batch is not null then
    return case when request.photo_batch = batch then details end;
  end if;
  update public.forage_phone_photo_requests set photo_batch = batch where id = p_id;
  return details;
end;
$$;

revoke all on function public.start_forage_receipt_photo(),
  public.send_forage_phone_photo(uuid,text),
  public.send_forage_phone_photo_batch(uuid,text[])
  from public, anon, authenticated;
grant execute on function public.start_forage_receipt_photo(),
  public.send_forage_phone_photo(uuid,text),
  public.send_forage_phone_photo_batch(uuid,text[])
  to authenticated;

notify pgrst, 'reload schema';
commit;
