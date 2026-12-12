begin;

alter table public.forage_stock_consumptions
  add column if not exists operation_date date
    check (operation_date between date '1900-01-01' and date '2100-12-31');

do $$
declare
  definition text;
  original text;
  splice text[];
begin
  definition := pg_get_functiondef('public.validate_workshop_snapshot()'::regprocedure);
  if strpos(definition, 'Invalid operation date') = 0 then
  -- Add the date to the allowlist only. Legacy rows may omit it.
  foreach splice slice 1 in array array[
    array[$old$when 'sales' then 'id,product_id,depot_id,client_id,pieces,quantity,unit,images,transport_charge,created_at,draft'$old$,
      $new$when 'sales' then 'id,product_id,depot_id,client_id,pieces,quantity,unit,images,transport_charge,created_at,draft,operation_date'$new$],
    array[$old$when 'stock_additions' then 'id,product_id,depot_id,pieces,receipt_number,supplier_id,return_purchase_id,quantity,unit,images,transport_charge,created_at,draft'$old$,
      $new$when 'stock_additions' then 'id,product_id,depot_id,pieces,receipt_number,supplier_id,return_purchase_id,quantity,unit,images,transport_charge,created_at,draft,operation_date'$new$]
  ] loop
    -- The sales line also occurs in the required list.
    if strpos(definition, splice[1]) = 0 then raise exception 'Transaction date allowlist is missing'; end if;
    definition := overlay(definition placing splice[2] from strpos(definition, splice[1]) for length(splice[1]));
  end loop;
  original := definition;
  definition := replace(definition, $old$        if k='families' or field.value='null'::jsonb then continue; end if;$old$,
    $new$        if k='families' or field.value='null'::jsonb then continue; end if;
        if k = 'operation_date' and (jsonb_typeof(field.value) <> 'string'
          or row_new->>k !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
          or (row_new->>k)::date not between date '1900-01-01' and date '2100-12-31') then
          raise exception 'Invalid operation date' using errcode = '22023';
        end if;$new$);
  if definition = original then raise exception 'Transaction date validator is missing'; end if;
  execute definition;
  end if;

  definition := pg_get_functiondef('public.get_forage_workshop_catalog(boolean,boolean)'::regprocedure);
  if strpos(definition, $old$entry.value - 'operation_date'$old$) = 0 then
  if strpos(definition, 'return result;') = 0 then raise exception 'Legacy workshop projection is missing'; end if;
  execute replace(definition, 'return result;',
    $new$foreach transaction_table in array array['stock_additions', 'sales'] loop
    select coalesce(jsonb_agg(entry.value - 'operation_date' order by entry.position), '[]'::jsonb)
    into redacted_rows
    from jsonb_array_elements(result->transaction_table) with ordinality as entry(value, position);
    result := jsonb_set(result, array[transaction_table], redacted_rows);
  end loop;
  return result;$new$);
  end if;

  definition := pg_get_functiondef('public.read_forage_sync(uuid,uuid)'::regprocedure);
  if strpos(definition, $old$'operation_date'$old$) = 0 then
  if strpos(definition, $old$(to_jsonb(c) - 'beneficiary')$old$) = 0 then
    raise exception 'Legacy consumption projection is missing';
  end if;
  execute replace(definition, $old$(to_jsonb(c) - 'beneficiary')$old$,
    $new$(to_jsonb(c) - array['beneficiary', 'operation_date'])$new$);
  end if;
  definition := pg_get_functiondef('public.forage_sync_with_consumption_beneficiaries(jsonb)'::regprocedure);
  if strpos(definition, $old$'operation_date'$old$) = 0 then
  if strpos(definition, $old$end) || '{"images":"[]"}'$old$) = 0 then
    raise exception 'Consumption beneficiary projection is missing';
  end if;
  execute replace(definition, $old$end) || '{"images":"[]"}'$old$,
    $new$end) - 'operation_date' || '{"images":"[]"}'$new$);
  end if;

  -- Retain the existing locks, authorization and idempotency checks.
  definition := pg_get_functiondef('public.record_forage_stock_consumption(text,text,text,text,integer,jsonb,text)'::regprocedure);
  foreach splice slice 1 in array array[
    array['p_beneficiary text)', 'p_beneficiary text, p_operation_date date)'],
    array['  if p_id is null', $new$  if p_operation_date is null then
    raise exception 'Operation date required' using errcode = '22023';
  end if;
  if p_id is null$new$],
    array['       or receipt.pieces is distinct', $new$       or receipt.operation_date is distinct from p_operation_date
       or receipt.pieces is distinct$new$],
    array['actor_id, actor_name, pieces, unit, created_at, photo_count, images',
      'actor_id, actor_name, pieces, unit, created_at, operation_date, photo_count, images'],
    array['jsonb_array_length(p_photos), p_photos::text',
      'p_operation_date, jsonb_array_length(p_photos), p_photos::text'],
    array[$old$      'beneficiary', receipt.beneficiary,$old$,
      $new$      'beneficiary', receipt.beneficiary,
      'operation_date', receipt.operation_date,$new$]
  ] loop
    if strpos(definition, splice[1]) = 0 then raise exception 'Dated consumption recorder cannot be installed'; end if;
    definition := replace(definition, splice[1], splice[2]);
  end loop;
  execute definition;

  definition := pg_get_functiondef('public.edit_forage_validation_draft(text,text,text,jsonb,integer[],text[])'::regprocedure);
  if strpos(definition, 'edit_forage_validation_draft_with_dates') = 0 then
  original := definition;
  definition := replace(definition,
    $old$'quantity','unit','transport_charge']$old$,
    $new$'quantity','unit','transport_charge','operation_date']$new$);
  definition := replace(definition,
    $old$'transport_charge','receipt_number']$old$,
    $new$'transport_charge','receipt_number','operation_date']$new$);
  if definition = original then raise exception 'Validation date allowlist is missing'; end if;
  execute replace(definition, 'public.edit_forage_validation_draft(',
    'public.edit_forage_validation_draft_with_dates(');
  end if;
  definition := pg_get_functiondef('public.get_forage_validation_draft(text,text)'::regprocedure);
  if strpos(definition, 'get_forage_validation_draft_with_dates') = 0 then
    execute replace(definition, 'public.get_forage_validation_draft(',
      'public.get_forage_validation_draft_with_dates(');
  end if;
end;
$$;

create or replace function public.keep_forage_operation_dates()
returns trigger language plpgsql set search_path = '' as $$
declare
  transaction_table text;
begin
  foreach transaction_table in array array['stock_additions', 'sales'] loop
    if jsonb_typeof(new.snapshot->transaction_table) = 'array'
       and new.snapshot->transaction_table is distinct from old.snapshot->transaction_table then
      new.snapshot := jsonb_set(new.snapshot, array[transaction_table], (
        select coalesce(jsonb_agg(
          case when jsonb_typeof(incoming.value) = 'object'
            and incoming.value->>'operation_date' is null and prior.value->>'operation_date' is not null
          then incoming.value || jsonb_build_object('operation_date', prior.value->'operation_date')
          else incoming.value end order by incoming.position
        ), '[]'::jsonb)
        from jsonb_array_elements(new.snapshot->transaction_table) with ordinality incoming(value, position)
        left join jsonb_array_elements(old.snapshot->transaction_table) prior(value)
          on prior.value->>'id' = incoming.value->>'id'
      ));
    end if;
  end loop;
  return new;
end;
$$;

drop trigger if exists keep_forage_operation_dates on public.workshop_snapshots;
create trigger keep_forage_operation_dates before update on public.workshop_snapshots
  for each row execute function public.keep_forage_operation_dates();

create or replace function public.forage_sync_with_operation_dates(p_result jsonb)
returns jsonb language plpgsql stable set search_path = '' as $$
declare
  workshop jsonb;
  transaction_table text;
begin
  if not coalesce(p_result ? 'snapshot', false) then return p_result; end if;
  select snapshot into workshop from public.workshop_snapshots where id = 'main';
  foreach transaction_table in array array['stock_additions', 'sales'] loop
    p_result := jsonb_set(p_result, array['snapshot', transaction_table], (
      select coalesce(jsonb_agg(
        case when prior.value->>'operation_date' is not null
          then incoming.value || jsonb_build_object('operation_date', prior.value->'operation_date')
          else incoming.value end order by incoming.position
      ), '[]'::jsonb)
      from jsonb_array_elements(p_result#>array['snapshot', transaction_table]) with ordinality incoming(value, position)
      left join jsonb_array_elements(workshop->transaction_table) prior(value)
        on prior.value->>'id' = incoming.value->>'id'
    ));
  end loop;
  return jsonb_set(p_result, '{snapshot,stock_consumptions}', (
    select coalesce(jsonb_agg(
      case when c.operation_date is not null then incoming.value || jsonb_build_object('operation_date', c.operation_date)
        else incoming.value end order by incoming.position
    ), '[]'::jsonb)
    from jsonb_array_elements(p_result#>'{snapshot,stock_consumptions}') with ordinality incoming(value, position)
    left join public.forage_stock_consumptions c on c.id = incoming.value->>'id'
  ));
end;
$$;

create or replace function public.read_forage_sync(
  p_account uuid, p_known_revision uuid, p_include_depot_notes boolean,
  p_include_consumption_beneficiaries boolean, p_include_depot_types boolean,
  p_include_operation_dates boolean
) returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  result jsonb := public.read_forage_sync(p_account, p_known_revision,
    p_include_depot_notes, p_include_consumption_beneficiaries, p_include_depot_types);
begin
  if p_include_operation_dates then return public.forage_sync_with_operation_dates(result); end if;
  return result;
end;
$$;

create or replace function public.write_forage_sync(
  p_account uuid, p_expected_revision uuid, p_snapshot jsonb, p_include_depot_notes boolean,
  p_include_consumption_beneficiaries boolean, p_include_depot_types boolean,
  p_include_operation_dates boolean
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  result jsonb := public.write_forage_sync(p_account, p_expected_revision, p_snapshot,
    p_include_depot_notes, p_include_consumption_beneficiaries, p_include_depot_types);
begin
  if p_include_operation_dates then return public.forage_sync_with_operation_dates(result); end if;
  return result;
end;
$$;

-- Keep older validation screens compatible while keeping revision hashes identical.
create or replace function public.get_forage_validation_draft(p_table text, p_id text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  return public.get_forage_validation_draft_with_dates(p_table,p_id) #- '{row,operation_date}';
end;
$$;

create or replace function public.edit_forage_validation_draft(
  p_table text, p_id text, p_revision text, p_changes jsonb,
  p_removed_photos integer[], p_added_photos text[]
) returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  return public.edit_forage_validation_draft_with_dates(p_table,p_id,p_revision,p_changes,p_removed_photos,p_added_photos)
    #- '{row,operation_date}';
end;
$$;

revoke all on function public.keep_forage_operation_dates(), public.forage_sync_with_operation_dates(jsonb),
  public.record_forage_stock_consumption(text,text,text,text,integer,jsonb,text,date),
  public.read_forage_sync(uuid,uuid,boolean,boolean,boolean,boolean),
  public.write_forage_sync(uuid,uuid,jsonb,boolean,boolean,boolean,boolean),
  public.get_forage_validation_draft(text,text),
  public.edit_forage_validation_draft(text,text,text,jsonb,integer[],text[]),
  public.get_forage_validation_draft_with_dates(text,text),
  public.edit_forage_validation_draft_with_dates(text,text,text,jsonb,integer[],text[])
  from public, anon, authenticated;
grant execute on function public.record_forage_stock_consumption(text,text,text,text,integer,jsonb,text,date),
  public.read_forage_sync(uuid,uuid,boolean,boolean,boolean,boolean),
  public.write_forage_sync(uuid,uuid,jsonb,boolean,boolean,boolean,boolean),
  public.get_forage_validation_draft(text,text),
  public.edit_forage_validation_draft(text,text,text,jsonb,integer[],text[]),
  public.get_forage_validation_draft_with_dates(text,text),
  public.edit_forage_validation_draft_with_dates(text,text,text,jsonb,integer[],text[])
  to authenticated;

notify pgrst, 'reload schema';
commit;
