begin;

-- A workshop snapshot includes photos. Give its write RPC time for validation,
-- compatibility triggers and stock calculations without changing role limits.
alter function public.write_forage_sync(uuid, uuid, jsonb)
  set statement_timeout to '30s';
alter function public.write_forage_sync(uuid, uuid, jsonb, boolean)
  set statement_timeout to '30s';
alter function public.write_forage_sync(uuid, uuid, jsonb, boolean, boolean)
  set statement_timeout to '30s';
alter function public.write_forage_sync(uuid, uuid, jsonb, boolean, boolean, boolean)
  set statement_timeout to '30s';

notify pgrst, 'reload schema';
commit;
