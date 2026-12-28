-- The rules behind bills, the card, savings goals, scheduled transfers, and the
-- customer's own daily limit. All money still moves through core.post_journal.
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

-- The customer's own daily limit ---------------------------------------------

create function core.own_sent_today(p_customer bigint, p_except bigint default null) returns bigint
language plpgsql stable set search_path = ''
as $$
declare
  v_bank uuid := core.current_bank();
  v_date date := (select business_date from core.banks where id = v_bank);
  v_accounts bigint[] := array(select id from core.accounts where bank_id = v_bank and customer_id = p_customer);
begin
  return (select coalesce(sum(amount), 0) from core.transfers
    where bank_id = v_bank and from_account_id = any (v_accounts) and business_date = v_date
      -- The card has limits of its own.
      and kind <> 'card' and status in ('held', 'processing', 'completed') and id is distinct from p_except);
end;
$$;

-- Null when the amount fits, or when the customer set no limit.
create function core.over_own_limit(p_customer bigint, p_amount bigint, p_except bigint default null) returns jsonb
language plpgsql stable set search_path = ''
as $$
declare
  v_limit bigint := (select daily_limit from core.customers where bank_id = core.current_bank() and id = p_customer);
  v_left bigint;
begin
  if v_limit is null then
    return null;
  end if;
  v_left := greatest(v_limit - core.own_sent_today(p_customer, p_except), 0);
  return case when p_amount > v_left then jsonb_build_object('code', 'own_limit', 'remaining', v_left) end;
end;
$$;

-- Goals only move money to and from their owner's accounts, never through a transfer.
select pg_temp.patch('core.check_transfer(bigint, text, bigint, bigint)',
  $q$when v_from.id is null then$q$, $q$when v_from.id is null or v_from.product_code = 'goal' then$q$);
select pg_temp.patch('core.check_transfer(bigint, text, bigint, bigint)',
  $q$when v_to.id is null then$q$, $q$when v_to.id is null or v_to.product_code = 'goal' then$q$);
select pg_temp.patch('core.check_sending(bigint, text, text, text, bigint, bigint, timestamptz)',
  $q$when v_from.id is null then$q$, $q$when v_from.id is null or v_from.product_code = 'goal' then$q$);
select pg_temp.patch('core.receive_transfer(text, text, bigint, text, text, text, text, timestamptz)',
  'where bank_id = v_bank and number = p_number;', $q$where bank_id = v_bank and number = p_number and product_code <> 'goal';$q$);

-- The bank's rules first, then the customer's own limit.
alter function core.check_sending(bigint, text, text, text, bigint, bigint, timestamptz) rename to check_bank_rules;
create function core.check_sending(p_from bigint, p_kind text, p_bank text, p_number text, p_amount bigint,
  p_except bigint default null, p_at timestamptz default null) returns jsonb
language plpgsql stable set search_path = ''
as $$
declare
  v_check jsonb := core.check_bank_rules(p_from, p_kind, p_bank, p_number, p_amount, p_except, p_at);
begin
  if v_check ->> 'code' <> 'ok' then
    return v_check;
  end if;
  return coalesce(core.over_own_limit((select customer_id from core.accounts
    where bank_id = core.current_bank() and id = p_from), p_amount, p_except), v_check);
end;
$$;

-- Paying a company -----------------------------------------------------------

create or replace function core.transfer_entries(t core.transfers) returns core.entry[]
language sql immutable set search_path = ''
as $$
  select array[(null, t.from_account_id, 'debit', t.amount + t.fee)]::core.entry[]
    || case when t.to_account_id is not null then array[(null, t.to_account_id, 'credit', t.amount)]::core.entry[]
      else array[('2310', null, 'credit', t.amount)]::core.entry[] end
    || case when t.fee > 0 then array[('4010', null, 'credit', t.fee)]::core.entry[] end;
$$;

-- Everyday payments do not count for the fraud rules, which look at transfers.
select pg_temp.patch('core.watch_transfer(bigint)', 'and (to_account_id is null or to_account_id <> all (v_accounts))',
  $q$and kind not in ('bill', 'card') and (to_account_id is null or to_account_id <> all (v_accounts))$q$);
select pg_temp.patch('core.watch_transfer(bigint)', 'and (o.to_account_id is null or o.to_account_id <> all (v_accounts))',
  $q$and o.kind not in ('bill', 'card') and (o.to_account_id is null or o.to_account_id <> all (v_accounts))$q$);

-- The caller has claimed the key, locked the customer, and checked its own rules.
create function core.pay_company(p_key text, p_customer bigint, p_from bigint, p_kind text, p_company text,
  p_amount bigint, p_fee bigint, p_note text, p_at timestamptz default null) returns jsonb
language plpgsql set search_path = ''
as $$
declare
  v_bank uuid := core.current_bank();
  v_posting core.posting;
  t core.transfers;
begin
  if not exists (select 1 from core.accounts
      where bank_id = v_bank and id = p_from and customer_id = p_customer and product_code <> 'goal') then
    return '{"code": "account_not_found"}';
  end if;
  t.from_account_id := p_from;
  t.to_account_id := (select account_id from core.companies where bank_id = v_bank and code = p_company);
  t.amount := p_amount;
  t.fee := p_fee;
  v_posting := core.post_journal(p_key, case p_kind when 'bill' then 'bill_payment' else 'card_purchase' end,
    case p_kind when 'bill' then 'BIL' else 'CRD' end, core.transfer_entries(t), 'customer:' || p_customer, p_posted_at => p_at);
  if v_posting.code <> 'ok' then
    return jsonb_build_object('code', v_posting.code);
  end if;
  insert into core.transfers (bank_id, kind, status, from_account_id, to_account_id, amount, fee, note, journal_id,
    request_key, created_by, business_date, created_at)
  select v_bank, p_kind, 'completed', p_from, t.to_account_id, p_amount, p_fee, p_note, j.id, p_key,
    'customer:' || p_customer, j.business_date, j.posted_at
  from core.journals as j where j.bank_id = v_bank and j.id = v_posting.journal_id
  returning * into t;
  perform core.signal(p_customer, t.id, 'completed');
  return core.posting_json(v_posting) || jsonb_build_object('transferId', t.id);
end;
$$;

-- Bills ----------------------------------------------------------------------

create function core.pay_bill(p_key text, p_customer bigint, p_bill bigint, p_from bigint) returns jsonb
language plpgsql set search_path = ''
as $$
declare
  v_bank uuid := core.current_bank();
  v_saved jsonb := core.claim(p_key, 'pay_bill', jsonb_build_object('bill', p_bill, 'from', p_from), 'customer:' || p_customer);
  b core.bills;
  v_result jsonb;
begin
  if v_saved is not null then
    return v_saved;
  end if;
  perform 1 from core.customers where bank_id = v_bank and id = p_customer for no key update;
  select * into b from core.bills where bank_id = v_bank and id = p_bill and customer_id = p_customer for update;
  v_result := case when b.id is null then '{"code": "bill_not_found"}'
    when b.transfer_id is not null then '{"code": "bill_paid"}'
    else core.over_own_limit(p_customer, b.amount) end;
  if v_result is null then
    v_result := core.pay_company(p_key, p_customer, p_from, 'bill', b.company_code, b.amount,
      (select fee from core.companies where bank_id = v_bank and code = b.company_code), b.number);
    if v_result ->> 'code' = 'ok' then
      update core.bills set transfer_id = (v_result ->> 'transferId')::bigint where bank_id = v_bank and id = b.id;
    end if;
  end if;
  return core.finish(p_key, v_result);
end;
$$;

-- The number of this customer at a company. Nobody types one.
create function core.service_number(p_prefix text, p_customer bigint) returns text
language sql immutable set search_path = ''
as $$ select p_prefix || '-' || lpad((p_customer * 7919 % 1000000)::text, 6, '0') $$;

create function core.top_up(p_key text, p_customer bigint, p_from bigint, p_amount bigint) returns jsonb
language plpgsql set search_path = ''
as $$
declare
  v_bank uuid := core.current_bank();
  v_saved jsonb := core.claim(p_key, 'top_up', jsonb_build_object('from', p_from, 'amount', p_amount), 'customer:' || p_customer);
  v_company core.companies;
  v_result jsonb;
begin
  if v_saved is not null then
    return v_saved;
  end if;
  perform 1 from core.customers where bank_id = v_bank and id = p_customer for no key update;
  select * into v_company from core.companies where bank_id = v_bank and kind = 'phone' order by code limit 1;
  v_result := case when v_company.code is null then '{"code": "not_found"}'
    when p_amount is null or p_amount <> all (string_to_array(core.setting('top_up_amounts'), ',')::bigint[])
      then '{"code": "invalid_amount"}'
    else core.over_own_limit(p_customer, p_amount) end;
  return core.finish(p_key, coalesce(v_result, core.pay_company(p_key, p_customer, p_from, 'bill', v_company.code,
    p_amount, v_company.fee, core.service_number(v_company.prefix, p_customer))));
end;
$$;

-- The card -------------------------------------------------------------------

create function core.card_spent_today(p_customer bigint) returns bigint
language sql stable set search_path = ''
as $$
  select coalesce(sum(t.amount), 0)::bigint from core.transfers as t
  join core.accounts as a on a.bank_id = t.bank_id and a.id = t.from_account_id
  where t.bank_id = core.current_bank() and a.customer_id = p_customer and t.kind = 'card' and t.status = 'completed'
    and t.business_date = (select business_date from core.banks where id = core.current_bank());
$$;

-- A shop asks for money, as its terminal would.
create function core.card_purchase(p_key text, p_customer bigint, p_shop text) returns jsonb
language plpgsql set search_path = ''
as $$
declare
  v_bank uuid := core.current_bank();
  v_saved jsonb := core.claim(p_key, 'card_purchase', jsonb_build_object('shop', p_shop), 'customer:' || p_customer);
  v_shop core.companies;
  c core.cards;
  v_left bigint;
  v_result jsonb;
begin
  if v_saved is not null then
    return v_saved;
  end if;
  perform 1 from core.customers where bank_id = v_bank and id = p_customer for no key update;
  select * into v_shop from core.companies where bank_id = v_bank and code = p_shop and kind = 'shop';
  select * into c from core.cards where bank_id = v_bank and customer_id = p_customer;
  v_left := greatest(c.limit_daily - core.card_spent_today(p_customer), 0);
  v_result := case when v_shop.code is null then '{"code": "not_found"}'
    when c.id is null then '{"code": "no_card"}'
    when c.status = 'blocked' then '{"code": "card_blocked"}'
    when v_shop.price > c.limit_each then jsonb_build_object('code', 'card_limit_each', 'maximum', c.limit_each)
    when v_shop.price > v_left then jsonb_build_object('code', 'card_limit_daily', 'remaining', v_left) end;
  return core.finish(p_key, coalesce(v_result, core.pay_company(p_key, p_customer, c.account_id, 'card', v_shop.code,
    v_shop.price, 0, '')));
end;
$$;

-- Whoever blocked the card is the one who can open it again.
create function core.set_card_block(p_customer bigint, p_blocked boolean, p_actor text, p_reason text default null) returns jsonb
language plpgsql set search_path = ''
as $$
declare
  v_bank uuid := core.current_bank();
  c core.cards;
  v_by_staff boolean := p_actor like 'staff:%';
begin
  select * into c from core.cards where bank_id = v_bank and customer_id = p_customer for update;
  if c.id is null then
    return '{"code": "no_card"}';
  elsif p_blocked is null then
    return '{"code": "not_allowed"}';
  elsif p_blocked and c.status = 'blocked' and (not v_by_staff or c.blocked_by like 'staff:%')
      or not p_blocked and c.status = 'active' then
    return '{"code": "ok"}';
  elsif not p_blocked and v_by_staff <> (c.blocked_by like 'staff:%') then
    return jsonb_build_object('code', case when v_by_staff then 'blocked_by_customer' else 'blocked_by_bank' end);
  end if;
  update core.cards set status = case when p_blocked then 'blocked' else 'active' end,
    blocked_by = case when p_blocked then p_actor end where bank_id = v_bank and id = c.id;
  perform core.audit(p_actor, case when p_blocked then 'card.blocked' else 'card.unblocked' end, 'customer:' || p_customer,
    null, jsonb_strip_nulls(jsonb_build_object('reason', p_reason)));
  if v_by_staff then
    perform core.notify(p_customer, case when p_blocked then 'card_blocked' else 'card_unblocked' end, null, '{}');
  end if;
  perform core.signal(p_customer, null, 'card');
  return '{"code": "ok"}';
end;
$$;

-- Savings goals --------------------------------------------------------------

create function core.create_goal(p_key text, p_customer bigint, p_name text, p_target bigint) returns jsonb
language plpgsql set search_path = ''
as $$
declare
  v_bank uuid := core.current_bank();
  v_actor text := 'customer:' || p_customer;
  v_name text := left(trim(coalesce(p_name, '')), 40);
  v_saved jsonb := core.claim(p_key, 'create_goal', jsonb_build_object('name', v_name, 'target', p_target), v_actor);
  v_account bigint;
  v_goal bigint;
  v_code text;
begin
  if v_saved is not null then
    return v_saved;
  end if;
  perform 1 from core.customers where bank_id = v_bank and id = p_customer for no key update;
  v_code := case when v_name = '' then 'name_required'
    when p_target is null or p_target <= 0 or p_target > 1000000000000 then 'invalid_amount'
    when (select count(*) from core.goals as g join core.accounts as a on a.bank_id = g.bank_id and a.id = g.account_id
      where g.bank_id = v_bank and g.customer_id = p_customer and a.status <> 'closed')
      >= core.setting('goals_max')::int then 'too_many_goals' end;
  if v_code is not null then
    return core.finish(p_key, jsonb_build_object('code', v_code));
  end if;
  v_account := core.open_account(p_customer, 'goal');
  insert into core.goals (bank_id, customer_id, account_id, name, target)
  values (v_bank, p_customer, v_account, v_name, p_target) returning id into v_goal;
  perform core.audit(v_actor, 'account.opened', 'account:' || v_account, null, jsonb_build_object('product', 'goal'));
  return core.finish(p_key, jsonb_build_object('code', 'ok', 'goalId', v_goal));
end;
$$;

-- "in" puts money aside, "out" takes some back, "close" takes all and ends the goal.
create function core.move_goal(p_key text, p_customer bigint, p_goal bigint, p_account bigint, p_action text,
  p_amount bigint) returns jsonb
language plpgsql set search_path = ''
as $$
declare
  v_bank uuid := core.current_bank();
  v_actor text := 'customer:' || p_customer;
  v_saved jsonb := core.claim(p_key, 'move_goal', jsonb_build_object('goal', p_goal, 'account', p_account,
    'action', p_action, 'amount', p_amount), v_actor);
  v_amount bigint := p_amount;
  g core.goals;
  v_posting core.posting;
  v_code text;
begin
  if v_saved is not null then
    return v_saved;
  end if;
  perform 1 from core.customers where bank_id = v_bank and id = p_customer for no key update;
  select x.* into g from core.goals as x join core.accounts as a on a.bank_id = x.bank_id and a.id = x.account_id
  where x.bank_id = v_bank and x.id = p_goal and x.customer_id = p_customer and a.status <> 'closed';
  if p_action = 'close' then
    -- In ID order, as posting does.
    perform 1 from core.account_balances where bank_id = v_bank and account_id in (g.account_id, p_account)
    order by account_id for update;
    select ledger into v_amount from core.account_balances where bank_id = v_bank and account_id = g.account_id;
  end if;
  v_code := case when g.id is null then 'goal_not_found'
    when p_action is null or p_action not in ('in', 'out', 'close') then 'not_allowed'
    when not exists (select 1 from core.accounts where bank_id = v_bank and id = p_account
      and customer_id = p_customer and product_code <> 'goal') then 'account_not_found'
    when p_action <> 'close' and (v_amount is null or v_amount <= 0) then 'invalid_amount' end;
  if v_code is null and v_amount > 0 then
    v_posting := core.post_journal(p_key, case p_action when 'in' then 'goal_in' else 'goal_out' end, 'SAV', array[
      (null, case p_action when 'in' then p_account else g.account_id end, 'debit', v_amount),
      (null, case p_action when 'in' then g.account_id else p_account end, 'credit', v_amount)]::core.entry[], v_actor);
    v_code := nullif(v_posting.code, 'ok');
  end if;
  if v_code is null and p_action = 'close' then
    v_code := nullif(core.set_account_status(g.account_id, 'closed', null, v_actor), 'ok');
  end if;
  if v_code is not null then
    if v_posting.journal_id is not null then
      raise exception 'goal % could not be closed: %', g.id, v_code;
    end if;
    return core.finish(p_key, jsonb_build_object('code', v_code));
  end if;
  perform core.signal(p_customer, null, 'posted');
  return core.finish(p_key, case when v_posting.journal_id is null then jsonb_build_object('code', 'ok')
    else core.posting_json(v_posting) end || jsonb_build_object('goalId', g.id));
end;
$$;

create function core.goal_numbers(p_customer bigint) returns text[]
language sql stable set search_path = ''
as $$
  select array(select number from core.accounts
    where bank_id = core.current_bank() and customer_id = p_customer and product_code = 'goal');
$$;
create function core.goal_name(p_journal bigint) returns text
language sql stable set search_path = ''
as $$
  select g.name from core.journal_lines as l join core.goals as g on g.bank_id = l.bank_id and g.account_id = l.account_id
  where l.bank_id = core.current_bank() and l.journal_id = p_journal limit 1;
$$;

-- Goals are not among the five accounts a customer can have, and never the
-- account that takes the rest of a closed one.
select pg_temp.patch('core.add_account(bigint, text, text)',
  $q$elsif not exists (select 1 from core.products where bank_id = v_bank and code = p_product) then$q$,
  $q$elsif p_product = 'goal' or not exists (select 1 from core.products where bank_id = v_bank and code = p_product) then$q$);
select pg_temp.patch('core.add_account(bigint, text, text)', $q$and status <> 'closed') >= c_max$q$,
  $q$and status <> 'closed' and product_code <> 'goal') >= c_max$q$);
select pg_temp.patch('core.request_closing(text, bigint, text, text)', $q$and id <> p_account and status = 'active';$q$,
  $q$and id <> p_account and status = 'active' and product_code <> 'goal';$q$);
-- The card follows the money, and scheduled transfers end with their account.
select pg_temp.patch('core.close_account(text, core.approval_requests, text, timestamptz)',
  '    perform core.signal_account(v_to);',
  $q$    update core.cards set account_id = v_to where bank_id = q.bank_id and account_id = q.account_id;
    update core.scheduled_transfers set status = 'cancelled', next_date = null
    where bank_id = q.bank_id and from_account_id = q.account_id and status = 'active';
    perform core.signal_account(v_to);$q$);

-- Scheduled transfers --------------------------------------------------------

-- The first date after "p_after", always counted from the first one, so a
-- transfer on the 31st goes out on the last day of shorter months.
create function core.next_run(p_first date, p_repeat text, p_after date) returns date
language sql immutable set search_path = ''
as $$
  select case
    when p_first > p_after then p_first
    when p_repeat = 'weekly' then p_first + 7 * ((p_after - p_first) / 7 + 1)
    when p_repeat = 'monthly' then (
      select min(d) from (
        select (p_first + make_interval(months => n))::date as d
        from generate_series(((extract(year from p_after) - extract(year from p_first)) * 12
          + extract(month from p_after) - extract(month from p_first))::int, 1200) as n limit 3) as x
      where d > p_after) end;
$$;

-- Everything that can be known on the day it is set up. The balance and the
-- daily limits are for the day it runs.
create function core.check_schedule(p_from bigint, p_kind text, p_bank text, p_number text, p_amount bigint,
  p_repeat text, p_date date) returns jsonb
language plpgsql stable set search_path = ''
as $$
declare
  v_bank uuid := core.current_bank();
  v_today date := (select business_date from core.banks where id = v_bank);
  v_limits core.limits;
  v_check jsonb;
begin
  select * into v_limits from core.limits where bank_id = v_bank and transfer_kind = p_kind
    and p_kind in ('internal', 'instant', 'clearing');
  if v_limits.transfer_kind is null then
    return '{"code": "invalid_kind"}';
  elsif p_repeat is null or p_repeat not in ('once', 'weekly', 'monthly')
      or p_date is null or p_date < v_today or p_date > v_today + 365 then
    return '{"code": "invalid_date"}';
  elsif p_amount >= v_limits.approval_from then
    return jsonb_build_object('code', 'too_large_to_schedule', 'below', v_limits.approval_from);
  end if;
  v_check := core.check_bank_rules(p_from, p_kind, p_bank, p_number, p_amount);
  if v_check ->> 'code' not in ('ok', 'daily_limit') then
    return v_check;
  end if;
  return jsonb_build_object('code', 'ok', 'fee', v_limits.fee, 'total', p_amount + v_limits.fee,
    'name', case when p_kind = 'internal' then (select c.full_name from core.accounts as a
      join core.customers as c on c.bank_id = a.bank_id and c.id = a.customer_id
      where a.bank_id = v_bank and a.number = p_number) else v_check ->> 'name' end,
    'dates', (select jsonb_agg(d) from (values (p_date), (core.next_run(p_date, p_repeat, p_date)),
      (core.next_run(p_date, p_repeat, core.next_run(p_date, p_repeat, p_date)))) as x (d) where d is not null));
end;
$$;

create function core.create_schedule(p_key text, p_customer bigint, p_from bigint, p_kind text, p_bank text,
  p_number text, p_amount bigint, p_note text, p_repeat text, p_date date) returns jsonb
language plpgsql set search_path = ''
as $$
declare
  v_bank uuid := core.current_bank();
  v_saved jsonb := core.claim(p_key, 'create_schedule', jsonb_build_object('from', p_from, 'kind', p_kind, 'bank', p_bank,
    'to', p_number, 'amount', p_amount, 'note', p_note, 'repeat', p_repeat, 'date', p_date), 'customer:' || p_customer);
  v_check jsonb;
  v_id bigint;
begin
  if v_saved is not null then
    return v_saved;
  end if;
  perform 1 from core.customers where bank_id = v_bank and id = p_customer for no key update;
  v_check := case when (select count(*) from core.scheduled_transfers where bank_id = v_bank and customer_id = p_customer
      and status = 'active') >= core.setting('schedules_max')::int then '{"code": "too_many_schedules"}'
    else core.check_schedule(p_from, p_kind, p_bank, p_number, p_amount, p_repeat, p_date) end;
  if v_check ->> 'code' <> 'ok' then
    return core.finish(p_key, v_check);
  end if;
  insert into core.scheduled_transfers (bank_id, customer_id, from_account_id, kind, to_account_id, other_bank,
    other_number, other_name, amount, note, repeat, first_date, next_date)
  select v_bank, p_customer, p_from, p_kind,
    case when p_kind = 'internal' then core.account_id(p_number) end,
    case when p_kind <> 'internal' then p_bank end, case when p_kind <> 'internal' then p_number end,
    case when p_kind <> 'internal' then v_check ->> 'name' end, p_amount, coalesce(p_note, ''), p_repeat, p_date, p_date
  returning id into v_id;
  return core.finish(p_key, jsonb_build_object('code', 'ok', 'scheduleId', v_id));
end;
$$;

-- Sends everything that is due, once per date: the date is part of the key.
create function core.run_schedules(p_actor text) returns jsonb
language plpgsql set search_path = ''
as $$
declare
  v_bank uuid := core.current_bank();
  v_today date := (select business_date from core.banks where id = v_bank);
  v_customers bigint[];
  s core.scheduled_transfers;
  v_due date;
  v_result jsonb;
  v_done int := 0;
  v_failed int := 0;
begin
  perform pg_advisory_xact_lock(hashtextextended(v_bank::text || ':schedules', 0));
  -- This pays for many people in one transaction, so it takes every lock before
  -- the first payment. Someone who is busy right now stays for the next run.
  v_customers := array(select c.id from core.customers as c where c.bank_id = v_bank and c.id in (
      select customer_id from core.scheduled_transfers where bank_id = v_bank and status = 'active' and next_date <= v_today)
    order by c.id for no key update skip locked);
  perform 1 from core.account_balances where bank_id = v_bank and account_id in (
    select x.id from core.scheduled_transfers as d, unnest(array[d.from_account_id, d.to_account_id]) as x (id)
    where d.bank_id = v_bank and d.status = 'active' and d.next_date <= v_today and d.customer_id = any (v_customers))
  order by account_id for update;

  for s in
    select * from core.scheduled_transfers where bank_id = v_bank and status = 'active' and next_date <= v_today
      and customer_id = any (v_customers) order by next_date, id for update
  loop
    v_due := s.next_date;
    while v_due <= v_today loop
      v_result := core.send_transfer('schedule:' || s.id || ':' || v_due, s.from_account_id, s.kind, s.other_bank,
        coalesce(s.other_number, (select number from core.accounts where bank_id = v_bank and id = s.to_account_id)),
        s.amount, s.note, 'customer:' || s.customer_id);
      if v_result ->> 'code' in ('ok', 'held') then
        v_done := v_done + 1;
      else
        v_failed := v_failed + 1;
      end if;
      perform core.notify(s.customer_id, case when v_result ->> 'code' in ('ok', 'held') then 'schedule_paid' else 'schedule_failed' end,
        (v_result ->> 'transferId')::bigint, jsonb_build_object('amount', s.amount, 'reason', v_result ->> 'code', 'name',
          coalesce(s.other_name, (select c.full_name from core.accounts as a join core.customers as c
            on c.bank_id = a.bank_id and c.id = a.customer_id where a.bank_id = v_bank and a.id = s.to_account_id))));
      update core.scheduled_transfers set last_date = v_due, last_code = v_result ->> 'code',
        last_transfer_id = (v_result ->> 'transferId')::bigint, next_date = core.next_run(first_date, repeat, v_due),
        status = case when core.next_run(first_date, repeat, v_due) is null then 'finished' else 'active' end
      where bank_id = v_bank and id = s.id returning next_date into v_due;
    end loop;
    perform core.signal(s.customer_id, null, 'posted');
  end loop;
  if v_done + v_failed > 0 then
    perform core.audit(p_actor, 'schedules.run', 'schedules:0', null,
      jsonb_build_object('succeeded', v_done, 'refused', v_failed));
  end if;
  return jsonb_build_object('code', 'ok', 'done', v_done, 'failed', v_failed, 'left', (select count(*)
    from core.scheduled_transfers where bank_id = v_bank and status = 'active' and next_date <= v_today));
end;
$$;

-- What the demo adds ---------------------------------------------------------

-- The companies, as customers with an account each.
create function core.add_companies() returns void
language plpgsql set search_path = ''
as $$
declare
  v_bank uuid := core.current_bank();
  v_customer bigint;
  c record;
begin
  for c in select * from (values
    ('listrik', 'Listrik Contoh', 'electricity', 'LC', 2500, 186500), ('seluler', 'Seluler Contoh', 'phone', 'SC', 0, 25000),
    ('kampus', 'Kampus Contoh', 'account', 'KC', 1000, 1250000), ('kopi', 'Kopi Contoh', 'shop', 'KP', 0, 38000),
    ('toko', 'Toko Contoh', 'shop', 'TC', 0, 475000), ('elektronik', 'Elektronik Contoh', 'shop', 'EC', 0, 7250000))
    as x (code, name, kind, prefix, fee, price)
  loop
    insert into core.customers (bank_id, cif, full_name, national_id, birth_date, is_company)
    select v_bank, 'CIF' || lpad((count(*) + 1)::text, 6, '0'), c.name,
      '00' || lpad((98000000000000 + count(*))::text, 14, '0'), '2000-01-01', true
    from core.customers where bank_id = v_bank returning id into v_customer;
    insert into core.companies (bank_id, code, name, kind, account_id, prefix, fee, price)
    values (v_bank, c.code, c.name, c.kind, core.open_account(v_customer, 'current'), c.prefix, c.fee, c.price);
  end loop;
end;
$$;

-- A card and two bills for someone a visitor can play.
create function core.add_extras(p_customer bigint, p_account bigint) returns void
language sql set search_path = ''
as $$
  insert into core.cards (bank_id, customer_id, account_id, number, expires_on, limit_each, limit_daily)
  select b.id, p_customer, p_account, x.d || (core.luhn_digit(x.d)::int + 5) % 10,
    (b.business_date + interval '3 years')::date, core.setting('card_limit_each')::bigint, core.setting('card_limit_daily')::bigint
  from core.banks as b, (select '00' || lpad((p_customer * 104729 % 10000000000000)::text, 13, '0')) as x (d)
  where b.id = core.current_bank();
  insert into core.bills (bank_id, customer_id, company_code, number, amount, due_date)
  select c.bank_id, p_customer, c.code, core.service_number(c.prefix, p_customer),
    c.price + (p_customer % 7) * 12500, b.business_date + case c.kind when 'electricity' then 5 else 12 end
  from core.companies as c join core.banks as b on b.id = c.bank_id
  where c.bank_id = core.current_bank() and c.kind in ('electricity', 'account') order by c.kind desc;
$$;
select pg_temp.patch('core.register(integer, text, text)', '  return v_account;',
  $q$  perform core.add_extras(v_id, (v_account ->> 'accountId')::bigint);
  return v_account;$q$);
select pg_temp.patch('core.register(integer, text, text)', 'where bank_id = v_bank and not is_test) >= c_max',
  'where bank_id = v_bank and not is_test and not is_company) >= c_max');

grant execute on function core.own_sent_today(bigint, bigint), core.over_own_limit(bigint, bigint, bigint),
  core.check_sending(bigint, text, text, text, bigint, bigint, timestamptz),
  core.pay_company(text, bigint, bigint, text, text, bigint, bigint, text, timestamptz),
  core.pay_bill(text, bigint, bigint, bigint), core.service_number(text, bigint), core.top_up(text, bigint, bigint, bigint),
  core.card_spent_today(bigint), core.card_purchase(text, bigint, text), core.set_card_block(bigint, boolean, text, text),
  core.create_goal(text, bigint, text, bigint), core.move_goal(text, bigint, bigint, bigint, text, bigint),
  core.goal_numbers(bigint), core.goal_name(bigint), core.next_run(date, text, date),
  core.check_schedule(bigint, text, text, text, bigint, text, date),
  core.create_schedule(text, bigint, bigint, text, text, text, bigint, text, text, date),
  core.run_schedules(text), core.add_companies(), core.add_extras(bigint, bigint) to bank_api;
