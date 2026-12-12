begin;

alter table public.forage_phone_photo_requests
  add column if not exists photo_limit integer not null default 1 check (photo_limit between 1 and 10),
  add column if not exists photo_batch bytea[] check (cardinality(photo_batch) between 1 and photo_limit and photo is null);

create or replace function public.start_forage_phone_photo_batch(p_purpose text, p_limit integer)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  request_id uuid;
begin
  if p_purpose is null or p_purpose not in ('sale', 'purchase')
    or p_limit is null or p_limit not between 2 and 10 then
    raise exception 'Invalid photo limit' using errcode = '22023';
  end if;
  request_id := public.start_forage_phone_photo(p_purpose);
  update public.forage_phone_photo_requests
    set photo_limit = p_limit, expires_at = now() + interval '10 minutes'
    where id = request_id;
  return request_id;
end;
$$;

-- A null photo list checks the request and returns its capacity.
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
  details := jsonb_build_object('purpose', request.purpose, 'limit', request.photo_limit);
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

create or replace function public.read_forage_phone_photo_batch(p_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  receiver uuid := (auth.jwt()->>'session_id')::uuid;
  device text := public.current_forage_device_id();
  request public.forage_phone_photo_requests%rowtype;
  images jsonb;
begin
  select * into request from public.forage_phone_photo_requests
    where id = p_id and account_id = auth.uid() and receiver_session = receiver
      and receiver_device = device and expires_at > now();
  if not found or not public.can_forage_capture_photo(request.purpose) then
    return jsonb_build_object('status', 'unavailable');
  end if;
  if request.photo is null and request.photo_batch is null then
    return jsonb_build_object('status', 'waiting');
  end if;
  select jsonb_agg(replace(encode(p.bytes, 'base64'), chr(10), '') order by p.position)
    into images
    from unnest(coalesce(request.photo_batch, array[request.photo]))
      with ordinality as p(bytes, position);
  return jsonb_build_object('status', 'ready', 'photos', images);
end;
$$;

revoke all on function public.start_forage_phone_photo_batch(text,integer),
  public.send_forage_phone_photo_batch(uuid,text[]), public.read_forage_phone_photo_batch(uuid)
  from public, anon, authenticated;
grant execute on function public.start_forage_phone_photo_batch(text,integer),
  public.send_forage_phone_photo_batch(uuid,text[]), public.read_forage_phone_photo_batch(uuid)
  to authenticated;
notify pgrst, 'reload schema';
commit;
