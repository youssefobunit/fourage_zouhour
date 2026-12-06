begin;

alter table public.workshop_snapshots
  add column if not exists sync_revision uuid not null default gen_random_uuid();

create or replace function public.advance_forage_sync_revision()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.snapshot is distinct from old.snapshot then
    new.sync_revision := gen_random_uuid();
  else
    new.sync_revision := old.sync_revision;
  end if;
  return new;
end;
$$;

revoke all on function public.advance_forage_sync_revision() from public, anon, authenticated;
drop trigger if exists zz_advance_forage_sync_revision on public.workshop_snapshots;
create trigger zz_advance_forage_sync_revision
  before update on public.workshop_snapshots
  for each row execute function public.advance_forage_sync_revision();

create or replace function public.read_forage_sync(p_account uuid, p_known_revision uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare current_revision uuid;
begin
  if auth.uid() is null or auth.uid() is distinct from p_account
      or public.has_forage_app_access() is not true then
    raise exception 'Approved account required' using errcode = '42501';
  end if;
  select sync_revision into current_revision from public.workshop_snapshots where id = 'main';
  if current_revision is not distinct from p_known_revision then
    return jsonb_build_object('revision', current_revision, 'unchanged', true);
  end if;
  return jsonb_build_object(
    'revision', current_revision,
    'snapshot', public.get_forage_workshop(true, true, true, true)
  );
end;
$$;

create or replace function public.write_forage_sync(
  p_account uuid, p_expected_revision uuid, p_snapshot jsonb
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare current_revision uuid;
begin
  if auth.uid() is null or auth.uid() is distinct from p_account
      or public.has_forage_app_access() is not true then
    raise exception 'Approved account required' using errcode = '42501';
  end if;
  -- Serialize with the existing snapshot and validation writers.
  perform pg_advisory_xact_lock(710170002);
  select sync_revision into current_revision from public.workshop_snapshots where id = 'main' for update;
  if current_revision is distinct from p_expected_revision then
    return null;
  end if;
  perform public.save_forage_workshop(p_snapshot);
  return public.read_forage_sync(p_account, null);
end;
$$;

revoke all on function public.read_forage_sync(uuid, uuid),
  public.write_forage_sync(uuid, uuid, jsonb) from public, anon, authenticated;
grant execute on function public.read_forage_sync(uuid, uuid),
  public.write_forage_sync(uuid, uuid, jsonb) to authenticated;

notify pgrst, 'reload schema';
commit;
