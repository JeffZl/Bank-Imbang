-- The functions the customer app calls. Each finds the customer from the
-- session, never from an argument.

-- The caller's customer record, or null. Sets the bank for this transaction.
create function core.enter_customer() returns bigint
language plpgsql set search_path = ''
as $$
declare
  v_session core.sessions := core.enter();
begin
  return v_session.customer_id;
end;
$$;

-- Why a call that needs a customer cannot go on.
create function core.no_customer() returns jsonb
language sql stable set search_path = ''
as $$
  select jsonb_build_object('code',
    case when core.current_bank() is null then 'no_sandbox' else 'no_person' end);
$$;

create function core.accounts_of(p_customer bigint) returns jsonb
language sql stable set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', a.id, 'number', a.number, 'product', a.product_code, 'status', a.status,
    'ledger', b.ledger, 'held', b.held, 'minimum', p.min_balance,
    'available', greatest(b.ledger - b.held - p.min_balance, 0)) order by a.id), '[]')
  from core.accounts as a
  join core.account_balances as b on b.bank_id = a.bank_id and b.account_id = a.id
  join core.products as p on p.bank_id = a.bank_id and p.code = a.product_code
  where a.bank_id = core.current_bank() and a.customer_id = p_customer and a.status <> 'closed';
$$;

create type core.activity as (id text, slip text, kind text, direction text, amount bigint, party text,
  party_number text, note text, status text, at timestamptz, account_number text);

-- Everything that happened on a customer's accounts: one row per ledger line,
-- plus transfers that never reached the ledger (waiting, rejected, expired).
create function core.customer_activity(p_customer bigint)
returns setof core.activity
language sql stable set search_path = ''
as $$
  select 'l' || l.id, coalesce('t' || t.id, 'j' || j.id), j.kind,
    case l.side when 'credit' then 'in' else 'out' end, l.amount, oc.full_name, o.number,
    coalesce(t.note, ''), coalesce(t.status, 'completed'), j.posted_at, a.number
  from core.accounts as a
  join core.journal_lines as l on l.bank_id = a.bank_id and l.account_id = a.id
  join core.journals as j on j.bank_id = l.bank_id and j.id = l.journal_id
  left join core.transfers as t on t.bank_id = j.bank_id and t.journal_id = j.id
  left join core.accounts as o on o.bank_id = t.bank_id
    and o.id = case l.side when 'credit' then t.from_account_id else t.to_account_id end
  left join core.customers as oc on oc.bank_id = o.bank_id and oc.id = o.customer_id
  where a.bank_id = core.current_bank() and a.customer_id = p_customer
  union all
  select 't' || t.id, 't' || t.id, 'transfer', 'out', t.amount, oc.full_name, o.number,
    t.note, t.status, t.created_at, a.number
  from core.accounts as a
  join core.transfers as t on t.bank_id = a.bank_id and t.from_account_id = a.id and t.journal_id is null
  join core.accounts as o on o.bank_id = t.bank_id and o.id = t.to_account_id
  join core.customers as oc on oc.bank_id = o.bank_id and oc.id = o.customer_id
  where a.bank_id = core.current_bank() and a.customer_id = p_customer;
$$;

create function core.activity_json(a core.activity) returns jsonb
language sql stable set search_path = ''
as $$
  select jsonb_build_object('id', a.id, 'slip', a.slip, 'kind', a.kind, 'direction', a.direction,
    'amount', a.amount, 'party', a.party, 'note', a.note, 'status', a.status, 'at', a.at,
    'day', (a.at at time zone 'Asia/Jakarta')::date, 'account', a.account_number);
$$;

-- Both sides of one transaction. Null when it is not the customer's.
create function core.customer_slip(p_customer bigint, p_slip text) returns jsonb
language plpgsql stable set search_path = ''
as $$
declare
  v_bank uuid := core.current_bank();
  v_id bigint := case when p_slip ~ '^[tj][0-9]{1,18}$' then substr(p_slip, 2)::bigint end;
begin
  if p_slip like 't%' then
    return (
      select jsonb_build_object('id', p_slip, 'kind', 'transfer', 'status', t.status,
        'direction', case when f.customer_id = p_customer then 'out' else 'in' end,
        'from', jsonb_build_object('name', fc.full_name, 'number', f.number),
        'to', jsonb_build_object('name', rc.full_name, 'number', r.number),
        'amount', t.amount, 'fee', t.fee, 'total', t.amount + t.fee, 'note', t.note,
        'at', t.created_at, 'reference', j.reference, 'expiresAt', q.expires_at)
      from core.transfers as t
      join core.accounts as f on f.bank_id = t.bank_id and f.id = t.from_account_id
      join core.customers as fc on fc.bank_id = f.bank_id and fc.id = f.customer_id
      join core.accounts as r on r.bank_id = t.bank_id and r.id = t.to_account_id
      join core.customers as rc on rc.bank_id = r.bank_id and rc.id = r.customer_id
      left join core.journals as j on j.bank_id = t.bank_id and j.id = t.journal_id
      left join core.approval_requests as q
        on q.bank_id = t.bank_id and q.transfer_id = t.id and q.status = 'pending'
      where t.bank_id = v_bank and t.id = v_id
        and (f.customer_id = p_customer or (r.customer_id = p_customer and t.journal_id is not null)));
  end if;
  return (
    select jsonb_build_object('id', p_slip, 'kind', j.kind, 'status', 'completed',
      'direction', max(case when a.customer_id = p_customer then case l.side when 'credit' then 'in' else 'out' end end),
      -- A side without a name is the bank's own cash.
      'from', max(case when l.side = 'debit' then jsonb_build_object('name', c.full_name, 'number', a.number)::text end)::jsonb,
      'to', max(case when l.side = 'credit' then jsonb_build_object('name', c.full_name, 'number', a.number)::text end)::jsonb,
      'amount', j.total, 'fee', 0, 'total', j.total, 'note', '',
      'at', j.posted_at, 'reference', j.reference, 'expiresAt', null)
    from core.journals as j
    join core.journal_lines as l on l.bank_id = j.bank_id and l.journal_id = j.id
    left join core.accounts as a on a.bank_id = l.bank_id and a.id = l.account_id
    left join core.customers as c on c.bank_id = a.bank_id and c.id = a.customer_id
    where j.bank_id = v_bank and j.id = v_id
    group by j.bank_id, j.id
    having bool_or(a.customer_id = p_customer));
end;
$$;

-- Everything the home screen shows, in one call.
create function api.home() returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
  v_accounts jsonb;
begin
  if v_customer is null then
    return core.no_customer();
  end if;
  v_accounts := core.accounts_of(v_customer);
  return jsonb_build_object(
    'code', 'ok',
    'at', now(),
    'name', (select full_name from core.customers where bank_id = core.current_bank() and id = v_customer),
    'available', (select coalesce(sum((a ->> 'available')::bigint), 0) from jsonb_array_elements(v_accounts) as a),
    'accounts', v_accounts,
    'recent', (select coalesce(jsonb_agg(core.activity_json(a::core.activity) order by a.at desc, a.id desc), '[]')
      from (select * from core.customer_activity(v_customer) order by at desc, id desc limit 5) as a),
    'unread', (select count(*) from core.notifications
      where bank_id = core.current_bank() and customer_id = v_customer and read_at is null));
end;
$$;

-- One page of activity, newest first. "next" goes into the following call.
create function api.activity(p_search text default null, p_direction text default null,
  p_account bigint default null, p_before_at timestamptz default null, p_before_id text default null)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  c_page constant int := 30;
  v_customer bigint := core.enter_customer();
  v_search text := lower(trim(coalesce(p_search, '')));
begin
  if v_customer is null then
    return core.no_customer();
  end if;
  return (
    with found as (
      select a.* from core.customer_activity(v_customer) as a
      where (p_direction is null or a.direction = p_direction)
        and (p_account is null or a.account_number =
          (select number from core.accounts where bank_id = core.current_bank() and id = p_account))
        and (p_before_at is null or (a.at, a.id) < (p_before_at, p_before_id))
        and (v_search = '' or position(v_search in lower(coalesce(a.party, ''))) > 0
          or position(v_search in lower(a.note)) > 0 or a.party_number = v_search)
      order by a.at desc, a.id desc limit c_page + 1
    ), page as (select * from found order by at desc, id desc limit c_page)
    select jsonb_build_object('code', 'ok', 'at', now(),
      'items', (select coalesce(jsonb_agg(core.activity_json(p::core.activity) order by p.at desc, p.id desc), '[]') from page as p),
      'next', case when (select count(*) from found) > c_page then
        (select jsonb_build_object('at', p.at, 'id', p.id) from page as p order by p.at, p.id limit 1) end));
end;
$$;

create function api.slip(p_id text) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
  v_slip jsonb;
begin
  if v_customer is null then
    return core.no_customer();
  end if;
  v_slip := core.customer_slip(v_customer, p_id);
  return case when v_slip is null then '{"code": "not_found"}'
    else jsonb_build_object('code', 'ok', 'slip', v_slip) end;
end;
$$;

-- What the transfer screen starts with.
create function api.transfer_options() returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
  v_limits core.limits;
begin
  if v_customer is null then
    return core.no_customer();
  end if;
  select * into strict v_limits from core.limits
  where bank_id = core.current_bank() and transfer_kind = 'internal';
  return jsonb_build_object('code', 'ok', 'at', now(),
    'accounts', core.accounts_of(v_customer),
    'recipients', (
      select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'name', c.full_name, 'number', a.number)
        order by r.last_used_at desc), '[]')
      from core.recipients as r
      join core.accounts as a on a.bank_id = r.bank_id and a.id = r.account_id
      join core.customers as c on c.bank_id = a.bank_id and c.id = a.customer_id
      where r.bank_id = core.current_bank() and r.customer_id = v_customer),
    'dailyLimit', v_limits.max_daily,
    'dailyLeft', greatest(v_limits.max_daily - core.sent_today(v_customer), 0),
    'reviewFrom', v_limits.approval_from);
end;
$$;

create function api.remove_recipient(p_id bigint) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
begin
  if v_customer is null then
    return core.no_customer();
  end if;
  delete from core.recipients
  where bank_id = core.current_bank() and customer_id = v_customer and id = p_id;
  return '{"code": "ok"}';
end;
$$;

create function api.find_recipient(p_number text) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
  v_found record;
begin
  if v_customer is null then
    return core.no_customer();
  elsif not coalesce(core.is_account_number(p_number), false) then
    return '{"code": "invalid_number"}';
  end if;
  select c.full_name, a.number, a.status into v_found
  from core.accounts as a
  join core.customers as c on c.bank_id = a.bank_id and c.id = a.customer_id
  where a.bank_id = core.current_bank() and a.number = p_number;
  if not found then
    return '{"code": "recipient_not_found"}';
  elsif v_found.status in ('pending', 'closed') then
    return '{"code": "recipient_not_active"}';
  end if;
  return jsonb_build_object('code', 'ok', 'name', v_found.full_name, 'number', v_found.number);
end;
$$;

-- What a transfer would cost and when it arrives, before the PIN.
create function api.review_transfer(p_from bigint, p_to_number text, p_amount bigint) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
  v_account jsonb;
  v_check jsonb;
begin
  if v_customer is null then
    return core.no_customer();
  end if;
  select a into v_account from jsonb_array_elements(core.accounts_of(v_customer)) as a
  where (a ->> 'id')::bigint = p_from;
  if v_account is null then
    return '{"code": "account_not_found"}';
  end if;
  v_check := core.check_transfer(p_from, p_to_number, p_amount);
  if v_check ->> 'code' <> 'ok' then
    return v_check;
  elsif (v_account ->> 'available')::bigint < p_amount then
    return jsonb_build_object('code', 'insufficient_funds', 'available', v_account -> 'available');
  end if;
  return jsonb_build_object('code', 'ok', 'fee', 0, 'total', p_amount, 'review', v_check -> 'review',
    'name', (select full_name from core.customers
      where bank_id = core.current_bank() and id = (v_check ->> 'toCustomer')::bigint));
end;
$$;

-- Adds the slip to an answer about a transfer that exists.
create function core.with_slip(p_customer bigint, p_result jsonb) returns jsonb
language sql stable set search_path = ''
as $$
  select case when p_result ? 'transferId'
    then p_result || jsonb_build_object('slip', core.customer_slip(p_customer, 't' || (p_result ->> 'transferId')))
    else p_result end;
$$;

create function api.request_transfer(p_key uuid, p_from bigint, p_to_number text, p_amount bigint,
  p_note text, p_pin text) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
  v_bank uuid := core.current_bank();
  v_key text := 'app:' || v_customer || ':' || p_key;
  v_note text := left(trim(coalesce(p_note, '')), 100);
  v_pin jsonb;
  v_result jsonb;
begin
  if v_customer is null then
    return core.no_customer();
  elsif p_key is null then
    return '{"code": "invalid_key"}';
  elsif not exists (select 1 from core.accounts
                    where bank_id = v_bank and id = p_from and customer_id = v_customer) then
    return '{"code": "account_not_found"}';
  end if;

  -- A repeated request only reads its first answer, so it needs no PIN. A wrong
  -- PIN returns before the key is claimed and does not use it up.
  if not exists (select 1 from core.idempotency_keys where bank_id = v_bank and key = v_key) then
    v_pin := core.verify_pin(v_customer, p_pin);
    if v_pin ->> 'code' <> 'ok' then
      return v_pin;
    end if;
  end if;

  v_result := core.transfer_internal(v_key, p_from, p_to_number, p_amount, v_note, 'customer:' || v_customer);
  if v_result ->> 'code' in ('ok', 'held') then
    insert into core.recipients (bank_id, customer_id, account_id)
    select v_bank, v_customer, a.id from core.accounts as a
    where a.bank_id = v_bank and a.number = p_to_number and a.customer_id <> v_customer
    on conflict (bank_id, customer_id, account_id) do update set last_used_at = excluded.last_used_at;
  end if;
  return core.with_slip(v_customer, v_result);
end;
$$;

-- After a lost answer: what happened, or a guarantee that nothing ever will.
create function api.settle_transfer(p_key uuid) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
begin
  if v_customer is null then
    return core.no_customer();
  elsif p_key is null then
    return '{"code": "invalid_key"}';
  end if;
  return core.with_slip(v_customer,
    core.settle('app:' || v_customer || ':' || p_key, 'customer:' || v_customer));
end;
$$;

-- Opens the app again after it locked itself.
create function api.check_pin(p_pin text) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
begin
  if v_customer is null then
    return core.no_customer();
  end if;
  return core.verify_pin(v_customer, p_pin);
end;
$$;

-- The newest 50, and marks them as read.
create function api.read_notifications() returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
  v_items jsonb;
begin
  if v_customer is null then
    return core.no_customer();
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('id', n.id, 'kind', n.kind, 'data', n.data,
    'slip', 't' || n.transfer_id, 'at', n.created_at, 'unread', n.read_at is null)
    order by n.created_at desc, n.id desc), '[]')
  into v_items
  from (select * from core.notifications where bank_id = core.current_bank() and customer_id = v_customer
        order by created_at desc, id desc limit 50) as n;
  update core.notifications set read_at = clock_timestamp()
  where bank_id = core.current_bank() and customer_id = v_customer and read_at is null;
  return jsonb_build_object('code', 'ok', 'at', now(), 'items', v_items);
end;
$$;

-- The one private channel this visitor may listen to.
create function api.my_channel() returns text
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
begin
  return case when v_customer is not null then core.customer_channel(core.current_bank(), v_customer) end;
end;
$$;

create policy own_channel on realtime.messages for select to authenticated
  using (extension = 'broadcast' and (select realtime.topic()) = (select api.my_channel()));

grant execute on function core.enter_customer(), core.no_customer(), core.accounts_of(bigint),
  core.customer_activity(bigint), core.activity_json(core.activity), core.customer_slip(bigint, text),
  core.with_slip(bigint, jsonb) to bank_api;

grant create on schema api to bank_api;
do $$
declare
  f regprocedure;
begin
  foreach f in array array['api.home()', 'api.activity(text, text, bigint, timestamptz, text)', 'api.slip(text)',
    'api.transfer_options()', 'api.remove_recipient(bigint)', 'api.find_recipient(text)',
    'api.review_transfer(bigint, text, bigint)', 'api.request_transfer(uuid, bigint, text, bigint, text, text)',
    'api.settle_transfer(uuid)', 'api.check_pin(text)', 'api.read_notifications()', 'api.my_channel()']::regprocedure[]
  loop
    execute format('alter function %s owner to bank_api', f);
    execute format('revoke execute on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
end;
$$;
revoke create on schema api from bank_api;
