-- What the apps can call for QR, bills, the card, goals, schedules, and limits.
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

-- What customers see ---------------------------------------------------------

-- Null when the customer set no limit.
create function core.own_left(p_customer bigint) returns bigint
language sql stable set search_path = ''
as $$
  select greatest(daily_limit - core.own_sent_today(p_customer), 0) from core.customers
  where bank_id = core.current_bank() and id = p_customer and daily_limit is not null;
$$;

select pg_temp.patch('core.accounts_of(bigint)', $q$'minimum', p.min_balance,$q$, $q$'minimum', p.min_balance,
    'goal', (select name from core.goals where bank_id = a.bank_id and account_id = a.id),$q$);

-- The accounts a customer pays from. Goals are shown on their own.
create function core.spendable(p_customer bigint) returns jsonb
language sql stable set search_path = ''
as $$
  select coalesce(jsonb_agg(a), '[]') from jsonb_array_elements(core.accounts_of(p_customer)) as a
  where a ->> 'product' <> 'goal';
$$;
create function core.goals_json(p_customer bigint) returns jsonb
language sql stable set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'name', g.name, 'target', g.target, 'saved', b.ledger,
    'left', greatest(g.target - b.ledger, 0), 'percent', least(b.ledger * 100 / g.target, 100),
    'accountId', a.id, 'number', a.number, 'status', a.status) order by g.id), '[]')
  from core.goals as g
  join core.accounts as a on a.bank_id = g.bank_id and a.id = g.account_id
  join core.account_balances as b on b.bank_id = a.bank_id and b.account_id = a.id
  where g.bank_id = core.current_bank() and g.customer_id = p_customer and a.status <> 'closed';
$$;
create function core.bill_json(b core.bills) returns jsonb
language sql stable set search_path = ''
as $$
  select jsonb_build_object('id', b.id, 'company', c.name, 'kind', c.kind, 'number', b.number, 'amount', b.amount,
    'fee', c.fee, 'total', b.amount + c.fee, 'dueDate', b.due_date, 'transferId', b.transfer_id)
  from core.companies as c where c.bank_id = b.bank_id and c.code = b.company_code;
$$;
create function core.schedule_json(s core.scheduled_transfers) returns jsonb
language sql stable set search_path = ''
as $$
  select jsonb_build_object('id', s.id, 'kind', s.kind, 'amount', s.amount, 'note', s.note, 'repeat', s.repeat,
    'nextDate', s.next_date, 'status', s.status, 'lastDate', s.last_date, 'lastCode', s.last_code,
    'lastTransferId', s.last_transfer_id, 'from', core.account_json(s.from_account_id) - 'available',
    'to', case when s.kind = 'internal' then (select jsonb_build_object('name', c.full_name, 'number', a.number, 'bank', null)
        from core.accounts as a join core.customers as c on c.bank_id = a.bank_id and c.id = a.customer_id
        where a.bank_id = s.bank_id and a.id = s.to_account_id)
      else jsonb_build_object('name', s.other_name, 'number', s.other_number,
        'bank', (select name from core.other_banks where bank_id = s.bank_id and code = s.other_bank)) end);
$$;
create function core.card_json(p_customer bigint, p_whole boolean) returns jsonb
language sql stable set search_path = ''
as $$
  select jsonb_build_object('number', case when p_whole then c.number else right(c.number, 4) end, 'expiresOn', c.expires_on,
    'status', c.status, 'blockedBy', split_part(c.blocked_by, ':', 1), 'limitEach', c.limit_each, 'limitDaily', c.limit_daily,
    'usedToday', core.card_spent_today(p_customer),
    'account', (select number from core.accounts where bank_id = c.bank_id and id = c.account_id))
  from core.cards as c where c.bank_id = core.current_bank() and c.customer_id = p_customer;
$$;

select pg_temp.patch('api.home()', 'v_accounts := core.accounts_of(v_customer);', 'v_accounts := core.spendable(v_customer);');
select pg_temp.patch('api.home()', 'from core.customer_activity(v_customer) order by',
  'from core.customer_activity(v_customer) where account_number <> all ((select core.goal_numbers(v_customer))::text[]) order by');
select pg_temp.patch('api.home()', $q$    'unread', (select$q$, $q$    'goals', core.goals_json(v_customer),
    -- What leaves the account soon.
    'upcoming', (select coalesce(jsonb_agg(to_jsonb(u) order by u.date, u.kind, u.id), '[]') from (
      select 'schedule' as kind, s.id, core.schedule_json(s) -> 'to' ->> 'name' as name, s.amount, s.next_date as date
      from core.scheduled_transfers as s where s.bank_id = core.current_bank() and s.customer_id = v_customer and s.status = 'active'
      union all
      select 'bill', b.id, core.bill_json(b) ->> 'company', (core.bill_json(b) ->> 'total')::bigint, b.due_date
      from core.bills as b where b.bank_id = core.current_bank() and b.customer_id = v_customer and b.transfer_id is null
      order by 5, 1, 2 limit 3) as u),
    'unread', (select$q$);
select pg_temp.patch('api.transfer_options()', $q$'accounts', core.accounts_of(v_customer),$q$,
  $q$'accounts', core.spendable(v_customer),
    'today', (select business_date from core.banks where id = v_bank),$q$);
select pg_temp.patch('api.transfer_options()', $q$'dailyLeft', greatest(v_limits.max_daily - core.sent_today(v_customer), 0),$q$,
  $q$'dailyLeft', least(greatest(v_limits.max_daily - core.sent_today(v_customer), 0), core.own_left(v_customer)),
    'ownLeft', core.own_left(v_customer),$q$);
select pg_temp.patch('api.review_transfer(bigint, text, bigint, text, text)',
  'jsonb_array_elements(core.accounts_of(v_customer))', 'jsonb_array_elements(core.spendable(v_customer))');
select pg_temp.patch('api.find_recipient(text, text)', 'where a.bank_id = core.current_bank() and a.number = p_number;',
  $q$where a.bank_id = core.current_bank() and a.number = p_number and a.product_code <> 'goal';$q$);
select pg_temp.patch('api.review_counter(text, text, text, bigint)',
  $q$core.check_transfer((v_account ->> 'id')::bigint, p_to_number, p_amount)$q$,
  $q$core.check_sending((v_account ->> 'id')::bigint, 'internal', null, p_to_number, p_amount)$q$);

-- Putting money aside is one line in the activity, with the goal's name.
select pg_temp.patch('core.activity_page(bigint, text, text, bigint, timestamptz, text)',
  'where (p_direction is null or a.direction = p_direction)',
  'where (p_direction is null or a.direction = p_direction)
        and (p_account is not null or a.account_number <> all ((select core.goal_numbers(p_customer))::text[]))');
select pg_temp.patch('core.customer_activity(bigint)', 'coalesce(oc.full_name, t.other_name, s.other_name),',
  $q$coalesce(oc.full_name, t.other_name, s.other_name,
      case when j.kind in ('goal_in', 'goal_out') then core.goal_name(j.id) end),$q$);
select pg_temp.patch('core.customer_slip(bigint, text)', $q$'name', c.full_name, 'number', a.number$q$,
  $q$'name', coalesce(
        (select g.name from core.goals as g where g.bank_id = a.bank_id and g.account_id = a.id), c.full_name), 'number', a.number$q$);
select pg_temp.patch('core.customer_slip(bigint, text)',
  $q$'direction', max(case when a.customer_id = p_customer then$q$,
  $q$'direction', max(case when a.customer_id = p_customer and a.product_code <> 'goal' then$q$);
create or replace function core.with_slip(p_customer bigint, p_result jsonb) returns jsonb
language sql stable set search_path = ''
as $$
  select case when p_result ? 'transferId'
      then p_result || jsonb_build_object('slip', core.customer_slip(p_customer, 't' || (p_result ->> 'transferId')))
    when p_result ? 'journalId'
      then p_result || jsonb_build_object('slip', core.customer_slip(p_customer, 'j' || (p_result ->> 'journalId')))
    else p_result end;
$$;

-- The PIN for a request with a key. Null: go on. A repeated request only reads
-- its first answer, and a wrong PIN does not use up the key.
create function core.confirm(p_customer bigint, p_key text, p_pin text) returns jsonb
language plpgsql set search_path = ''
as $$
declare
  v_pin jsonb;
begin
  if p_key is null then
    return '{"code": "invalid_key"}';
  elsif exists (select 1 from core.idempotency_keys where bank_id = core.current_bank() and key = p_key) then
    return null;
  end if;
  v_pin := core.verify_pin(p_customer, p_pin);
  return case when v_pin ->> 'code' <> 'ok' then v_pin end;
end;
$$;

-- QR -------------------------------------------------------------------------

-- "IMBANG:" keeps every other app from reading it as a payment code.
create function api.my_qr(p_account bigint, p_amount bigint default null) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
  v_account jsonb;
begin
  if v_customer is null then
    return core.no_customer();
  elsif p_amount <= 0 or p_amount > 1000000000 then
    return '{"code": "invalid_amount"}';
  end if;
  select a into v_account from jsonb_array_elements(core.spendable(v_customer)) as a where (a ->> 'id')::bigint = p_account;
  if v_account is null then
    return '{"code": "account_not_found"}';
  end if;
  return jsonb_build_object('code', 'ok', 'text', 'IMBANG:' || (v_account ->> 'number') || coalesce(':' || p_amount, ''),
    'number', v_account -> 'number', 'amount', p_amount,
    'name', (select full_name from core.customers where bank_id = core.current_bank() and id = v_customer));
end;
$$;
create function api.read_qr(p_text text) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
  v_parts text[] := regexp_match(upper(trim(coalesce(p_text, ''))), '^IMBANG:([0-9]{10})(?::([1-9][0-9]{0,9}))?$');
  v_found jsonb;
begin
  if v_customer is null then
    return core.no_customer();
  elsif v_parts is null then
    return '{"code": "invalid_qr"}';
  end if;
  v_found := api.find_recipient(v_parts[1]);
  return case when v_found ->> 'code' = 'ok' then v_found || jsonb_build_object('amount', v_parts[2]::bigint) else v_found end;
end;
$$;

-- Bills ----------------------------------------------------------------------

create function api.bills() returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
begin
  if v_customer is null then
    return core.no_customer();
  end if;
  return jsonb_build_object('code', 'ok', 'accounts', core.spendable(v_customer),
    'unpaid', (select coalesce(jsonb_agg(core.bill_json(b) order by b.due_date, b.id), '[]') from core.bills as b
      where b.bank_id = core.current_bank() and b.customer_id = v_customer and b.transfer_id is null),
    'paid', (select coalesce(jsonb_agg(core.bill_json(b) order by b.transfer_id desc), '[]') from core.bills as b
      where b.bank_id = core.current_bank() and b.customer_id = v_customer and b.transfer_id is not null),
    'topUp', (select jsonb_build_object('company', c.name, 'number', core.service_number(c.prefix, v_customer),
        'choices', (select jsonb_agg(jsonb_build_object('amount', a::bigint, 'fee', c.fee, 'total', a::bigint + c.fee) order by a::bigint)
          from unnest(string_to_array(core.setting('top_up_amounts'), ',')) as a))
      from core.companies as c where c.bank_id = core.current_bank() and c.kind = 'phone' order by c.code limit 1));
end;
$$;
create function api.pay_bill(p_key uuid, p_bill bigint, p_from bigint, p_pin text) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
  v_key text := 'app:' || v_customer || ':' || p_key;
  v_result jsonb;
begin
  if v_customer is null then
    return core.no_customer();
  end if;
  v_result := coalesce(core.confirm(v_customer, v_key, p_pin),
    core.pay_bill(v_key, v_customer, p_bill, p_from));
  -- Read in a statement of its own, which sees what was just posted.
  return core.with_slip(v_customer, v_result);
end;
$$;
create function api.top_up(p_key uuid, p_from bigint, p_amount bigint, p_pin text) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
  v_key text := 'app:' || v_customer || ':' || p_key;
  v_result jsonb;
begin
  if v_customer is null then
    return core.no_customer();
  end if;
  v_result := coalesce(core.confirm(v_customer, v_key, p_pin),
    core.top_up(v_key, v_customer, p_from, p_amount));
  -- Read in a statement of its own, which sees what was just posted.
  return core.with_slip(v_customer, v_result);
end;
$$;

-- The card -------------------------------------------------------------------

create function api.card() returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
begin
  if v_customer is null then
    return core.no_customer();
  end if;
  return jsonb_build_object('code', 'ok', 'card', core.card_json(v_customer, true),
    'name', (select full_name from core.customers where bank_id = core.current_bank() and id = v_customer),
    'maxEach', core.setting('card_max_each')::bigint, 'maxDaily', core.setting('card_max_daily')::bigint,
    'shops', (select coalesce(jsonb_agg(jsonb_build_object('code', code, 'name', name, 'price', price) order by price), '[]')
      from core.companies where bank_id = core.current_bank() and kind = 'shop'));
end;
$$;
create function api.block_card() returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
begin
  -- Without a PIN: someone who lost their card is in a hurry.
  return case when v_customer is null then core.no_customer()
    else core.set_card_block(v_customer, true, 'customer:' || v_customer) end;
end;
$$;
create function api.unblock_card(p_pin text) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
  v_pin jsonb;
begin
  if v_customer is null then
    return core.no_customer();
  end if;
  v_pin := core.verify_pin(v_customer, p_pin);
  return case when v_pin ->> 'code' <> 'ok' then v_pin
    else core.set_card_block(v_customer, false, 'customer:' || v_customer) end;
end;
$$;
create function api.set_card_limits(p_each bigint, p_daily bigint, p_pin text) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
  v_bank uuid := core.current_bank();
  v_pin jsonb;
  c core.cards;
begin
  if v_customer is null then
    return core.no_customer();
  elsif coalesce(p_each, 0) <= 0 or coalesce(p_daily, 0) < p_each then
    return '{"code": "invalid_limit"}';
  elsif p_each > core.setting('card_max_each')::bigint or p_daily > core.setting('card_max_daily')::bigint then
    return jsonb_build_object('code', 'limit_too_high', 'maxEach', core.setting('card_max_each')::bigint,
      'maxDaily', core.setting('card_max_daily')::bigint);
  end if;
  v_pin := core.verify_pin(v_customer, p_pin);
  if v_pin ->> 'code' <> 'ok' then
    return v_pin;
  end if;
  select * into c from core.cards where bank_id = v_bank and customer_id = v_customer for update;
  if c.id is null then
    return '{"code": "no_card"}';
  end if;
  update core.cards set limit_each = p_each, limit_daily = p_daily where bank_id = v_bank and id = c.id;
  perform core.audit('customer:' || v_customer, 'card.limits', 'customer:' || v_customer,
    jsonb_build_object('each', c.limit_each, 'daily', c.limit_daily), jsonb_build_object('each', p_each, 'daily', p_daily));
  return '{"code": "ok"}';
end;
$$;
create function api.try_purchase(p_key uuid, p_shop text) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
  v_result jsonb;
begin
  if v_customer is null then
    return core.no_customer();
  elsif p_key is null then
    return '{"code": "invalid_key"}';
  end if;
  v_result := core.card_purchase('app:' || v_customer || ':' || p_key, v_customer, p_shop);
  return core.with_slip(v_customer, v_result);
end;
$$;

-- Savings goals --------------------------------------------------------------

create function api.goals() returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
begin
  return case when v_customer is null then core.no_customer() else jsonb_build_object('code', 'ok',
    'goals', core.goals_json(v_customer), 'accounts', core.spendable(v_customer),
    'maximum', core.setting('goals_max')::int) end;
end;
$$;
create function api.create_goal(p_key uuid, p_name text, p_target bigint) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
begin
  return case when v_customer is null then core.no_customer()
    when p_key is null then '{"code": "invalid_key"}'
    else core.create_goal('app:' || v_customer || ':' || p_key, v_customer, p_name, p_target) end;
end;
$$;
create function api.move_goal(p_key uuid, p_goal bigint, p_account bigint, p_action text, p_amount bigint, p_pin text) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
  v_key text := 'app:' || v_customer || ':' || p_key;
  v_result jsonb;
begin
  if v_customer is null then
    return core.no_customer();
  end if;
  v_result := coalesce(core.confirm(v_customer, v_key, p_pin),
    core.move_goal(v_key, v_customer, p_goal, p_account, p_action, p_amount));
  -- Read in a statement of its own, which sees what was just posted.
  return core.with_slip(v_customer, v_result);
end;
$$;

-- Scheduled transfers --------------------------------------------------------

create function api.schedules() returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
begin
  return case when v_customer is null then core.no_customer() else jsonb_build_object('code', 'ok',
    'items', (select coalesce(jsonb_agg(core.schedule_json(s) order by s.next_date nulls last, s.id desc), '[]')
      from core.scheduled_transfers as s where s.bank_id = core.current_bank() and s.customer_id = v_customer)) end;
end;
$$;
create function api.review_schedule(p_from bigint, p_to_number text, p_amount bigint, p_kind text, p_bank text,
  p_repeat text, p_date date) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
begin
  if v_customer is null then
    return core.no_customer();
  elsif not exists (select 1 from core.accounts where bank_id = core.current_bank() and id = p_from and customer_id = v_customer) then
    return '{"code": "account_not_found"}';
  end if;
  return core.check_schedule(p_from, p_kind, p_bank, p_to_number, p_amount, p_repeat, p_date);
end;
$$;
create function api.create_schedule(p_key uuid, p_from bigint, p_to_number text, p_amount bigint, p_note text,
  p_kind text, p_bank text, p_repeat text, p_date date, p_pin text) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
  v_key text := 'app:' || v_customer || ':' || p_key;
begin
  if v_customer is null then
    return core.no_customer();
  elsif not exists (select 1 from core.accounts where bank_id = core.current_bank() and id = p_from and customer_id = v_customer) then
    return '{"code": "account_not_found"}';
  end if;
  return coalesce(core.confirm(v_customer, v_key, p_pin), core.create_schedule(v_key, v_customer, p_from, p_kind,
    p_bank, p_to_number, p_amount, left(trim(coalesce(p_note, '')), 100), p_repeat, p_date));
end;
$$;
create function api.cancel_schedule(p_id bigint) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
begin
  if v_customer is null then
    return core.no_customer();
  end if;
  perform 1 from core.customers where bank_id = core.current_bank() and id = v_customer for no key update;
  update core.scheduled_transfers set status = 'cancelled', next_date = null
  where bank_id = core.current_bank() and id = p_id and customer_id = v_customer and status = 'active';
  return case when found or exists (select 1 from core.scheduled_transfers where bank_id = core.current_bank()
      and id = p_id and customer_id = v_customer and status = 'cancelled')
    then '{"code": "ok"}' else '{"code": "not_found"}' end;
end;
$$;

-- The customer's own daily limit ---------------------------------------------

create function api.daily_limit() returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
begin
  if v_customer is null then
    return core.no_customer();
  end if;
  return (select jsonb_build_object('code', 'ok', 'limit', c.daily_limit, 'used', core.own_sent_today(v_customer),
      'left', core.own_left(v_customer), 'bankLimit', l.max_daily)
    from core.customers as c join core.limits as l on l.bank_id = c.bank_id and l.transfer_kind = 'internal'
    where c.bank_id = core.current_bank() and c.id = v_customer);
end;
$$;
-- Null turns it off.
create function api.set_daily_limit(p_limit bigint, p_pin text) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
  v_old bigint;
  v_pin jsonb;
begin
  if v_customer is null then
    return core.no_customer();
  elsif p_limit <= 0 or p_limit > 1000000000 then
    return '{"code": "invalid_limit"}';
  end if;
  v_pin := core.verify_pin(v_customer, p_pin);
  if v_pin ->> 'code' <> 'ok' then
    return v_pin;
  end if;
  select daily_limit into v_old from core.customers where bank_id = core.current_bank() and id = v_customer for no key update;
  if v_old is distinct from p_limit then
    update core.customers set daily_limit = p_limit where bank_id = core.current_bank() and id = v_customer;
    perform core.audit('customer:' || v_customer, 'limit.changed', 'customer:' || v_customer,
      jsonb_build_object('daily', v_old), jsonb_build_object('daily', p_limit));
  end if;
  return '{"code": "ok"}';
end;
$$;

-- What staff see and do ------------------------------------------------------

create function api.block_customer_card(p_customer bigint, p_blocked boolean, p_reason text) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('customer_service');
  v_reason text := nullif(left(trim(coalesce(p_reason, '')), 200), '');
begin
  if v_staff.id is null then
    return core.no_staff();
  elsif v_reason is null then
    return '{"code": "reason_required"}';
  end if;
  return core.set_card_block(p_customer, p_blocked, 'staff:' || v_staff.id, v_reason);
end;
$$;

create function api.scheduled_payments() returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('operations', 'auditor');
  v_today date;
begin
  if v_staff.id is null then
    return core.no_staff();
  end if;
  select business_date into v_today from core.banks where id = v_staff.bank_id;
  return jsonb_build_object('code', 'ok', 'at', now(), 'date', v_today, 'canAct', v_staff.role = 'operations',
    'due', (select coalesce(jsonb_agg(core.schedule_json(s) order by s.next_date, s.id), '[]') from core.scheduled_transfers as s
      where s.bank_id = v_staff.bank_id and s.status = 'active' and s.next_date <= v_today),
    'next', (select coalesce(jsonb_agg(core.schedule_json(s) order by s.next_date, s.id), '[]') from core.scheduled_transfers as s
      where s.bank_id = v_staff.bank_id and s.status = 'active' and s.next_date > v_today),
    'ran', (select coalesce(jsonb_agg(core.schedule_json(s) order by s.last_date desc, s.id), '[]') from core.scheduled_transfers as s
      where s.bank_id = v_staff.bank_id and s.last_date is not null));
end;
$$;
create function api.run_schedules() returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('operations');
begin
  return case when v_staff.id is null then core.no_staff() else core.run_schedules('staff:' || v_staff.id) end;
end;
$$;

select pg_temp.patch('api.staff_home()', $q$      when 'operations' then jsonb_build_object($q$,
  $q$      when 'operations' then jsonb_build_object(
        'schedulesDue', (select count(*) from core.scheduled_transfers where bank_id = v_bank and status = 'active' and next_date <= v_date),$q$);
select pg_temp.patch('api.customer(bigint)', $q$    'accounts', core.accounts_of(c.id),$q$,
  $q$    'accounts', core.accounts_of(c.id), 'card', core.card_json(c.id, false), 'ownLimit', c.daily_limit,$q$);
select pg_temp.patch('api.customer(bigint)', $q$'device.added', 'device.removed')$q$,
  $q$'device.added', 'device.removed',
            'card.blocked', 'card.unblocked', 'card.limits', 'limit.changed')$q$);
select pg_temp.patch('api.search_customers(text, bigint)', $q$(not c.is_test or v_search <> '')$q$,
  $q$(not (c.is_test or c.is_company) or v_search <> '')$q$);

grant execute on function core.own_left(bigint), core.spendable(bigint), core.goals_json(bigint), core.bill_json(core.bills),
  core.schedule_json(core.scheduled_transfers), core.card_json(bigint, boolean), core.confirm(bigint, text, text) to bank_api;
grant create on schema api to bank_api;
do $$
declare
  f regprocedure;
begin
  foreach f in array array['api.my_qr(bigint, bigint)', 'api.read_qr(text)', 'api.bills()',
    'api.pay_bill(uuid, bigint, bigint, text)', 'api.top_up(uuid, bigint, bigint, text)', 'api.card()', 'api.block_card()',
    'api.unblock_card(text)', 'api.set_card_limits(bigint, bigint, text)', 'api.try_purchase(uuid, text)', 'api.goals()',
    'api.create_goal(uuid, text, bigint)', 'api.move_goal(uuid, bigint, bigint, text, bigint, text)', 'api.schedules()',
    'api.review_schedule(bigint, text, bigint, text, text, text, date)',
    'api.create_schedule(uuid, bigint, text, bigint, text, text, text, text, date, text)', 'api.cancel_schedule(bigint)',
    'api.daily_limit()', 'api.set_daily_limit(bigint, text)', 'api.block_customer_card(bigint, boolean, text)',
    'api.scheduled_payments()', 'api.run_schedules()']::regprocedure[]
  loop
    execute format('alter function %s owner to bank_api', f);
    execute format('revoke execute on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
end;
$$;
revoke create on schema api from bank_api;
