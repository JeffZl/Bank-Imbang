-- Small additions to three answers. Each replaces one line of the function.
do $$
declare
  r record;
  v_source text;
begin
  for r in select * from (values
    -- Everyone on the proof page can open the journals it made.
    ('api.journal(text)', $q$'loan_officer', 'finance', 'auditor'$q$,
      $q$'loan_officer', 'finance', 'operations', 'auditor'$q$),
    -- Whether the PIN on screen still opens the app. Never the PIN itself.
    ('api.customer(bigint)', $q$'playable', c.playable,$q$,
      $q$'playable', c.playable, 'demoPin', (select is_demo from core.pins where bank_id = c.bank_id and customer_id = c.id),$q$),
    ('api.fraud_cases(boolean, bigint)', $q$'canDecide', v_staff.role = 'fraud_officer',$q$,
      $q$'canDecide', v_staff.role = 'fraud_officer',
      'frozen', (select coalesce(jsonb_agg(core.account_json(id) order by id), '[]') from core.accounts
        where bank_id = v_staff.bank_id and status = 'frozen'),$q$)
  ) as x (name, old_text, new_text)
  loop
    v_source := pg_get_functiondef(r.name::regprocedure);
    if position(r.old_text in v_source) = 0 then
      raise exception '% is not as expected', r.name;
    end if;
    execute replace(v_source, r.old_text, r.new_text);
  end loop;
end;
$$;
