begin;

-- PostgREST applies timeout settings from the RPC that the client calls.
-- The latest overloads were added after the original write timeout migration.
alter function public.write_forage_sync(uuid, uuid, jsonb, boolean, boolean, boolean, boolean)
  set statement_timeout to '30s';

alter function public.read_forage_sync(uuid, uuid)
  set statement_timeout to '30s';
alter function public.read_forage_sync(uuid, uuid, boolean)
  set statement_timeout to '30s';
alter function public.read_forage_sync(uuid, uuid, boolean, boolean)
  set statement_timeout to '30s';
alter function public.read_forage_sync(uuid, uuid, boolean, boolean, boolean)
  set statement_timeout to '30s';
alter function public.read_forage_sync(uuid, uuid, boolean, boolean, boolean, boolean)
  set statement_timeout to '30s';

notify pgrst, 'reload schema';
commit;
