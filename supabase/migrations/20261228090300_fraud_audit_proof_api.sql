-- The functions for the fraud, audit, and proof pages, and what the new pages
-- add to existing ones.

create function core.case_json(c core.fraud_cases) returns jsonb
language sql stable set search_path = ''
as $$
  select jsonb_build_object('id', c.id, 'status', c.status, 'openedAt', c.opened_at,
    'customer', (select jsonb_build_object('id', id, 'name', full_name, 'cif', cif)
      from core.customers where bank_id = c.bank_id and id = c.customer_id),
    'decidedBy', core.person_json(c.decided_by), 'decidedAt', c.decided_at, 'note', c.note,
    -- Money that waits for this decision.
    'held', (select coalesce(sum(amount), 0) from core.transfers
      where bank_id = c.bank_id and fraud_case_id = c.id and review_until is not null),
    'accounts', (select coalesce(jsonb_agg(core.account_json(a.id) order by a.id), '[]') from core.accounts as a
      where a.bank_id = c.bank_id and a.id in (select t.from_account_id from core.fraud_alerts as l
        join core.transfers as t on t.bank_id = l.bank_id and t.id = any (l.transfers)
        where l.bank_id = c.bank_id and l.case_id = c.id)),
    'alerts', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'rule', l.rule, 'at', l.at,
      'transfers', (select jsonb_agg(jsonb_build_object('id', t.id, 'amount', t.amount, 'at', t.created_at,
          'status', t.status, 'to', r.full_name, 'posted', t.journal_id is not null) order by t.created_at, t.id)
        from core.transfers as t
        join core.accounts as a on a.bank_id = t.bank_id and a.id = t.to_account_id
        join core.customers as r on r.bank_id = a.bank_id and r.id = a.customer_id
        where t.bank_id = l.bank_id and t.id = any (l.transfers))) order by l.at, l.id), '[]')
      from core.fraud_alerts as l where l.bank_id = c.bank_id and l.case_id = c.id));
$$;
grant execute on function core.case_json(core.fraud_cases) to bank_api;

-- Fraud ----------------------------------------------------------------------

create function api.fraud_cases(p_open boolean, p_before bigint default null) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  c_page constant int := 20;
  v_staff core.staff := core.enter_staff('fraud_officer', 'supervisor', 'auditor');
begin
  if v_staff.id is null then
    return core.no_staff();
  end if;
  return (
    with found as (
      select * from core.fraud_cases as c
      where c.bank_id = v_staff.bank_id and (c.status = 'open') = p_open and (p_before is null or c.id < p_before)
      order by c.id desc limit c_page + 1
    ), page as (select * from found order by id desc limit c_page)
    select jsonb_build_object('code', 'ok', 'at', now(), 'canDecide', v_staff.role = 'fraud_officer',
      'rules', (select jsonb_object_agg(substr(key, 7), value) from core.settings
        where bank_id = v_staff.bank_id and key like 'fraud\_%'),
      'items', (select coalesce(jsonb_agg(core.case_json(p::core.fraud_cases) order by p.id desc), '[]') from page as p),
      'next', case when (select count(*) from found) > c_page then (select min(id) from page) end));
end;
$$;

create function api.decide_case(p_id bigint, p_action text, p_note text) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('fraud_officer');
begin
  if v_staff.id is null then
    return core.no_staff();
  end if;
  return core.decide_case(p_id, p_action, p_note, v_staff.id);
end;
$$;

-- Without a case, for example after a phone call. Safe to repeat.
create function api.freeze_account(p_account bigint, p_note text) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('fraud_officer');
  v_note text := left(trim(coalesce(p_note, '')), 200);
  v_status text;
begin
  if v_staff.id is null then
    return core.no_staff();
  end if;
  -- The customer first, as every transfer does.
  perform 1 from core.customers where bank_id = v_staff.bank_id and id = (
    select customer_id from core.accounts where bank_id = v_staff.bank_id and id = p_account) for no key update;
  select status into v_status from core.accounts where bank_id = v_staff.bank_id and id = p_account;
  return jsonb_build_object('code', case
    when v_status is null then 'account_not_found'
    when v_status = 'frozen' then 'ok'
    when v_note = '' then 'reason_required'
    when v_status <> 'active' then 'account_not_active'
    else core.freeze_account(p_account, v_note, 'staff:' || v_staff.id) end);
end;
$$;

create function api.request_unfreeze(p_key uuid, p_account bigint, p_reason text) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('fraud_officer');
begin
  if v_staff.id is null then
    return core.no_staff();
  elsif p_key is null then
    return '{"code": "invalid_key"}';
  end if;
  return core.request_unfreeze(core.staff_key(v_staff.id, p_key), p_account,
    left(trim(coalesce(p_reason, '')), 200), 'staff:' || v_staff.id);
end;
$$;

-- Audit ----------------------------------------------------------------------

-- p_kind is the first word of an action, or "view" for who looked at whom.
create function api.audit_log(p_kind text default null, p_staff bigint default null, p_date date default null,
  p_before bigint default null) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  c_page constant int := 30;
  v_staff core.staff := core.enter_staff('auditor');
  v_zone text;
begin
  if v_staff.id is null then
    return core.no_staff();
  end if;
  v_zone := core.setting('time_zone');
  return (
    with found as (
      -- By time: the template's entries were not written in order.
      select l.*, row_number() over (order by l.at desc, l.id desc) as position from core.audit_logs as l
      where l.bank_id = v_staff.bank_id
        and (p_kind is null or case p_kind when 'view' then l.action = 'customer.viewed'
          else l.action <> 'customer.viewed' and split_part(l.action, '.', 1) = p_kind end)
        and (p_staff is null or l.actor = 'staff:' || p_staff)
        and (p_date is null or (l.at >= p_date::timestamp at time zone v_zone
          and l.at < (p_date + 1)::timestamp at time zone v_zone))
        and (p_before is null or (l.at, l.id) < (select at, id from core.audit_logs
          where bank_id = v_staff.bank_id and id = p_before))
      order by l.at desc, l.id desc limit c_page + 1
    )
    select jsonb_build_object('code', 'ok',
      'items', (select coalesce(jsonb_agg(jsonb_build_object('id', f.id, 'at', f.at, 'by', core.person_json(f.actor),
          'action', f.action, 'target', core.target_json(f.target), 'before', f.before, 'after', f.after)
          order by f.position), '[]') from found as f where f.position <= c_page),
      'next', case when (select count(*) from found) > c_page
        then (select id from found where position = c_page) end));
end;
$$;
create index on core.audit_logs (bank_id, at desc, id desc);

-- Proof ----------------------------------------------------------------------

create function api.check_books() returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('customer_service', 'teller', 'supervisor', 'fraud_officer',
    'loan_officer', 'finance', 'operations', 'auditor');
begin
  if v_staff.id is null then
    return core.no_staff();
  end if;
  return jsonb_build_object('code', 'ok', 'at', now(),
    'journals', (select count(*) from core.journals where bank_id = v_staff.bank_id),
    'checks', (select jsonb_agg(jsonb_build_object('key', check_key, 'ok', ok, 'left', left_total,
      'right', right_total, 'problems', problems)) from core.check_books()));
end;
$$;

-- The last results, and when the next stress test may start.
create function api.proof() returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('customer_service', 'teller', 'supervisor', 'fraud_officer',
    'loan_officer', 'finance', 'operations', 'auditor');
begin
  if v_staff.id is null then
    return core.no_staff();
  end if;
  return jsonb_build_object('code', 'ok', 'size', 1000,
    'retryAt', (select max(started_at) + interval '10 minutes' from core.proof_runs where bank_id = v_staff.bank_id
      and kind = 'load' and started_at > now() - interval '10 minutes'),
    'load', (select core.run_json(r) from core.proof_runs as r where bank_id = v_staff.bank_id and kind = 'load'
      and finished_at is not null order by id desc limit 1),
    'tap', (select core.run_json(r) from core.proof_runs as r where bank_id = v_staff.bank_id and kind = 'tap'
      and finished_at is not null order by id desc limit 1));
end;
$$;

create function api.start_proof(p_kind text) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('customer_service', 'teller', 'supervisor', 'fraud_officer',
    'loan_officer', 'finance', 'operations', 'auditor');
  v_at timestamptz;
  v_run bigint;
begin
  if v_staff.id is null then
    return core.no_staff();
  elsif coalesce(p_kind, '') not in ('load', 'tap') then
    return '{"code": "not_allowed"}';
  end if;
  if p_kind = 'load' then
    v_at := core.load_free_at();
    if v_at is not null then
      return jsonb_build_object('code', 'proof_busy', 'retryAt', v_at);
    end if;
    select max(started_at) + interval '10 minutes' into v_at from core.proof_runs
    where bank_id = v_staff.bank_id and kind = 'load';
    if v_at > now() then
      return jsonb_build_object('code', 'proof_wait', 'retryAt', v_at);
    end if;
  end if;
  perform core.test_accounts();
  insert into core.proof_runs (bank_id, kind, started_by, total_before)
  values (v_staff.bank_id, p_kind, 'staff:' || v_staff.id, core.customer_money()) returning id into v_run;
  perform core.audit('staff:' || v_staff.id, 'proof.started', 'proof:' || v_run, null, jsonb_build_object('kind', p_kind));
  return jsonb_build_object('code', 'ok', 'run', v_run, 'size', case p_kind when 'load' then 1000 else 1 end);
end;
$$;

create function api.proof_transfer(p_run bigint, p_number int) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_session core.sessions := core.enter();
  r core.proof_runs;
begin
  if v_session.staff_id is null then
    return core.no_staff();
  end if;
  select * into r from core.proof_runs where bank_id = v_session.bank_id and id = p_run;
  if r.id is null or r.finished_at is not null or r.started_at < now() - interval '5 minutes'
      or p_number is null or p_number not between 1 and (case r.kind when 'load' then 1000 else 1 end) then
    return '{"code": "not_found"}';
  end if;
  return core.proof_transfer(r, p_number);
end;
$$;

create function api.finish_proof(p_run bigint) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_session core.sessions := core.enter();
  r core.proof_runs;
begin
  if v_session.staff_id is null then
    return core.no_staff();
  end if;
  select * into r from core.proof_runs where bank_id = v_session.bank_id and id = p_run for update;
  if r.id is null then
    return '{"code": "not_found"}';
  end if;
  return jsonb_build_object('code', 'ok', 'result',
    case when r.finished_at is null then core.finish_run(r) else core.run_json(r) end);
end;
$$;

-- What the new pages add to existing answers ---------------------------------

create or replace function api.staff_home() returns jsonb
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
    when v_staff.role in ('teller', 'finance', 'customer_service', 'fraud_officer') then jsonb_build_object(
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
      when 'fraud_officer' then jsonb_build_object('openCases', (
        select count(*) from core.fraud_cases where bank_id = v_bank and status = 'open'),
      'cases', (select coalesce(jsonb_agg(core.case_json(c::core.fraud_cases) order by c.id desc), '[]')
        from (select * from core.fraud_cases where bank_id = v_bank and status = 'open' order by id desc limit 5) as c),
      'frozen', (
        select coalesce(jsonb_agg(core.account_json(id) order by id), '[]')
        from core.accounts where bank_id = v_bank and status = 'frozen'))
      else '{}' end;
end;
$$;

create or replace function api.approvals(p_waiting boolean, p_before bigint default null) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  c_page constant int := 30;
  v_staff core.staff := core.enter_staff('supervisor', 'auditor', 'teller', 'finance', 'customer_service', 'fraud_officer');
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

create or replace function api.settle_request(p_key uuid) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('teller', 'finance', 'customer_service', 'fraud_officer');
begin
  if v_staff.id is null then
    return core.no_staff();
  elsif p_key is null then
    return '{"code": "invalid_key"}';
  end if;
  return core.settle(core.staff_key(v_staff.id, p_key), 'staff:' || v_staff.id);
end;
$$;

create or replace function api.search_customers(p_search text default null, p_after bigint default null) returns jsonb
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
        and (not c.is_test or v_search <> '')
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

create or replace function core.register(p_seed int, p_product text, p_actor text) returns jsonb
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
  elsif (select count(*) from core.customers where bank_id = v_bank and not is_test) >= c_max then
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

create or replace function api.customer(p_id bigint) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('customer_service', 'teller', 'supervisor', 'fraud_officer',
    'loan_officer', 'auditor');
  c core.customers;
  -- Why an account is frozen stays with the people who decide about it.
  v_why boolean;
begin
  if v_staff.id is null then
    return core.no_staff();
  end if;
  select * into c from core.customers where bank_id = v_staff.bank_id and id = p_id;
  if c.id is null then
    return '{"code": "not_found"}';
  end if;
  v_why := v_staff.role in ('fraud_officer', 'supervisor', 'auditor');
  perform core.log_view(v_staff.id, c.id);
  return jsonb_build_object('code', 'ok', 'at', now(), 'role', v_staff.role,
    'id', c.id, 'name', c.full_name, 'cif', c.cif, 'status', c.status, 'birthDate', c.birth_date, 'playable', c.playable,
    -- Only customer service needs the whole number.
    'nationalId', case when v_staff.role = 'customer_service' then c.national_id
      else '00••••••••••' || right(c.national_id, 4) end,
    'accounts', core.accounts_of(c.id),
    'openCase', case when v_why then (select id from core.fraud_cases
      where bank_id = c.bank_id and customer_id = c.id and status = 'open') end,
    'dailyLeft', (select greatest(max_daily - core.sent_today(c.id), 0) from core.limits
      where bank_id = c.bank_id and transfer_kind = 'internal'),
    'requests', (select coalesce(jsonb_agg(core.request_json(q) order by q.id desc), '[]')
      from core.approval_requests as q
      left join core.transfers as t on t.bank_id = q.bank_id and t.id = q.transfer_id
      join core.accounts as a on a.bank_id = q.bank_id and a.id = coalesce(q.account_id, t.from_account_id)
      where q.bank_id = c.bank_id and q.status = 'pending' and a.customer_id = c.id),
    'history', (select coalesce(jsonb_agg(jsonb_build_object('id', h.id, 'at', h.at, 'action', h.action,
        'by', core.person_json(h.actor), 'account', h.number, 'before', h.before,
        'after', case when v_why then h.after else h.after - 'reason' end) order by h.id desc), '[]')
      from (
        select l.*, a.number from core.audit_logs as l
        left join core.accounts as a on a.bank_id = l.bank_id and 'account:' || a.id = l.target
        where l.bank_id = c.bank_id and l.action in ('customer.registered', 'account.opened', 'account.status',
            'pin.locked', 'pin.changed', 'pin.reset', 'device.added', 'device.removed')
          and l.target in (select 'customer:' || c.id union all
            select 'account:' || id from core.accounts where bank_id = c.bank_id and customer_id = c.id)
        order by l.id desc limit 20) as h));
end;
$$;

create or replace function core.request_json(q core.approval_requests) returns jsonb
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
      from core.transfers where bank_id = q.bank_id and id = q.transfer_id)
      when q.kind = 'close_account' then core.account_json((q.data ->> 'to')::bigint) end,
    'note', (select nullif(note, '') from core.transfers where bank_id = q.bank_id and id = q.transfer_id),
    'account', core.account_json(q.account_id),
    'target', (select jsonb_build_object('id', id, 'reference', reference, 'kind', kind)
      from core.journals where bank_id = q.bank_id and id = q.target_journal_id));
$$;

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
          'name', (select full_name from core.customers where bank_id = b.id and id = v_session.customer_id),
          -- The app shows the PIN on screen as long as it is the demo's own.
          'demoPin', (select is_demo from core.pins where bank_id = b.id and customer_id = v_session.customer_id))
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

-- Rights ---------------------------------------------------------------------

grant create on schema api to bank_api;
do $$
declare
  f regprocedure;
begin
  foreach f in array array['api.fraud_cases(boolean, bigint)', 'api.decide_case(bigint, text, text)',
    'api.freeze_account(bigint, text)', 'api.request_unfreeze(uuid, bigint, text)',
    'api.audit_log(text, bigint, date, bigint)', 'api.check_books()', 'api.proof()', 'api.start_proof(text)',
    'api.proof_transfer(bigint, int)', 'api.finish_proof(bigint)', 'api.change_pin(text, text)', 'api.devices()',
    'api.remove_device(bigint)', 'api.simulate_new_device()', 'api.reset_pin(bigint)',
    'api.request_closing(uuid, bigint, text)']::regprocedure[]
  loop
    execute format('alter function %s owner to bank_api', f);
    execute format('revoke execute on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
end;
$$;
revoke create on schema api from bank_api;
