begin;

-- Flutter text fields may legitimately contain line breaks, tabs and angle
-- brackets. They are rendered as text, not HTML, so only control characters
-- that can corrupt the JSON transport remain blocked.
do $$
declare
  definition text := pg_get_functiondef(
    'public.validate_workshop_snapshot()'::regprocedure
  );
  updated text;
begin
  updated := replace(
    definition,
    $find$length(row_new->>k)>2000 or (row_new->>k) ~ '[<>[:cntrl:]]'$find$,
    $replace$length(row_new->>k)>2000
      or translate(row_new->>k, chr(9) || chr(10) || chr(13), '') ~ '[[:cntrl:]]'$replace$
  );
  if updated = definition then
    raise exception 'Workshop text validator pattern was not found';
  end if;
  execute updated;
end;
$$;

notify pgrst, 'reload schema';
commit;
