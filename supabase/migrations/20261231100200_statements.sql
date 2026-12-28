-- Monthly statements: every entry of one account in a month that is over.

-- Each entry in the words of the customer's activity, with the balance after it.
create function core.statement(p_customer bigint, p_account bigint, p_month date) returns jsonb
language sql stable set search_path = ''
as $$
  with chosen as (
    select a.id, a.number, a.product_code, date_trunc('month', p_month)::date as first,
      (date_trunc('month', p_month) + interval '1 month - 1 day')::date as last
    from core.accounts as a where a.bank_id = core.current_bank() and a.customer_id = p_customer and a.id = p_account
  ), before as (
    select coalesce(sum(case l.side when 'credit' then l.amount else -l.amount end), 0)::bigint as balance
    from chosen as c join core.journal_lines as l on l.bank_id = core.current_bank() and l.account_id = c.id and l.business_date < c.first
  ), entry as (
    select l.id, l.business_date, l.side, l.amount, j.reference, x.kind, x.party, x.note,
      sum(case l.side when 'credit' then l.amount else -l.amount end) over (order by l.business_date, l.id) as change
    from chosen as c
    join core.journal_lines as l on l.bank_id = core.current_bank() and l.account_id = c.id and l.business_date between c.first and c.last
    join core.journals as j on j.bank_id = l.bank_id and j.id = l.journal_id
    join core.customer_activity(p_customer) as x on x.id = 'l' || l.id
  ), total as (
    select coalesce(sum(amount) filter (where side = 'credit'), 0)::bigint as money_in,
      coalesce(sum(amount) filter (where side = 'debit'), 0)::bigint as money_out,
      count(*) filter (where side = 'credit') as count_in, count(*) filter (where side = 'debit') as count_out from entry
  )
  select jsonb_build_object('code', 'ok', 'at', now(), 'name', p.full_name, 'number', c.number, 'product', c.product_code,
    'month', c.first, 'from', c.first, 'to', c.last, 'opening', b.balance, 'closing', b.balance + t.money_in - t.money_out,
    'moneyIn', t.money_in, 'moneyOut', t.money_out, 'countIn', t.count_in, 'countOut', t.count_out,
    'entries', (select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'date', e.business_date, 'kind', e.kind,
      'direction', case e.side when 'credit' then 'in' else 'out' end, 'amount', e.amount, 'party', e.party, 'note', e.note,
      'reference', e.reference, 'balance', b.balance + e.change) order by e.business_date, e.id), '[]') from entry as e))
  from chosen as c, before as b, total as t, core.customers as p
  where p.bank_id = core.current_bank() and p.id = p_customer;
$$;

-- The months that are over on the bank's own date, newest first.
create function core.statement_months(p_account bigint) returns jsonb
language sql stable set search_path = ''
as $$
  select coalesce(jsonb_agg(m::date order by m desc), '[]')
  from core.accounts as a
  join core.banks as b on b.id = a.bank_id
  cross join lateral generate_series(greatest(date_trunc('month', a.opened_on), date_trunc('month', b.business_date) - interval '24 months'),
    date_trunc('month', b.business_date) - interval '1 month', interval '1 month') as m
  where a.bank_id = core.current_bank() and a.id = p_account;
$$;

create function api.statement_months(p_account bigint) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
begin
  if v_customer is null then
    return core.no_customer();
  elsif not exists (select 1 from core.accounts where bank_id = core.current_bank() and id = p_account and customer_id = v_customer) then
    return '{"code": "account_not_found"}';
  end if;
  return jsonb_build_object('code', 'ok', 'months', core.statement_months(p_account));
end;
$$;
create function api.statement(p_account bigint, p_month date) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
begin
  if v_customer is null then
    return core.no_customer();
  elsif not exists (select 1 from core.accounts where bank_id = core.current_bank() and id = p_account and customer_id = v_customer) then
    return '{"code": "account_not_found"}';
  elsif p_month is null or not core.statement_months(p_account) ? date_trunc('month', p_month)::date::text then
    return '{"code": "statement_not_ready"}';
  end if;
  return core.statement(v_customer, p_account, p_month);
end;
$$;

grant execute on function core.statement(bigint, bigint, date), core.statement_months(bigint) to bank_api;
grant create on schema api to bank_api;
do $$
declare
  f regprocedure;
begin
  foreach f in array array['api.statement_months(bigint)', 'api.statement(bigint, date)']::regprocedure[]
  loop
    execute format('alter function %s owner to bank_api', f);
    execute format('revoke execute on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
end;
$$;
revoke create on schema api from bank_api;
