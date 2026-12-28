-- Sending to other banks, their answers, and money coming in.
--
-- Lock order: clearing item, idempotency key, request, drawer, vault, sending
-- customer, fraud case, account balances in ID order.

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

-- The simulated other banks --------------------------------------------------

-- Who has this account, and how their bank answers:
--   accept, slow, reject: by itself
--   silent, silent_reject: only after someone asks
-- A few numbers show what can go wrong. Every other valid number is accepted.
create function core.other_account(p_bank text, p_number text, out name text, out outcome text)
language sql stable set search_path = ''
as $$
  select (core.identity(left(p_number, 9)::int)).full_name, case left(p_number, 9)
    when '720000002' then 'slow' when '730000003' then 'reject'
    when '730000004' then 'silent' when '710000005' then 'silent_reject' else 'accept' end
  from core.other_banks
  where bank_id = core.current_bank() and code = p_bank
    and core.is_account_number(p_number) and left(p_number, 2) = prefix;
$$;

-- Ready-made recipients, so a visitor can see every ending.
create function core.demo_recipients() returns jsonb
language sql stable set search_path = ''
as $$
  select jsonb_agg(jsonb_build_object('bank', b.code, 'number', n.number, 'name', o.name, 'outcome', o.outcome) order by x.position)
  from (values (1, '710000001'), (2, '720000002'), (3, '730000003'), (4, '730000004')) as x (position, digits)
  cross join lateral (select x.digits || core.luhn_digit(x.digits) as number) as n
  join core.other_banks as b on b.bank_id = core.current_bank() and b.prefix = left(x.digits, 2)
  cross join lateral core.other_account(b.code, n.number) as o;
$$;

-- Both sides of a transfer ----------------------------------------------------

-- "bank" is null for an account here.
create function core.transfer_side(p_account bigint, t core.transfers) returns jsonb
language sql stable set search_path = ''
as $$
  select case when p_account is null then jsonb_build_object('name', t.other_name, 'number', t.other_number,
      'bank', (select name from core.other_banks where bank_id = t.bank_id and code = t.other_bank))
    else (select jsonb_build_object('name', c.full_name, 'number', a.number, 'bank', null)
      from core.accounts as a join core.customers as c on c.bank_id = a.bank_id and c.id = a.customer_id
      where a.bank_id = t.bank_id and a.id = p_account) end;
$$;

-- The transfer behind a journal, also behind the one that closed its clearing.
create function core.journal_transfer(p_journal bigint) returns core.transfers
language sql stable set search_path = ''
as $$
  select t from core.transfers as t where t.bank_id = core.current_bank() and t.id = coalesce(
    (select id from core.transfers where bank_id = core.current_bank() and journal_id = p_journal),
    (select transfer_id from core.clearing_items where bank_id = core.current_bank() and journal_id = p_journal));
$$;

-- Rules ----------------------------------------------------------------------

-- Whether Nilai Besar transfers can be sent at this moment.
create function core.high_value_open(p_at timestamptz) returns boolean
language sql stable set search_path = ''
as $$
  select (p_at at time zone core.setting('time_zone'))::time >= core.setting('high_value_from')::time
    and (p_at at time zone core.setting('time_zone'))::time < core.setting('high_value_to')::time;
$$;

-- Every rule for any kind of transfer. "review": a supervisor decides first.
create function core.check_sending(p_from bigint, p_kind text, p_bank text, p_number text, p_amount bigint,
  p_except bigint default null, p_at timestamptz default null) returns jsonb
language plpgsql stable set search_path = ''
as $$
declare
  v_bank uuid := core.current_bank();
  v_check jsonb;
  v_from core.accounts;
  v_limits core.limits;
  v_other record;
begin
  if p_kind = 'internal' then
    v_check := core.check_transfer(p_from, p_number, p_amount, p_except);
    return case when v_check ->> 'code' <> 'ok' then v_check else v_check || jsonb_build_object('fee', 0,
      'name', (select full_name from core.customers where bank_id = v_bank and id = (v_check ->> 'toCustomer')::bigint)) end;
  end if;
  select * into v_limits from core.limits where bank_id = v_bank and transfer_kind = p_kind
    and p_kind in ('instant', 'clearing', 'high_value');
  select * into v_from from core.accounts where bank_id = v_bank and id = p_from;
  select * into v_other from core.other_account(p_bank, p_number);
  return case
    when v_limits.transfer_kind is null then '{"code": "invalid_kind"}'
    when p_amount is null or p_amount <= 0 then '{"code": "invalid_amount"}'
    when v_from.id is null then '{"code": "account_not_found"}'
    when v_other.name is null then '{"code": "recipient_not_found"}'
    when v_from.status <> 'active' then '{"code": "account_not_active"}'
    when p_amount < v_limits.min_each then jsonb_build_object('code', 'amount_too_small', 'minimum', v_limits.min_each)
    when p_amount > v_limits.max_each then jsonb_build_object('code', 'amount_too_large', 'maximum', v_limits.max_each)
    when p_kind = 'high_value' and not core.high_value_open(coalesce(p_at, now())) then jsonb_build_object(
      'code', 'outside_hours', 'opensAt', core.setting('high_value_from'), 'closesAt', core.setting('high_value_to'))
    else jsonb_build_object('code', 'ok', 'fee', v_limits.fee, 'name', v_other.name,
      'review', p_amount >= v_limits.approval_from) end;
end;
$$;

-- The fraud rules, now also for money that leaves the bank -------------------

drop function core.serious_rules(bigint, bigint, bigint, timestamptz);
create function core.serious_rules(p_customer bigint, p_to_customer bigint, p_other_bank text, p_other_number text,
  p_amount bigint, p_at timestamptz) returns text[]
language plpgsql stable set search_path = ''
as $$
declare
  v_bank uuid := core.current_bank();
  v_time time := (p_at at time zone core.setting('time_zone'))::time;
  v_from timestamptz := greatest(core.cleared_at(p_customer),
    p_at - make_interval(mins => core.setting('fraud_new_minutes')::int));
  v_rules text[] := '{}';
begin
  if p_customer = p_to_customer or p_amount < core.setting('fraud_large_from')::bigint then
    return v_rules;
  end if;
  if (v_time >= core.setting('fraud_night_from')::time or v_time < core.setting('fraud_night_to')::time)
      and not exists (
        select 1 from core.accounts as f
        join core.transfers as t on t.bank_id = f.bank_id and t.from_account_id = f.id and t.status = 'completed'
        left join core.accounts as r on r.bank_id = t.bank_id and r.id = t.to_account_id
        where f.bank_id = v_bank and f.customer_id = p_customer
          and (r.customer_id = p_to_customer or (t.other_bank = p_other_bank and t.other_number = p_other_number))) then
    v_rules := v_rules || 'night'::text;
  end if;
  if exists (select 1 from core.pins where bank_id = v_bank and customer_id = p_customer and changed_at > v_from) then
    v_rules := v_rules || 'new_pin'::text;
  end if;
  if exists (select 1 from core.devices where bank_id = v_bank and customer_id = p_customer
      and user_id = core.user_id() and new_since > v_from) then
    v_rules := v_rules || 'new_device'::text;
  end if;
  return v_rules;
end;
$$;

-- An account at another bank is never one of the customer's own here, and
-- money that is still in clearing has left them.
select pg_temp.patch('core.watch_transfer(bigint)', 'and to_account_id <> all (v_accounts)',
  'and (to_account_id is null or to_account_id <> all (v_accounts))');
select pg_temp.patch('core.watch_transfer(bigint)', 'and o.to_account_id <> all (v_accounts)',
  'and (o.to_account_id is null or o.to_account_id <> all (v_accounts))');
select pg_temp.patch('core.watch_transfer(bigint)', $q$status in ('held', 'completed')$q$,
  $q$status in ('held', 'processing', 'completed')$q$);
select pg_temp.patch('core.watch_transfer(bigint)', $q$j.kind in ('transfer', 'cash_deposit')$q$,
  $q$j.kind in ('transfer', 'cash_deposit', 'transfer_in')$q$);

-- Sending --------------------------------------------------------------------

create function core.transfer_entries(t core.transfers) returns core.entry[]
language sql immutable set search_path = ''
as $$
  select case when t.kind = 'internal' then array[
      (null, t.from_account_id, 'debit', t.amount), (null, t.to_account_id, 'credit', t.amount)]::core.entry[]
    else array[(null, t.from_account_id, 'debit', t.amount + t.fee), ('2310', null, 'credit', t.amount)]::core.entry[]
      || case when t.fee > 0 then array[('4010', null, 'credit', t.fee)]::core.entry[] end end;
$$;

create function core.answer_time(t core.transfers, p_sent timestamptz) returns timestamptz
language sql stable set search_path = ''
as $$
  select case o.outcome when 'silent' then null when 'silent_reject' then null
    when 'slow' then p_sent + make_interval(secs => core.setting('clearing_slow_seconds')::int)
    else p_sent + make_interval(secs => core.setting('clearing_answer_seconds')::int) end
  from core.other_account(t.other_bank, t.other_number) as o;
$$;

-- The money is in clearing now. Kliring waits for a batch, the others are sent.
create function core.start_clearing(t core.transfers) returns void
language sql set search_path = ''
as $$
  insert into core.clearing_items (bank_id, transfer_id, status, sent_at, answer_at)
  select t.bank_id, t.id, case t.kind when 'clearing' then 'waiting' else 'sent' end,
    case when t.kind <> 'clearing' then j.posted_at end,
    case when t.kind <> 'clearing' then core.answer_time(t, j.posted_at) end
  from core.journals as j where j.bank_id = t.bank_id and j.id = t.journal_id;
$$;

-- Tells the people on both sides that a transfer was posted.
create or replace function core.announce_transfer(p_transfer bigint) returns void
language plpgsql set search_path = ''
as $$
declare
  v_bank uuid := core.current_bank();
  t core.transfers;
  v_posted record;
  v_sender bigint;
  v_receiver bigint;
begin
  select * into strict t from core.transfers where bank_id = v_bank and id = p_transfer;
  select posted_at, approved_by into strict v_posted from core.journals where bank_id = v_bank and id = t.journal_id;
  select customer_id into v_sender from core.accounts where bank_id = v_bank and id = t.from_account_id;
  select customer_id into v_receiver from core.accounts where bank_id = v_bank and id = t.to_account_id;
  if v_sender is not null then
    if v_posted.approved_by is not null then
      perform core.notify(v_sender, 'transfer_approved', t.id, jsonb_build_object(
        'name', core.transfer_side(t.to_account_id, t) ->> 'name', 'amount', t.amount), v_posted.posted_at);
    end if;
    perform core.signal(v_sender, t.id, t.status);
  end if;
  if v_receiver is distinct from v_sender and v_receiver is not null then
    perform core.notify(v_receiver, 'transfer_received', t.id, jsonb_build_object(
      'name', core.transfer_side(t.from_account_id, t) ->> 'name', 'amount', t.amount), v_posted.posted_at);
    perform core.signal(v_receiver, t.id, t.status);
  end if;
end;
$$;

-- One transfer of any kind, once per key.
create function core.send_transfer(p_key text, p_from bigint, p_kind text, p_bank text, p_number text,
  p_amount bigint, p_note text, p_actor text, p_posted_at timestamptz default null) returns jsonb
language plpgsql set search_path = ''
as $$
declare
  v_bank uuid := core.current_bank();
  v_saved jsonb := core.claim(p_key, 'send_transfer', jsonb_build_object(
    'from', p_from, 'kind', p_kind, 'bank', p_bank, 'to', p_number, 'amount', p_amount, 'note', p_note), p_actor);
  v_customer bigint;
  v_check jsonb;
  v_hold record;
  v_posting core.posting;
  t core.transfers;
  v_at timestamptz := coalesce(p_posted_at, clock_timestamp());
  -- Only what customers send themselves is watched. Staff see the person in
  -- front of them, and the stress test is not anyone's money.
  v_watch boolean := p_actor like 'customer:%';
  v_rules text[];
begin
  if v_saved is not null then
    return v_saved;
  end if;

  -- The daily limit covers all of a customer's accounts, so their transfers
  -- take turns here.
  select customer_id into v_customer from core.accounts where bank_id = v_bank and id = p_from;
  perform 1 from core.customers where bank_id = v_bank and id = v_customer for no key update;
  v_check := core.check_sending(p_from, p_kind, p_bank, p_number, p_amount, null, v_at);
  if v_check ->> 'code' <> 'ok' then
    return core.finish(p_key, v_check);
  end if;

  t.bank_id := v_bank;
  t.kind := p_kind;
  t.from_account_id := p_from;
  t.to_account_id := (v_check ->> 'to')::bigint;
  t.amount := p_amount;
  t.fee := (v_check ->> 'fee')::bigint;
  if p_kind <> 'internal' then
    t.other_bank := p_bank;
    t.other_number := p_number;
    t.other_name := v_check ->> 'name';
  end if;

  if v_watch then
    v_rules := core.serious_rules(v_customer, (v_check ->> 'toCustomer')::bigint, t.other_bank, t.other_number, p_amount, v_at);
  end if;
  if cardinality(v_rules) > 0 or (v_check ->> 'review')::boolean then
    select * into v_hold from core.place_hold(p_from, t.amount + t.fee,
      case when cardinality(v_rules) > 0 then 'fraud' else 'approval' end);
    if v_hold.code <> 'ok' then
      return core.finish(p_key, jsonb_build_object('code', v_hold.code));
    end if;
    t.status := 'held';
    t.hold_id := v_hold.hold_id;
  else
    v_posting := core.post_journal(p_key, case p_kind when 'internal' then 'transfer' else 'transfer_out' end, 'TRF',
      core.transfer_entries(t), p_actor, p_posted_at => p_posted_at);
    if v_posting.code <> 'ok' then
      return core.finish(p_key, jsonb_build_object('code', v_posting.code));
    end if;
    t.status := case p_kind when 'internal' then 'completed' else 'processing' end;
    select posted_at into v_at from core.journals where bank_id = v_bank and id = v_posting.journal_id;
  end if;

  insert into core.transfers (bank_id, kind, status, from_account_id, to_account_id, other_bank, other_number,
    other_name, amount, fee, note, journal_id, hold_id, request_key, created_by, business_date, created_at)
  select v_bank, t.kind, t.status, t.from_account_id, t.to_account_id, t.other_bank, t.other_number,
    t.other_name, t.amount, t.fee, coalesce(p_note, ''), v_posting.journal_id,
    t.hold_id, p_key, p_actor, b.business_date, v_at
  from core.banks as b where b.id = v_bank
  returning * into t;

  if t.status = 'held' then
    if cardinality(v_rules) > 0 then
      -- The fraud officer comes first. A supervisor sees it only if they clear it.
      update core.transfers set fraud_case_id = core.raise_alerts(t.id, v_rules, v_at),
        review_until = now() + interval '2 hours'
      where bank_id = v_bank and id = t.id;
    else
      perform core.ask_supervisor(t.id, v_at);
    end if;
  elsif t.status = 'processing' then
    perform core.start_clearing(t);
  end if;
  if v_watch then
    perform core.watch_transfer(t.id);
  end if;
  if t.status = 'held' then
    perform core.signal(v_customer, t.id, 'held');
    return core.finish(p_key, jsonb_build_object('code', 'held', 'transferId', t.id));
  end if;
  perform core.announce_transfer(t.id);
  return core.finish(p_key, jsonb_build_object('code', 'ok', 'transferId', t.id,
    'journalId', v_posting.journal_id, 'reference', v_posting.reference));
end;
$$;

create or replace function core.transfer_internal(p_key text, p_from bigint, p_to_number text, p_amount bigint,
  p_note text, p_actor text, p_posted_at timestamptz default null) returns jsonb
language sql set search_path = ''
as $$
  select core.send_transfer(p_key, p_from, 'internal', null, p_to_number, p_amount, p_note, p_actor, p_posted_at);
$$;

-- Posts a transfer that waited, after checking every rule again.
create or replace function core.complete_transfer(p_key text, p_transfer bigint, p_actor text, p_approver text,
  p_at timestamptz default null) returns core.posting
language plpgsql set search_path = ''
as $$
declare
  v_bank uuid := core.current_bank();
  t core.transfers;
  v_result core.posting;
begin
  select * into strict t from core.transfers where bank_id = v_bank and id = p_transfer;
  perform 1 from core.customers where bank_id = v_bank and id = (
    select customer_id from core.accounts where bank_id = v_bank and id = t.from_account_id) for no key update;
  v_result.code := core.check_sending(t.from_account_id, t.kind, t.other_bank, coalesce(t.other_number,
    (select number from core.accounts where bank_id = v_bank and id = t.to_account_id)), t.amount, t.id, p_at) ->> 'code';
  if v_result.code <> 'ok' then
    return v_result;
  end if;
  perform core.end_hold(t.hold_id, 'captured');
  v_result := core.post_journal(p_key, case t.kind when 'internal' then 'transfer' else 'transfer_out' end, 'TRF',
    core.transfer_entries(t), p_actor, p_approver, p_posted_at => p_at);
  if v_result.code = 'ok' then
    update core.transfers set journal_id = v_result.journal_id, review_until = null,
      status = case t.kind when 'internal' then 'completed' else 'processing' end
    where bank_id = v_bank and id = t.id returning * into t;
    if t.status = 'processing' then
      perform core.start_clearing(t);
    end if;
    perform core.announce_transfer(t.id);
  end if;
  return v_result;
end;
$$;

create or replace function core.undo_transfer(p_transfer bigint, p_outcome text, p_reason text) returns void
language plpgsql set search_path = ''
as $$
declare
  v_bank uuid := core.current_bank();
  v_status text := case p_outcome when 'expired' then 'expired' else 'rejected' end;
  v_customer bigint;
  t core.transfers;
begin
  select * into strict t from core.transfers where bank_id = v_bank and id = p_transfer;
  select customer_id into v_customer from core.accounts where bank_id = v_bank and id = t.from_account_id;
  perform core.release_hold(t.hold_id);
  update core.transfers set status = v_status, reason = p_reason, review_until = null
  where bank_id = v_bank and id = t.id;
  perform core.notify(v_customer, 'transfer_' || v_status, t.id,
    jsonb_build_object('name', core.transfer_side(t.to_account_id, t) ->> 'name', 'amount', t.amount));
  perform core.signal(v_customer, t.id, v_status);
end;
$$;

-- The limit that belongs to this kind of transfer.
select pg_temp.patch('core.decide_case(bigint, text, text, bigint, timestamptz)',
  $q$transfer_kind = 'internal') then$q$, 'transfer_kind = t.kind) then');
select pg_temp.patch('core.watch_transfer(bigint)',
  $q$(select approval_from from core.limits where bank_id = v_bank and transfer_kind = 'internal')$q$,
  $q$(select approval_from from core.limits where bank_id = v_bank and transfer_kind = (
    select kind from core.transfers where bank_id = v_bank and id = p_transfer))$q$);

-- An account stays open until its money has arrived somewhere, because the
-- other bank may still send it back.
select pg_temp.patch('core.check_closing(bigint, bigint)', $q$    when b.held > 0 then 'money_on_hold'$q$,
  $q$    when b.held > 0 then 'money_on_hold'
    when exists (select 1 from core.transfers where bank_id = a.bank_id and from_account_id = a.id
      and status = 'processing') then 'money_in_clearing'$q$);

-- Answers --------------------------------------------------------------------

-- The other bank took the money or sent it back. The first answer counts.
create function core.answer_transfer(p_transfer bigint, p_accepted boolean, p_at timestamptz default null) returns text
language plpgsql set search_path = ''
as $$
declare
  v_bank uuid := core.current_bank();
  v_key text := 'clearing:' || p_transfer;
  i core.clearing_items;
  t core.transfers;
  v_customer bigint;
  v_result core.posting;
begin
  select * into i from core.clearing_items where bank_id = v_bank and transfer_id = p_transfer for update;
  if i.status is distinct from 'sent' then
    return 'not_waiting';
  end if;
  select * into strict t from core.transfers where bank_id = v_bank and id = p_transfer;
  perform core.claim(v_key, 'clearing', jsonb_build_object('transfer', t.id), 'system');
  if p_accepted then
    v_result := core.post_journal(v_key, 'transfer_settled', 'STL', array[
      ('2310', null, 'debit', t.amount), ('1110', null, 'credit', t.amount)]::core.entry[], 'system', p_posted_at => p_at);
  else
    v_result := core.post_journal(v_key, 'transfer_return', 'RTN', array[('2310', null, 'debit', t.amount)]::core.entry[]
      || case when t.fee > 0 then array[('4010', null, 'debit', t.fee)]::core.entry[] end
      || array[(null, t.from_account_id, 'credit', t.amount + t.fee)]::core.entry[], 'system', p_posted_at => p_at);
  end if;
  if v_result.code <> 'ok' then
    raise exception 'the answer for transfer % could not be posted: %', t.id, v_result.code;
  end if;
  update core.clearing_items set status = case when p_accepted then 'accepted' else 'rejected' end, answer_at = null,
    answered_at = (select posted_at from core.journals where bank_id = v_bank and id = v_result.journal_id),
    journal_id = v_result.journal_id
  where bank_id = v_bank and transfer_id = t.id;
  update core.transfers set status = case when p_accepted then 'completed' else 'returned' end,
    reason = case when not p_accepted then 'refused_by_bank' end
  where bank_id = v_bank and id = t.id returning * into t;
  perform core.finish(v_key, core.posting_json(v_result));

  select customer_id into v_customer from core.accounts where bank_id = v_bank and id = t.from_account_id;
  perform core.notify(v_customer, case when p_accepted then 'transfer_delivered' else 'transfer_refused' end, t.id,
    jsonb_build_object('name', t.other_name, 'amount', case when p_accepted then t.amount else t.amount + t.fee end), p_at);
  perform core.signal(v_customer, t.id, t.status);
  return 'ok';
end;
$$;

-- The simulator: gives every answer that is due. Runs on a timer, so it goes on
-- after the visitor closed the app.
create function core.run_other_banks() returns int
language plpgsql set search_path = ''
as $$
declare
  x record;
  v_count int := 0;
begin
  for x in
    select i.bank_id, i.transfer_id, t.other_bank, t.other_number
    from core.clearing_items as i
    join core.transfers as t on t.bank_id = i.bank_id and t.id = i.transfer_id
    join core.banks as b on b.id = i.bank_id and b.kind = 'sandbox' and b.expires_at > now()
    where i.status = 'sent' and i.answer_at <= clock_timestamp()
    -- In account order, so money that goes back never crosses another transfer.
    order by i.bank_id, t.from_account_id limit 200
    for update of i skip locked
  loop
    perform set_config('app.bank_id', x.bank_id::text, true);
    begin
      perform core.answer_transfer(x.transfer_id, (select outcome not in ('reject', 'silent_reject')
        from core.other_account(x.other_bank, x.other_number)));
      v_count := v_count + 1;
    exception when others then
      -- One that cannot be answered must not stop the others. It shows as stuck.
      raise warning 'transfer % has no answer: %', x.transfer_id, sqlerrm;
      update core.clearing_items set answer_at = null where bank_id = x.bank_id and transfer_id = x.transfer_id;
    end;
  end loop;
  perform set_config('app.bank_id', '', true);
  return v_count;
end;
$$;

-- Everything in Kliring that waits goes out together. The end of the day will
-- call this too.
create function core.send_batch(p_actor text, p_at timestamptz default null) returns jsonb
language plpgsql set search_path = ''
as $$
declare
  v_bank uuid := core.current_bank();
  v_at timestamptz := coalesce(p_at, clock_timestamp());
  v_ids bigint[];
  b core.clearing_batches;
begin
  v_ids := array(select transfer_id from core.clearing_items
    where bank_id = v_bank and status = 'waiting' order by transfer_id for update);
  if cardinality(v_ids) = 0 then
    return '{"code": "nothing_waiting"}';
  end if;
  insert into core.clearing_batches (bank_id, reference, business_date, sent_at, sent_by, items, total)
  select v_bank, core.new_reference('KLR', k.business_date), k.business_date, v_at, p_actor, cardinality(v_ids),
    (select sum(amount) from core.transfers where bank_id = v_bank and id = any (v_ids))
  from core.banks as k where k.id = v_bank
  returning * into b;
  update core.clearing_items as i set status = 'sent', batch_id = b.id, sent_at = v_at,
    answer_at = core.answer_time(t, v_at)
  from core.transfers as t
  where i.bank_id = v_bank and i.transfer_id = any (v_ids) and t.bank_id = i.bank_id and t.id = i.transfer_id;
  perform core.audit(p_actor, 'batch.sent', 'batch:' || b.id, null,
    jsonb_build_object('reference', b.reference, 'items', b.items, 'amount', b.total), v_at);
  return jsonb_build_object('code', 'ok', 'reference', b.reference, 'items', b.items, 'total', b.total);
end;
$$;

create function core.is_stuck(i core.clearing_items) returns boolean
language sql stable set search_path = ''
as $$
  select i.status = 'sent' and i.sent_at < now() - make_interval(mins => core.setting('clearing_stuck_minutes')::int);
$$;

-- Asks the other bank what became of a transfer. This moves no money: only the
-- answer does.
create function core.ask_bank(p_transfer bigint, p_actor text) returns jsonb
language plpgsql set search_path = ''
as $$
declare
  i core.clearing_items;
begin
  select * into i from core.clearing_items where bank_id = core.current_bank() and transfer_id = p_transfer for update;
  if i.transfer_id is null then
    return '{"code": "not_found"}';
  elsif i.status in ('accepted', 'rejected') then
    return '{"code": "already_answered"}';
  elsif i.asked_at is not null and i.answer_at is not null then
    return '{"code": "ok"}';
  elsif not core.is_stuck(i) then
    return '{"code": "not_stuck"}';
  end if;
  update core.clearing_items set asked_at = clock_timestamp(), asked_by = p_actor,
    answer_at = clock_timestamp() + make_interval(secs => core.setting('clearing_answer_seconds')::int)
  where bank_id = i.bank_id and transfer_id = i.transfer_id;
  perform core.audit(p_actor, 'transfer.asked', 'transfer:' || p_transfer);
  return '{"code": "ok"}';
end;
$$;

-- Money from another bank. It is refused before anything is posted when the
-- account cannot take it, so it never waits here.
create function core.receive_transfer(p_key text, p_number text, p_amount bigint, p_bank text, p_other_number text,
  p_note text, p_actor text, p_at timestamptz default null) returns jsonb
language plpgsql set search_path = ''
as $$
declare
  v_bank uuid := core.current_bank();
  v_saved jsonb := core.claim(p_key, 'receive_transfer', jsonb_build_object(
    'to', p_number, 'amount', p_amount, 'bank', p_bank, 'from', p_other_number, 'note', p_note), p_actor);
  v_to core.accounts;
  v_name text := (select name from core.other_account(p_bank, p_other_number));
  v_code text;
  v_posting core.posting;
  v_transfer bigint;
begin
  if v_saved is not null then
    return v_saved;
  end if;
  select * into v_to from core.accounts where bank_id = v_bank and number = p_number;
  v_code := case
    when p_amount is null or p_amount <= 0 then 'invalid_amount'
    when p_amount > (select max_each from core.limits where bank_id = v_bank and transfer_kind = 'clearing') then 'amount_too_large'
    when v_name is null then 'sender_not_found'
    when v_to.id is null then 'recipient_not_found'
    when v_to.status in ('pending', 'closed') then 'recipient_not_active' end;
  if v_code is null then
    v_posting := core.post_journal(p_key, 'transfer_in', 'TRI', array[
      ('1110', null, 'debit', p_amount), (null, v_to.id, 'credit', p_amount)]::core.entry[], p_actor, p_posted_at => p_at);
    v_code := nullif(v_posting.code, 'ok');
  end if;
  if v_code is not null then
    return core.finish(p_key, jsonb_build_object('code', v_code));
  end if;
  insert into core.transfers (bank_id, kind, status, to_account_id, other_bank, other_number, other_name, amount,
    note, journal_id, request_key, created_by, business_date, created_at)
  select v_bank, 'incoming', 'completed', v_to.id, p_bank, p_other_number, v_name, p_amount, coalesce(p_note, ''),
    j.id, p_key, p_actor, j.business_date, j.posted_at
  from core.journals as j where j.bank_id = v_bank and j.id = v_posting.journal_id
  returning id into v_transfer;
  perform core.announce_transfer(v_transfer);
  return core.finish(p_key, core.posting_json(v_posting) || jsonb_build_object('transferId', v_transfer));
end;
$$;

-- Every rupiah in clearing belongs to a transfer that is still on its way.
select pg_temp.patch('core.check_ledger()',
  '    -- No transfer leaves the bank until phase 6, so clearing must be empty.' || E'\n', '');
select pg_temp.patch('core.check_ledger()',
  $q$select 6, 'clearing_explained', coalesce(sum(balance), 0), 0, 0 from ledger where key = 'outgoing_clearing'$q$,
  $q$select 6, 'clearing_explained', coalesce((select balance from ledger where key = 'outgoing_clearing'), 0),
      coalesce(sum(t.amount) filter (where i.status in ('waiting', 'sent')), 0),
      count(*) filter (where (t.status = 'processing') <> coalesce(i.status in ('waiting', 'sent'), false))
    from core.transfers as t
    left join core.clearing_items as i on i.bank_id = t.bank_id and i.transfer_id = t.id
    where t.bank_id = (select id from bank) and t.kind in ('instant', 'clearing', 'high_value')$q$);

grant execute on function core.other_account(text, text), core.demo_recipients(),
  core.transfer_side(bigint, core.transfers), core.journal_transfer(bigint), core.high_value_open(timestamptz),
  core.check_sending(bigint, text, text, text, bigint, bigint, timestamptz),
  core.serious_rules(bigint, bigint, text, text, bigint, timestamptz), core.transfer_entries(core.transfers),
  core.start_clearing(core.transfers), core.answer_time(core.transfers, timestamptz),
  core.send_transfer(text, bigint, text, text, text, bigint, text, text, timestamptz),
  core.answer_transfer(bigint, boolean, timestamptz), core.send_batch(text, timestamptz),
  core.is_stuck(core.clearing_items), core.ask_bank(bigint, text),
  core.receive_transfer(text, text, bigint, text, text, text, text, timestamptz) to bank_api;

select cron.schedule('answer-for-other-banks', '5 seconds', 'select core.run_other_banks()');
-- Every run is logged, and there are many more of them now.
select cron.schedule('trim-job-history', '20 * * * *',
  $q$delete from cron.job_run_details where end_time < now() - interval '3 hours'$q$);
