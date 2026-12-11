begin;

create table if not exists public.forage_assistant_limits (
  user_id uuid primary key references auth.users(id) on delete cascade,
  window_start timestamptz not null,
  requests integer not null check (requests between 1 and 12)
);

alter table public.forage_assistant_limits enable row level security;
revoke all on public.forage_assistant_limits from public, anon, authenticated;

create or replace function public.consume_forage_assistant_request()
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  actor uuid := auth.uid();
  current_window timestamptz := date_trunc('minute', clock_timestamp());
begin
  if actor is null or public.has_forage_app_access() is not true then
    raise exception 'Approved account required' using errcode = '42501';
  end if;

  insert into public.forage_assistant_limits as limits
    (user_id, window_start, requests)
  values (actor, current_window, 1)
  on conflict (user_id) do update set
    window_start = greatest(limits.window_start, excluded.window_start),
    requests = case when excluded.window_start > limits.window_start
      then 1 else limits.requests + 1 end
  where excluded.window_start > limits.window_start or limits.requests < 12;

  return found;
end;
$$;

revoke all on function public.consume_forage_assistant_request()
  from public, anon, authenticated;
grant execute on function public.consume_forage_assistant_request()
  to authenticated;
notify pgrst, 'reload schema';

commit;
