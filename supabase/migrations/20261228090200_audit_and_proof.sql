-- The audit log is written by the tables themselves, so no function can forget
-- it. Then the proof page: many transfers at once, and one transfer many times.

create function core.audit_request() returns trigger
language plpgsql set search_path = ''
as $$
declare
  v_after jsonb := jsonb_strip_nulls(jsonb_build_object('kind', new.kind, 'amount', new.amount,
    'reason', case when tg_op = 'UPDATE' then new.reason end));
begin
  if tg_op = 'INSERT' then
    perform core.audit(new.requested_by, 'request.created', 'request:' || new.id, null, v_after, new.requested_at);
  else
    perform core.audit(coalesce(new.decided_by, 'system'), 'request.' || new.status, 'request:' || new.id,
      null, v_after, new.decided_at);
  end if;
  return null;
end;
$$;
create trigger audit_created after insert on core.approval_requests
  for each row execute function core.audit_request();
create trigger audit_decided after update on core.approval_requests
  for each row when (old.status <> new.status) execute function core.audit_request();

-- What staff post on their own. Anything approved is already there as a request.
create function core.audit_journal() returns trigger
language plpgsql set search_path = ''
as $$
begin
  perform core.audit(new.created_by, 'journal.posted', 'journal:' || new.id, null,
    jsonb_build_object('kind', new.kind, 'amount', new.total), new.posted_at);
  return null;
end;
$$;
create trigger audit_posted after insert on core.journals
  for each row when (new.created_by like 'staff:%' and new.approved_by is null and new.kind <> 'reversal')
  execute function core.audit_journal();

create or replace function core.decide_request(p_request bigint, p_approve boolean, p_reason text, p_staff bigint,
  p_at timestamptz default null) returns jsonb
language plpgsql set search_path = ''
as $$
declare
  v_bank uuid := core.current_bank();
  v_actor text := 'staff:' || p_staff;
  v_reason text := nullif(left(trim(coalesce(p_reason, '')), 200), '');
  q core.approval_requests;
  v_posting core.posting;
  v_status text;
begin
  select * into q from core.approval_requests where bank_id = v_bank and id = p_request for update;
  if q.id is null then
    return '{"code": "request_not_found"}';
  elsif q.status <> 'pending' then
    return case when q.decided_by = v_actor and p_approve = (q.status <> 'rejected') then core.decision_json(q)
      else jsonb_build_object('code', 'already_decided', 'status', q.status) end;
  elsif q.requested_by = v_actor then
    return '{"code": "own_request"}';
  elsif not p_approve and v_reason is null then
    return '{"code": "reason_required"}';
  elsif q.expires_at <= now() then
    return '{"code": "already_decided", "status": "expired"}';
  end if;

  if p_approve then
    v_posting := core.run_request(q, v_actor, p_at);
    v_status := case v_posting.code when 'ok' then 'approved' else 'failed' end;
    v_reason := case when v_status = 'failed' then v_posting.code end;
  else
    v_status := 'rejected';
  end if;
  if v_status <> 'approved' then
    perform core.undo_request(q, v_status, case v_status when 'failed' then v_reason else 'rejected' end);
  end if;
  update core.approval_requests set status = v_status, decided_by = v_actor,
    decided_at = coalesce(p_at, clock_timestamp()), reason = v_reason, journal_id = v_posting.journal_id
  where bank_id = v_bank and id = q.id
  returning * into q;
  return core.decision_json(q);
end;
$$;

create or replace function core.expire_approvals() returns int
language plpgsql set search_path = ''
as $$
declare
  q core.approval_requests;
  t record;
  v_count int := 0;
begin
  for q in
    select * from core.approval_requests where status = 'pending' and expires_at <= now()
    for update skip locked
  loop
    perform set_config('app.bank_id', q.bank_id::text, true);
    perform core.undo_request(q, 'expired', 'no_decision');
    update core.approval_requests set status = 'expired', decided_at = clock_timestamp()
    where bank_id = q.bank_id and id = q.id;
    v_count := v_count + 1;
  end loop;
  -- A transfer that no fraud officer looked at. Its case stays open.
  for t in
    select x.bank_id, x.id from core.transfers as x
    join core.accounts as a on a.bank_id = x.bank_id and a.id = x.from_account_id
    join core.customers as c on c.bank_id = a.bank_id and c.id = a.customer_id
    where x.review_until <= now() for no key update of c skip locked
  loop
    perform set_config('app.bank_id', t.bank_id::text, true);
    -- Read again now that the customer is locked: someone may have just decided.
    continue when not exists (select 1 from core.transfers where bank_id = t.bank_id and id = t.id and review_until is not null);
    perform core.undo_transfer(t.id, 'expired', 'no_decision');
    perform core.audit('system', 'transfer.expired', 'transfer:' || t.id);
    v_count := v_count + 1;
  end loop;
  perform set_config('app.bank_id', '', true);
  return v_count;
end;
$$;

-- What an entry is about, in words a person can use.
create function core.target_json(p_target text) returns jsonb
language sql stable set search_path = ''
as $$
  select jsonb_strip_nulls(jsonb_build_object('kind', x.kind, 'id', x.id) || coalesce(case x.kind
    when 'customer' then (select jsonb_build_object('label', full_name, 'customerId', id)
      from core.customers where bank_id = core.current_bank() and id = x.id)
    when 'account' then (select jsonb_build_object('label', c.full_name || ', ' || a.number, 'customerId', c.id)
      from core.accounts as a join core.customers as c on c.bank_id = a.bank_id and c.id = a.customer_id
      where a.bank_id = core.current_bank() and a.id = x.id)
    when 'case' then (select jsonb_build_object('label', c.full_name, 'customerId', c.id)
      from core.fraud_cases as f join core.customers as c on c.bank_id = f.bank_id and c.id = f.customer_id
      where f.bank_id = core.current_bank() and f.id = x.id)
    when 'journal' then (select jsonb_build_object('label', reference)
      from core.journals where bank_id = core.current_bank() and id = x.id)
    when 'request' then (select jsonb_build_object('label', c.full_name)
      from core.approval_requests as q
      left join core.transfers as t on t.bank_id = q.bank_id and t.id = q.transfer_id
      join core.accounts as a on a.bank_id = q.bank_id and a.id = coalesce(q.account_id, t.from_account_id)
      join core.customers as c on c.bank_id = a.bank_id and c.id = a.customer_id
      where q.bank_id = core.current_bank() and q.id = x.id)
    when 'staff' then (select jsonb_build_object('label', full_name, 'role', role)
      from core.staff where bank_id = core.current_bank() and id = x.id)
  end, '{}'))
  from (select split_part(p_target, ':', 1), split_part(p_target, ':', 2)::bigint) as x (kind, id);
$$;

-- Proof ----------------------------------------------------------------------

-- Test customers belong to the stress test. They are found only by searching.
alter table core.customers add column is_test boolean not null default false;

create table core.proof_runs (
  bank_id uuid not null references core.banks,
  id bigint generated by default as identity,
  kind text not null check (kind in ('load', 'tap')),
  started_by text not null,
  started_at timestamptz not null default clock_timestamp(),
  finished_at timestamptz,
  total_before bigint not null,
  result jsonb,
  primary key (bank_id, id)
);
create index on core.proof_runs (started_at) where kind = 'load';
select core.protect_table('core.proof_runs');
grant update (finished_at, result) on core.proof_runs to bank_api;

-- Everything the bank owes its customers.
create function core.customer_money() returns bigint
language sql stable set search_path = ''
as $$ select coalesce(sum(ledger), 0)::bigint from core.account_balances where bank_id = core.current_bank() $$;

-- One stress test at a time for the whole project, because it can use all of a
-- small database server. Looks across banks, so it needs its own rights.
create function core.load_free_at() returns timestamptz
language plpgsql security definer set search_path = ''
as $$
begin
  perform pg_advisory_xact_lock(hashtext('core.load_test'));
  return (select max(started_at) + interval '2 minutes' from core.proof_runs
    where kind = 'load' and finished_at is null and started_at > now() - interval '2 minutes');
end;
$$;

-- 20 test customers with Rp200.000 each, made for the first test.
create function core.test_accounts() returns void
language plpgsql set search_path = ''
as $$
declare
  c_count constant int := 20;
  v_bank uuid := core.current_bank();
  v_customer bigint;
  v_result jsonb;
begin
  perform pg_advisory_xact_lock(hashtextextended(v_bank::text || ':customers', 0));
  if exists (select 1 from core.customers where bank_id = v_bank and is_test) then
    return;
  end if;
  for i in 1 .. c_count loop
    insert into core.customers (bank_id, cif, full_name, national_id, birth_date, is_test)
    select v_bank, 'CIF' || lpad((count(*) + 1)::text, 6, '0'), 'Akun Uji ' || lpad(i::text, 2, '0'),
      '00' || lpad((99000000000000 + i)::text, 14, '0'), '2000-01-01', true
    from core.customers where bank_id = v_bank
    returning id into v_customer;
    v_result := core.post_request('test-account:' || i, 'cash_deposit', 'DEP', array[
      ('1010', null, 'debit', 200000),
      (null, core.open_account(v_customer, 'savings'), 'credit', 200000)]::core.entry[], 'system');
    if v_result ->> 'code' <> 'ok' then
      raise exception 'test account: %', v_result;
    end if;
  end loop;
end;
$$;

-- One transfer of a test. The server decides who, to whom, and how much, only
-- from the number. So asking again for the same number never sends twice.
create function core.proof_transfer(p_run core.proof_runs, p_number int) returns jsonb
language plpgsql set search_path = ''
as $$
declare
  v_accounts bigint[] := array(select a.id from core.customers as c
    join core.accounts as a on a.bank_id = c.bank_id and a.customer_id = c.id
    where c.bank_id = p_run.bank_id and c.is_test order by a.id);
  v_count int := cardinality(v_accounts);
  v_pick bigint := hashtextextended(p_run.id || ':' || p_number, 7) & 9007199254740991;
  v_from int := v_pick % v_count;
  v_to int := (v_from + 1 + (v_pick / v_count) % (v_count - 1)) % v_count;
begin
  return core.transfer_internal('proof:' || p_run.id || ':' || p_number, v_accounts[v_from + 1],
    (select number from core.accounts where bank_id = p_run.bank_id and id = v_accounts[v_to + 1]),
    case p_run.kind when 'tap' then 1000 else 1000 * (1 + (v_pick / 1000) % 60) end, '', 'system');
end;
$$;

create function core.run_json(r core.proof_runs) returns jsonb
language sql stable set search_path = ''
as $$
  select jsonb_build_object('id', r.id, 'kind', r.kind, 'startedAt', r.started_at, 'finishedAt', r.finished_at) || coalesce(r.result, '{}');
$$;

create function core.finish_run(r core.proof_runs) returns jsonb
language plpgsql set search_path = ''
as $$
declare
  v_prefix text := 'proof:' || r.id || ':';
begin
  update core.proof_runs as p set finished_at = clock_timestamp(), result = (
    select jsonb_build_object(
      'succeeded', count(*) filter (where k.result ->> 'code' = 'ok'),
      'refused', count(*) filter (where k.result ->> 'code' = 'insufficient_funds'),
      'other', count(*) filter (where k.result ->> 'code' not in ('ok', 'insufficient_funds')),
      'journals', count(j.id), 'journalId', min(j.id),
      'seconds', round(extract(epoch from max(j.posted_at) - min(j.posted_at))::numeric, 1),
      'totalBefore', r.total_before, 'totalAfter', core.customer_money())
    from core.idempotency_keys as k
    left join core.journals as j on j.bank_id = k.bank_id and j.request_key = k.key
    where k.bank_id = r.bank_id and starts_with(k.key, v_prefix))
  where p.bank_id = r.bank_id and p.id = r.id and p.finished_at is null
  returning * into r;
  perform core.audit(r.started_by, 'proof.finished', 'proof:' || r.id, null, jsonb_build_object('kind', r.kind) || r.result);
  return core.run_json(r);
end;
$$;

-- Copying and deleting a bank include the new tables --------------------------

create or replace function core.copy_bank(p_source uuid, p_expires_at timestamptz) returns uuid
language plpgsql set search_path = ''
as $$
declare
  v_new uuid := gen_random_uuid();
  v_last date;
  v_shift int;
begin
  select b.business_date, (now() at time zone s.value)::date - b.business_date
  into strict v_last, v_shift
  from core.banks as b
  join core.settings as s on s.bank_id = b.id and s.key = 'time_zone'
  where b.id = p_source;

  insert into core.banks (id, kind, business_date, expires_at)
  values (v_new, 'sandbox', v_last + v_shift, p_expires_at);
  insert into core.settings select v_new, key, value from core.settings where bank_id = p_source;
  insert into core.gl_accounts select v_new, code, key, type, is_control
    from core.gl_accounts where bank_id = p_source;
  insert into core.products select v_new, code, gl_code, min_balance, monthly_fee, yearly_rate
    from core.products where bank_id = p_source;
  insert into core.limits select v_new, transfer_kind, max_each, max_daily, approval_from
    from core.limits where bank_id = p_source;
  insert into core.customers select v_new, id, cif, full_name, national_id, birth_date, status, playable
    from core.customers where bank_id = p_source;
  insert into core.staff select v_new, id, full_name, role from core.staff where bank_id = p_source;
  insert into core.accounts select v_new, id, customer_id, product_code, number, status, opened_on + v_shift
    from core.accounts where bank_id = p_source;
  insert into core.account_balances select v_new, account_id, ledger, held
    from core.account_balances where bank_id = p_source;
  insert into core.holds
    select v_new, id, account_id, amount, reason, status,
      least(created_at + make_interval(days => v_shift), now()),
      case when resolved_at is not null then least(resolved_at + make_interval(days => v_shift), now()) end
    from core.holds where bank_id = p_source;

  insert into core.cash_drawers (bank_id, id, staff_id, business_date, status, closed_at)
    select v_new, id, staff_id, business_date + v_shift, status,
      least(closed_at + make_interval(days => v_shift), case when closed_at is not null then now() end)
    from core.cash_drawers where bank_id = p_source;

  -- Today's entries must not lie in the future, whatever time the visitor
  -- arrives, so they are spaced backwards from now.
  insert into core.journals (bank_id, id, business_date, posted_at, kind, reference, total, line_count,
    reversal_of, request_key, created_by, approved_by, drawer_id)
  select v_new, j.id, j.business_date + v_shift,
    case when j.business_date = v_last
      then now() - make_interval(mins => 9 * (row_number() over (partition by j.business_date order by j.id desc))::int)
      else j.posted_at + make_interval(days => v_shift) end,
    j.kind,
    split_part(j.reference, '-', 1) || '-' || to_char(j.business_date + v_shift, 'YYYYMMDD')
      || '-' || split_part(j.reference, '-', 3),
    j.total, j.line_count, j.reversal_of, j.request_key, j.created_by, j.approved_by, j.drawer_id
  from core.journals as j where j.bank_id = p_source;
  insert into core.journal_lines (bank_id, id, journal_id, gl_code, account_id, side, amount, business_date)
    select v_new, id, journal_id, gl_code, account_id, side, amount, business_date + v_shift
    from core.journal_lines where bank_id = p_source;
  insert into core.fraud_cases (bank_id, id, customer_id, status, opened_at, decided_by, decided_at, note)
    select v_new, id, customer_id, status, least(opened_at + make_interval(days => v_shift), now()), decided_by,
      least(decided_at + make_interval(days => v_shift), case when decided_at is not null then now() end), note
    from core.fraud_cases where bank_id = p_source;
  insert into core.transfers (bank_id, id, kind, status, from_account_id, to_account_id, amount, fee,
    note, journal_id, hold_id, reason, request_key, created_by, business_date, created_at,
    fraud_case_id, review_until)
  select v_new, t.id, t.kind, t.status, t.from_account_id, t.to_account_id, t.amount, t.fee, t.note,
    t.journal_id, t.hold_id, t.reason, t.request_key, t.created_by, t.business_date + v_shift,
    coalesce(j.posted_at, least(t.created_at + make_interval(days => v_shift), now())),
    t.fraud_case_id, case when t.review_until is not null then coalesce(p_expires_at, 'infinity') end
  from core.transfers as t
  left join core.journals as j on j.bank_id = v_new and j.id = t.journal_id
  where t.bank_id = p_source;
  -- Alerts and their case happened when their transfers did.
  insert into core.fraud_alerts (bank_id, id, case_id, rule, transfers, at)
    select v_new, l.id, l.case_id, l.rule, l.transfers, (select max(t.created_at) from core.transfers as t
      where t.bank_id = v_new and t.id = any (l.transfers))
    from core.fraud_alerts as l where l.bank_id = p_source;
  update core.fraud_cases as c set opened_at = (select min(at) from core.fraud_alerts as l
    where l.bank_id = v_new and l.case_id = c.id) where c.bank_id = v_new and c.status = 'open';
  insert into core.pins (bank_id, customer_id, hash)
    select v_new, customer_id, hash from core.pins where bank_id = p_source;
  insert into core.recipients (bank_id, id, customer_id, account_id, last_used_at)
    select v_new, id, customer_id, account_id, least(last_used_at + make_interval(days => v_shift), now())
    from core.recipients where bank_id = p_source;
  -- A waiting request stays open for as long as the sandbox does.
  insert into core.approval_requests (bank_id, id, kind, status, transfer_id, account_id, hold_id,
    drawer_id, target_journal_id, journal_id, data, amount, requested_by, requested_at, expires_at,
    decided_by, decided_at, reason)
    select v_new, q.id, q.kind, q.status, q.transfer_id, q.account_id, q.hold_id,
      q.drawer_id, q.target_journal_id, q.journal_id, q.data, q.amount, q.requested_by,
      least(q.requested_at + make_interval(days => v_shift), j.posted_at, now()),
      coalesce(p_expires_at, 'infinity'), q.decided_by,
      case when q.decided_at is not null
        then coalesce(j.posted_at, least(q.decided_at + make_interval(days => v_shift), now())) end,
      q.reason
    from core.approval_requests as q
    left join core.journals as j on j.bank_id = v_new and j.id = q.journal_id
    where q.bank_id = p_source;
  insert into core.cash_counts (bank_id, id, drawer_id, request_id, notes, expected, counted, status, counted_at)
    select v_new, id, drawer_id, request_id, notes, expected, counted, status,
      least(counted_at + make_interval(days => v_shift), now())
    from core.cash_counts where bank_id = p_source;
  insert into core.notifications (bank_id, id, customer_id, kind, data, transfer_id, created_at, read_at)
    select v_new, n.id, n.customer_id, n.kind, n.data, n.transfer_id,
      coalesce(t.created_at, least(n.created_at + make_interval(days => v_shift), now())),
      case when n.read_at is not null then least(n.read_at + make_interval(days => v_shift), now()) end
    from core.notifications as n
    left join core.transfers as t on t.bank_id = v_new and t.id = n.transfer_id
    where n.bank_id = p_source;
  insert into core.audit_logs (bank_id, id, at, actor, action, target, before, after)
    -- With the time of what they describe, which moved to end just before now.
    select v_new, l.id, coalesce(j.posted_at,
        case when l.action = 'request.created' then q.requested_at when l.action like 'request.%' then q.decided_at end,
        a.at, least(l.at + make_interval(days => v_shift), now())),
      l.actor, l.action, l.target, l.before, l.after
    from core.audit_logs as l
    left join core.journals as j on j.bank_id = v_new and l.action like 'journal.%' and l.target = 'journal:' || j.id
    left join core.approval_requests as q on q.bank_id = v_new and l.action like 'request.%' and l.target = 'request:' || q.id
    left join core.fraud_alerts as a on a.bank_id = v_new and l.action = 'alert.raised'
      and l.target = 'case:' || a.case_id and l.after ->> 'rule' = a.rule
    where l.bank_id = p_source;
  return v_new;
end;
$$;

create or replace function core.delete_bank(p_bank uuid) returns void
language plpgsql security definer set search_path = ''
as $$
begin
  delete from core.demo_codes where bank_id = p_bank;
  delete from core.sessions where bank_id = p_bank;
  delete from core.audit_logs where bank_id = p_bank;
  delete from core.notifications where bank_id = p_bank;
  delete from core.cash_counts where bank_id = p_bank;
  delete from core.approval_requests where bank_id = p_bank;
  delete from core.recipients where bank_id = p_bank;
  delete from core.devices where bank_id = p_bank;
  delete from core.pins where bank_id = p_bank;
  delete from core.transfers where bank_id = p_bank;
  delete from core.fraud_alerts where bank_id = p_bank;
  delete from core.fraud_cases where bank_id = p_bank;
  delete from core.proof_runs where bank_id = p_bank;
  delete from core.holds where bank_id = p_bank;
  delete from core.journal_lines where bank_id = p_bank;
  delete from core.journals where bank_id = p_bank;
  delete from core.cash_drawers where bank_id = p_bank;
  delete from core.idempotency_keys where bank_id = p_bank;
  delete from core.account_balances where bank_id = p_bank;
  delete from core.accounts where bank_id = p_bank;
  delete from core.customers where bank_id = p_bank;
  delete from core.staff where bank_id = p_bank;
  delete from core.limits where bank_id = p_bank;
  delete from core.products where bank_id = p_bank;
  delete from core.gl_accounts where bank_id = p_bank;
  delete from core.settings where bank_id = p_bank;
  delete from core.banks where id = p_bank;
end;
$$;

grant execute on function core.target_json(text), core.customer_money(), core.load_free_at(), core.test_accounts(),
  core.proof_transfer(core.proof_runs, int), core.run_json(core.proof_runs), core.finish_run(core.proof_runs) to bank_api;
grant create on schema core to bank_admin;
alter function core.load_free_at() owner to bank_admin;
revoke create on schema core from bank_admin;
