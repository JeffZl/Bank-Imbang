-- The audit log names a closed day by its date, not by a number.
create or replace function pg_temp.patch(p_function regprocedure, p_old text, p_new text) returns void
language plpgsql
as $$
declare
  v_source text := pg_get_functiondef(p_function);
begin
  if position(p_old in v_source) = 0 then
    raise exception '% is not as expected: %', p_function, p_old;
  end if;
  execute replace(v_source, p_old, p_new);
end;
$$;
set check_function_bodies = off;
select pg_temp.patch('core.target_json(text)', $q$split_part(p_target, ':', 2)::bigint) as x (kind, id)$q$,
  $q$case when p_target ~ ':[0-9]+$' then split_part(p_target, ':', 2)::bigint end) as x (kind, id)$q$);
reset check_function_bodies;
select pg_temp.patch('core.target_json(text)', $q$  end, '{}'))$q$,
  $q$    when 'day' then jsonb_build_object('label', split_part(p_target, ':', 2))
  end, '{}'))$q$);
