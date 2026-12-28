-- Opening the app with a fingerprint or face, and what a customer spent in a month.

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

-- Fingerprint and face -------------------------------------------------------

-- The phone checks the finger or face and then sends a random key that only it
-- has. The bank keeps a hash. The key opens the app and nothing else: money
-- still needs the PIN.
alter table core.devices add column unlock_hash text;
grant update (unlock_hash) on core.devices to bank_api;

create function core.unlock_hash(p_key text) returns text
language sql immutable set search_path = ''
as $$ select encode(sha256(convert_to(p_key, 'UTF8')), 'hex') $$;

-- A new PIN turns it off on every device, also after a reset.
create or replace function core.set_pin(p_customer bigint, p_pin text) returns void
language sql set search_path = ''
as $$
  insert into core.pins (bank_id, customer_id, hash, changed_at, is_demo)
  values (core.current_bank(), p_customer, extensions.crypt(p_pin, extensions.gen_salt('bf', 8)),
    clock_timestamp(), p_pin = '123456')
  on conflict (bank_id, customer_id) do update set hash = excluded.hash, changed_at = excluded.changed_at,
    is_demo = excluded.is_demo, wrong_attempts = 0, locked_until = null;
  update core.devices set unlock_hash = null
  where bank_id = core.current_bank() and customer_id = p_customer and unlock_hash is not null;
$$;

-- Returns the key once. Nobody can read it again.
create function api.enable_quick_unlock(p_pin text) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
  v_check jsonb;
  v_key text := encode(extensions.gen_random_bytes(32), 'hex');
begin
  if v_customer is null then
    return core.no_customer();
  end if;
  v_check := core.verify_pin(v_customer, p_pin);
  if v_check ->> 'code' <> 'ok' then
    return v_check;
  end if;
  perform core.use_device(v_customer);
  update core.devices set unlock_hash = core.unlock_hash(v_key)
  where bank_id = core.current_bank() and customer_id = v_customer and user_id = core.user_id();
  perform core.audit('customer:' || v_customer, 'device.unlock_on', 'customer:' || v_customer);
  return jsonb_build_object('code', 'ok', 'key', v_key);
end;
$$;

create function api.disable_quick_unlock() returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
begin
  if v_customer is null then
    return core.no_customer();
  end if;
  update core.devices set unlock_hash = null
  where bank_id = core.current_bank() and customer_id = v_customer and user_id = core.user_id() and unlock_hash is not null;
  if found then
    perform core.audit('customer:' || v_customer, 'device.unlock_off', 'customer:' || v_customer);
  end if;
  return '{"code": "ok"}';
end;
$$;

-- Opens the app again, like check_pin. While the PIN is locked, this is too.
create function api.quick_unlock(p_key text) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
  v_until timestamptz;
begin
  if v_customer is null then
    return core.no_customer();
  end if;
  select locked_until into v_until from core.pins where bank_id = core.current_bank() and customer_id = v_customer;
  if v_until > now() then
    return jsonb_build_object('code', 'pin_locked', 'until', v_until);
  elsif not exists (select 1 from core.devices where bank_id = core.current_bank() and customer_id = v_customer
      and user_id = core.user_id() and unlock_hash = core.unlock_hash(p_key)) then
    return '{"code": "quick_unlock_off"}';
  end if;
  return '{"code": "ok"}';
end;
$$;

-- So the app knows when the bank turned it off.
select pg_temp.patch('api.session_state()', $q$and customer_id = v_session.customer_id))
        when v_session.staff_id$q$, $q$and customer_id = v_session.customer_id),
          'quickUnlock', exists (select 1 from core.devices where bank_id = b.id and customer_id = v_session.customer_id
            and user_id = v_session.user_id and unlock_hash is not null))
        when v_session.staff_id$q$);

-- Spending -------------------------------------------------------------------

-- What left the customer in one month of the bank's own dates. Moves between
-- their own accounts, goals, and deposits are not spending. Money that came back
-- does not count, also when it came back in a later month. Fees are on their own.
create function core.spending_parts(p_customer bigint, p_first date)
returns table (line_id bigint, kind text, amount bigint)
language sql stable set search_path = ''
as $$
  with line as (
    select l.id, l.bank_id, l.journal_id, l.amount, j.kind, coalesce(t.fee, 0) as fee
    from core.accounts as a
    join core.journal_lines as l on l.bank_id = a.bank_id and l.account_id = a.id and l.side = 'debit'
      and l.business_date >= p_first and l.business_date < (p_first + interval '1 month')::date
    join core.journals as j on j.bank_id = l.bank_id and j.id = l.journal_id
      and j.kind in ('transfer', 'transfer_out', 'bill_payment', 'card_purchase', 'cash_withdrawal', 'loan_payment',
        'account_fee', 'deposit_out')
    left join core.transfers as t on t.bank_id = j.bank_id and t.journal_id = j.id
    left join core.accounts as r on r.bank_id = t.bank_id and r.id = t.to_account_id
    where a.bank_id = core.current_bank() and a.customer_id = p_customer
      and t.status is distinct from 'returned' and r.customer_id is distinct from p_customer
      and not exists (select 1 from core.journals as x where x.bank_id = j.bank_id and x.reversal_of = j.id)
  )
  select id, case kind when 'bill_payment' then 'bills' when 'card_purchase' then 'card' when 'cash_withdrawal' then 'cash'
    when 'loan_payment' then 'loans' else 'transfers' end, amount - fee
  from line where kind not in ('account_fee', 'deposit_out')
  union all
  select id, 'fees', case kind when 'account_fee' then amount else fee end from line where kind = 'account_fee' or fee > 0
  union all
  -- Leaving a deposit early: only the penalty is gone.
  select line.id, 'fees', p.amount from line
  join core.journal_lines as p on p.bank_id = line.bank_id and p.journal_id = line.journal_id
    and p.side = 'credit' and p.gl_code = '4050'
  where line.kind = 'deposit_out';
$$;

-- This month and the ones before it, newest first, a year at most.
create function core.spending_months(p_customer bigint) returns date[]
language sql stable set search_path = ''
as $$
  select array_agg(m::date order by m desc)
  from core.banks as b
  cross join lateral (select min(opened_on) as first from core.accounts where bank_id = b.id and customer_id = p_customer) as a
  cross join lateral generate_series(greatest(date_trunc('month', a.first::timestamp),
    date_trunc('month', b.business_date::timestamp) - interval '11 months'), date_trunc('month', b.business_date::timestamp), interval '1 month') as m
  where b.id = core.current_bank();
$$;

create function core.spending(p_customer bigint, p_month date) returns jsonb
language sql stable set search_path = ''
as $$
  with part as materialized (
    select * from core.spending_parts(p_customer, p_month)
  ), entry as materialized (
    select p.kind, p.amount, core.activity_json(x) || jsonb_build_object('amount', p.amount) as item,
      row_number() over (partition by p.kind order by x.at desc, x.id desc) as place
    from part as p join core.customer_activity(p_customer) as x on x.id = 'l' || p.line_id
  ), total as (
    select coalesce(sum(amount), 0)::bigint as amount from part
  ), grouped as (
    select e.kind, sum(e.amount)::bigint as amount, count(*) as count,
      -- The newest ones. The count says how many there are.
      jsonb_agg(e.item order by e.place) filter (where e.place <= 50) as items
    from entry as e group by e.kind
  )
  select jsonb_build_object('total', t.amount, 'groups', (select coalesce(jsonb_agg(jsonb_build_object('kind', g.kind,
    'amount', g.amount, 'count', g.count, 'percent', round(100.0 * g.amount / t.amount)::int, 'items', g.items)
    order by g.amount desc, g.kind), '[]') from grouped as g))
  from total as t;
$$;

create function api.spending(p_month date default null) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
  v_months date[];
  v_month date;
  v_before date;
begin
  if v_customer is null then
    return core.no_customer();
  end if;
  v_months := core.spending_months(v_customer);
  v_month := coalesce(date_trunc('month', p_month::timestamp)::date, v_months[1]);
  if v_month <> all (v_months) then
    return '{"code": "month_not_found"}';
  end if;
  v_before := (v_month - interval '1 month')::date;
  return jsonb_build_object('code', 'ok', 'at', now(), 'month', v_month, 'months', to_jsonb(v_months),
    -- The month is not over yet, so the two cannot be compared.
    'running', v_month = v_months[1],
    'before', case when v_before = any (v_months) then
      (select coalesce(sum(amount), 0)::bigint from core.spending_parts(v_customer, v_before)) end)
    || core.spending(v_customer, v_month);
end;
$$;

-- Rights ---------------------------------------------------------------------

grant execute on function core.unlock_hash(text), core.spending_parts(bigint, date), core.spending_months(bigint),
  core.spending(bigint, date) to bank_api;
grant create on schema api to bank_api;
do $$
declare
  f regprocedure;
begin
  foreach f in array array['api.enable_quick_unlock(text)', 'api.disable_quick_unlock()', 'api.quick_unlock(text)',
    'api.spending(date)']::regprocedure[]
  loop
    execute format('alter function %s owner to bank_api', f);
    execute format('revoke execute on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
end;
$$;
revoke create on schema api from bank_api;
