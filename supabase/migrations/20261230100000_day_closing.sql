-- Closing a business day: eight steps, each recorded and done exactly once.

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

-- One row for each day that was closed, or is being closed.
create table core.eod_runs (
  bank_id uuid not null references core.banks,
  business_date date not null,
  -- The last day to close in this action, for example the end of the month.
  until date not null check (until >= business_date),
  status text not null default 'running' check (status in ('running', 'failed', 'done')),
  started_by text not null,
  started_at timestamptz not null default clock_timestamp(),
  finished_at timestamptz,
  primary key (bank_id, business_date),
  check ((status = 'done') = (finished_at is not null))
);
create unique index one_open_run on core.eod_runs (bank_id) where status <> 'done';

-- A step without a row has not been tried yet.
create table core.eod_steps (
  bank_id uuid not null,
  business_date date not null,
  step text not null check (step in ('requests', 'clearing', 'payments', 'interest', 'month_end', 'dormant', 'books', 'next_day')),
  status text not null check (status in ('failed', 'done')),
  result jsonb not null default '{}',
  at timestamptz not null default clock_timestamp(),
  primary key (bank_id, business_date, step),
  foreign key (bank_id, business_date) references core.eod_runs
);

-- One day's interest is balance x rate / 365. The parts are kept, not the
-- quotient, so a month is divided and rounded once, when it is paid.
create table core.interest_accruals (
  bank_id uuid not null,
  account_id bigint not null,
  business_date date not null,
  balance bigint not null check (balance > 0),
  yearly_rate numeric(7, 5) not null check (yearly_rate > 0),
  settled_on date,
  journal_id bigint,
  primary key (bank_id, account_id, business_date),
  foreign key (bank_id, account_id) references core.accounts,
  foreign key (bank_id, journal_id) references core.journals,
  check (settled_on is not null or journal_id is null)
);
create index on core.interest_accruals (bank_id, account_id) where settled_on is null;
create index on core.interest_accruals (bank_id, journal_id);

-- Written when a day closes, never while posting.
create table core.gl_daily_totals (
  bank_id uuid not null,
  business_date date not null,
  gl_code text not null,
  debit bigint not null check (debit >= 0),
  credit bigint not null check (credit >= 0),
  primary key (bank_id, business_date, gl_code),
  foreign key (bank_id, gl_code) references core.gl_accounts
);

select core.protect_table(t::regclass) from unnest(array['core.eod_runs', 'core.eod_steps',
  'core.interest_accruals', 'core.gl_daily_totals']) as t;
grant update (business_date, day_status) on core.banks to bank_api;
grant update (status, finished_at) on core.eod_runs to bank_api;
grant update (status, result, at) on core.eod_steps to bank_api;
grant update (settled_on, journal_id) on core.interest_accruals to bank_api;

alter table core.journals
  drop constraint journals_kind_check,
  add constraint journals_kind_check check (kind in ('opening', 'vault_transfer', 'drawer_close', 'cash_deposit',
    'cash_withdrawal', 'transfer', 'reversal', 'account_close',
    'transfer_out', 'transfer_settled', 'transfer_return', 'transfer_in',
    'bill_payment', 'card_purchase', 'goal_in', 'goal_out',
    'interest_accrual', 'interest', 'account_fee'));
alter table core.notifications
  drop constraint notifications_kind_check,
  add constraint notifications_kind_check check (kind in ('transfer_received', 'transfer_approved',
    'transfer_rejected', 'transfer_expired', 'transfer_returned', 'transfer_delivered', 'transfer_refused',
    'schedule_paid', 'schedule_failed', 'card_blocked', 'card_unblocked', 'interest_paid'));

create function core.closing_settings() returns table (key text, value text)
language sql immutable set search_path = ''
as $$ values ('tax_rate', '0.20'), ('tax_above', '7500000'), ('dormant_days', '180') $$;
grant execute on function core.closing_settings() to bank_admin;
insert into core.settings (bank_id, key, value) select b.id, s.key, s.value from core.banks as b, core.closing_settings() as s;
select pg_temp.patch('core.new_bank(text, date, timestamptz)', '  return v_bank;',
  '  insert into core.settings (bank_id, key, value) select v_bank, s.key, s.value from core.closing_settings() as s;
  return v_bank;');

-- Nothing is posted by others while a day closes -----------------------------

-- The date to post on, or null while the day is closing. The shared lock lasts
-- until the caller commits, so a day never closes under a transfer in progress.
create function core.open_day() returns date
language plpgsql set search_path = ''
as $$
declare
  v_date date;
begin
  perform pg_advisory_xact_lock_shared(hashtextextended(core.current_bank()::text || ':day', 0));
  select business_date into v_date from core.banks where id = core.current_bank()
    and (day_status = 'open' or current_setting('app.closing', true) = 'on');
  return v_date;
end;
$$;

select pg_temp.patch('core.post_journal(text, text, text, core.entry[], text, text, bigint, timestamptz, bigint)',
  $q$select business_date into strict v_date from core.banks where id = v_bank and day_status = 'open';$q$,
  $q$v_date := core.open_day();
  if v_date is null then
    v_result.code := 'day_closing';
    return v_result;
  end if;$q$);
select pg_temp.patch('core.place_hold(bigint, bigint, text)', $q$begin
  perform 1 from core.account_balances$q$, $q$begin
  if core.open_day() is null then
    code := 'day_closing';
    return;
  end if;
  perform 1 from core.account_balances$q$);
-- An approval would otherwise be used up by a refusal that lasts seconds.
select pg_temp.patch('core.decide_request(bigint, boolean, text, bigint, timestamptz)', $q$begin
  select * into q$q$, $q$begin
  if core.open_day() is null then
    return '{"code": "day_closing"}';
  end if;
  select * into q$q$);
select pg_temp.patch('core.decide_case(bigint, text, text, bigint, timestamptz)', $q$  -- First the customer, as$q$,
  $q$  if core.open_day() is null then
    return '{"code": "day_closing"}';
  end if;
  -- First the customer, as$q$);
-- Answers from other banks wait until the day is open again.
select pg_temp.patch('core.run_other_banks()', $q$    begin
      perform core.answer_transfer$q$, $q$    continue when core.open_day() is null;
    begin
      perform core.answer_transfer$q$);

-- Interest -------------------------------------------------------------------

create function core.unpaid_interest() returns bigint
language sql stable set search_path = ''
as $$
  select floor(coalesce(sum(balance * yearly_rate), 0) / 365)::bigint
  from core.interest_accruals where bank_id = core.current_bank() and settled_on is null;
$$;

-- Brings interest payable to what the accruals add up to, in whole rupiah.
create function core.post_unpaid_interest(p_key text, p_at timestamptz) returns bigint
language plpgsql set search_path = ''
as $$
declare
  v_change bigint := core.unpaid_interest() - (
    select coalesce(sum(case side when 'credit' then amount else -amount end), 0) from core.journal_lines
    where bank_id = core.current_bank() and gl_code = '2410');
  v_result jsonb;
begin
  if v_change <> 0 then
    v_result := core.post_request(p_key, 'interest_accrual', 'ACR', array[
      ('5010', null, case when v_change > 0 then 'debit' else 'credit' end, abs(v_change)),
      ('2410', null, case when v_change > 0 then 'credit' else 'debit' end, abs(v_change))]::core.entry[], 'system', p_at);
    if v_result ->> 'code' <> 'ok' then
      raise exception 'interest not posted: %', v_result;
    end if;
  end if;
  return v_change;
end;
$$;

create function core.accrue_interest(p_day date, p_at timestamptz) returns jsonb
language plpgsql set search_path = ''
as $$
declare
  v_accounts int;
begin
  insert into core.interest_accruals (bank_id, account_id, business_date, balance, yearly_rate)
  select a.bank_id, a.id, p_day, b.ledger, p.yearly_rate
  from core.accounts as a
  join core.account_balances as b on b.bank_id = a.bank_id and b.account_id = a.id
  join core.products as p on p.bank_id = a.bank_id and p.code = a.product_code
  where a.bank_id = core.current_bank() and a.status in ('active', 'frozen', 'dormant')
    and b.ledger > 0 and p.yearly_rate > 0;
  get diagnostics v_accounts = row_count;
  return jsonb_build_object('accounts', v_accounts,
    'amount', core.post_unpaid_interest('eod:' || p_day || ':interest', p_at));
end;
$$;

create function core.is_month_end(p_day date) returns boolean
language sql immutable set search_path = ''
as $$ select extract(day from p_day + 1) = 1 $$;

-- Pays the month's interest, takes the tax on it, and then the monthly fees.
create function core.close_month(p_day date, p_at timestamptz) returns jsonb
language plpgsql set search_path = ''
as $$
declare
  v_bank uuid := core.current_bank();
  v_rate numeric := core.setting('tax_rate')::numeric;
  v_above bigint := core.setting('tax_above')::bigint;
  v_tax bigint;
  v_paid bigint := 0;
  v_taxes bigint := 0;
  v_fees bigint := 0;
  v_unpaid int := 0;
  v_result jsonb;
  x record;
begin
  if not core.is_month_end(p_day) then
    return '{"skipped": true}';
  end if;
  -- Every balance in ID order first, because this posts for everyone.
  perform 1 from core.account_balances where bank_id = v_bank order by account_id for update;

  -- The customer's total is read here, before anyone is paid.
  for x in
    select a.id, a.customer_id, floor(sum(i.balance * i.yearly_rate) / 365)::bigint as gross,
      -- Interest of an account that closed this month goes to the oldest one left.
      case when a.status <> 'closed' then a.id else (select min(o.id) from core.accounts as o
        where o.bank_id = v_bank and o.customer_id = a.customer_id and o.status in ('active', 'frozen', 'dormant')
          and o.product_code <> 'goal') end as target,
      (select sum(b.ledger) from core.accounts as o join core.account_balances as b
        on b.bank_id = o.bank_id and b.account_id = o.id
        where o.bank_id = v_bank and o.customer_id = a.customer_id) as total
    from core.interest_accruals as i
    join core.accounts as a on a.bank_id = i.bank_id and a.id = i.account_id
    where i.bank_id = v_bank and i.settled_on is null
    group by a.id, a.customer_id, a.status order by a.id
  loop
    v_result := null;
    if x.gross > 0 and x.target is not null then
      v_tax := case when x.total > v_above then floor(x.gross * v_rate)::bigint else 0 end;
      -- One journal, so a frozen account is taxed on what it receives.
      v_result := core.post_request('eod:' || p_day || ':interest:' || x.id, 'interest', 'INT',
        array[('2410', null, 'debit', x.gross), (null, x.target, 'credit', x.gross)]::core.entry[]
        || case when v_tax > 0 then array[(null, x.target, 'debit', v_tax), ('2420', null, 'credit', v_tax)]::core.entry[] end,
        'system', p_at);
      if v_result ->> 'code' <> 'ok' then
        raise exception 'interest of account % not paid: %', x.id, v_result;
      end if;
      v_paid := v_paid + x.gross;
      v_taxes := v_taxes + v_tax;
      perform core.notify(x.customer_id, 'interest_paid', null, jsonb_build_object('amount', x.gross - v_tax,
        'account', (select number from core.accounts where bank_id = v_bank and id = x.target)), p_at);
    end if;
    update core.interest_accruals set settled_on = p_day, journal_id = (v_result ->> 'journalId')::bigint
    where bank_id = v_bank and account_id = x.id and settled_on is null;
  end loop;

  for x in
    select a.id, p.monthly_fee from core.accounts as a
    join core.products as p on p.bank_id = a.bank_id and p.code = a.product_code
    where a.bank_id = v_bank and a.status = 'active' and p.monthly_fee > 0 order by a.id
  loop
    v_result := core.post_request('eod:' || p_day || ':fee:' || x.id, 'account_fee', 'FEE', array[
      (null, x.id, 'debit', x.monthly_fee), ('4020', null, 'credit', x.monthly_fee)]::core.entry[], 'system', p_at);
    -- Nobody goes below the minimum balance for a fee. It is not owed later.
    if v_result ->> 'code' = 'ok' then
      v_fees := v_fees + x.monthly_fee;
    elsif v_result ->> 'code' = 'insufficient_funds' then
      v_unpaid := v_unpaid + 1;
    else
      raise exception 'fee of account % not taken: %', x.id, v_result;
    end if;
  end loop;

  -- Each account was rounded down, so a little of what was set aside is left.
  return jsonb_build_object('interest', v_paid, 'tax', v_taxes, 'fees', v_fees, 'feesWaived', v_unpaid,
    'rounding', core.post_unpaid_interest('eod:' || p_day || ':rounding', p_at));
end;
$$;

-- The other steps ------------------------------------------------------------

create function core.expire_day() returns jsonb
language plpgsql set search_path = ''
as $$
declare
  v_bank uuid := core.current_bank();
  v_count int := 0;
  q core.approval_requests;
  t record;
begin
  if exists (select 1 from core.cash_drawers where bank_id = v_bank and status <> 'closed') then
    raise exception 'drawers_open';
  end if;
  for q in select * from core.approval_requests where bank_id = v_bank and status = 'pending' order by id for update loop
    perform core.undo_request(q, 'expired', 'no_decision');
    update core.approval_requests set status = 'expired', decided_at = clock_timestamp()
    where bank_id = v_bank and id = q.id;
    v_count := v_count + 1;
  end loop;
  -- A transfer that no fraud officer looked at. Its case stays open.
  for t in select id from core.transfers where bank_id = v_bank and review_until is not null order by id for update loop
    perform core.undo_transfer(t.id, 'expired', 'no_decision');
    perform core.audit('system', 'transfer.expired', 'transfer:' || t.id);
    v_count := v_count + 1;
  end loop;
  return jsonb_build_object('expired', v_count);
end;
$$;

-- What a customer does themselves keeps an account awake. Interest, fees, and
-- money that others send do not.
create function core.mark_dormant(p_day date, p_at timestamptz) returns jsonb
language plpgsql set search_path = ''
as $$
declare
  v_since date := p_day - core.setting('dormant_days')::int;
  v_ids bigint[] := array(
    select a.id from core.accounts as a
    join core.customers as c on c.bank_id = a.bank_id and c.id = a.customer_id
    where a.bank_id = core.current_bank() and a.status = 'active' and a.product_code <> 'goal'
      and not c.is_company and not c.is_test and a.opened_on <= v_since
      and not exists (
        select 1 from core.journal_lines as l join core.journals as j on j.bank_id = l.bank_id and j.id = l.journal_id
        where l.bank_id = a.bank_id and l.account_id = a.id and l.business_date > v_since
          and (j.created_by = 'customer:' || a.customer_id or j.kind in ('cash_deposit', 'cash_withdrawal')
            or (j.kind in ('transfer', 'account_close') and l.side = 'debit')))
    order by a.id);
begin
  perform core.set_account_status(id, 'dormant', 'no_activity', 'system', p_at) from unnest(v_ids) as id;
  return jsonb_build_object('accounts', cardinality(v_ids));
end;
$$;

create or replace function core.check_books()
returns table (check_key text, ok boolean, left_total numeric, right_total numeric, problems bigint)
language sql stable set search_path = ''
as $$
  select * from core.check_ledger()
  union all
  select 'drawers_match', cash.total = coalesce(d.open, 0) and coalesce(d.wrong, 0) = 0,
    cash.total, coalesce(d.open, 0), coalesce(d.wrong, 0)
  from (
    select coalesce(sum(case side when 'debit' then amount else -amount end), 0) as total
    from core.journal_lines where bank_id = core.current_bank() and gl_code = '1020'
  ) as cash, (
    select sum(x.cash) filter (where x.status <> 'closed') as open,
      count(*) filter (where x.cash < 0 or (x.status = 'closed' and x.cash <> 0)) as wrong
    from (select status, core.drawer_cash(id) as cash
      from core.cash_drawers where bank_id = core.current_bank()) as x
  ) as d
  union all
  select 'interest_explained', p.total = u.total, p.total, u.total, 0
  from (
    select coalesce(sum(case side when 'credit' then amount else -amount end), 0) as total
    from core.journal_lines where bank_id = core.current_bank() and gl_code = '2410'
  ) as p, (select core.unpaid_interest()::numeric as total) as u
  union all
  -- Nothing was added to a day after it closed.
  select 'closed_days_match', coalesce(sum(saved.debit), 0) = coalesce(sum(posted.debit), 0)
      and count(*) filter (where (saved.debit, saved.credit) is distinct from (posted.debit, posted.credit)) = 0,
    coalesce(sum(saved.debit), 0), coalesce(sum(posted.debit), 0),
    count(*) filter (where (saved.debit, saved.credit) is distinct from (posted.debit, posted.credit))
  from (
    select business_date, gl_code, debit::numeric, credit::numeric from core.gl_daily_totals where bank_id = core.current_bank()
  ) as saved full join (
    select business_date, gl_code, coalesce(sum(amount) filter (where side = 'debit'), 0) as debit,
      coalesce(sum(amount) filter (where side = 'credit'), 0) as credit
    from core.journal_lines where bank_id = core.current_bank()
      and business_date in (select business_date from core.eod_runs where bank_id = core.current_bank() and status = 'done')
    group by business_date, gl_code
  ) as posted using (business_date, gl_code);
$$;

create function core.start_next_day(r core.eod_runs, p_at timestamptz) returns jsonb
language plpgsql set search_path = ''
as $$
declare
  v_next date := r.business_date + 1;
  v_go_on boolean := r.business_date < r.until;
begin
  insert into core.gl_daily_totals (bank_id, business_date, gl_code, debit, credit)
  select bank_id, business_date, gl_code, coalesce(sum(amount) filter (where side = 'debit'), 0),
    coalesce(sum(amount) filter (where side = 'credit'), 0)
  from core.journal_lines where bank_id = r.bank_id and business_date = r.business_date
  group by bank_id, business_date, gl_code;
  update core.eod_runs set status = 'done', finished_at = coalesce(p_at, clock_timestamp())
  where bank_id = r.bank_id and business_date = r.business_date;
  update core.banks set business_date = v_next, day_status = case when v_go_on then 'closing' else 'open' end
  where id = r.bank_id;
  if v_go_on then
    insert into core.eod_runs (bank_id, business_date, until, started_by, started_at)
    values (r.bank_id, v_next, r.until, r.started_by, coalesce(p_at, clock_timestamp()));
  end if;
  perform core.audit(r.started_by, 'day.closed', 'day:' || r.business_date, null, null, p_at);
  return jsonb_build_object('date', v_next);
end;
$$;

create function core.run_step(p_step text, r core.eod_runs, p_at timestamptz) returns jsonb
language plpgsql set search_path = ''
as $$
declare
  v_result jsonb;
  v_wrong jsonb;
begin
  case p_step
    when 'requests' then return core.expire_day();
    when 'clearing' then
      v_result := core.send_batch(r.started_by, p_at);
      return jsonb_build_object('items', coalesce((v_result ->> 'items')::int, 0), 'amount', coalesce((v_result ->> 'total')::bigint, 0));
    when 'payments' then
      v_result := core.run_schedules(r.started_by);
      if (v_result ->> 'left')::int > 0 then
        raise exception 'customers_busy';
      end if;
      return v_result - 'code' - 'left';
    when 'interest' then return core.accrue_interest(r.business_date, p_at);
    when 'month_end' then return core.close_month(r.business_date, p_at);
    when 'dormant' then return core.mark_dormant(r.business_date, p_at);
    when 'books' then
      select jsonb_agg(check_key) filter (where not ok), jsonb_build_object('checks', count(*))
      into v_wrong, v_result from core.check_books();
      if v_wrong is not null then
        raise exception 'books_do_not_match' using detail = v_wrong::text;
      end if;
      return v_result;
    when 'next_day' then return core.start_next_day(r, p_at);
  end case;
end;
$$;

-- Starting and going on ------------------------------------------------------

-- Only this stops others from posting, in a transaction of its own that holds
-- no other lock. It never queues, because those behind it would then wait too.
create function core.start_closing(p_actor text, p_until date, p_at timestamptz default null) returns jsonb
language plpgsql set search_path = ''
as $$
declare
  v_bank uuid := core.current_bank();
  v_give_up timestamptz := clock_timestamp() + interval '3 seconds';
  b core.banks;
  v_open jsonb;
begin
  while not pg_try_advisory_xact_lock(hashtextextended(v_bank::text || ':day', 0)) loop
    if clock_timestamp() > v_give_up then
      return '{"code": "bank_busy"}';
    end if;
    perform pg_sleep(0.02);
  end loop;
  select * into b from core.banks where id = v_bank;
  if b.day_status = 'closing' then
    return '{"code": "ok"}';
  elsif p_until is null or p_until < b.business_date or p_until > b.business_date + 31 then
    return '{"code": "invalid_date"}';
  end if;
  select jsonb_agg(s.full_name order by s.id) into v_open from core.cash_drawers as d
  join core.staff as s on s.bank_id = d.bank_id and s.id = d.staff_id
  where d.bank_id = v_bank and d.status <> 'closed';
  if v_open is not null then
    return jsonb_build_object('code', 'drawers_open', 'tellers', v_open);
  end if;
  update core.banks set day_status = 'closing' where id = v_bank;
  insert into core.eod_runs (bank_id, business_date, until, started_by, started_at)
  values (v_bank, b.business_date, p_until, p_actor, coalesce(p_at, clock_timestamp()));
  perform core.audit(p_actor, 'day.closing', 'day:' || b.business_date, null, jsonb_build_object('until', p_until), p_at);
  return '{"code": "ok"}';
end;
$$;

-- Does steps until the time is up, the last day is closed, or one fails. What a
-- step did and the record that it is done are saved together or not at all.
create function core.continue_closing(p_seconds numeric, p_at timestamptz default null) returns void
language plpgsql set search_path = ''
as $$
declare
  c_steps constant text[] := array['requests', 'clearing', 'payments', 'interest', 'month_end', 'dormant', 'books', 'next_day'];
  c_known constant text[] := array['drawers_open', 'customers_busy', 'books_do_not_match'];
  v_bank uuid := core.current_bank();
  v_stop timestamptz := clock_timestamp() + make_interval(secs => p_seconds::double precision);
  r core.eod_runs;
  v_step text;
  v_result jsonb;
  v_message text;
  v_detail text;
begin
  -- Two people who press "continue" take turns.
  perform pg_advisory_xact_lock(hashtextextended(v_bank::text || ':closing', 0));
  perform set_config('app.closing', 'on', true);
  loop
    select * into r from core.eod_runs where bank_id = v_bank and status <> 'done';
    exit when r.bank_id is null;
    select s.step into v_step from unnest(c_steps) with ordinality as s (step, position)
    where not exists (select 1 from core.eod_steps as d where d.bank_id = v_bank
      and d.business_date = r.business_date and d.step = s.step and d.status = 'done')
    order by s.position limit 1;
    begin
      v_result := core.run_step(v_step, r, p_at);
      insert into core.eod_steps as d (bank_id, business_date, step, status, result, at)
      values (v_bank, r.business_date, v_step, 'done', v_result, coalesce(p_at, clock_timestamp()))
      on conflict (bank_id, business_date, step) do update set status = 'done', result = excluded.result, at = excluded.at;
      if r.status = 'failed' and v_step <> 'next_day' then
        update core.eod_runs set status = 'running' where bank_id = v_bank and business_date = r.business_date;
      end if;
    exception when others then
      get stacked diagnostics v_message = message_text, v_detail = pg_exception_detail;
      if v_message <> all (c_known) then
        raise warning 'closing step % failed: %', v_step, v_message;
      end if;
      insert into core.eod_steps as d (bank_id, business_date, step, status, result)
      values (v_bank, r.business_date, v_step, 'failed', jsonb_build_object(
        'reason', case when v_message = any (c_known) then v_message else 'step_failed' end,
        'checks', case v_message when 'books_do_not_match' then v_detail::jsonb end))
      on conflict (bank_id, business_date, step) do update set status = 'failed', result = excluded.result, at = excluded.at;
      update core.eod_runs set status = 'failed' where bank_id = v_bank and business_date = r.business_date;
      exit;
    end;
    exit when clock_timestamp() >= v_stop;
  end loop;
  perform set_config('app.closing', '', true);
end;
$$;

grant execute on function core.open_day(), core.unpaid_interest(), core.post_unpaid_interest(text, timestamptz),
  core.accrue_interest(date, timestamptz), core.is_month_end(date), core.close_month(date, timestamptz), core.expire_day(),
  core.mark_dormant(date, timestamptz), core.start_next_day(core.eod_runs, timestamptz),
  core.run_step(text, core.eod_runs, timestamptz), core.start_closing(text, date, timestamptz),
  core.continue_closing(numeric, timestamptz) to bank_api;

-- What customers see ---------------------------------------------------------

-- The bank's own date can run ahead of the clock, so entries carry both.
alter type core.activity add attribute day date;
-- The function matches the type again only after all three changes.
set check_function_bodies = off;
select pg_temp.patch('core.customer_activity(bigint)', $q$j.kind,
    case l.side$q$, $q$case when j.kind = 'interest' and l.side = 'debit' then 'interest_tax' else j.kind end,
    case l.side$q$);
select pg_temp.patch('core.customer_activity(bigint)', $q$j.posted_at, a.number
  from$q$, $q$j.posted_at, a.number, j.business_date
  from$q$);
select pg_temp.patch('core.customer_activity(bigint)', $q$t.created_at, a.number
  from$q$, $q$t.created_at, a.number, t.business_date
  from$q$);
reset check_function_bodies;
select pg_temp.patch('core.activity_json(core.activity)', $q$(a.at at time zone 'Asia/Jakarta')::date$q$, 'a.day');

-- Interest has the customer on both sides when tax is taken.
create function core.interest_slip(p_customer bigint, j core.journals) returns jsonb
language sql stable set search_path = ''
as $$
  select jsonb_build_object('id', 'j' || j.id, 'kind', j.kind, 'status', 'completed', 'direction', 'in', 'from', null,
    'to', jsonb_build_object('name', coalesce(g.name, c.full_name), 'number', a.number),
    'amount', x.gross, 'tax', x.tax, 'fee', 0, 'total', x.gross - x.tax, 'note', '',
    'at', j.posted_at, 'date', j.business_date, 'reference', j.reference, 'expiresAt', null)
  from (
    select account_id, sum(amount) filter (where side = 'credit') as gross,
      coalesce(sum(amount) filter (where side = 'debit'), 0) as tax
    from core.journal_lines where bank_id = j.bank_id and journal_id = j.id and account_id is not null group by account_id
  ) as x
  join core.accounts as a on a.bank_id = j.bank_id and a.id = x.account_id
  join core.customers as c on c.bank_id = a.bank_id and c.id = a.customer_id
  left join core.goals as g on g.bank_id = a.bank_id and g.account_id = a.id
  where a.customer_id = p_customer;
$$;
grant execute on function core.interest_slip(bigint, core.journals) to bank_api;
select pg_temp.patch('core.customer_slip(bigint, text)', $q$  return (
    select jsonb_build_object('id', p_slip, 'kind', j.kind$q$, $q$  if exists (select 1 from core.journals where bank_id = v_bank and id = v_id and kind = 'interest') then
    return (select core.interest_slip(p_customer, j) from core.journals as j where j.bank_id = v_bank and j.id = v_id);
  end if;
  return (
    select jsonb_build_object('id', p_slip, 'kind', j.kind$q$);
select pg_temp.patch('core.customer_slip(bigint, text)', $q$'at', j.posted_at, 'reference'$q$,
  $q$'at', j.posted_at, 'date', j.business_date, 'reference'$q$);
select pg_temp.patch('core.customer_slip(bigint, text)', $q$'at', t.created_at, 'reference'$q$,
  $q$'at', t.created_at, 'date', t.business_date, 'reference'$q$);

-- Copying and removing a bank ------------------------------------------------

select pg_temp.patch('core.copy_bank(uuid, timestamptz)', '  insert into core.fraud_cases (bank_id',
  $q$  insert into core.interest_accruals (bank_id, account_id, business_date, balance, yearly_rate, settled_on, journal_id)
    select v_new, account_id, business_date + v_shift, balance, yearly_rate, settled_on + v_shift, journal_id
    from core.interest_accruals where bank_id = p_source;
  insert into core.gl_daily_totals (bank_id, business_date, gl_code, debit, credit)
    select v_new, business_date + v_shift, gl_code, debit, credit from core.gl_daily_totals where bank_id = p_source;
  insert into core.eod_runs (bank_id, business_date, until, status, started_by, started_at, finished_at)
    select v_new, business_date + v_shift, until + v_shift, status, started_by,
      started_at + make_interval(days => v_shift), finished_at + make_interval(days => v_shift)
    from core.eod_runs where bank_id = p_source;
  insert into core.fraud_cases (bank_id$q$);
select pg_temp.patch('core.delete_bank(uuid)', '  delete from core.journal_lines where bank_id = p_bank;',
  '  delete from core.eod_steps where bank_id = p_bank;
  delete from core.eod_runs where bank_id = p_bank;
  delete from core.interest_accruals where bank_id = p_bank;
  delete from core.gl_daily_totals where bank_id = p_bank;
  delete from core.journal_lines where bank_id = p_bank;');
