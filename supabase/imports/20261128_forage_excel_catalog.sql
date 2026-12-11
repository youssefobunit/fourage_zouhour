-- Import the four supplied workbooks into the existing FORAGE workshop.
-- Run as the database administrator. Existing inventory and history take priority.
do $forage_catalog$
declare
  source constant jsonb := $workbooks$[
  {
    "family": "Taillant DTH",
    "category": "Tai 4\"1/2 (115)",
    "model": "DHD340",
    "name": "Tai 4\"1/2 DHD340",
    "reference": "DTH-115-DHD340",
    "diameter_mm": 115,
    "quantity": 1,
    "old_category_id": "forage-drilling-dth"
  },
  {
    "family": "Taillant DTH",
    "category": "Tai 6\" (152)",
    "model": "DHD360",
    "name": "Tai 6\" DHD360",
    "reference": "DTH-152-DHD360",
    "diameter_mm": 152,
    "quantity": 2,
    "old_category_id": "forage-drilling-dth"
  },
  {
    "family": "Taillant DTH",
    "category": "Tai 6\"1/4 (160)",
    "model": "DHD360",
    "name": "Tai 6\"1/4 DHD360",
    "reference": "DTH-160-DHD360",
    "diameter_mm": 160,
    "quantity": 12,
    "old_category_id": "forage-drilling-dth"
  },
  {
    "family": "Taillant DTH",
    "category": "Tai 6\"1/2 (165)",
    "model": "DHD360",
    "name": "Tai 6\"1/2 DHD360",
    "reference": "DTH-165-DHD360",
    "diameter_mm": 165,
    "quantity": 12,
    "old_category_id": "forage-drilling-dth"
  },
  {
    "family": "Taillant DTH",
    "category": "Tai 6\"1/2 (165)",
    "model": "SD6",
    "name": "Tai 6\"1/2 SD6",
    "reference": "DTH-165-SD6",
    "diameter_mm": 165,
    "quantity": 1,
    "old_category_id": "forage-drilling-dth"
  },
  {
    "family": "Taillant DTH",
    "category": "Tai 6\"3/4 (171)",
    "model": "DHD360",
    "name": "Tai 6\"3/4 DHD360",
    "reference": "DTH-171-DHD360",
    "diameter_mm": 171,
    "quantity": 6,
    "old_category_id": "forage-drilling-dth"
  },
  {
    "family": "Taillant DTH",
    "category": "Tai 7\"3/4 (196)",
    "model": "DHD360",
    "name": "Tai 7\"3/4 DHD360",
    "reference": "DTH-196-DHD360",
    "diameter_mm": 196,
    "quantity": 4,
    "old_category_id": "forage-drilling-dth"
  },
  {
    "family": "Taillant DTH",
    "category": "Tai 8\" (203)",
    "model": "DHD360",
    "name": "Tai 8\" DHD360",
    "reference": "DTH-203-DHD360",
    "diameter_mm": 203,
    "quantity": 13,
    "old_category_id": "forage-drilling-dth"
  },
  {
    "family": "Taillant DTH",
    "category": "Tai 8\" (203)",
    "model": "DHD380",
    "name": "Tai 8\" DHD380",
    "reference": "DTH-203-DHD380",
    "diameter_mm": 203,
    "quantity": 5,
    "old_category_id": "forage-drilling-dth"
  },
  {
    "family": "Taillant DTH",
    "category": "Tai 8\"1/2 (216)",
    "model": "DHD360",
    "name": "Tai 8\"1/2 DHD360",
    "reference": "DTH-216-DHD360",
    "diameter_mm": 216,
    "quantity": 4,
    "old_category_id": "forage-drilling-dth"
  },
  {
    "family": "Taillant DTH",
    "category": "Tai 8\"1/2 (216)",
    "model": "DHD380",
    "name": "Tai 8\"1/2 DHD380",
    "reference": "DTH-216-DHD380",
    "diameter_mm": 216,
    "quantity": 1,
    "old_category_id": "forage-drilling-dth"
  },
  {
    "family": "Taillant DTH",
    "category": "Tai 8\"1/2 (216)",
    "model": "SD8",
    "name": "Tai 8\"1/2 SD8",
    "reference": "DTH-216-SD8",
    "diameter_mm": 216,
    "quantity": 1,
    "old_category_id": "forage-drilling-dth"
  },
  {
    "family": "Taillant DTH",
    "category": "Tai 8\"3/4 (222)",
    "model": "DHD380",
    "name": "Tai 8\"3/4 DHD380",
    "reference": "DTH-222-DHD380",
    "diameter_mm": 222,
    "quantity": 3,
    "old_category_id": "forage-drilling-dth"
  },
  {
    "family": "Taillant DTH",
    "category": "Tai 8\"7/8 (225)",
    "model": "DHD360",
    "name": "Tai 8\"7/8 DHD360",
    "reference": "DTH-225-DHD360",
    "diameter_mm": 225,
    "quantity": 3,
    "old_category_id": "forage-drilling-dth"
  },
  {
    "family": "Taillant DTH",
    "category": "Tai 9\"1/4 (235)",
    "model": "DHD380",
    "name": "Tai 9\"1/4 DHD380",
    "reference": "DTH-235-DHD380",
    "diameter_mm": 235,
    "quantity": 2,
    "old_category_id": "forage-drilling-dth"
  },
  {
    "family": "Taillant DTH",
    "category": "Tai 10\"1/2 (267)",
    "model": "DHD380",
    "name": "Tai 10\"1/2 DHD380",
    "reference": "DTH-267-DHD380",
    "diameter_mm": 267,
    "quantity": 3,
    "old_category_id": "forage-drilling-dth"
  },
  {
    "family": "Taillant DTH",
    "category": "Tai 11\"1/2 (292)",
    "model": "DHD380",
    "name": "Tai 11\"1/2 DHD380",
    "reference": "DTH-292-DHD380",
    "diameter_mm": 292,
    "quantity": 9,
    "old_category_id": "forage-drilling-dth"
  },
  {
    "family": "Taillant DTH",
    "category": "Tai 12\" (305)",
    "model": "DHD380",
    "name": "Tai 12\" DHD380",
    "reference": "DTH-305-DHD380",
    "diameter_mm": 305,
    "quantity": 2,
    "old_category_id": "forage-drilling-dth"
  },
  {
    "family": "Taillant DTH",
    "category": "Tai 12\"1/4 (311)",
    "model": "SD8",
    "name": "Tai 12\"1/4 SD8",
    "reference": "DTH-311-SD8",
    "diameter_mm": 311,
    "quantity": 1,
    "old_category_id": "forage-drilling-dth"
  },
  {
    "family": "Taillant DTH",
    "category": "Tai 12\"1/4 (311)",
    "model": "SD10",
    "name": "Tai 12\"1/4 SD10",
    "reference": "DTH-311-SD10",
    "diameter_mm": 311,
    "quantity": 12,
    "old_category_id": "forage-drilling-dth"
  },
  {
    "family": "Taillant DTH",
    "category": "Tai 12\"1/4 (311)",
    "model": "DHD380",
    "name": "Tai 12\"1/4 DHD380",
    "reference": "DTH-311-DHD380",
    "diameter_mm": 311,
    "quantity": 11,
    "old_category_id": "forage-drilling-dth"
  },
  {
    "family": "Taillant DTH",
    "category": "Tai 12\"1/2 (318)",
    "model": "SD10",
    "name": "Tai 12\"1/2 SD10",
    "reference": "DTH-318-SD10",
    "diameter_mm": 318,
    "quantity": 9,
    "old_category_id": "forage-drilling-dth"
  },
  {
    "family": "Taillant DTH",
    "category": "Tai 12\"1/2 (318)",
    "model": "DHD380",
    "name": "Tai 12\"1/2 DHD380",
    "reference": "DTH-318-DHD380",
    "diameter_mm": 318,
    "quantity": 12,
    "old_category_id": "forage-drilling-dth"
  },
  {
    "family": "Taillant DTH",
    "category": "Tai 14\" (356)",
    "model": "SD10",
    "name": "Tai 14\" SD10",
    "reference": "DTH-356-SD10",
    "diameter_mm": 356,
    "quantity": 1,
    "old_category_id": "forage-drilling-dth"
  },
  {
    "family": "Taillant DTH",
    "category": "Tai 15\" (381)",
    "model": "SD10",
    "name": "Tai 15\" SD10",
    "reference": "DTH-381-SD10",
    "diameter_mm": 381,
    "quantity": 6,
    "old_category_id": "forage-drilling-dth"
  },
  {
    "family": "Marteau DHD",
    "category": "Marteau 4\"",
    "model": null,
    "name": "Marteau 4\"",
    "reference": "HAM-001",
    "diameter_mm": 101.6,
    "quantity": 12,
    "old_category_id": "forage-drilling-hammer"
  },
  {
    "family": "Marteau DHD",
    "category": "Marteau 10\"",
    "model": null,
    "name": "Marteau 10\"",
    "reference": "HAM-002",
    "diameter_mm": 254.0,
    "quantity": 8,
    "old_category_id": "forage-drilling-hammer"
  },
  {
    "family": "Marteau DHD",
    "category": "Marteau 8\"",
    "model": null,
    "name": "Marteau 8\"",
    "reference": "HAM-003",
    "diameter_mm": 203.2,
    "quantity": 2,
    "old_category_id": "forage-drilling-hammer"
  },
  {
    "family": "Marteau DHD",
    "category": "Marteau 6\"",
    "model": null,
    "name": "Marteau 6\"",
    "reference": "HAM-004",
    "diameter_mm": 152.4,
    "quantity": 3,
    "old_category_id": "forage-drilling-hammer"
  },
  {
    "family": "Tricone Bit",
    "category": "Tricone 13\" 3/4",
    "model": "DHA517GKT",
    "name": "Tricone 13\" 3/4 · DHA517GKT",
    "reference": "TRI-13-3-4-DHA517GKT",
    "diameter_mm": 349.25,
    "quantity": 6,
    "old_category_id": "forage-drilling-tricone"
  },
  {
    "family": "Tricone Bit",
    "category": "Tricone 14\" 3/4",
    "model": "SGA515GXT",
    "name": "Tricone 14\" 3/4 · SGA515GXT",
    "reference": "TRI-14-3-4-SGA515GXT",
    "diameter_mm": 374.65,
    "quantity": 6,
    "old_category_id": "forage-drilling-tricone"
  },
  {
    "family": "Tricone Bit",
    "category": "Tricone 14\" 3/4",
    "model": "SGA535GXTC",
    "name": "Tricone 14\" 3/4 · SGA535GXTC",
    "reference": "TRI-14-3-4-SGA535GXTC",
    "diameter_mm": 374.65,
    "quantity": 4,
    "old_category_id": "forage-drilling-tricone"
  },
  {
    "family": "Tricone Bit",
    "category": "Tricone 15\"",
    "model": "SGA535GKTC",
    "name": "Tricone 15\" · SGA535GKTC",
    "reference": "TRI-15-SGA535GKTC",
    "diameter_mm": 381.0,
    "quantity": 2,
    "old_category_id": "forage-drilling-tricone"
  },
  {
    "family": "Tricone Bit",
    "category": "Tricone 15\"",
    "model": "SGA515GTC",
    "name": "Tricone 15\" · SGA515GTC",
    "reference": "TRI-15-SGA515GTC",
    "diameter_mm": 381.0,
    "quantity": 3,
    "old_category_id": "forage-drilling-tricone"
  },
  {
    "family": "Tricone Bit",
    "category": "Tricone 15\" 1/2",
    "model": "SGA515GXTC",
    "name": "Tricone 15\" 1/2 · SGA515GXTC",
    "reference": "TRI-15-1-2-SGA515GXTC",
    "diameter_mm": 393.7,
    "quantity": 5,
    "old_category_id": "forage-drilling-tricone"
  },
  {
    "family": "Tricone Bit",
    "category": "Tricone 15\" 1/2",
    "model": "SGA535GXTC",
    "name": "Tricone 15\" 1/2 · SGA535GXTC",
    "reference": "TRI-15-1-2-SGA535GXTC",
    "diameter_mm": 393.7,
    "quantity": 3,
    "old_category_id": "forage-drilling-tricone"
  },
  {
    "family": "Tricone Bit",
    "category": "Tricone 17\"",
    "model": "SGA535GTC",
    "name": "Tricone 17\" · SGA535GTC",
    "reference": "TRI-17-SGA535GTC",
    "diameter_mm": 431.8,
    "quantity": 5,
    "old_category_id": "forage-drilling-tricone"
  },
  {
    "family": "Tricone Bit",
    "category": "Tricone 17\" 1/2",
    "model": "SGA535XTC",
    "name": "Tricone 17\" 1/2 · SGA535XTC",
    "reference": "TRI-17-1-2-SGA535XTC",
    "diameter_mm": 444.5,
    "quantity": 5,
    "old_category_id": "forage-drilling-tricone"
  },
  {
    "family": "Tricone Bit",
    "category": "Tricone 3\" 1/2",
    "model": "631",
    "name": "Tricone 3\" 1/2 · 631",
    "reference": "TRI-3-1-2-631",
    "diameter_mm": 88.9,
    "quantity": 1,
    "old_category_id": "forage-drilling-tricone"
  },
  {
    "family": "Tricone Bit",
    "category": "Tricone 7\" 1/2",
    "model": "FA537G",
    "name": "Tricone 7\" 1/2 · FA537G",
    "reference": "TRI-7-1-2-FA537G",
    "diameter_mm": 190.5,
    "quantity": 2,
    "old_category_id": "forage-drilling-tricone"
  },
  {
    "family": "Tricone Bit",
    "category": "Tricone 8\" 1/2",
    "model": "IADC217G",
    "name": "Tricone 8\" 1/2 · IADC217G",
    "reference": "TRI-8-1-2-IADC217G",
    "diameter_mm": 215.9,
    "quantity": 1,
    "old_category_id": "forage-drilling-tricone"
  },
  {
    "family": "Tricone Bit",
    "category": "Tricone 8\" 1/2",
    "model": "DHV537GKT",
    "name": "Tricone 8\" 1/2 · DHV537GKT",
    "reference": "TRI-8-1-2-DHV537GKT",
    "diameter_mm": 215.9,
    "quantity": 11,
    "old_category_id": "forage-drilling-tricone"
  },
  {
    "family": "Tricone Bit",
    "category": "Tricone 9\" 7/8",
    "model": "IADC115G",
    "name": "Tricone 9\" 7/8 · IADC115G",
    "reference": "TRI-9-7-8-IADC115G",
    "diameter_mm": 250.825,
    "quantity": null,
    "old_category_id": "forage-drilling-tricone"
  },
  {
    "family": "Tricone Bit",
    "category": "Tricone 9\" 7/8",
    "model": "DHA537GX",
    "name": "Tricone 9\" 7/8 · DHA537GX",
    "reference": "TRI-9-7-8-DHA537GX",
    "diameter_mm": 250.825,
    "quantity": 14,
    "old_category_id": "forage-drilling-tricone"
  },
  {
    "family": "Réductions",
    "category": "SUB 3\"1/2 FEMELLE/FEMELLE",
    "model": null,
    "name": "SUB 3\"1/2 FEMELLE/FEMELLE",
    "reference": "RED-SUB-3-1-2-FEMELLE-FEMELLE",
    "diameter_mm": null,
    "quantity": 8,
    "old_category_id": null
  },
  {
    "family": "Réductions",
    "category": "SUB 3\"1/2 MALE/FEMELLE",
    "model": null,
    "name": "SUB 3\"1/2 MALE/FEMELLE",
    "reference": "RED-SUB-3-1-2-MALE-FEMELLE",
    "diameter_mm": null,
    "quantity": 25,
    "old_category_id": null
  },
  {
    "family": "Réductions",
    "category": "SUB API 3\"1/2 REG MALE API 4\"1/3 REG FEMELLE",
    "model": null,
    "name": "SUB API 3\"1/2 REG MALE API 4\"1/3 REG FEMELLE",
    "reference": "RED-SUB-API-3-1-2-REG-MALE-API-4-1-3-REG-FEMELLE",
    "diameter_mm": null,
    "quantity": 10,
    "old_category_id": null
  },
  {
    "family": "Réductions",
    "category": "SUB 3\"1/2 MALE/MALE",
    "model": null,
    "name": "SUB 3\"1/2 MALE/MALE",
    "reference": "RED-SUB-3-1-2-MALE-MALE",
    "diameter_mm": null,
    "quantity": 11,
    "old_category_id": null
  },
  {
    "family": "Réductions",
    "category": "SUB API 3\"1/2 REG FEMELLE API 3\"1/2 REG FEMELLE",
    "model": null,
    "name": "SUB API 3\"1/2 REG FEMELLE API 3\"1/2 REG FEMELLE",
    "reference": "RED-SUB-API-3-1-2-REG-FEMELLE-API-3-1-2-REG-FEMELLE",
    "diameter_mm": null,
    "quantity": 1,
    "old_category_id": null
  }
]$workbooks$::jsonb;
  owner_id uuid;
  workshop jsonb;
  products jsonb;
  categories jsonb;
  families jsonb;
  item record;
  family_row jsonb;
  category_row jsonb;
  product_row jsonb;
  model_row jsonb;
  model_list jsonb;
  category_members jsonb;
  family_category_ids jsonb;
  family_id text;
  category_id text;
  product_id text;
  model_id text;
  position_index integer;
  matches integer;
  former_category jsonb;
  made integer := 0;
  matched integer := 0;
  stock_written integer := 0;
  stock_preserved integer := 0;
  family_count integer := 0;
  category_count integer := 0;
  model_count integer := 0;
  movement boolean;
  outcome jsonb;
begin
  if current_user <> 'postgres' then
    raise exception 'Exécutez cet import dans le SQL Editor avec le rôle postgres.';
  end if;
  select id into owner_id from public.profiles
  where lower(email) = 'owner@younes.com' and role = 'admin' and status = 'active';
  if owner_id is null then
    raise exception 'Le compte propriétaire FORAGE doit être actif pour autoriser cet import.';
  end if;
  perform set_config('request.jwt.claim.sub', owner_id::text, true);
  perform set_config('request.jwt.claims', jsonb_build_object('sub',owner_id::text,'role','authenticated')::text, true);

  perform pg_advisory_xact_lock(710170002);
  select snapshot into workshop from public.workshop_snapshots where id = 'main' for update;
  if workshop is null or jsonb_typeof(workshop->'products') is distinct from 'array'
    or jsonb_typeof(workshop->'categories') is distinct from 'array' then
    raise exception 'L’atelier FORAGE doit être initialisé avant l’import.';
  end if;
  products := workshop->'products';
  categories := workshop->'categories';
  families := coalesce(workshop->'catalog_families', '[]'::jsonb);

  for item in select * from jsonb_to_recordset(source) as rows(
    family text, category text, model text, name text, reference text,
    diameter_mm numeric, quantity integer, old_category_id text
  ) loop
    select value into family_row from jsonb_array_elements(families) as family(value)
    where lower(btrim(value->>'name')) = lower(item.family);
    if family_row is null then
      family_row := jsonb_build_object('id','forage-xlsx-family-' || md5(lower(item.family)),
        'name',item.family,'category_ids','[]');
      families := families || jsonb_build_array(family_row);
      family_count := family_count + 1;
    end if;
    family_id := family_row->>'id';
    family_category_ids := (family_row->>'category_ids')::jsonb;

    select category.value into category_row from jsonb_array_elements(categories) as category(value)
    where lower(btrim(category.value->>'name')) = lower(item.category)
      and (family_category_ids ? (category.value->>'id') or not exists (
        select 1 from jsonb_array_elements(families) as other(value)
        where (other.value->>'category_ids')::jsonb ? (category.value->>'id')
      ))
    order by (family_category_ids ? (category.value->>'id')) desc, category.value->>'id'
    limit 1;
    if category_row is null then
      category_row := jsonb_build_object(
        'id','forage-xlsx-category-' || md5(family_id || ':' || lower(item.category)),
        'name',item.category,'image','','product_ids','[]','families','[]'
      );
      categories := categories || jsonb_build_array(category_row);
      category_count := category_count + 1;
    end if;
    category_id := category_row->>'id';
    if not (family_category_ids ? category_id) then
      family_row := family_row || jsonb_build_object(
        'category_ids', (family_category_ids || jsonb_build_array(category_id))::text
      );
      select (ordinality - 1)::integer into position_index
      from jsonb_array_elements(families) with ordinality as entry(value, ordinality)
      where value->>'id' = family_id;
      families := jsonb_set(families, array[position_index::text], family_row);
    end if;

    select count(*) into matches from jsonb_array_elements(products) as product(value)
    where lower(btrim(value->>'reference')) = lower(item.reference);
    if matches > 1 then
      raise exception 'Référence ambiguë : %', item.reference;
    end if;
    select value, (ordinality - 1)::integer into product_row, position_index
    from jsonb_array_elements(products) with ordinality as product(value, ordinality)
    where lower(btrim(value->>'reference')) = lower(item.reference);
    if product_row is null then
      product_id := 'forage-xlsx-product-' || lower(item.reference);
      product_row := jsonb_build_object(
        'id',product_id,'name',item.name,'reference',item.reference,
        'kind',case when item.diameter_mm is null then 'standard' else 'diameter' end,
        'diameter',item.diameter_mm,'diameter_is_external',1,'diameter_calculated_from_dimensions',0,
        'width',0,'length_meters',0,'length_unit','meter','thickness',0,'manufactured',0,
        'hose_unit','piece','meters_per_piece',null,'initial_stock',coalesce(item.quantity,0),
        'initial_depot_id','general-depot','material_type','steel','image',null,'parent_product_id',null
      );
      products := products || jsonb_build_array(product_row);
      made := made + 1;
      stock_written := stock_written + coalesce(item.quantity,0);
    else
      product_id := product_row->>'id';
      if item.diameter_mm is not null and (
        product_row->>'kind' is distinct from 'diameter' or
        (product_row->>'diameter')::numeric is distinct from item.diameter_mm
      ) then
        raise exception 'La référence % existe avec un type ou un diamètre différent.', item.reference;
      end if;
      matched := matched + 1;
      if item.quantity is not null and (product_row->>'initial_stock')::integer is distinct from item.quantity then
        select exists(
          select 1 from unnest(array['stock_additions','sales','stock_transfers','sale_returns','operations']) as datasets(name)
          cross join lateral jsonb_array_elements(workshop->datasets.name) as transaction_row(value)
          where product_id in (value->>'product_id',value->>'output_product_id',value->>'scrap_product_id')
        ) into movement;
        if not movement and (product_row->>'initial_stock')::integer = 0
           and coalesce(product_row->>'initial_depot_id','general-depot') = 'general-depot' then
          product_row := product_row || jsonb_build_object('initial_stock',item.quantity);
          products := jsonb_set(products, array[position_index::text], product_row);
          stock_written := stock_written + item.quantity;
        else
          stock_preserved := stock_preserved + 1;
        end if;
      end if;
    end if;

    category_members := (category_row->>'product_ids')::jsonb;
    if not (category_members ? product_id) then
      category_members := category_members || jsonb_build_array(product_id);
    end if;
    model_list := coalesce((category_row->>'families')::jsonb, '[]'::jsonb);
    if item.model is not null then
      select value into model_row from jsonb_array_elements(model_list) as model(value)
      where lower(btrim(value->>'name')) = lower(item.model);
      if model_row is null then
        model_row := jsonb_build_object('id','forage-xlsx-model-' || md5(category_id || ':' || lower(item.model)),
          'name',item.model,'product_ids','[]'::jsonb);
        model_list := model_list || jsonb_build_array(model_row);
        model_count := model_count + 1;
      end if;
      model_id := model_row->>'id';
      select coalesce(jsonb_agg(
        jsonb_set(model.value, '{product_ids}', case when model.value->>'id' = model_id then
          case when (model.value->'product_ids') ? product_id then model.value->'product_ids'
            else (model.value->'product_ids') || jsonb_build_array(product_id) end
          else (model.value->'product_ids') - product_id end)
        order by model.ordinality
      ), '[]'::jsonb) into model_list
      from jsonb_array_elements(model_list) with ordinality as model(value, ordinality);
    end if;
    category_row := category_row || jsonb_build_object(
      'product_ids',category_members::text,'families',model_list::text);
    select (ordinality - 1)::integer into position_index
    from jsonb_array_elements(categories) with ordinality as entry(value, ordinality)
    where value->>'id' = category_id;
    categories := jsonb_set(categories, array[position_index::text], category_row);

    -- Only detach source products from automatic legacy folders, and leave
    -- folders in use by machines or with their own model assignments intact.
    for former_category, position_index in
      select entry.value, (entry.ordinality - 1)::integer
      from jsonb_array_elements(categories) with ordinality as entry(value, ordinality)
      where entry.value->>'id' in (item.old_category_id,'legacy-category')
        and entry.value->>'id' <> category_id
        and (entry.value->>'product_ids')::jsonb ? product_id
        and coalesce((entry.value->>'families')::jsonb,'[]'::jsonb) = '[]'::jsonb
        and not exists (
          select 1 from jsonb_array_elements(workshop->'machines') as machine(value)
          where machine.value->>'category_id' = entry.value->>'id'
        )
    loop
      category_members := (former_category->>'product_ids')::jsonb - product_id;
      categories := jsonb_set(categories, array[position_index::text],
        former_category || jsonb_build_object('product_ids',category_members::text));
    end loop;
  end loop;

  if products is distinct from workshop->'products'
    or categories is distinct from workshop->'categories'
    or families is distinct from workshop->'catalog_families' then
    perform public.save_forage_workshop(workshop || jsonb_build_object(
      'products', products, 'categories', categories, 'catalog_families', families));
  end if;
  outcome := jsonb_build_object('new_products',made,'matched_products',matched,
    'new_families',family_count,'new_categories',category_count,'new_models',model_count,
    'opening_units_written',stock_written,'conflicting_balances_preserved',stock_preserved);
  perform set_config('forage.xlsx_catalog_result',outcome::text,false);
  raise notice 'Import FORAGE terminé : %', outcome;
end;
$forage_catalog$;

select current_setting('forage.xlsx_catalog_result')::jsonb as import_result;
