begin;

create table if not exists public.forage_production_category_rules (
  process text primary key check (process in ('crepinage','roulage','filetage')),
  input_category_ids text[] not null check (cardinality(input_category_ids) > 0),
  output_category_ids text[] not null check (cardinality(output_category_ids) > 0)
);
alter table public.forage_production_category_rules enable row level security;
revoke all on public.forage_production_category_rules from public, anon, authenticated;

drop trigger if exists advance_forage_production_revision on public.forage_production_category_rules;
create trigger advance_forage_production_revision
  after insert or update or delete on public.forage_production_category_rules
  for each statement execute function public.advance_forage_production_revision();

create or replace function public.save_forage_production_categories(
  p_process text, p_input_category_ids text[], p_output_category_ids text[]
) returns void language plpgsql security definer set search_path = '' as $$
declare workshop jsonb;
begin
  if public.has_forage_app_access() is not true or public.is_admin() is not true then
    raise exception 'Administrator required' using errcode = '42501';
  end if;

  if coalesce(p_process,'') not in ('crepinage','roulage','filetage')
    or coalesce(cardinality(p_input_category_ids),0) = 0
    or coalesce(cardinality(p_output_category_ids),0) = 0 then
    raise exception 'Select input and output categories' using errcode = '22023';
  end if;

  perform pg_advisory_xact_lock(710170002);
  select snapshot into workshop from public.workshop_snapshots where id = 'main' for update;
  if exists (
    select 1 from unnest(p_input_category_ids || p_output_category_ids) as chosen(id)
    where not exists (
      select 1 from jsonb_array_elements(workshop->'categories') as category
      where category->>'id' = chosen.id
    )
  ) then
    raise exception 'Production category no longer exists' using errcode = '22023';
  end if;

  insert into public.forage_production_category_rules(process,input_category_ids,output_category_ids)
  values (
    p_process,
    array(select distinct id from unnest(p_input_category_ids) as chosen(id) order by id),
    array(select distinct id from unnest(p_output_category_ids) as chosen(id) order by id)
  )
  on conflict(process) do update set
    input_category_ids = excluded.input_category_ids,
    output_category_ids = excluded.output_category_ids;
end;
$$;

create or replace function public.forage_product_matches_order_categories(
  p_workshop jsonb, p_product_id text, p_category_ids text[]
) returns boolean language sql immutable set search_path = '' as $$
  select exists (
    select 1 from jsonb_array_elements(p_workshop->'products') as product
    where product->>'id' = p_product_id and exists (
      select 1 from jsonb_array_elements(p_workshop->'categories') as category
      where category->>'id' = any(p_category_ids)
        and (category->>'product_ids')::jsonb ? case
          when product->>'kind' = 'manufactured' then coalesce(product->>'parent_product_id',p_product_id)
          else p_product_id
        end
    )
  );
$$;

create or replace function public.guard_forage_order_categories()
returns trigger language plpgsql set search_path = '' as $$
declare
  rules public.forage_production_category_rules%rowtype;
  workshop jsonb;
begin
  select * into rules from public.forage_production_category_rules where process = new.process;
  if not found then
    raise exception 'Production categories not configured' using errcode = '22023';
  end if;

  select snapshot into workshop from public.workshop_snapshots where id = 'main';
  if not public.forage_product_matches_order_categories(workshop,new.input_id,rules.input_category_ids)
    or not public.forage_product_matches_order_categories(workshop,new.output_id,rules.output_category_ids) then
    raise exception 'Production products outside configured categories' using errcode = '22023';
  end if;
  return new;
end;
$$;

drop trigger if exists guard_forage_order_categories on public.forage_production_orders;
create trigger guard_forage_order_categories before insert on public.forage_production_orders
  for each row execute function public.guard_forage_order_categories();

revoke all on function public.save_forage_production_categories(text,text[],text[]),
  public.forage_product_matches_order_categories(jsonb,text,text[]), public.guard_forage_order_categories()
  from public, anon, authenticated;
grant execute on function public.save_forage_production_categories(text,text[],text[]) to authenticated;

create or replace function public.read_forage_production(p_account uuid, p_known_revision uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  actor public.profiles%rowtype;
  administrator boolean;
  machine_access boolean;
  stock_access boolean;
  current_revision uuid;
begin
  if auth.uid() is null or auth.uid() is distinct from p_account or public.has_forage_app_access() is not true then
    raise exception 'Approved account required' using errcode = '42501';
  end if;
  select * into actor from public.profiles where id=auth.uid();
  select revision into current_revision from public.forage_production_revision where singleton;
  if current_revision is not distinct from p_known_revision then
    return jsonb_build_object('revision',current_revision,'unchanged',true);
  end if;
  administrator := actor.role='admin';
  machine_access := administrator or 'machines' = any(actor.allowed_pages);
  stock_access := administrator or actor.allowed_pages && array['stock','products'];
  return jsonb_build_object(
    'revision', current_revision,
    -- Older clients require strings in the former assignee fields.
    'machines', coalesce((select jsonb_agg(to_jsonb(m) || jsonb_build_object(
      'team_name',t.name,'responsible_id','','responsible_name','Responsables machine') order by m.name,m.id)
      from public.forage_order_machines m join public.forage_production_teams t on t.id=m.team_id
      where machine_access), '[]'::jsonb),
    'orders', coalesce((select jsonb_agg(
      (to_jsonb(o) - array['output_photo','scrap_photo','accepted_by_id','picked_up_by_id','finished_by_id']
        - case when administrator then array[]::text[] else array['meter_rate'] end)
        || jsonb_build_object('responsible_id',coalesce(o.responsible_id::text,''),
          'responsible_name',coalesce(o.responsible_name,'Responsables machine')) order by o.created_at desc,o.id)
      from public.forage_production_orders o
      where administrator or (machine_access and (actor.role='machineManager' or o.responsible_id=actor.id))
        or (stock_access and o.state='picked_up')), '[]'::jsonb),
    'movements', coalesce((select jsonb_agg(to_jsonb(m) order by m.occurred_at desc)
      from public.forage_order_stock_movements m where stock_access or machine_access), '[]'::jsonb),
    'category_rules', coalesce((select jsonb_agg(to_jsonb(r) order by r.process)
      from public.forage_production_category_rules r where administrator), '[]'::jsonb),
    'teams', coalesce((select jsonb_agg(to_jsonb(t) order by t.name) from public.forage_production_teams t where administrator), '[]'::jsonb),
    'payments', coalesce((select jsonb_agg(to_jsonb(p) order by p.paid_at desc) from public.forage_team_payments p where administrator), '[]'::jsonb)
  );
end;
$$;

alter function public.read_forage_production(uuid,uuid) set statement_timeout to '15s';

update public.forage_production_revision set revision = gen_random_uuid();

commit;
