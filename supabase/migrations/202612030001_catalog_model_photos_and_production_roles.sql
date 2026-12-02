begin;

-- Extend the installed validator while preserving its authorization rules.
do $$
declare
  definition text := pg_get_functiondef('public.validate_workshop_snapshot()'::regprocedure);
  previous text;
begin
  if position('production_input' in definition) = 0 then
    previous := definition;
    definition := replace(definition,
      $old$'diameter_calculated_from_dimensions','temporary'$old$,
      $new$'diameter_calculated_from_dimensions','production_input','production_output','temporary'$new$);
    if definition = previous then raise exception 'Production flag validator is missing'; end if;

    previous := definition;
    definition := replace(definition,
      $old$material_type,image,parent_product_id'$old$,
      $new$material_type,image,parent_product_id,production_input,production_output'$new$);
    if definition = previous then raise exception 'Product field validator is missing'; end if;

    previous := definition;
    definition := replace(definition,
      $old$family - array['id','name','product_ids']$old$,
      $new$family - array['id','name','product_ids','image']$new$);
    if definition = previous then raise exception 'Catalog model field validator is missing'; end if;

    previous := definition;
    definition := replace(definition,
      $old$or jsonb_typeof(family->'product_ids') is distinct from 'array' then$old$,
      $new$or jsonb_typeof(family->'product_ids') is distinct from 'array'
            or (family ? 'image' and family->'image' <> 'null'::jsonb and (
              jsonb_typeof(family->'image') is distinct from 'string'
              or octet_length(family->>'image') not between 4 and 163840
              or (family->>'image') !~ '^[A-Za-z0-9+/]*={0,2}$'
            )) then$new$);
    if definition = previous then raise exception 'Catalog model validation is missing'; end if;
    execute definition;
  end if;
end;
$$;

-- Preserve new metadata when an older installation uploads a snapshot.
create or replace function public.keep_forage_catalog_metadata()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  updated_products jsonb;
  updated_categories jsonb := '[]'::jsonb;
  category jsonb;
  prior_models jsonb;
  incoming_models jsonb;
  updated_models jsonb;
begin
  if jsonb_typeof(new.snapshot->'products') = 'array' then
    select coalesce(jsonb_agg(
      case when prior.value ? 'production_input' or prior.value ? 'production_output' then
        jsonb_strip_nulls(jsonb_build_object(
          'production_input', prior.value->'production_input',
          'production_output', prior.value->'production_output'
        )) || incoming.value ||
        case when prior.value->>'material_type' = 'trs'
          and incoming.value->>'material_type' = 'steel'
          and not (incoming.value ? 'production_output')
          then '{"material_type":"trs"}'::jsonb else '{}'::jsonb end
      else incoming.value end order by incoming.position
    ), '[]'::jsonb) into updated_products
    from jsonb_array_elements(new.snapshot->'products') with ordinality as incoming(value, position)
    left join jsonb_array_elements(old.snapshot->'products') as prior(value)
      on prior.value->>'id' = incoming.value->>'id';
    new.snapshot := jsonb_set(new.snapshot, '{products}', updated_products);
  end if;

  if jsonb_typeof(new.snapshot->'categories') is distinct from 'array' then return new; end if;
  for category in select value from jsonb_array_elements(new.snapshot->'categories') loop
    if jsonb_typeof(category->'families') = 'string' then
      select (value->>'families')::jsonb into prior_models
      from jsonb_array_elements(old.snapshot->'categories')
      where value->>'id' = category->>'id';
      incoming_models := (category->>'families')::jsonb;
      if jsonb_typeof(prior_models) = 'array' and jsonb_typeof(incoming_models) = 'array' then
        if auth.uid() is not null and exists (
          select 1 from jsonb_array_elements(prior_models) prior(value)
          where not exists (
            select 1 from jsonb_array_elements(incoming_models) incoming(value)
            where incoming.value->>'id' = prior.value->>'id'
          )
        ) and not (public.is_admin() and (
          public.is_forage_owner() or exists (
            select 1 from public.profiles p where p.id = auth.uid()
              and to_jsonb(p)->>'developer_access' = 'true'
          )
        )) then
          raise exception 'Developer permission required to delete a model' using errcode = '42501';
        end if;

        select coalesce(jsonb_agg(
          case when prior.value ? 'image' and not (incoming.value ? 'image')
            then incoming.value || jsonb_build_object('image', prior.value->'image')
            else incoming.value end order by incoming.position
        ), '[]'::jsonb) into updated_models
        from jsonb_array_elements(incoming_models) with ordinality as incoming(value, position)
        left join jsonb_array_elements(prior_models) as prior(value)
          on prior.value->>'id' = incoming.value->>'id';
        category := category || jsonb_build_object('families', updated_models::text);
      end if;
    end if;
    updated_categories := updated_categories || jsonb_build_array(category);
  end loop;
  new.snapshot := jsonb_set(new.snapshot, '{categories}', updated_categories);
  return new;
end;
$$;
revoke all on function public.keep_forage_catalog_metadata() from public, anon, authenticated;
drop trigger if exists keep_forage_catalog_metadata on public.workshop_snapshots;
create trigger keep_forage_catalog_metadata before update on public.workshop_snapshots
  for each row execute function public.keep_forage_catalog_metadata();

-- Older clients insert cloud rows into SQLite and need the original columns.
do $$ begin
  if to_regprocedure('public.get_forage_workshop_catalog(boolean,boolean)') is null then
    alter function public.get_forage_workshop(boolean, boolean) rename to get_forage_workshop_catalog;
  end if;
end; $$;
revoke all on function public.get_forage_workshop_catalog(boolean, boolean) from public, anon, authenticated;

create or replace function public.get_forage_workshop(
  p_include_families boolean, p_include_catalog_families boolean, p_include_production_roles boolean
) returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  result jsonb := public.get_forage_workshop_catalog(p_include_families, p_include_catalog_families);
  products jsonb;
begin
  if result is null or coalesce(p_include_production_roles, false) then return result; end if;
  select coalesce(jsonb_agg(
    (value - array['production_input','production_output']) ||
      case when value->>'material_type' = 'trs' then '{"material_type":"steel"}'::jsonb else '{}'::jsonb end
    order by position
  ), '[]'::jsonb) into products
  from jsonb_array_elements(result->'products') with ordinality as entries(value, position);
  return jsonb_set(result, '{products}', products);
end;
$$;

create or replace function public.get_forage_workshop(
  p_include_families boolean, p_include_catalog_families boolean
) returns jsonb language sql stable security definer set search_path = '' as $$
  select public.get_forage_workshop(p_include_families, p_include_catalog_families, false);
$$;
revoke all on function public.get_forage_workshop(boolean, boolean, boolean),
  public.get_forage_workshop(boolean, boolean) from public, anon, authenticated;
grant execute on function public.get_forage_workshop(boolean, boolean, boolean),
  public.get_forage_workshop(boolean, boolean) to authenticated;

notify pgrst, 'reload schema';
commit;
