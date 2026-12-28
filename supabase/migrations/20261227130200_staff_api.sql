-- The functions the staff website calls. Each one finds the staff member from
-- the session and names the roles that may use it. Hiding a page in the menu is
-- only a courtesy; the refusal happens here.

-- The caller's staff record when their role is one of these, or null.
create function core.enter_staff(variadic p_roles text[]) returns core.staff
language plpgsql set search_path = ''
as $$
declare
  v_session core.sessions := core.enter();
  v_staff core.staff;
begin
  select * into v_staff from core.staff
  where bank_id = v_session.bank_id and id = v_session.staff_id and role = any (p_roles);
  return v_staff;
end;
$$;

-- Why a call that needs a staff member cannot go on.
create function core.no_staff() returns jsonb
language sql stable set search_path = ''
as $$
  select jsonb_build_object('code', case
    when core.current_bank() is null then 'no_sandbox'
    when exists (select 1 from core.sessions where user_id = core.user_id()
      and coalesce(staff_id, customer_id) is not null) then 'not_allowed'
    else 'no_person' end);
$$;

create function core.person_json(p_actor text) returns jsonb
language sql stable set search_path = ''
as $$
  select coalesce(
    (select jsonb_build_object('kind', 'staff', 'id', id, 'name', full_name, 'role', role)
     from core.staff where bank_id = core.current_bank() and 'staff:' || id = p_actor),
    (select jsonb_build_object('kind', 'customer', 'id', id, 'name', full_name)
     from core.customers where bank_id = core.current_bank() and 'customer:' || id = p_actor),
    case when p_actor is not null then '{"kind": "system"}'::jsonb end);
$$;

create function core.account_json(p_account bigint) returns jsonb
language sql stable set search_path = ''
as $$
  select jsonb_build_object('id', a.id, 'number', a.number, 'product', a.product_code, 'status', a.status,
    'customerId', c.id, 'name', c.full_name, 'available', greatest(b.ledger - b.held - p.min_balance, 0))
  from core.accounts as a
  join core.customers as c on c.bank_id = a.bank_id and c.id = a.customer_id
  join core.account_balances as b on b.bank_id = a.bank_id and b.account_id = a.id
  join core.products as p on p.bank_id = a.bank_id and p.code = a.product_code
  where a.bank_id = core.current_bank() and a.id = p_account;
$$;

-- Looking at a customer is itself recorded. Once per five minutes, because a
-- page refreshes itself.
create function core.log_view(p_staff bigint, p_customer bigint) returns void
language sql set search_path = ''
as $$
  select core.audit('staff:' || p_staff, 'customer.viewed', 'customer:' || p_customer)
  where not exists (
    select 1 from core.audit_logs where bank_id = core.current_bank() and target = 'customer:' || p_customer
      and action = 'customer.viewed' and actor = 'staff:' || p_staff and at > now() - interval '5 minutes');
$$;

create function core.drawer_json(d core.cash_drawers) returns jsonb
language sql stable set search_path = ''
as $$
  select jsonb_build_object('id', d.id, 'teller', core.person_json('staff:' || d.staff_id), 'status', d.status,
    'date', d.business_date, 'closedAt', d.closed_at, 'cash', core.drawer_cash(d.id),
    'openedAt', min(j.posted_at), 'entries', count(*) filter (where j.kind in ('cash_deposit', 'cash_withdrawal', 'reversal')),
    'count', (select jsonb_build_object('expected', c.expected, 'counted', c.counted,
        'difference', c.counted - c.expected, 'status', c.status)
      from core.cash_counts as c where c.bank_id = d.bank_id and c.drawer_id = d.id order by c.id desc limit 1))
  from core.journals as j where j.bank_id = d.bank_id and j.drawer_id = d.id;
$$;

create function core.request_json(q core.approval_requests) returns jsonb
language sql stable set search_path = ''
as $$
  select jsonb_build_object('id', q.id, 'kind', q.kind, 'status', q.status, 'amount', q.amount,
    'requestedBy', core.person_json(q.requested_by), 'requestedAt', q.requested_at,
    -- One that lasts as long as the sandbox has no deadline worth showing.
    'expiresAt', case when q.status = 'pending' and q.expires_at < (
      select expires_at from core.banks where id = q.bank_id) then q.expires_at end,
    'decidedBy', core.person_json(q.decided_by), 'decidedAt', q.decided_at, 'reason', q.reason,
    'journalId', q.journal_id, 'data', q.data,
    'from', case when q.kind = 'transfer' then (select core.account_json(from_account_id)
      from core.transfers where bank_id = q.bank_id and id = q.transfer_id) end,
    'to', case when q.kind = 'transfer' then (select core.account_json(to_account_id)
      from core.transfers where bank_id = q.bank_id and id = q.transfer_id) end,
    'note', (select nullif(note, '') from core.transfers where bank_id = q.bank_id and id = q.transfer_id),
    'account', core.account_json(q.account_id),
    'target', (select jsonb_build_object('id', id, 'reference', reference, 'kind', kind)
      from core.journals where bank_id = q.bank_id and id = q.target_journal_id));
$$;

create function core.gl_balance(p_type text, p_net numeric) returns bigint
language sql immutable set search_path = ''
as $$ select (case when p_type in ('asset', 'expense') then p_net else -p_net end)::bigint $$;

create or replace function api.session_state() returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_session core.sessions := core.enter();
begin
  if v_session.user_id is null then
    return jsonb_build_object('code', 'no_sandbox');
  end if;
  return (
    select jsonb_build_object(
      'code', 'ok',
      'businessDate', b.business_date,
      'expiresAt', b.expires_at,
      'channel', coalesce(core.customer_channel(b.id, v_session.customer_id),
        (select core.role_channel(b.id, role) from core.staff where bank_id = b.id and id = v_session.staff_id)),
      'person', case
        when v_session.customer_id is not null then jsonb_build_object(
          'kind', 'customer', 'id', v_session.customer_id,
          'name', (select full_name from core.customers where bank_id = b.id and id = v_session.customer_id))
        when v_session.staff_id is not null then (
          select jsonb_build_object('kind', 'staff', 'id', s.id, 'name', s.full_name, 'role', s.role)
          from core.staff as s where s.bank_id = b.id and s.id = v_session.staff_id)
      end,
      'customers', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', full_name) order by id), '[]')
        from core.customers where bank_id = b.id and playable),
      'staff', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', full_name, 'role', role) order by id), '[]')
        from core.staff where bank_id = b.id))
    from core.banks as b where b.id = v_session.bank_id
  );
end;
$$;

-- The one private channel this visitor may listen to: their customer's, or
-- their role's.
create or replace function api.my_channel() returns text
language plpgsql security definer set search_path = ''
as $$
declare
  v_session core.sessions := core.enter();
begin
  return coalesce(core.customer_channel(v_session.bank_id, v_session.customer_id),
    (select core.role_channel(bank_id, role) from core.staff
     where bank_id = v_session.bank_id and id = v_session.staff_id));
end;
$$;

-- Home: what is waiting for this person.
create function api.staff_home() returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_bank uuid;
  v_staff core.staff := core.enter_staff('customer_service', 'teller', 'supervisor', 'fraud_officer',
    'loan_officer', 'finance', 'operations', 'auditor');
  v_actor text := 'staff:' || v_staff.id;
  v_date date;
begin
  if v_staff.id is null then
    return core.no_staff();
  end if;
  v_bank := v_staff.bank_id;
  select business_date into v_date from core.banks where id = v_bank;
  return jsonb_build_object('code', 'ok', 'at', now(), 'role', v_staff.role)
    || case when v_staff.role in ('supervisor', 'auditor') then jsonb_build_object(
      'waiting', (select count(*) from core.approval_requests where bank_id = v_bank and status = 'pending'),
      'requests', (select coalesce(jsonb_agg(core.request_json(q::core.approval_requests) order by q.requested_at), '[]')
        from (select * from core.approval_requests where bank_id = v_bank and status = 'pending'
          order by requested_at limit 5) as q),
      'openDrawers', (select count(*) from core.cash_drawers where bank_id = v_bank and status <> 'closed'))
    when v_staff.role in ('teller', 'finance') then jsonb_build_object(
      'waiting', (select count(*) from core.approval_requests where bank_id = v_bank and status = 'pending' and requested_by = v_actor),
      'requests', (select coalesce(jsonb_agg(core.request_json(q::core.approval_requests) order by q.id desc), '[]')
        from (select * from core.approval_requests where bank_id = v_bank and requested_by = v_actor
          and (status = 'pending' or decided_at > now() - interval '1 day') order by id desc limit 5) as q))
    else '{}' end
    || case v_staff.role
      when 'teller' then jsonb_build_object('drawer', (select core.drawer_json(d) from core.cash_drawers as d
        where bank_id = v_bank and staff_id = v_staff.id and status <> 'closed'))
      when 'finance' then jsonb_build_object('journalsToday', (
        select count(*) from core.journals where bank_id = v_bank and business_date = v_date))
      when 'customer_service' then jsonb_build_object('newAccounts', (
        select coalesce(jsonb_agg(core.account_json(a.id) order by a.id desc), '[]') from (
          select id from core.accounts where bank_id = v_bank and opened_on = v_date order by id desc limit 5) as a))
      when 'fraud_officer' then jsonb_build_object('frozen', (
        select coalesce(jsonb_agg(core.account_json(id) order by id), '[]')
        from core.accounts where bank_id = v_bank and status = 'frozen'))
      else '{}' end;
end;
$$;

-- Supervisors and the auditor see every request, makers only their own.
create function api.approvals(p_waiting boolean, p_before bigint default null) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  c_page constant int := 30;
  v_staff core.staff := core.enter_staff('supervisor', 'auditor', 'teller', 'finance');
begin
  if v_staff.id is null then
    return core.no_staff();
  end if;
  return (
    with found as (
      select * from core.approval_requests as q
      where q.bank_id = v_staff.bank_id and (q.status = 'pending') = p_waiting
        and (v_staff.role in ('supervisor', 'auditor') or q.requested_by = 'staff:' || v_staff.id)
        and (p_before is null or q.id < p_before)
      order by q.id desc limit c_page + 1
    ), page as (select * from found order by id desc limit c_page)
    select jsonb_build_object('code', 'ok', 'at', now(), 'canDecide', v_staff.role = 'supervisor',
      'items', (select coalesce(jsonb_agg(core.request_json(p::core.approval_requests) order by p.id desc), '[]') from page as p),
      'next', case when (select count(*) from found) > c_page then (select min(id) from page) end));
end;
$$;

create function api.decide_request(p_id bigint, p_approve boolean, p_reason text default null) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('supervisor');
begin
  if v_staff.id is null then
    return core.no_staff();
  end if;
  return core.decide_request(p_id, coalesce(p_approve, false), p_reason, v_staff.id);
end;
$$;

-- Drawers and the vault. A teller sees only their own drawer.
create function api.cash() returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('teller', 'supervisor', 'auditor');
  v_drawer core.cash_drawers;
begin
  if v_staff.id is null then
    return core.no_staff();
  end if;
  if v_staff.role = 'teller' then
    select * into v_drawer from core.cash_drawers
    where bank_id = v_staff.bank_id and staff_id = v_staff.id and status <> 'closed';
  end if;
  return jsonb_build_object('code', 'ok', 'at', now(), 'role', v_staff.role,
    'approvalFrom', (select approval_from from core.limits where bank_id = v_staff.bank_id and transfer_kind = 'cash'),
    'drawer', case when v_drawer.id is not null then core.drawer_json(v_drawer) end,
    'entries', (select coalesce(jsonb_agg(core.journal_row(j.id) order by j.id desc), '[]') from (
      select id from core.journals where bank_id = v_staff.bank_id and drawer_id = v_drawer.id
      order by id desc limit 20) as j),
    'waiting', (select coalesce(jsonb_agg(core.request_json(q) order by q.id desc), '[]')
      from core.approval_requests as q where q.bank_id = v_staff.bank_id and q.status = 'pending'
        and q.kind in ('vault_transfer', 'drawer_close', 'cash_deposit', 'cash_withdrawal')
        and (v_staff.role <> 'teller' or q.requested_by = 'staff:' || v_staff.id)))
    || case when v_staff.role <> 'teller' then jsonb_build_object('vault', core.vault_cash()) else '{}' end
    || jsonb_build_object('drawers', (
      select coalesce(jsonb_agg(core.drawer_json(d::core.cash_drawers) order by d.id desc), '[]') from (
        select * from core.cash_drawers where bank_id = v_staff.bank_id
          and (v_staff.role <> 'teller' or staff_id = v_staff.id) order by id desc limit 10) as d));
end;
$$;

create function core.staff_key(p_staff bigint, p_key uuid) returns text
language sql immutable set search_path = ''
as $$ select 'staff:' || p_staff || ':' || p_key $$;

create function api.request_vault_transfer(p_key uuid, p_direction text, p_amount bigint) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('teller');
begin
  if v_staff.id is null then
    return core.no_staff();
  elsif p_key is null then
    return '{"code": "invalid_key"}';
  end if;
  return core.request_vault_transfer(core.staff_key(v_staff.id, p_key), p_direction, p_amount, v_staff.id);
end;
$$;

-- What a count would mean, before the teller confirms it.
create function api.review_count(p_notes jsonb) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('teller');
  v_counted bigint := core.count_value(p_notes);
  v_drawer core.cash_drawers;
  v_expected bigint;
begin
  if v_staff.id is null then
    return core.no_staff();
  end if;
  v_drawer := core.lock_drawer(v_staff.id);
  if v_drawer.id is null then
    return '{"code": "no_drawer"}';
  elsif v_counted is null then
    return '{"code": "invalid_count"}';
  end if;
  v_expected := core.drawer_cash(v_drawer.id);
  return jsonb_build_object('code', 'ok', 'expected', v_expected, 'counted', v_counted,
    'difference', v_counted - v_expected);
end;
$$;

create function api.close_drawer(p_key uuid, p_notes jsonb) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('teller');
begin
  if v_staff.id is null then
    return core.no_staff();
  elsif p_key is null then
    return '{"code": "invalid_key"}';
  end if;
  return core.close_drawer(core.staff_key(v_staff.id, p_key), p_notes, v_staff.id);
end;
$$;

create function core.account_id(p_number text) returns bigint
language sql stable set search_path = ''
as $$ select id from core.accounts where bank_id = core.current_bank() and number = p_number $$;

-- Whose account this is, before the teller goes on.
create function api.find_account(p_number text) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('teller');
  v_account jsonb;
begin
  if v_staff.id is null then
    return core.no_staff();
  elsif not coalesce(core.is_account_number(p_number), false) then
    return '{"code": "invalid_number"}';
  end if;
  v_account := core.account_json(core.account_id(p_number));
  if v_account is null then
    return '{"code": "account_not_found"}';
  end if;
  perform core.log_view(v_staff.id, (v_account ->> 'customerId')::bigint);
  return jsonb_build_object('code', 'ok', 'account', v_account);
end;
$$;

-- Everything the teller confirms before money moves at the counter.
create function api.review_counter(p_kind text, p_number text, p_to_number text, p_amount bigint) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('teller');
  v_account jsonb;
  v_drawer core.cash_drawers;
  v_check jsonb;
  v_code text;
begin
  if v_staff.id is null then
    return core.no_staff();
  end if;
  v_account := core.account_json(core.account_id(p_number));
  if p_kind = 'transfer' then
    v_check := core.check_transfer((v_account ->> 'id')::bigint, p_to_number, p_amount);
    if v_check ->> 'code' <> 'ok' then
      return v_check;
    end if;
  else
    v_drawer := core.lock_drawer(v_staff.id);
    v_code := case
      when p_kind not in ('cash_deposit', 'cash_withdrawal') then 'not_allowed'
      when p_amount is null or p_amount <= 0 then 'invalid_amount'
      when p_amount % 100 <> 0 then 'not_cash_amount'
      when v_account is null then 'account_not_found'
      when v_drawer.id is null then 'no_drawer'
      when v_drawer.status = 'counting' then 'drawer_counting'
      when p_kind = 'cash_deposit' and v_account ->> 'status' in ('pending', 'closed') then 'recipient_not_active'
      when p_kind = 'cash_withdrawal' and v_account ->> 'status' <> 'active' then 'account_not_active'
      when p_kind = 'cash_withdrawal' and core.drawer_cash(v_drawer.id) < p_amount then 'drawer_short'
    end;
    if v_code is not null then
      return jsonb_build_object('code', v_code);
    end if;
    v_check := jsonb_build_object('review', p_amount >= (
      select approval_from from core.limits where bank_id = v_staff.bank_id and transfer_kind = 'cash'));
  end if;
  if p_kind <> 'cash_deposit' and (v_account ->> 'available')::bigint < p_amount then
    return jsonb_build_object('code', 'insufficient_funds', 'available', v_account -> 'available');
  end if;
  return jsonb_build_object('code', 'ok', 'account', v_account, 'amount', p_amount, 'fee', 0, 'total', p_amount,
    'review', v_check -> 'review',
    'to', case when p_kind = 'transfer' then core.account_json(core.account_id(p_to_number)) - 'available' end);
end;
$$;

-- One request at the counter: cash in, cash out, or a transfer.
create function api.counter(p_key uuid, p_kind text, p_number text, p_to_number text, p_amount bigint,
  p_note text default null) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('teller');
  v_key text;
begin
  if v_staff.id is null then
    return core.no_staff();
  elsif p_key is null then
    return '{"code": "invalid_key"}';
  end if;
  v_key := core.staff_key(v_staff.id, p_key);
  return case
    when p_kind = 'transfer' then core.transfer_internal(v_key, core.account_id(p_number), p_to_number, p_amount,
      left(trim(coalesce(p_note, '')), 100), 'staff:' || v_staff.id)
    when p_kind in ('cash_deposit', 'cash_withdrawal') then
      core.counter_cash(v_key, p_kind, core.account_id(p_number), p_amount, v_staff.id)
    else '{"code": "not_allowed"}' end;
end;
$$;

-- After a lost answer: what happened, or a guarantee that nothing ever will.
create function api.settle_request(p_key uuid) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('teller', 'finance');
begin
  if v_staff.id is null then
    return core.no_staff();
  elsif p_key is null then
    return '{"code": "invalid_key"}';
  end if;
  return core.settle(core.staff_key(v_staff.id, p_key), 'staff:' || v_staff.id);
end;
$$;

-- Customers ------------------------------------------------------------------

create function api.search_customers(p_search text default null, p_after bigint default null) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  c_page constant int := 25;
  v_staff core.staff := core.enter_staff('customer_service', 'teller', 'supervisor', 'fraud_officer',
    'loan_officer', 'auditor');
  v_search text := lower(trim(coalesce(p_search, '')));
begin
  if v_staff.id is null then
    return core.no_staff();
  end if;
  return (
    with found as (
      select c.* from core.customers as c
      where c.bank_id = v_staff.bank_id and (p_after is null or c.id > p_after)
        and (v_search = '' or position(v_search in lower(c.full_name)) > 0 or position(v_search in lower(c.cif)) > 0
          or exists (select 1 from core.accounts as a
            where a.bank_id = c.bank_id and a.customer_id = c.id and starts_with(a.number, v_search)))
      order by c.id limit c_page + 1
    ), page as (select * from found order by id limit c_page)
    select jsonb_build_object('code', 'ok', 'canRegister', v_staff.role = 'customer_service',
      'items', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'cif', p.cif, 'name', p.full_name,
          'status', p.status, 'accounts', (
            select coalesce(jsonb_agg(jsonb_build_object('number', number, 'product', product_code, 'status', status) order by id), '[]')
            from core.accounts where bank_id = p.bank_id and customer_id = p.id)) order by p.id), '[]') from page as p),
      'next', case when (select count(*) from found) > c_page then (select max(id) from page) end));
end;
$$;

create function api.customer(p_id bigint) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('customer_service', 'teller', 'supervisor', 'fraud_officer',
    'loan_officer', 'auditor');
  c core.customers;
begin
  if v_staff.id is null then
    return core.no_staff();
  end if;
  select * into c from core.customers where bank_id = v_staff.bank_id and id = p_id;
  if c.id is null then
    return '{"code": "not_found"}';
  end if;
  perform core.log_view(v_staff.id, c.id);
  return jsonb_build_object('code', 'ok', 'at', now(), 'role', v_staff.role,
    'id', c.id, 'name', c.full_name, 'cif', c.cif, 'status', c.status, 'birthDate', c.birth_date, 'playable', c.playable,
    -- Only customer service needs the whole number.
    'nationalId', case when v_staff.role = 'customer_service' then c.national_id
      else '00••••••••••' || right(c.national_id, 4) end,
    'accounts', core.accounts_of(c.id),
    'dailyLeft', (select greatest(max_daily - core.sent_today(c.id), 0) from core.limits
      where bank_id = c.bank_id and transfer_kind = 'internal'),
    'requests', (select coalesce(jsonb_agg(core.request_json(q) order by q.id desc), '[]')
      from core.approval_requests as q
      left join core.transfers as t on t.bank_id = q.bank_id and t.id = q.transfer_id
      join core.accounts as a on a.bank_id = q.bank_id and a.id = coalesce(q.account_id, t.from_account_id)
      where q.bank_id = c.bank_id and q.status = 'pending' and a.customer_id = c.id),
    'history', (select coalesce(jsonb_agg(jsonb_build_object('id', h.id, 'at', h.at, 'action', h.action,
        'by', core.person_json(h.actor), 'account', h.number, 'before', h.before, 'after', h.after) order by h.id desc), '[]')
      from (
        select l.*, a.number from core.audit_logs as l
        left join core.accounts as a on a.bank_id = l.bank_id and 'account:' || a.id = l.target
        where l.bank_id = c.bank_id and l.action in ('customer.registered', 'account.opened', 'account.status', 'pin.locked')
          and l.target in (select 'customer:' || c.id union all
            select 'account:' || id from core.accounts where bank_id = c.bank_id and customer_id = c.id)
        order by l.id desc limit 20) as h));
end;
$$;

-- One page of a customer's activity, for the app and for staff.
create function core.activity_page(p_customer bigint, p_search text, p_direction text, p_account bigint,
  p_before_at timestamptz, p_before_id text) returns jsonb
language plpgsql stable set search_path = ''
as $$
declare
  c_page constant int := 30;
  v_search text := lower(trim(coalesce(p_search, '')));
begin
  return (
    with found as (
      select a.* from core.customer_activity(p_customer) as a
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

create or replace function api.activity(p_search text default null, p_direction text default null,
  p_account bigint default null, p_before_at timestamptz default null, p_before_id text default null)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
begin
  if v_customer is null then
    return core.no_customer();
  end if;
  return core.activity_page(v_customer, p_search, p_direction, p_account, p_before_at, p_before_id);
end;
$$;

create function api.customer_activity(p_id bigint, p_before_at timestamptz default null, p_before_id text default null)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('customer_service', 'teller', 'supervisor', 'fraud_officer',
    'loan_officer', 'auditor');
begin
  if v_staff.id is null then
    return core.no_staff();
  end if;
  perform core.log_view(v_staff.id, id) from core.customers where bank_id = v_staff.bank_id and id = p_id;
  return core.activity_page(p_id, null, null, null, p_before_at, p_before_id);
end;
$$;

-- An invented person. The same seed always gives the same one, so the app only
-- sends a number and nobody can type in real details.
create function core.identity(p_seed int, out full_name text, out birth_date date, out national_id text)
language sql immutable set search_path = ''
as $$
  with r as (select abs(hashtextextended('name:' || p_seed, 7) % 1000000) as a,
    abs(hashtextextended('family:' || p_seed, 7) % 1000000) as b,
    abs(hashtextextended('birth:' || p_seed, 7) % 14000) as c,
    abs(hashtextextended('number:' || p_seed, 7) % 100000000000000) as d)
  select (array['Adi', 'Ayu', 'Bagus', 'Cahya', 'Dian', 'Elok', 'Farhan', 'Gita', 'Hesti', 'Ilham', 'Intan',
      'Jihan', 'Krisna', 'Laras', 'Mira', 'Nadia', 'Okta', 'Prita', 'Rangga', 'Salma', 'Tegar', 'Utami',
      'Vera', 'Wira', 'Yoga', 'Zaki'])[1 + a % 26] || ' ' ||
    (array['Adiwangsa', 'Baskara', 'Cendana', 'Danurejo', 'Ekaputri', 'Gemilang', 'Hartanto', 'Iswara',
      'Jayadi', 'Kencana', 'Laksana', 'Mandala', 'Nirwana', 'Pertiwi', 'Rahayu', 'Samudra', 'Tirtayasa',
      'Utomo', 'Wicaksono', 'Yudhistira'])[1 + b % 20],
    date '1965-01-01' + c::int, '00' || lpad(d::text, 14, '0')
  from r;
$$;

create function api.new_identity(p_seed int) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_session core.sessions := core.enter();
begin
  if v_session.user_id is null then
    return '{"code": "no_sandbox"}';
  end if;
  return (select jsonb_build_object('code', 'ok', 'name', i.full_name, 'birthDate', i.birth_date, 'nationalId', i.national_id)
    from core.identity(coalesce(p_seed, 0)) as i);
end;
$$;

-- Opens an account for a customer and writes it down.
create function core.add_account(p_customer bigint, p_product text, p_actor text) returns jsonb
language plpgsql set search_path = ''
as $$
declare
  c_max constant int := 5;
  v_bank uuid := core.current_bank();
  v_status text;
  v_account bigint;
begin
  select status into v_status from core.customers where bank_id = v_bank and id = p_customer for no key update;
  if v_status is null then
    return '{"code": "not_found"}';
  elsif v_status <> 'active' then
    return '{"code": "customer_not_active"}';
  elsif not exists (select 1 from core.products where bank_id = v_bank and code = p_product) then
    return '{"code": "product_not_found"}';
  elsif (select count(*) from core.accounts where bank_id = v_bank and customer_id = p_customer and status <> 'closed') >= c_max then
    return '{"code": "too_many_accounts"}';
  end if;
  v_account := core.open_account(p_customer, p_product);
  perform core.audit(p_actor, 'account.opened', 'account:' || v_account, null, jsonb_build_object('product', p_product));
  return jsonb_build_object('code', 'ok', 'customerId', p_customer, 'accountId', v_account,
    'number', (select number from core.accounts where bank_id = v_bank and id = v_account));
end;
$$;

-- A new customer with a first account and the demo PIN, who can be chosen in
-- the phone app. Repeating a seed returns the customer it already made.
create function core.register(p_seed int, p_product text, p_actor text) returns jsonb
language plpgsql set search_path = ''
as $$
declare
  c_max constant int := 80;
  v_bank uuid := core.current_bank();
  i record;
  v_id bigint;
  v_account jsonb;
begin
  perform pg_advisory_xact_lock(hashtextextended(v_bank::text || ':customers', 0));
  select * into i from core.identity(coalesce(p_seed, 0));
  select id into v_id from core.customers where bank_id = v_bank and national_id = i.national_id;
  if v_id is not null then
    return (select jsonb_build_object('code', 'ok', 'customerId', v_id, 'accountId', id, 'number', number)
      from core.accounts where bank_id = v_bank and customer_id = v_id order by id limit 1);
  elsif (select count(*) from core.customers where bank_id = v_bank) >= c_max then
    return '{"code": "too_many_customers"}';
  elsif not exists (select 1 from core.products where bank_id = v_bank and code = p_product) then
    return '{"code": "product_not_found"}';
  end if;
  insert into core.customers (bank_id, cif, full_name, national_id, birth_date, playable)
  select v_bank, 'CIF' || lpad((count(*) + 1)::text, 6, '0'), i.full_name, i.national_id, i.birth_date, true
  from core.customers where bank_id = v_bank
  returning id into v_id;
  insert into core.pins (bank_id, customer_id, hash)
  values (v_bank, v_id, extensions.crypt('123456', extensions.gen_salt('bf', 8)));
  perform core.audit(coalesce(p_actor, 'customer:' || v_id), 'customer.registered', 'customer:' || v_id);
  v_account := core.add_account(v_id, p_product, coalesce(p_actor, 'customer:' || v_id));
  return v_account;
end;
$$;

create function api.register_customer(p_seed int, p_product text) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('customer_service');
begin
  if v_staff.id is null then
    return core.no_staff();
  end if;
  return core.register(p_seed, p_product, 'staff:' || v_staff.id);
end;
$$;

create function api.open_account(p_key uuid, p_customer bigint, p_product text) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('customer_service');
  v_actor text := 'staff:' || v_staff.id;
  v_key text;
  v_saved jsonb;
begin
  if v_staff.id is null then
    return core.no_staff();
  elsif p_key is null then
    return '{"code": "invalid_key"}';
  end if;
  v_key := core.staff_key(v_staff.id, p_key);
  v_saved := core.claim(v_key, 'open_account', jsonb_build_object('customer', p_customer, 'product', p_product), v_actor);
  return coalesce(v_saved, core.finish(v_key, core.add_account(p_customer, p_product, v_actor)));
end;
$$;

-- "Buka rekening" in the phone app: become a new customer.
create function api.open_own_account(p_seed int) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_session core.sessions := core.enter();
  v_result jsonb;
begin
  if v_session.user_id is null then
    return '{"code": "no_sandbox"}';
  end if;
  v_result := core.register(p_seed, 'savings', null);
  if v_result ->> 'code' = 'ok' then
    update core.sessions set customer_id = (v_result ->> 'customerId')::bigint, staff_id = null
    where user_id = v_session.user_id;
  end if;
  return v_result;
end;
$$;

-- Ledger ---------------------------------------------------------------------

-- One journal in a list.
create function core.journal_row(p_journal bigint) returns jsonb
language sql stable set search_path = ''
as $$
  select jsonb_build_object('id', j.id, 'reference', j.reference, 'kind', j.kind, 'date', j.business_date,
    'at', j.posted_at, 'total', j.total, 'by', core.person_json(j.created_by),
    'status', case when exists (select 1 from core.journals as r where r.bank_id = j.bank_id and r.reversal_of = j.id)
      then 'reversed' else 'posted' end,
    'party', (select string_agg(c.full_name, ' → ' order by l.id) from core.journal_lines as l
      join core.accounts as a on a.bank_id = l.bank_id and a.id = l.account_id
      join core.customers as c on c.bank_id = a.bank_id and c.id = a.customer_id
      where l.bank_id = j.bank_id and l.journal_id = j.id))
  from core.journals as j where j.bank_id = core.current_bank() and j.id = p_journal;
$$;

create function api.trial_balance(p_date date default null) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('finance', 'auditor');
  v_date date;
begin
  if v_staff.id is null then
    return core.no_staff();
  end if;
  select least(coalesce(p_date, business_date), business_date) into v_date from core.banks where id = v_staff.bank_id;
  return (
    with net as (
      select g.code, g.key, g.type, coalesce(sum(case l.side when 'debit' then l.amount else -l.amount end), 0) as value
      from core.gl_accounts as g
      left join core.journal_lines as l on l.bank_id = g.bank_id and l.gl_code = g.code and l.business_date <= v_date
      where g.bank_id = v_staff.bank_id
      group by g.code, g.key, g.type
    )
    select jsonb_build_object('code', 'ok', 'at', now(), 'date', v_date,
      'firstDate', (select min(business_date) from core.journals where bank_id = v_staff.bank_id),
      'lastDate', (select business_date from core.banks where id = v_staff.bank_id),
      'accounts', jsonb_agg(jsonb_build_object('code', code, 'key', key, 'type', type,
        'debit', greatest(value, 0)::bigint, 'credit', greatest(-value, 0)::bigint) order by code),
      'totalDebit', sum(greatest(value, 0))::bigint, 'totalCredit', sum(greatest(-value, 0))::bigint)
    from net);
end;
$$;

-- The entries of one ledger account ("2010") or one customer account (its number).
create function api.ledger_entries(p_account text, p_before bigint default null) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  c_page constant int := 50;
  v_staff core.staff := core.enter_staff('finance', 'auditor');
  v_gl core.gl_accounts;
  v_account bigint;
begin
  if v_staff.id is null then
    return core.no_staff();
  end if;
  v_account := core.account_id(p_account);
  select g.* into v_gl from core.gl_accounts as g
  where g.bank_id = v_staff.bank_id and g.code = coalesce((
    select p.gl_code from core.accounts as a join core.products as p on p.bank_id = a.bank_id and p.code = a.product_code
    where a.bank_id = v_staff.bank_id and a.id = v_account), p_account);
  if v_gl.code is null then
    return '{"code": "not_found"}';
  end if;
  return (
    with every as (
      select l.id, l.journal_id, l.side, l.amount, l.account_id,
        sum(case l.side when 'debit' then l.amount else -l.amount end) over (order by l.id) as net
      from core.journal_lines as l
      where l.bank_id = v_staff.bank_id
        and case when v_account is null then l.gl_code = v_gl.code else l.account_id = v_account end
    ), found as (
      select * from every where p_before is null or id < p_before order by id desc limit c_page + 1
    ), page as (select * from found order by id desc limit c_page)
    select jsonb_build_object('code', 'ok', 'at', now(),
      'account', jsonb_build_object('code', v_gl.code, 'key', v_gl.key, 'type', v_gl.type,
        'customer', core.account_json(v_account) - 'available'),
      'balance', core.gl_balance(v_gl.type, coalesce((select net from every order by id desc limit 1), 0)),
      'entries', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'journalId', j.id, 'reference', j.reference,
          'kind', j.kind, 'at', j.posted_at, 'date', j.business_date, 'side', p.side, 'amount', p.amount,
          'balance', core.gl_balance(v_gl.type, p.net), 'name', c.full_name) order by p.id desc), '[]')
        from page as p
        join core.journals as j on j.bank_id = v_staff.bank_id and j.id = p.journal_id
        left join core.accounts as a on a.bank_id = v_staff.bank_id and a.id = p.account_id
        left join core.customers as c on c.bank_id = v_staff.bank_id and c.id = a.customer_id),
      'next', case when (select count(*) from found) > c_page then (select min(id) from page) end));
end;
$$;

create function api.journals(p_search text default null, p_kind text default null, p_date date default null,
  p_before bigint default null) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  c_page constant int := 30;
  v_staff core.staff := core.enter_staff('finance', 'auditor');
  v_search text := upper(trim(coalesce(p_search, '')));
begin
  if v_staff.id is null then
    return core.no_staff();
  end if;
  return (
    with found as (
      select id from core.journals
      where bank_id = v_staff.bank_id and (p_kind is null or kind = p_kind)
        and (p_date is null or business_date = p_date) and (p_before is null or id < p_before)
        and (v_search = '' or position(v_search in reference) > 0)
      order by id desc limit c_page + 1
    ), page as (select id from found order by id desc limit c_page)
    select jsonb_build_object('code', 'ok', 'at', now(),
      'items', (select coalesce(jsonb_agg(core.journal_row(id) order by id desc), '[]') from page),
      'next', case when (select count(*) from found) > c_page then (select min(id) from page) end));
end;
$$;

-- The two-sided slip. "j12" or "12" is a journal, "t34" the journal of a transfer.
create function api.journal(p_id text) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('customer_service', 'teller', 'supervisor', 'fraud_officer',
    'loan_officer', 'finance', 'auditor');
  v_id bigint := case when p_id ~ '^[tj]?[0-9]{1,18}$' then ltrim(p_id, 'tj')::bigint end;
  j core.journals;
begin
  if v_staff.id is null then
    return core.no_staff();
  end if;
  if p_id like 't%' then
    select journal_id into v_id from core.transfers where bank_id = v_staff.bank_id and id = v_id;
  end if;
  select * into j from core.journals where bank_id = v_staff.bank_id and id = v_id;
  if j.id is null then
    return '{"code": "not_found"}';
  end if;
  return core.journal_row(j.id) || (
    select jsonb_build_object('code', 'ok',
      'approvedBy', core.person_json(j.approved_by),
      'note', (select nullif(note, '') from core.transfers where bank_id = j.bank_id and journal_id = j.id),
      'reversalOf', (select jsonb_build_object('id', id, 'reference', reference) from core.journals
        where bank_id = j.bank_id and id = j.reversal_of),
      'reversedBy', (select jsonb_build_object('id', id, 'reference', reference) from core.journals
        where bank_id = j.bank_id and reversal_of = j.id),
      'reversal', case when v_staff.role = 'finance' then case when exists (
        select 1 from core.approval_requests where bank_id = j.bank_id and kind = 'reversal'
          and target_journal_id = j.id and status = 'pending') then 'already_requested' else core.check_reversal(j.id) end end,
      'canOpenLedger', v_staff.role in ('finance', 'auditor'),
      'debit', coalesce(jsonb_agg(line order by id) filter (where side = 'debit'), '[]'),
      'credit', coalesce(jsonb_agg(line order by id) filter (where side = 'credit'), '[]'),
      'totalDebit', coalesce(sum(amount) filter (where side = 'debit'), 0)::bigint,
      'totalCredit', coalesce(sum(amount) filter (where side = 'credit'), 0)::bigint)
    from (
      select l.id, l.side, l.amount, jsonb_build_object('id', l.id, 'code', l.gl_code, 'key', g.key,
        'name', c.full_name, 'number', a.number, 'customerId', c.id, 'amount', l.amount) as line
      from core.journal_lines as l
      join core.gl_accounts as g on g.bank_id = l.bank_id and g.code = l.gl_code
      left join core.accounts as a on a.bank_id = l.bank_id and a.id = l.account_id
      left join core.customers as c on c.bank_id = a.bank_id and c.id = a.customer_id
      where l.bank_id = j.bank_id and l.journal_id = j.id) as x);
end;
$$;

create function api.request_reversal(p_key uuid, p_journal bigint, p_reason text) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('finance');
begin
  if v_staff.id is null then
    return core.no_staff();
  elsif p_key is null then
    return '{"code": "invalid_key"}';
  end if;
  return core.request_reversal(core.staff_key(v_staff.id, p_key), p_journal,
    left(trim(coalesce(p_reason, '')), 200), 'staff:' || v_staff.id);
end;
$$;

-- Rights ---------------------------------------------------------------------

grant execute on function core.enter_staff(text[]), core.no_staff(), core.person_json(text), core.account_json(bigint),
  core.log_view(bigint, bigint), core.drawer_json(core.cash_drawers), core.request_json(core.approval_requests),
  core.gl_balance(text, numeric), core.staff_key(bigint, uuid), core.account_id(text),
  core.activity_page(bigint, text, text, bigint, timestamptz, text), core.identity(int),
  core.add_account(bigint, text, text), core.register(int, text, text), core.journal_row(bigint) to bank_api;

grant create on schema api to bank_api;
do $$
declare
  f regprocedure;
begin
  foreach f in array array['api.staff_home()', 'api.approvals(boolean, bigint)', 'api.decide_request(bigint, boolean, text)',
    'api.cash()', 'api.request_vault_transfer(uuid, text, bigint)', 'api.review_count(jsonb)',
    'api.close_drawer(uuid, jsonb)', 'api.find_account(text)', 'api.review_counter(text, text, text, bigint)',
    'api.counter(uuid, text, text, text, bigint, text)', 'api.settle_request(uuid)',
    'api.search_customers(text, bigint)', 'api.customer(bigint)', 'api.customer_activity(bigint, timestamptz, text)',
    'api.new_identity(int)', 'api.register_customer(int, text)', 'api.open_account(uuid, bigint, text)',
    'api.open_own_account(int)', 'api.trial_balance(date)', 'api.ledger_entries(text, bigint)',
    'api.journals(text, text, date, bigint)', 'api.journal(text)', 'api.request_reversal(uuid, bigint, text)']::regprocedure[]
  loop
    execute format('alter function %s owner to bank_api', f);
    execute format('revoke execute on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
end;
$$;
revoke create on schema api from bank_api;
