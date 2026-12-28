-- More than two copies at once are slower for everyone on a small server.
create function core.wait_for_turn() returns void
language plpgsql set search_path = ''
as $$
declare
  c_together constant int := 2;
begin
  for i in 1 .. c_together loop
    if pg_try_advisory_xact_lock(hashtext('core.copy_bank'), i) then
      return;
    end if;
  end loop;
  perform pg_advisory_xact_lock(hashtext('core.copy_bank'), 1 + floor(random() * c_together)::int);
end;
$$;
grant execute on function core.wait_for_turn() to bank_admin;

do $$
declare
  v_source text := pg_get_functiondef('core.new_sandbox()'::regprocedure);
  c_count constant text := '  v_full := core.no_place(c_max);';
begin
  if position(c_count in v_source) = 0 then
    raise exception 'new_sandbox is not as expected';
  end if;
  execute replace(v_source, c_count, '  perform core.wait_for_turn();' || E'\n' || c_count);
end;
$$;
