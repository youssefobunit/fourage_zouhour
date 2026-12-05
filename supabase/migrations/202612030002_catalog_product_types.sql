begin;

do $$
declare
  definition text := pg_get_functiondef('public.validate_workshop_snapshot()'::regprocedure);
  previous text;
begin
  if position('catalog_type' in definition) = 0 then
    previous := definition;
    definition := replace(definition,
      $old$parent_product_id,production_input,production_output'$old$,
      $new$parent_product_id,production_input,production_output,catalog_type,note'$new$);
    if definition = previous then raise exception 'Product metadata validator is missing'; end if;

    previous := definition;
    definition := replace(definition,
      $old$elsif length(row_new->>k)>2000 or (row_new->>k) ~ '[<>[:cntrl:]]' then$old$,
      $new$elsif k = 'catalog_type' then
            if (row_new->>k) not in ('sheet','perforatedSheet','trsTube','pvcTube','drillBit','other') then
              raise exception 'Invalid catalogue product type' using errcode='22023';
            end if;
          elsif k = 'note' then
            if char_length(row_new->>k) > 1000
              or translate(row_new->>k, chr(10) || chr(13) || chr(9), '') ~ '[[:cntrl:]]' then
              raise exception 'Invalid product note' using errcode='22023';
            end if;
          elsif length(row_new->>k)>2000 or (row_new->>k) ~ '[<>[:cntrl:]]' then$new$);
    if definition = previous then raise exception 'Product note validator is missing'; end if;
    execute definition;
  end if;

  definition := pg_get_functiondef('public.keep_forage_catalog_metadata()'::regprocedure);
  if position('catalog_type' in definition) = 0 then
    previous := definition;
    definition := replace(definition,
      $old$prior.value ? 'production_input' or prior.value ? 'production_output' then$old$,
      $new$prior.value ?| array['production_input','production_output','catalog_type','note'] then$new$);
    definition := replace(definition,
      $old$'production_output', prior.value->'production_output'$old$,
      $new$'production_output', prior.value->'production_output',
          'catalog_type', prior.value->'catalog_type',
          'note', prior.value->'note'$new$);
    if definition = previous or position('prior.value->''catalog_type''' in definition) = 0 then
      raise exception 'Catalogue metadata compatibility trigger is missing';
    end if;
    execute definition;
  end if;
end;
$$;

-- Legacy SQLite clients can only insert the product columns they know about.
create or replace function public.get_forage_workshop(
  p_include_families boolean,
  p_include_catalog_families boolean,
  p_include_production_roles boolean,
  p_include_catalog_types boolean
) returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  result jsonb := public.get_forage_workshop_catalog(p_include_families, p_include_catalog_families);
  products jsonb;
begin
  if result is null then return null; end if;
  if coalesce(p_include_production_roles, false) and coalesce(p_include_catalog_types, false) then
    return result;
  end if;
  select coalesce(jsonb_agg(
    (case when coalesce(p_include_catalog_types, false) then value
      else value - array['catalog_type','note'] end)
    - (case when coalesce(p_include_production_roles, false) then array[]::text[]
      else array['production_input','production_output'] end)
    || (case when not coalesce(p_include_production_roles, false) and value->>'material_type' = 'trs'
      then '{"material_type":"steel"}'::jsonb else '{}'::jsonb end)
    order by position
  ), '[]'::jsonb) into products
  from jsonb_array_elements(result->'products') with ordinality as entries(value, position);
  return jsonb_set(result, '{products}', products);
end;
$$;

create or replace function public.get_forage_workshop(
  p_include_families boolean,
  p_include_catalog_families boolean,
  p_include_production_roles boolean
) returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  return public.get_forage_workshop(
    p_include_families, p_include_catalog_families, p_include_production_roles, false
  );
end;
$$;

revoke all on function public.get_forage_workshop(boolean, boolean, boolean, boolean)
  from public, anon, authenticated;
grant execute on function public.get_forage_workshop(boolean, boolean, boolean, boolean)
  to authenticated;

notify pgrst, 'reload schema';
commit;
