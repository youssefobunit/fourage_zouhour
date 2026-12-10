begin;

-- Keep the selected inventory unit in the JSON workshop snapshot. Older
-- clients omit this optional field and continue to use pieces.
do $$
declare
  definition text := pg_get_functiondef(
    'public.validate_workshop_snapshot()'::regprocedure
  );
  previous text;
begin
  if position('stock_unit' in definition) = 0 then
    previous := definition;
    definition := replace(
      definition,
      'parent_product_id,production_input,production_output,catalog_type,note',
      'parent_product_id,production_input,production_output,stock_unit,catalog_type,note'
    );
    if definition = previous then
      definition := replace(
        definition,
        'parent_product_id,production_input,production_output',
        'parent_product_id,production_input,production_output,stock_unit'
      );
    end if;
    if definition = previous then
      raise exception 'Product validator allowlist was not found';
    end if;

    previous := definition;
    definition := replace(
      definition,
      $marker$elsif k = 'catalog_type' then$marker$,
      $insert$elsif k = 'stock_unit' then
            if row_new->>'stock_unit' not in ('piece','meter','centimeter','kilogram','litre','tonne') then
              raise exception 'Invalid product stock unit' using errcode='22023';
            end if;
          elsif k = 'catalog_type' then$insert$
    );
    if definition = previous then
      definition := replace(
        definition,
        $marker$elsif length(row_new->>k)>2000$marker$,
        $insert$elsif k = 'stock_unit' then
            if row_new->>'stock_unit' not in ('piece','meter','centimeter','kilogram','litre','tonne') then
              raise exception 'Invalid product stock unit' using errcode='22023';
            end if;
          elsif length(row_new->>k)>2000$insert$
      );
    end if;
    if definition = previous then
      raise exception 'Product stock unit validator branch was not found';
    end if;
    execute definition;
  end if;
end;
$$;

-- Internal consumption follows the product's selected unit as well.
alter table public.forage_stock_consumptions
  drop constraint if exists forage_stock_consumptions_unit_check;
alter table public.forage_stock_consumptions
  add constraint forage_stock_consumptions_unit_check
  check (unit in ('piece','meter','centimeter','kilogram','litre','tonne'));

do $$
declare
  definition text := pg_get_functiondef(
    'public.record_forage_stock_consumption(text,text,text,text,integer,jsonb)'::regprocedure
  );
  previous text;
begin
  previous := definition;
  definition := replace(
    definition,
    $old$case when product->>'kind' = 'hose' and product->>'hose_unit' = 'meter' then 'meter' else 'piece' end$old$,
    $new$case
        when product->>'catalog_type' = 'other' then coalesce(product->>'stock_unit', 'piece')
        when product->>'kind' = 'hose' and product->>'hose_unit' = 'meter' then 'meter'
        else 'piece'
      end$new$
  );
  if definition = previous then
    raise exception 'Stock consumption unit expression was not found';
  end if;
  execute definition;
end;
$$;

notify pgrst, 'reload schema';
commit;
