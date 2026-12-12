begin;

create or replace function public.advance_forage_production_revision()
returns trigger language plpgsql set search_path = '' as $$
begin
  update public.forage_production_revision
  set revision = gen_random_uuid()
  where singleton = true;
  return null;
end;
$$;

commit;
