-- Paying loans: when installments are due, by the customer, all at once, or never.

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

-- What an installment earned before a day: its interest, spread evenly over its
-- days, so the last day always completes it.
create function core.earned_by(s core.loan_schedule, p_day date) returns bigint
language sql immutable set search_path = ''
as $$
  select case when p_day >= s.due_on then s.interest when p_day <= s.starts_on then 0
    else s.interest * (p_day - s.starts_on) / (s.due_on - s.starts_on) end;
$$;

create function core.days_late(p_loan bigint) returns int
language sql stable set search_path = ''
as $$
  select greatest(coalesce(b.business_date - min(s.due_on), 0), 0)::int
  from core.banks as b
  left join core.loan_schedule as s on s.bank_id = b.id and s.loan_id = p_loan and s.payment_id is null
  where b.id = core.current_bank() group by b.business_date;
$$;

-- What is owed today. One installment always costs all of its interest. Paying
-- everything costs only the interest up to today.
create function core.loan_owed(p_loan bigint, p_what text)
returns table (number int, principal bigint, interest bigint, accrued bigint, late_fee bigint, total bigint, may_pay boolean)
language sql stable set search_path = ''
as $$
  select min(x.number), sum(x.principal)::bigint, sum(x.owed)::bigint, sum(x.accrued)::bigint, sum(x.late_fee)::bigint,
    sum(x.principal + x.owed + x.late_fee)::bigint,
    -- An installment can be paid early from the day the one before it was due.
    p_what = 'all' or min(x.starts_on) <= min(x.today)
  from (
    select s.*, b.business_date as today, row_number() over (order by s.number) as position,
      case when p_what = 'all' then core.earned_by(s, b.business_date) else s.interest end as owed
    from core.loan_schedule as s join core.banks as b on b.id = s.bank_id
    where s.bank_id = core.current_bank() and s.loan_id = p_loan and s.payment_id is null) as x
  where p_what = 'all' or x.position = 1
  having count(*) > 0;
$$;

-- Takes one installment, or everything. The caller has claimed the key and
-- locked the customer. Refused as a whole when the account cannot pay it.
create function core.take_payment(p_key text, l core.loans, p_from bigint, p_kind text, p_actor text, p_at timestamptz)
returns core.posting
language plpgsql set search_path = ''
as $$
declare
  o record;
  v_payment bigint;
  v_day date;
  v_result core.posting;
begin
  select * into strict o from core.loan_owed(l.id, case p_kind when 'payoff' then 'all' else 'next' end);
  -- Interest that the days have not brought into the books yet is income now.
  v_result := core.post_journal(p_key, 'loan_payment', 'LPY', array(select e from unnest(array[
      (null, p_from, 'debit', o.total), ('1210', null, 'credit', o.principal), ('1310', null, 'credit', o.accrued),
      ('4030', null, 'credit', o.interest - o.accrued), ('4060', null, 'credit', o.late_fee)]::core.entry[]) as e
    where e.amount > 0), p_actor, p_posted_at => p_at);
  if v_result.code <> 'ok' then
    return v_result;
  end if;
  select business_date into v_day from core.journals where bank_id = l.bank_id and id = v_result.journal_id;
  insert into core.loan_payments (bank_id, loan_id, journal_id, kind, number, principal, interest, late_fee, paid_on)
  values (l.bank_id, l.id, v_result.journal_id, p_kind, o.number, o.principal, o.interest, o.late_fee, v_day)
  returning id into v_payment;
  update core.loan_schedule set payment_id = v_payment
  where bank_id = l.bank_id and loan_id = l.id and payment_id is null and (p_kind = 'payoff' or number = o.number);
  if not exists (select 1 from core.loan_schedule where bank_id = l.bank_id and loan_id = l.id and payment_id is null) then
    update core.loans set status = 'paid', ended_on = v_day where bank_id = l.bank_id and id = l.id;
    perform core.audit(p_actor, 'loan.finished', 'customer:' || l.customer_id, null,
      jsonb_build_object('amount', l.amount, 'months', l.months), p_at);
    perform core.notify(l.customer_id, 'loan_finished', null, jsonb_build_object('amount', l.amount), p_at);
  end if;
  return v_result;
end;
$$;

-- "p_total" is what the customer agreed to pay. The day may have changed since.
create function core.pay_loan(p_key text, p_customer bigint, p_loan bigint, p_from bigint, p_all boolean, p_total bigint) returns jsonb
language plpgsql set search_path = ''
as $$
declare
  v_bank uuid := core.current_bank();
  v_actor text := 'customer:' || p_customer;
  v_saved jsonb := core.claim(p_key, 'pay_loan', jsonb_build_object('loan', p_loan, 'from', p_from, 'all', p_all, 'total', p_total), v_actor);
  l core.loans;
  o record;
  v_code text;
  v_posting core.posting;
begin
  if v_saved is not null then
    return v_saved;
  end if;
  perform 1 from core.customers where bank_id = v_bank and id = p_customer for no key update;
  select * into l from core.loans where bank_id = v_bank and id = p_loan and customer_id = p_customer for update;
  -- Also keeps the day from closing until this commits.
  if core.open_day() is null then
    return core.finish(p_key, '{"code": "day_closing"}');
  end if;
  select * into o from core.loan_owed(p_loan, case when p_all then 'all' else 'next' end);
  v_code := case
    when l.id is null or p_all is null then 'loan_not_found'
    when l.status <> 'running' then 'loan_ended'
    when not exists (select 1 from core.accounts where bank_id = v_bank and id = p_from and customer_id = p_customer
      and product_code not in ('goal', 'deposit')) then 'account_not_found'
    when not o.may_pay then 'too_early'
    when o.total is distinct from p_total then 'amount_changed' end;
  if v_code is not null then
    return core.finish(p_key, jsonb_build_object('code', v_code));
  end if;
  v_posting := core.take_payment(p_key, l, p_from, case when p_all then 'payoff' else 'installment' end, v_actor, null);
  if v_posting.code = 'ok' then
    perform core.signal(p_customer, null, 'posted');
  end if;
  return core.finish(p_key, core.posting_json(v_posting));
end;
$$;

-- Closing the day ------------------------------------------------------------

-- Deposits and loans pay many people in one transaction. Every lock comes
-- before the first payment, in the order that everyone uses.
create function core.lock_due(p_day date) returns void
language plpgsql set search_path = ''
as $$
declare
  v_bank uuid := core.current_bank();
begin
  perform 1 from core.customers where bank_id = v_bank and id in (
    select customer_id from core.deposits where bank_id = v_bank and ended_on is null and matures_on <= p_day
    union all
    select l.customer_id from core.loans as l join core.loan_schedule as s on s.bank_id = l.bank_id and s.loan_id = l.id
    where l.bank_id = v_bank and l.status = 'running' and s.payment_id is null and s.due_on <= p_day) order by id for no key update;
  perform 1 from core.account_balances where bank_id = v_bank and account_id in (
    select x.id from core.deposits as m, unnest(array[m.account_id, m.payout_account_id]) as x (id)
    where m.bank_id = v_bank and m.ended_on is null and m.matures_on <= p_day
    union all
    select l.account_id from core.loans as l join core.loan_schedule as s on s.bank_id = l.bank_id and s.loan_id = l.id
    where l.bank_id = v_bank and l.status = 'running' and s.payment_id is null and s.due_on <= p_day) order by account_id for update;
end;
$$;

-- Takes what is due, oldest first, whole installments only. What cannot be paid
-- is tried again every day.
create function core.collect_loans(p_day date, p_at timestamptz) returns jsonb
language plpgsql set search_path = ''
as $$
declare
  v_bank uuid := core.current_bank();
  v_grace constant int := core.setting('loan_late_days')::int;
  v_fee constant bigint := core.setting('loan_late_fee')::bigint;
  v_paid int := 0;
  v_missed int := 0;
  v_key text;
  v_posting core.posting;
  v_total bigint;
  v_charged int;
  l core.loans;
  s record;
begin
  for l in select * from core.loans as x where x.bank_id = v_bank and x.status = 'running' and exists (
      select 1 from core.loan_schedule as d where d.bank_id = x.bank_id and d.loan_id = x.id and d.payment_id is null and d.due_on <= p_day)
    order by x.id for update loop
    for s in select number, due_on, principal + interest + late_fee as total from core.loan_schedule
      where bank_id = v_bank and loan_id = l.id and payment_id is null and due_on <= p_day order by number loop
      v_key := 'eod:' || p_day || ':loan:' || l.id || ':' || s.number;
      perform core.claim(v_key, 'collect_loan', jsonb_build_object('loan', l.id, 'number', s.number), 'system');
      v_posting := core.take_payment(v_key, l, l.account_id, 'automatic', 'system', p_at);
      perform core.finish(v_key, core.posting_json(v_posting));
      if v_posting.code = 'ok' then
        v_paid := v_paid + 1;
        perform core.notify(l.customer_id, 'loan_paid', null,
          jsonb_build_object('amount', s.total, 'number', s.number, 'months', l.months), p_at);
        continue;
      elsif v_posting.code not in ('insufficient_funds', 'account_not_active') then
        raise exception 'installment % of loan % not taken: %', s.number, l.id, v_posting.code;
      end if;
      v_missed := v_missed + 1;
      if s.due_on = p_day then
        perform core.notify(l.customer_id, 'loan_missed', null,
          jsonb_build_object('amount', s.total, 'number', s.number, 'months', l.months), p_at);
      end if;
      exit;
    end loop;
    -- The bank froze the account, so those days cost the customer nothing.
    if exists (select 1 from core.accounts where bank_id = v_bank and id = l.account_id and status <> 'frozen') then
      update core.loan_schedule set missed = missed + 1
      where bank_id = v_bank and loan_id = l.id and payment_id is null and due_on < p_day;
      update core.loan_schedule set late_fee = v_fee
      where bank_id = v_bank and loan_id = l.id and payment_id is null and missed > v_grace and late_fee = 0 and v_fee > 0;
      get diagnostics v_charged = row_count;
      if v_charged > 0 then
        perform core.notify(l.customer_id, 'loan_late_fee', null, jsonb_build_object('amount', v_fee * v_charged), p_at);
      end if;
    end if;
    perform core.signal(l.customer_id, null, 'posted');
  end loop;
  -- A reminder while there is still time to put money in.
  for s in select l2.customer_id, d.principal + d.interest as total, d.due_on, d.number, l2.months from core.loan_schedule as d
    join core.loans as l2 on l2.bank_id = d.bank_id and l2.id = d.loan_id
    where d.bank_id = v_bank and l2.status = 'running' and d.payment_id is null
      and d.due_on = p_day + core.setting('loan_notice_days')::int order by d.loan_id loop
    perform core.notify(s.customer_id, 'loan_due', null,
      jsonb_build_object('amount', s.total, 'date', s.due_on, 'number', s.number, 'months', s.months), p_at);
  end loop;
  return jsonb_build_object('paid', v_paid, 'missed', v_missed);
end;
$$;

-- Interest is income on the day it is earned. The bank stops counting on it
-- when a loan is very late, although the customer still owes it.
create function core.accrue_loans(p_day date, p_at timestamptz) returns bigint
language plpgsql set search_path = ''
as $$
declare
  v_bank uuid := core.current_bank();
  v_change bigint;
  v_result jsonb;
begin
  with due as (
    select s.loan_id, s.number, s.accrued as before, greatest(s.accrued, core.earned_by(s, p_day + 1)) as after
    from core.loan_schedule as s join core.loans as l on l.bank_id = s.bank_id and l.id = s.loan_id
    where s.bank_id = v_bank and l.status = 'running' and s.payment_id is null and s.starts_on <= p_day
      and p_day + 1 - (select min(o.due_on) from core.loan_schedule as o where o.bank_id = s.bank_id
        and o.loan_id = s.loan_id and o.payment_id is null) <= core.setting('loan_stop_days')::int
  ), changed as (
    update core.loan_schedule as s set accrued = d.after from due as d
    where s.bank_id = v_bank and s.loan_id = d.loan_id and s.number = d.number and d.after > d.before
    returning d.after - d.before as change
  ) select coalesce(sum(change), 0) into v_change from changed;
  if v_change > 0 then
    v_result := core.post_request('eod:' || p_day || ':loans', 'loan_interest', 'LIN', array[
      ('1310', null, 'debit', v_change), ('4030', null, 'credit', v_change)]::core.entry[], 'system', p_at);
    if v_result ->> 'code' <> 'ok' then
      raise exception 'loan interest not posted: %', v_result;
    end if;
  end if;
  return v_change;
end;
$$;

-- Deposits first, because their money can pay an installment, then loans, then
-- the transfers that customers planned.
select pg_temp.patch('core.run_step(text, core.eod_runs, timestamptz)', $q$      v_wrong := core.mature_deposits(r.business_date, p_at);$q$,
  $q$      perform core.lock_due(r.business_date);
      v_wrong := jsonb_build_object('deposits', core.mature_deposits(r.business_date, p_at));
      v_wrong := v_wrong || jsonb_build_object('loans', core.collect_loans(r.business_date, p_at));$q$);
select pg_temp.patch('core.run_step(text, core.eod_runs, timestamptz)', $q$ || jsonb_build_object('deposits', v_wrong);$q$, $q$ || v_wrong;$q$);
select pg_temp.patch('core.run_step(text, core.eod_runs, timestamptz)', 'return core.accrue_interest(r.business_date, p_at);',
  $q$return core.accrue_interest(r.business_date, p_at)
      || jsonb_build_object('loans', core.accrue_loans(r.business_date, p_at));$q$);

-- An account that pays a loan stays open, and is in use as long as it does.
select pg_temp.patch('core.mark_dormant(date, timestamptz)', '      and not exists (',
  $q$      and not exists (select 1 from core.loans as n where n.bank_id = a.bank_id and n.account_id = a.id and n.status = 'running')
      and not exists ($q$);
select pg_temp.patch('core.check_closing(bigint, bigint)', $q$    when t.id is null then 'last_account'$q$,
  $q$    when exists (select 1 from core.loans where bank_id = a.bank_id and account_id = a.id
      and status = 'running') then 'pays_loan'
    when t.id is null then 'last_account'$q$);

-- Giving up ------------------------------------------------------------------

create function core.request_write_off(p_loan bigint, p_reason text, p_staff bigint, p_at timestamptz default null) returns jsonb
language plpgsql set search_path = ''
as $$
declare
  v_bank uuid := core.current_bank();
  v_reason text := nullif(left(trim(coalesce(p_reason, '')), 200), '');
  v_code text;
  l core.loans;
begin
  perform 1 from core.customers where bank_id = v_bank
    and id = (select customer_id from core.loans where bank_id = v_bank and id = p_loan) for no key update;
  select * into l from core.loans where bank_id = v_bank and id = p_loan for update;
  v_code := case
    when l.id is null then 'loan_not_found'
    when l.status <> 'running' then 'loan_ended'
    when core.days_late(l.id) <= core.setting('loan_stop_days')::int then 'not_late_enough'
    when v_reason is null then 'reason_required'
    when core.open_day() is null then 'day_closing'
    when exists (select 1 from core.approval_requests where bank_id = v_bank and kind = 'loan_write_off'
      and status = 'pending' and data ->> 'loan' = p_loan::text) then 'already_requested' end;
  return case when v_code is not null then jsonb_build_object('code', v_code)
    else core.new_request('loan_write_off', (select sum(principal + accrued)::bigint from core.loan_schedule
      where bank_id = v_bank and loan_id = l.id and payment_id is null), 'staff:' || p_staff, p_at, l.account_id,
      p_data => jsonb_build_object('loan', l.id, 'reason', v_reason)) end;
end;
$$;

-- The books stop expecting the money. The customer still owes it.
create function core.write_off(p_key text, q core.approval_requests, p_approver text, p_at timestamptz) returns core.posting
language plpgsql set search_path = ''
as $$
declare
  l core.loans;
  v_principal bigint;
  v_accrued bigint;
  v_result core.posting;
begin
  perform 1 from core.customers where bank_id = q.bank_id
    and id = (select customer_id from core.accounts where bank_id = q.bank_id and id = q.account_id) for no key update;
  select * into strict l from core.loans where bank_id = q.bank_id and id = (q.data ->> 'loan')::bigint for update;
  v_result.code := case when l.status <> 'running' then 'loan_ended'
    when core.days_late(l.id) <= core.setting('loan_stop_days')::int then 'not_late_enough' else 'ok' end;
  if v_result.code <> 'ok' then
    return v_result;
  end if;
  select sum(principal), sum(accrued) into v_principal, v_accrued from core.loan_schedule
  where bank_id = l.bank_id and loan_id = l.id and payment_id is null;
  v_result := core.post_journal(p_key, 'loan_write_off', 'LWO', array(select e from unnest(array[
      ('5030', null, 'debit', v_principal + v_accrued), ('1210', null, 'credit', v_principal),
      ('1310', null, 'credit', v_accrued)]::core.entry[]) as e where e.amount > 0), q.requested_by, p_approver, p_posted_at => p_at);
  if v_result.code = 'ok' then
    update core.loans set status = 'written_off', written_off = v_principal + v_accrued,
      ended_on = (select business_date from core.journals where bank_id = l.bank_id and id = v_result.journal_id)
    where bank_id = l.bank_id and id = l.id;
    perform core.audit(p_approver, 'loan.written_off', 'customer:' || l.customer_id, null,
      jsonb_build_object('amount', v_principal + v_accrued, 'reason', q.data ->> 'reason'), p_at);
    perform core.signal(l.customer_id, null, 'loan');
  end if;
  return v_result;
end;
$$;
select pg_temp.patch('core.run_request(core.approval_requests, text, timestamptz)', $q$  elsif q.kind = 'drawer_close' then$q$,
  $q$  elsif q.kind = 'loan_write_off' then
    v_result := core.write_off(v_key, q, p_approver, p_at);

  elsif q.kind = 'drawer_close' then$q$);

-- The tenth check: both ledger accounts against the loans behind them.
select pg_temp.patch('core.check_books()', $q$  union all
  -- Nothing was added to a day after it closed.$q$, $q$  union all
  select 'loans_explained', b.loans = s.principal and b.interest = s.accrued, b.loans + b.interest, s.principal + s.accrued,
    (b.loans <> s.principal)::int + (b.interest <> s.accrued)::int
  from (
    select coalesce(sum(case side when 'debit' then amount else -amount end) filter (where gl_code = '1210'), 0) as loans,
      coalesce(sum(case side when 'debit' then amount else -amount end) filter (where gl_code = '1310'), 0) as interest
    from core.journal_lines where bank_id = core.current_bank() and gl_code in ('1210', '1310')
  ) as b, (
    select coalesce(sum(d.principal), 0) as principal, coalesce(sum(d.accrued), 0) as accrued
    from core.loans as l join core.loan_schedule as d on d.bank_id = l.bank_id and d.loan_id = l.id
    where l.bank_id = core.current_bank() and l.status = 'running' and d.payment_id is null
  ) as s
  union all
  -- Nothing was added to a day after it closed.$q$);

-- Copying and removing a bank ------------------------------------------------

select pg_temp.patch('core.copy_bank(uuid, timestamptz)', '  insert into core.deposit_terms select',
  $q$  insert into core.loan_terms select v_new, months, yearly_rate from core.loan_terms where bank_id = p_source;
  insert into core.loan_applications (bank_id, id, customer_id, account_id, amount, months, yearly_rate, purpose, income,
    other_debts, status, applied_on, applied_at, reviewed_by, reviewed_at, note, returned)
    select v_new, id, customer_id, account_id, amount, months, yearly_rate, purpose, income, other_debts, status,
      applied_on + v_shift, least(applied_at + make_interval(days => v_shift), now()), reviewed_by,
      case when reviewed_at is not null then least(reviewed_at + make_interval(days => v_shift), now()) end, note, returned
    from core.loan_applications where bank_id = p_source;
  insert into core.loans (bank_id, id, customer_id, account_id, application_id, amount, months, yearly_rate, installment,
    started_on, status, ended_on, written_off, journal_id)
    select v_new, id, customer_id, account_id, application_id, amount, months, yearly_rate, installment,
      started_on + v_shift, status, ended_on + v_shift, written_off, journal_id
    from core.loans where bank_id = p_source;
  insert into core.loan_payments (bank_id, id, loan_id, journal_id, kind, number, principal, interest, late_fee, paid_on)
    select v_new, id, loan_id, journal_id, kind, number, principal, interest, late_fee, paid_on + v_shift
    from core.loan_payments where bank_id = p_source;
  insert into core.loan_schedule (bank_id, loan_id, number, starts_on, due_on, principal, interest, accrued, missed, late_fee, payment_id)
    select v_new, loan_id, number, starts_on + v_shift, due_on + v_shift, principal, interest, accrued, missed, late_fee, payment_id
    from core.loan_schedule where bank_id = p_source;
  insert into core.deposit_terms select$q$);
select pg_temp.patch('core.delete_bank(uuid)', '  delete from core.goals where bank_id = p_bank;',
  '  delete from core.goals where bank_id = p_bank;
  delete from core.loan_schedule where bank_id = p_bank;
  delete from core.loan_payments where bank_id = p_bank;
  delete from core.loans where bank_id = p_bank;
  delete from core.loan_applications where bank_id = p_bank;
  delete from core.loan_terms where bank_id = p_bank;');

grant execute on function core.earned_by(core.loan_schedule, date), core.days_late(bigint), core.loan_owed(bigint, text),
  core.take_payment(text, core.loans, bigint, text, text, timestamptz), core.pay_loan(text, bigint, bigint, bigint, boolean, bigint),
  core.lock_due(date), core.collect_loans(date, timestamptz), core.accrue_loans(date, timestamptz),
  core.request_write_off(bigint, text, bigint, timestamptz), core.write_off(text, core.approval_requests, text, timestamptz) to bank_api;
