-- The template is rebuilt every night. A copy in progress keeps the old one
-- until it is done, and one that starts during the switch finds the new one.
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
select pg_temp.patch('core.new_sandbox()', $q$  select id into v_template from core.banks where kind = 'template';
$q$, $q$  select id into v_template from core.banks where kind = 'template' for key share;
  if v_template is null then
    select id into v_template from core.banks where kind = 'template' for key share;
  end if;
$q$);
