-- What customers and staff see of loans, and what they can do.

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

create function core.schedule_of(p_loan bigint) returns jsonb
language sql stable set search_path = ''
as $$
  select jsonb_agg(jsonb_build_object('number', s.number, 'dueOn', s.due_on, 'principal', s.principal, 'interest', s.interest,
      'lateFee', s.late_fee, 'total', s.principal + s.interest + s.late_fee, 'balance', s.balance, 'paidOn', p.paid_on,
      -- Paid together with the rest, so its own numbers no longer apply.
      'settled', p.kind = 'payoff',
      'status', case when p.id is not null then 'paid' when s.due_on < b.business_date then 'late'
        when s.number = s.first_open then 'next' else 'open' end) order by s.number)
  from (
    select d.*, coalesce(sum(principal) over (order by number desc rows between unbounded preceding and 1 preceding), 0)::bigint as balance,
      min(number) filter (where payment_id is null) over () as first_open
    from core.loan_schedule as d where bank_id = core.current_bank() and loan_id = p_loan) as s
  join core.banks as b on b.id = s.bank_id
  left join core.loan_payments as p on p.bank_id = s.bank_id and p.id = s.payment_id;
$$;

create function core.owed_json(p_loan bigint, p_what text) returns jsonb
language sql stable set search_path = ''
as $$
  select jsonb_build_object('number', o.number, 'principal', o.principal, 'interest', o.interest, 'lateFee', o.late_fee,
    'total', o.total, 'mayPay', o.may_pay, 'dueOn', s.due_on)
  from core.loan_owed(p_loan, p_what) as o
  join core.loan_schedule as s on s.bank_id = core.current_bank() and s.loan_id = p_loan and s.number = o.number;
$$;

create function core.loan_json(l core.loans, p_full boolean) returns jsonb
language sql stable set search_path = ''
as $$
  select jsonb_build_object('id', l.id, 'status', l.status, 'amount', l.amount, 'months', l.months,
      'rate', trim_scale(l.yearly_rate * 100), 'installment', l.installment, 'startedOn', l.started_on, 'endedOn', l.ended_on,
      'writtenOff', l.written_off, 'account', a.number, 'accountId', a.id, 'accountStatus', a.status,
      'paid', x.paid, 'principalLeft', case when l.status = 'paid' then 0 else x.principal end,
      'daysLate', case when l.status = 'running' then core.days_late(l.id) else 0 end,
      'next', case when l.status = 'running' then core.owed_json(l.id, 'next') end)
    || case when p_full then jsonb_build_object('payoff', case when l.status = 'running' then core.owed_json(l.id, 'all') end,
      'schedule', core.schedule_of(l.id)) else '{}' end
  from core.accounts as a, (
    select count(*) filter (where payment_id is not null) as paid,
      coalesce(sum(principal) filter (where payment_id is null), 0)::bigint as principal
    from core.loan_schedule where bank_id = l.bank_id and loan_id = l.id) as x
  where a.bank_id = l.bank_id and a.id = l.account_id;
$$;
create function core.loans_of(p_customer bigint, p_full boolean) returns jsonb
language sql stable set search_path = ''
as $$
  select coalesce(jsonb_agg(core.loan_json(l, p_full) order by l.status <> 'running', l.id desc), '[]')
  from core.loans as l where l.bank_id = core.current_bank() and l.customer_id = p_customer;
$$;

-- For the customer both steps of the review are one: it is being looked at.
create function core.application_status(a core.loan_applications) returns jsonb
language sql stable set search_path = ''
as $$
  select jsonb_build_object('id', a.id, 'status', case a.status when 'waiting' then 'review' else a.status end,
    'canCancel', a.status = 'review', 'amount', a.amount, 'months', a.months, 'purpose', a.purpose, 'appliedOn', a.applied_on);
$$;
create function core.application_json(a core.loan_applications) returns jsonb
language sql stable set search_path = ''
as $$
  select jsonb_build_object('id', a.id, 'status', a.status, 'amount', a.amount, 'months', a.months, 'purpose', a.purpose,
    'appliedOn', a.applied_on, 'appliedAt', a.applied_at, 'income', a.income, 'note', a.note, 'returned', a.returned,
    'reviewedBy', core.person_json(a.reviewed_by), 'reviewedAt', a.reviewed_at, 'account', core.account_json(a.account_id),
    -- With today's loans, not those of the day it was sent.
    'quote', case when a.status in ('review', 'waiting') then core.quote_loan(a.customer_id, a.account_id, a.amount, a.months,
      a.income, a.other_debts, a.yearly_rate) end, 'plan', core.quote_plan(a.amount, a.months, a.yearly_rate),
    'loanId', (select id from core.loans where bank_id = a.bank_id and application_id = a.id));
$$;

-- The customer ---------------------------------------------------------------

create function api.loans() returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
  v_bank uuid := core.current_bank();
begin
  return case when v_customer is null then core.no_customer() else jsonb_build_object('code', 'ok',
    'loans', core.loans_of(v_customer, true),
    'applications', (select coalesce(jsonb_agg(core.application_status(a::core.loan_applications) order by a.id desc), '[]')
      from (select * from core.loan_applications where bank_id = v_bank and customer_id = v_customer
        and status <> 'approved' order by id desc limit 3) as a),
    'accounts', core.spendable(v_customer),
    'minimum', core.setting('loan_min')::bigint, 'maximum', core.setting('loan_max')::bigint,
    'maxRatio', trim_scale(core.setting('loan_ratio')::numeric * 100),
    'lateFee', core.setting('loan_late_fee')::bigint, 'lateDays', core.setting('loan_late_days')::int,
    'incomes', to_jsonb(string_to_array(core.setting('loan_incomes'), ',')::bigint[]),
    'debts', to_jsonb(string_to_array(core.setting('loan_debts'), ',')::bigint[]),
    'terms', (select jsonb_agg(jsonb_build_object('months', months, 'rate', trim_scale(yearly_rate * 100)) order by months)
      from core.loan_terms where bank_id = v_bank)) end;
end;
$$;
-- Costs nothing and promises nothing.
create function api.simulate_loan(p_amount bigint, p_months int) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
begin
  return case when v_customer is null then core.no_customer() else coalesce(core.check_loan_size(p_amount, p_months), (
    select core.quote_plan(p_amount, p_months, t.yearly_rate) || jsonb_build_object('code', 'ok',
      'schedule', (select jsonb_agg(jsonb_build_object('number', p.number, 'dueOn', p.due_on, 'principal', p.principal,
          'interest', p.interest, 'lateFee', 0, 'total', p.principal + p.interest, 'balance', p.balance, 'status', 'open') order by p.number)
        from core.banks as b, core.loan_plan(p_amount, p_months, t.yearly_rate, b.business_date) as p where b.id = t.bank_id))
    from core.loan_terms as t where t.bank_id = core.current_bank() and t.months = p_months)) end;
end;
$$;
create function api.review_loan(p_account bigint, p_amount bigint, p_months int, p_income bigint, p_debts bigint) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
begin
  return case when v_customer is null then core.no_customer()
    when exists (select 1 from core.loan_applications where bank_id = core.current_bank() and customer_id = v_customer
      and status in ('review', 'waiting')) then '{"code": "already_applied"}'
    else core.quote_loan(v_customer, p_account, p_amount, p_months, p_income, p_debts) end;
end;
$$;
create function api.apply_for_loan(p_key uuid, p_account bigint, p_amount bigint, p_months int, p_purpose text,
  p_income bigint, p_debts bigint, p_pin text) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
  v_key text := 'app:' || v_customer || ':' || p_key;
begin
  return case when v_customer is null then core.no_customer() else coalesce(core.confirm(v_customer, v_key, p_pin),
    core.apply_for_loan(v_key, v_customer, p_account, p_amount, p_months, p_purpose, p_income, p_debts)) end;
end;
$$;
create function api.cancel_application(p_id bigint) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
begin
  return case when v_customer is null then core.no_customer() else core.cancel_application(v_customer, p_id) end;
end;
$$;
create function api.pay_loan(p_key uuid, p_loan bigint, p_from bigint, p_all boolean, p_total bigint, p_pin text) returns jsonb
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
  v_result := coalesce(core.confirm(v_customer, v_key, p_pin), core.pay_loan(v_key, v_customer, p_loan, p_from, p_all, p_total));
  return core.with_slip(v_customer, v_result);
end;
$$;

select pg_temp.patch('api.home()', $q$'deposits', core.deposits_json(v_customer),$q$,
  $q$'deposits', core.deposits_json(v_customer), 'loans', (select coalesce(jsonb_agg(l), '[]')
      from jsonb_array_elements(core.loans_of(v_customer, false)) as l where l ->> 'status' <> 'paid'),$q$);
select pg_temp.patch('api.home()', '      order by 5, 1, 2 limit 3) as u)', $q$      union all
      select 'loan', l.id, null, o.total, s.due_on
      from core.loans as l cross join lateral core.loan_owed(l.id, 'next') as o
      join core.loan_schedule as s on s.bank_id = l.bank_id and s.loan_id = l.id and s.number = o.number
      where l.bank_id = core.current_bank() and l.customer_id = v_customer and l.status = 'running'
      order by 5, 1, 2 limit 3) as u)$q$);

-- The bank is on the other side, so that side has no name.
select pg_temp.patch('core.customer_slip(bigint, text)', $q$  if exists (select 1 from core.journals where bank_id = v_bank and id = v_id and kind = 'deposit_out') then$q$,
  $q$  if exists (select 1 from core.journals where bank_id = v_bank and id = v_id and kind in ('loan_payout', 'loan_payment')) then
    return (
      select jsonb_build_object('id', p_slip, 'kind', j.kind, 'status', 'completed',
        'direction', case l.side when 'credit' then 'in' else 'out' end,
        'from', case l.side when 'debit' then x.person end, 'to', case l.side when 'credit' then x.person end,
        'amount', j.total, 'fee', 0, 'total', j.total, 'note', '',
        'loan', (select jsonb_build_object('kind', p.kind, 'number', p.number, 'months', n.months, 'principal', p.principal,
            'interest', p.interest, 'lateFee', p.late_fee)
          from core.loan_payments as p join core.loans as n on n.bank_id = p.bank_id and n.id = p.loan_id
          where p.bank_id = j.bank_id and p.journal_id = j.id),
        'at', j.posted_at, 'date', j.business_date, 'reference', j.reference, 'expiresAt', null)
      from core.journals as j
      join core.journal_lines as l on l.bank_id = j.bank_id and l.journal_id = j.id and l.account_id is not null
      join core.accounts as a on a.bank_id = j.bank_id and a.id = l.account_id
      join core.customers as c on c.bank_id = a.bank_id and c.id = a.customer_id
      cross join lateral (select jsonb_build_object('name', c.full_name, 'number', a.number) as person) as x
      where j.bank_id = v_bank and j.id = v_id and a.customer_id = p_customer);
  end if;
  if exists (select 1 from core.journals where bank_id = v_bank and id = v_id and kind = 'deposit_out') then$q$);

-- Staff ----------------------------------------------------------------------

-- "p_view": applications (open ones), decided, running, overdue, or ended.
create function api.loan_book(p_view text default 'applications', p_before bigint default null) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  c_page constant int := 30;
  v_staff core.staff := core.enter_staff('loan_officer', 'supervisor', 'auditor');
  v_bank uuid := v_staff.bank_id;
begin
  if v_staff.id is null then
    return core.no_staff();
  end if;
  return jsonb_build_object('code', 'ok', 'at', now(),
    'toReview', (select count(*) from core.loan_applications where bank_id = v_bank and status = 'review'),
    -- How much is lent, by how late it is.
    'levels', (select jsonb_agg(jsonb_build_object('level', x.level, 'loans', x.loans, 'principal', x.principal) order by x.level) from (
      select n.level, count(l.id) as loans, coalesce(sum(l.principal), 0)::bigint as principal
      from generate_series(0, 4) as n (level)
      left join (
        select r.id, case when r.late = 0 then 0 when r.late <= 30 then 1 when r.late <= 60 then 2 when r.late <= 90 then 3 else 4 end as level,
          (select sum(s.principal) from core.loan_schedule as s where s.bank_id = v_bank and s.loan_id = r.id and s.payment_id is null) as principal
        from (select id, core.days_late(id) as late from core.loans where bank_id = v_bank and status = 'running') as r
      ) as l on l.level = n.level group by n.level) as x))
  || case when p_view in ('applications', 'decided') then (
    with found as (
      select * from core.loan_applications where bank_id = v_bank
        and (status in ('review', 'waiting')) = (p_view = 'applications') and (p_before is null or id < p_before)
      order by id desc limit c_page + 1
    ), page as (select * from found order by id desc limit c_page)
    select jsonb_build_object('applications', coalesce(jsonb_agg(core.application_json(p::core.loan_applications) order by p.id desc), '[]'),
      'next', case when (select count(*) from found) > c_page then min(p.id) end) from page as p)
  else (
    with found as (
      select * from core.loans where bank_id = v_bank and (p_before is null or id < p_before)
        and case p_view when 'ended' then status <> 'running' when 'overdue' then status = 'running' and core.days_late(id) > 0
          else status = 'running' end
      order by id desc limit c_page + 1
    ), page as (select * from found order by id desc limit c_page)
    select jsonb_build_object('loans', coalesce(jsonb_agg(core.loan_json(p::core.loans, false)
        || jsonb_build_object('customer', core.person_json('customer:' || p.customer_id)) order by p.id desc), '[]'),
      'next', case when (select count(*) from found) > c_page then min(p.id) end) from page as p) end;
end;
$$;

create function api.loan_application(p_id bigint) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('loan_officer', 'supervisor', 'auditor');
  a core.loan_applications;
begin
  if v_staff.id is null then
    return core.no_staff();
  end if;
  select * into a from core.loan_applications where bank_id = v_staff.bank_id and id = p_id;
  if a.id is null then
    return '{"code": "not_found"}';
  end if;
  perform core.log_view(v_staff.id, a.customer_id);
  return core.application_json(a) || jsonb_build_object('code', 'ok', 'at', now(),
    'canReview', v_staff.role = 'loan_officer' and a.status = 'review',
    'requestId', (select id from core.approval_requests where bank_id = a.bank_id and kind = 'loan_payout' and status = 'pending'
      and data ->> 'application' = a.id::text),
    'accounts', core.accounts_of(a.customer_id), 'loans', core.loans_of(a.customer_id, false));
end;
$$;
create function api.review_application(p_id bigint, p_send boolean, p_note text) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('loan_officer');
begin
  return case when v_staff.id is null then core.no_staff() else core.review_application(p_id, p_send, p_note, v_staff.id) end;
end;
$$;
create function api.loan(p_id bigint) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('loan_officer', 'supervisor', 'auditor');
  l core.loans;
begin
  if v_staff.id is null then
    return core.no_staff();
  end if;
  select * into l from core.loans where bank_id = v_staff.bank_id and id = p_id;
  if l.id is null then
    return '{"code": "not_found"}';
  end if;
  perform core.log_view(v_staff.id, l.customer_id);
  return core.loan_json(l, true) || jsonb_build_object('code', 'ok', 'at', now(),
    'customer', core.person_json('customer:' || l.customer_id), 'applicationId', l.application_id, 'payoutJournal', l.journal_id,
    'stopDays', core.setting('loan_stop_days')::int,
    -- What the books hold for it, which is less than what the customer owes once it is very late.
    'inBooks', (select coalesce(sum(principal + accrued), 0)::bigint from core.loan_schedule
      where bank_id = l.bank_id and loan_id = l.id and payment_id is null and l.status = 'running'),
    'request', (select core.request_json(q) from core.approval_requests as q where q.bank_id = l.bank_id
      and q.kind = 'loan_write_off' and q.status = 'pending' and q.data ->> 'loan' = l.id::text),
    'canWriteOff', v_staff.role = 'loan_officer' and l.status = 'running' and core.days_late(l.id) > core.setting('loan_stop_days')::int
      and not exists (select 1 from core.approval_requests where bank_id = l.bank_id and kind = 'loan_write_off'
        and status = 'pending' and data ->> 'loan' = l.id::text),
    'payments', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'journalId', p.journal_id, 'reference', j.reference,
        'kind', p.kind, 'number', p.number, 'principal', p.principal, 'interest', p.interest, 'lateFee', p.late_fee,
        'total', p.principal + p.interest + p.late_fee, 'paidOn', p.paid_on) order by p.id desc), '[]')
      from core.loan_payments as p join core.journals as j on j.bank_id = p.bank_id and j.id = p.journal_id
      where p.bank_id = l.bank_id and p.loan_id = l.id));
end;
$$;
create function api.request_write_off(p_loan bigint, p_reason text) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('loan_officer');
begin
  return case when v_staff.id is null then core.no_staff() else core.request_write_off(p_loan, p_reason, v_staff.id) end;
end;
$$;

-- The supervisor decides with the officer's numbers in front of them.
select pg_temp.patch('core.request_json(core.approval_requests)', $q$    || coalesce((select jsonb_build_object('from'$q$,
  $q$    || case q.kind when 'loan_payout' then jsonb_build_object('application', (select core.application_json(a)
        from core.loan_applications as a where a.bank_id = q.bank_id and a.id = (q.data ->> 'application')::bigint))
      when 'loan_write_off' then jsonb_build_object('loan', (select core.loan_json(l, false)
        from core.loans as l where l.bank_id = q.bank_id and l.id = (q.data ->> 'loan')::bigint)) else '{}' end
    || coalesce((select jsonb_build_object('from'$q$);
select pg_temp.patch('api.approvals(boolean, bigint)', $q$'customer_service', 'fraud_officer')$q$, $q$'customer_service', 'fraud_officer', 'loan_officer')$q$);
select pg_temp.patch('api.staff_home()', $q$('teller', 'finance', 'customer_service', 'fraud_officer') then$q$,
  $q$('teller', 'finance', 'customer_service', 'fraud_officer', 'loan_officer') then$q$);
select pg_temp.patch('api.staff_home()', $q$      when 'fraud_officer' then jsonb_build_object('openCases'$q$,
  $q$      when 'loan_officer' then jsonb_build_object(
        'toReview', (select count(*) from core.loan_applications where bank_id = v_bank and status = 'review'),
        'applications', (select coalesce(jsonb_agg(core.application_json(a::core.loan_applications) order by a.id), '[]')
          from (select * from core.loan_applications where bank_id = v_bank and status = 'review' order by id limit 5) as a),
        'overdueLoans', (select count(*) from core.loans where bank_id = v_bank and status = 'running' and core.days_late(id) > 0))
      when 'fraud_officer' then jsonb_build_object('openCases'$q$);
select pg_temp.patch('api.customer(bigint)', $q$'ownLimit', c.daily_limit,$q$, $q$'ownLimit', c.daily_limit,
    'loans', core.loans_of(c.id, false), 'canSeeLoans', v_staff.role in ('loan_officer', 'supervisor', 'auditor'),
    'application', (select core.application_status(a) from core.loan_applications as a
      where a.bank_id = c.bank_id and a.customer_id = c.id and a.status in ('review', 'waiting')),$q$);
select pg_temp.patch('api.customer(bigint)', $q$'card.limits', 'limit.changed')$q$, $q$'card.limits', 'limit.changed',
            'loan.applied', 'loan.cancelled', 'loan.rejected', 'loan.paid_out', 'loan.finished', 'loan.written_off')$q$);

grant execute on function core.schedule_of(bigint), core.owed_json(bigint, text), core.loan_json(core.loans, boolean),
  core.loans_of(bigint, boolean), core.application_status(core.loan_applications), core.application_json(core.loan_applications) to bank_api;
grant create on schema api to bank_api;
do $$
declare
  f regprocedure;
begin
  foreach f in array array['api.loans()', 'api.simulate_loan(bigint, int)', 'api.review_loan(bigint, bigint, int, bigint, bigint)',
    'api.apply_for_loan(uuid, bigint, bigint, int, text, bigint, bigint, text)', 'api.cancel_application(bigint)',
    'api.pay_loan(uuid, bigint, bigint, boolean, bigint, text)', 'api.loan_book(text, bigint)', 'api.loan_application(bigint)',
    'api.review_application(bigint, boolean, text)', 'api.loan(bigint)', 'api.request_write_off(bigint, text)']::regprocedure[]
  loop
    execute format('alter function %s owner to bank_api', f);
    execute format('revoke execute on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
end;
$$;
revoke create on schema api from bank_api;
