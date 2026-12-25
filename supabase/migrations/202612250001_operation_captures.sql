begin;

create table public.forage_operation_captures (
  id text primary key check (id ~ '^[0-9a-f]{32}$'),
  kind text not null check (kind in ('sale', 'purchase', 'consumption')),
  title text,
  author_id uuid not null,
  author text not null,
  photos jsonb,
  created_at timestamptz not null default now(),
  completed_by uuid,
  completed_attempt text,
  check (
    (completed_by is null and completed_attempt is null and photos is not null)
    or (completed_by is not null and completed_attempt is not null and photos is null)
  )
);

create index forage_operation_captures_pending_idx
  on public.forage_operation_captures (created_at, id) where completed_by is null;
alter table public.forage_operation_captures enable row level security;
revoke all on public.forage_operation_captures from public, anon, authenticated;

create function public.can_submit_forage_operation_capture()
returns boolean language sql stable security definer set search_path = '' as $$
  select public.has_forage_app_access() is true and exists (
    select 1 from public.profiles p
    where p.id = auth.uid() and public.forage_machine_manager_eligible(p) is true
  );
$$;

create function public.can_complete_forage_operation_capture()
returns boolean language sql stable security definer set search_path = '' as $$
  select public.has_forage_app_access() is true and exists (
    select 1 from public.profiles p
    where p.id = auth.uid() and p.status = 'active' and (
      p.role = 'admin' or (
        p.role in ('operator', 'validation') and
        'stock' = any(p.allowed_pages) and 'stock' = any(p.writable_pages)
      )
    )
  );
$$;

create function public.check_forage_operation_capture_photos(p_photos jsonb, p_min integer)
returns void language plpgsql immutable set search_path = '' as $$
declare
  photo jsonb;
  encoded text;
begin
  if jsonb_typeof(p_photos) is distinct from 'array' then
    raise exception 'Invalid photo list' using errcode = '22023';
  end if;
  if jsonb_array_length(p_photos) not between p_min and 10 then
    raise exception 'Invalid photo count' using errcode = '22023';
  end if;
  for photo in select value from jsonb_array_elements(p_photos) loop
    encoded := photo #>> '{}';
    if jsonb_typeof(photo) is distinct from 'string'
      or length(encoded) not between 8 and 163840
      or encoded !~ '^[A-Za-z0-9+/]+={0,2}$'
      or length(encoded) % 4 <> 0
      or octet_length(decode(encoded, 'base64')) not between 4 and 122880 then
      raise exception 'Invalid photo' using errcode = '22023';
    end if;
  end loop;
end;
$$;

create function public.submit_forage_operation_capture(
  p_id text, p_kind text, p_title text, p_photos jsonb
)
returns void language plpgsql security definer set search_path = '' as $$
declare
  caption text := nullif(btrim(p_title), '');
  existing public.forage_operation_captures%rowtype;
begin
  if not public.can_submit_forage_operation_capture() then
    raise exception 'Machine responsibility required' using errcode = '42501';
  end if;
  if p_id is null or p_id !~ '^[0-9a-f]{32}$'
    or p_kind is null or p_kind not in ('sale', 'purchase', 'consumption')
    or char_length(caption) > 120 or caption ~ '[[:cntrl:]]' then
    raise exception 'Invalid operation capture' using errcode = '22023';
  end if;
  perform public.check_forage_operation_capture_photos(p_photos, 1);

  insert into public.forage_operation_captures(id, kind, title, author_id, author, photos)
    select p_id, p_kind, caption, p.id, p.full_name, p_photos
    from public.profiles p where p.id = auth.uid()
    on conflict (id) do nothing;
  if found then return; end if;

  select * into existing from public.forage_operation_captures where id = p_id;
  if existing.author_id is distinct from auth.uid()
    or existing.kind is distinct from p_kind or existing.title is distinct from caption
    or (existing.completed_by is null and existing.photos is distinct from p_photos) then
    raise exception 'Operation capture reference already used' using errcode = '22023';
  end if;
end;
$$;

create function public.list_forage_operation_captures()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.can_complete_forage_operation_capture() then
    raise exception 'Stock write permission required' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', id, 'kind', kind, 'title', title, 'author', author,
      'photo_count', jsonb_array_length(photos)
    ) order by created_at, id)
    from public.forage_operation_captures where completed_by is null
  ), '[]'::jsonb);
end;
$$;

create function public.read_forage_operation_capture_photos(p_id text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.can_complete_forage_operation_capture() then
    raise exception 'Stock write permission required' using errcode = '42501';
  end if;
  return coalesce((
    select photos from public.forage_operation_captures
    where id = p_id and completed_by is null
  ), '[]'::jsonb);
end;
$$;

-- Keep the existing four-photo API for direct consumptions. The capture
-- completion RPC can pass up to ten photos through this private variant.
alter table public.forage_stock_consumptions
  drop constraint forage_stock_consumptions_photo_count_check,
  add constraint forage_stock_consumptions_photo_count_check
    check (photo_count between 1 and 10);

do $$
declare
  definition text := pg_get_functiondef(
    'public.record_forage_stock_consumption(text,text,text,text,integer,jsonb,text,date)'::regprocedure
  );
begin
  if strpos(definition, 'jsonb_array_length(p_photos) not between 1 and 4') = 0 then
    raise exception 'Dated consumption photo limit is missing';
  end if;
  definition := replace(definition, 'public.record_forage_stock_consumption(',
    'public.record_forage_captured_consumption(');
  execute replace(definition, 'jsonb_array_length(p_photos) not between 1 and 4',
    'jsonb_array_length(p_photos) not between 1 and 10');
end;
$$;

-- Older SQLite schemas reject counts above four when importing a snapshot.
do $$
declare
  signature regprocedure;
  definition text;
begin
  foreach signature in array array[
    'public.read_forage_sync(uuid,uuid)'::regprocedure,
    'public.forage_sync_with_consumption_beneficiaries(jsonb)'::regprocedure
  ] loop
    definition := pg_get_functiondef(signature);
    if strpos(definition, $old$|| '{"images":"[]"}'::jsonb$old$) = 0 then
      raise exception 'Consumption sync projection is missing';
    end if;
    execute replace(definition, $old$|| '{"images":"[]"}'::jsonb$old$,
      $new$|| jsonb_build_object('images', '[]', 'photo_count', least(c.photo_count, 4))$new$);
  end loop;
end;
$$;

create function public.forage_sync_with_capture_photo_counts(p_result jsonb)
returns jsonb language sql stable set search_path = '' as $$
  select case when p_result ? 'snapshot' then
    jsonb_set(p_result, '{snapshot,stock_consumptions}', (
      select coalesce(jsonb_agg(
        case when c.id is not null then jsonb_set(entry.value, '{photo_count}', to_jsonb(c.photo_count))
          else entry.value end order by entry.position
      ), '[]'::jsonb)
      from jsonb_array_elements(p_result#>'{snapshot,stock_consumptions}')
        with ordinality entry(value, position)
      left join public.forage_stock_consumptions c
        on c.id = entry.value->>'id' and c.photo_count > 4
    ))
  else p_result end;
$$;

create function public.read_forage_sync(
  p_account uuid, p_known_revision uuid, p_include_depot_notes boolean,
  p_include_consumption_beneficiaries boolean, p_include_depot_types boolean,
  p_include_operation_dates boolean, p_include_capture_photo_counts boolean
) returns jsonb language plpgsql stable security definer set search_path = ''
set statement_timeout = '30s' as $$
declare
  result jsonb := public.read_forage_sync(p_account, p_known_revision, p_include_depot_notes,
    p_include_consumption_beneficiaries, p_include_depot_types, p_include_operation_dates);
begin
  if p_include_capture_photo_counts then
    return public.forage_sync_with_capture_photo_counts(result);
  end if;
  return result;
end;
$$;

create function public.write_forage_sync(
  p_account uuid, p_expected_revision uuid, p_snapshot jsonb, p_include_depot_notes boolean,
  p_include_consumption_beneficiaries boolean, p_include_depot_types boolean,
  p_include_operation_dates boolean, p_include_capture_photo_counts boolean
) returns jsonb language plpgsql security definer set search_path = ''
set statement_timeout = '30s' as $$
declare
  result jsonb := public.write_forage_sync(p_account, p_expected_revision, p_snapshot,
    p_include_depot_notes, p_include_consumption_beneficiaries, p_include_depot_types,
    p_include_operation_dates);
begin
  if p_include_capture_photo_counts then
    return public.forage_sync_with_capture_photo_counts(result);
  end if;
  return result;
end;
$$;

create function public.complete_forage_operation_capture(
  p_id text, p_attempt text, p_lines jsonb
)
returns void language plpgsql security definer set search_path = ''
set statement_timeout = '30s' as $$
declare
  capture public.forage_operation_captures%rowtype;
  workshop jsonb;
  target_table text;
  line jsonb;
  additions jsonb := '[]'::jsonb;
  extra_photos jsonb;
  product jsonb;
  first_line jsonb;
  purchase_id bigint;
  sale_stock bigint;
  used bigint;
  recorded_at bigint := floor(extract(epoch from statement_timestamp()) * 1000)::bigint;
begin
  if not public.can_complete_forage_operation_capture() then
    raise exception 'Stock write permission required' using errcode = '42501';
  end if;
  if p_attempt is null or p_attempt !~ '^[0-9a-f]{32}$'
    or jsonb_typeof(p_lines) is distinct from 'array' then
    raise exception 'Invalid completion request' using errcode = '22023';
  end if;

  -- Use the same lock order as the snapshot writer and stock ledger.
  perform pg_advisory_xact_lock(710170002);
  select * into capture from public.forage_operation_captures where id = p_id for update;
  if capture.completed_by = auth.uid() and capture.completed_attempt = p_attempt then
    return;
  end if;
  if not found or capture.completed_by is not null then
    raise exception 'Operation already completed or missing' using errcode = 'P0002';
  end if;
  if jsonb_array_length(p_lines) not between 1 and
      (case when capture.kind = 'purchase' then 10 else 1 end) then
    raise exception 'Invalid operation line count' using errcode = '22023';
  end if;

  first_line := p_lines->0;
  if capture.kind = 'consumption' then
    perform public.record_forage_captured_consumption(
      capture.id, first_line->>'product_id', first_line->>'depot_id',
      first_line->>'machine_id', (first_line->>'pieces')::integer, capture.photos,
      first_line->>'beneficiary', (first_line->>'operation_date')::date
    );
  else
    select snapshot into workshop from public.workshop_snapshots where id = 'main' for update;
    if workshop is null then
      raise exception 'Workshop must be initialized' using errcode = '22023';
    end if;
    target_table := case when capture.kind = 'purchase' then 'stock_additions' else 'sales' end;
    if capture.kind = 'purchase' then
      -- SQLite also allocates purchase IDs. Leave room for outstanding local drafts.
      select greatest(
        recorded_at * 1000,
        coalesce(max((entry->>'id')::bigint), 0) + 10000
      ) into purchase_id from jsonb_array_elements(workshop->'stock_additions') entry;
    end if;

    for line in select value from jsonb_array_elements(p_lines) loop
      if jsonb_typeof(line) is distinct from 'object'
        or not (line ?& array['product_id','depot_id','pieces','quantity','unit',
                              'transport_charge','operation_date','images'])
        or (line - array['product_id','depot_id','pieces','quantity','unit',
                         'transport_charge','operation_date','images',
                         'receipt_number','supplier_id','client_id']) <> '{}'::jsonb
        or coalesce((line->>'pieces')::integer, 0) <= 0
        or coalesce((line->>'quantity')::numeric, 0) <= 0
        or coalesce(line->>'unit', '') not in
          ('piece','meter','centimeter','kilogram','litre','tonne')
        or coalesce(line->>'transport_charge', '') not in ('client','company','shared','none')
        or line->>'operation_date' is null
        or not exists (
          select 1 from jsonb_array_elements(workshop->'depots') d
          where d->>'id' = line->>'depot_id'
        ) then
        raise exception 'Invalid stock operation' using errcode = '22023';
      end if;
      select entry into product from jsonb_array_elements(workshop->'products') entry
        where entry->>'id' = line->>'product_id';
      if product is null then
        raise exception 'Unknown product' using errcode = '22023';
      end if;
      extra_photos := (line->>'images')::jsonb;
      perform public.check_forage_operation_capture_photos(extra_photos, 0);
      if jsonb_array_length(capture.photos || extra_photos) > 10 then
        raise exception 'At most ten photos are allowed' using errcode = '22023';
      end if;
      line := (line - array['images','supplier_id','receipt_number','client_id']) ||
        jsonb_build_object('draft', 1, 'created_at', recorded_at,
          'images', (capture.photos || extra_photos)::text);

      if capture.kind = 'purchase' then
        if coalesce(first_line->>'receipt_number', '') = ''
          or not exists (select 1 from jsonb_array_elements(workshop->'suppliers') s
                         where s->>'id' = first_line->>'supplier_id')
          or line->>'depot_id' is distinct from first_line->>'depot_id'
          or line->>'operation_date' is distinct from first_line->>'operation_date'
          or line->>'transport_charge' is distinct from first_line->>'transport_charge'
          or (product->>'manufactured' = '1' and (
            product->>'catalog_type' = 'other' or
            coalesce(product->>'production_input',
              case when product->>'kind' = 'standard' then '1' else '0' end) <> '1'
          )) then
          raise exception 'Invalid purchase document' using errcode = '22023';
        end if;
        line := line || jsonb_build_object('id', purchase_id,
          'supplier_id', first_line->>'supplier_id',
          'receipt_number', first_line->>'receipt_number');
        purchase_id := purchase_id + 1;
      else
        if not exists (select 1 from jsonb_array_elements(workshop->'clients') c
                       where c->>'id' = first_line->>'client_id') then
          raise exception 'Unknown client' using errcode = '22023';
        end if;
        select s.pieces into sale_stock from public.forage_snapshot_stock(workshop) s
          where s.product_id = line->>'product_id' and s.depot_id = line->>'depot_id';
        select coalesce(sum(c.pieces), 0) into used from public.forage_stock_consumptions c
          where c.product_id = line->>'product_id' and c.depot_id = line->>'depot_id';
        if (line->>'pieces')::integer > coalesce(sale_stock, 0) - used then
          raise exception 'Insufficient stock' using errcode = '23514';
        end if;
        line := line || jsonb_build_object('id', capture.id, 'client_id', first_line->>'client_id');
      end if;
      additions := additions || jsonb_build_array(line);
    end loop;

    workshop := jsonb_set(workshop, array[target_table], (workshop->target_table) || additions);
    if not public.is_admin() then
      workshop := workshop || '{"operator_payments":[],"transaction_payments":[]}'::jsonb;
    end if;
    perform public.save_forage_workshop(workshop);
  end if;

  update public.forage_operation_captures
    set completed_by = auth.uid(), completed_attempt = p_attempt, photos = null
    where id = capture.id;
end;
$$;

-- The Windows handoff can use the phone camera under the same account.
alter table public.forage_phone_photo_requests
  drop constraint forage_phone_photo_requests_purpose_check,
  add constraint forage_phone_photo_requests_purpose_check
    check (purpose in ('sale', 'purchase', 'product', 'operationCapture'));

create or replace function public.can_forage_capture_photo(p_purpose text)
returns boolean language sql stable security definer set search_path = '' as $$
  select case when p_purpose = 'operationCapture'
    then public.can_submit_forage_operation_capture()
    else coalesce(public.has_forage_app_access(), false)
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
      ) end;
$$;

do $$
declare
  single_definition text := pg_get_functiondef('public.start_forage_phone_photo(text)'::regprocedure);
  batch_definition text := pg_get_functiondef('public.start_forage_phone_photo_batch(text,integer)'::regprocedure);
begin
  if strpos(single_definition, $old$('sale', 'purchase', 'product')$old$) = 0
    or strpos(batch_definition, $old$('sale', 'purchase')$old$) = 0 then
    raise exception 'Phone photo purpose lists are missing';
  end if;
  execute replace(single_definition, $old$('sale', 'purchase', 'product')$old$,
    $new$('sale', 'purchase', 'product', 'operationCapture')$new$);
  execute replace(batch_definition, $old$('sale', 'purchase')$old$,
    $new$('sale', 'purchase', 'operationCapture')$new$);
end;
$$;

revoke all on function public.can_submit_forage_operation_capture(),
  public.can_complete_forage_operation_capture(),
  public.check_forage_operation_capture_photos(jsonb,integer),
  public.record_forage_captured_consumption(text,text,text,text,integer,jsonb,text,date),
  public.submit_forage_operation_capture(text,text,text,jsonb),
  public.list_forage_operation_captures(),
  public.read_forage_operation_capture_photos(text),
  public.complete_forage_operation_capture(text,text,jsonb),
  public.forage_sync_with_capture_photo_counts(jsonb),
  public.read_forage_sync(uuid,uuid,boolean,boolean,boolean,boolean,boolean),
  public.write_forage_sync(uuid,uuid,jsonb,boolean,boolean,boolean,boolean,boolean)
  from public, anon, authenticated;
grant execute on function public.submit_forage_operation_capture(text,text,text,jsonb),
  public.list_forage_operation_captures(),
  public.read_forage_operation_capture_photos(text),
  public.complete_forage_operation_capture(text,text,jsonb),
  public.read_forage_sync(uuid,uuid,boolean,boolean,boolean,boolean,boolean),
  public.write_forage_sync(uuid,uuid,jsonb,boolean,boolean,boolean,boolean,boolean)
  to authenticated;

notify pgrst, 'reload schema';
commit;
