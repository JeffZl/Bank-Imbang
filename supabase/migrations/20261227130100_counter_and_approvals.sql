-- What staff do with money, and how a supervisor decides. Internal: the api
-- functions in the next migration check who is calling.
--
-- Lock order, the same everywhere: idempotency key, request, drawer, vault,
-- sending customer, account balances in ID order.

-- A whole request that is just one journal.
drop function core.post_request(text, text, text, core.entry[], text, timestamptz);
create function core.post_request(p_key text, p_kind text, p_prefix text, p_entries core.entry[],
  p_actor text, p_posted_at timestamptz default null, p_drawer bigint default null) returns jsonb
language plpgsql set search_path = ''
as $$
declare
  v_saved jsonb := core.claim(p_key, p_kind, to_jsonb(p_entries), p_actor);
  v_posting core.posting;
begin
  if v_saved is not null then
    return v_saved;
  end if;
  if exists (select 1 from unnest(p_entries) as e where coalesce(e.amount, 0) <= 0) then
    return core.finish(p_key, jsonb_build_object('code', 'invalid_amount'));
  end if;
  v_posting := core.post_journal(p_key, p_kind, p_prefix, p_entries, p_actor,
    p_posted_at => p_posted_at, p_drawer => p_drawer);
  return core.finish(p_key, core.posting_json(v_posting));
end;
$$;

create function core.posting_json(p core.posting) returns jsonb
language sql immutable set search_path = ''
as $$
  select jsonb_strip_nulls(jsonb_build_object('code', p.code, 'journalId', p.journal_id, 'reference', p.reference));
$$;

create function core.new_request(p_kind text, p_amount bigint, p_actor text, p_at timestamptz,
  p_account bigint default null, p_hold bigint default null, p_drawer bigint default null,
  p_target bigint default null, p_data jsonb default '{}') returns jsonb
language sql set search_path = ''
as $$
  insert into core.approval_requests (bank_id, kind, amount, requested_by, requested_at, expires_at,
    account_id, hold_id, drawer_id, target_journal_id, data)
  values (core.current_bank(), p_kind, p_amount, p_actor, coalesce(p_at, clock_timestamp()),
    now() + interval '2 hours', p_account, p_hold, p_drawer, p_target, p_data)
  returning jsonb_build_object('code', 'held', 'requestId', id);
$$;

-- The teller's drawer, locked. Everything that moves its cash takes turns here.
create function core.lock_drawer(p_staff bigint) returns core.cash_drawers
language sql set search_path = ''
as $$
  select * from core.cash_drawers
  where bank_id = core.current_bank() and staff_id = p_staff and status <> 'closed' for update;
$$;

create function core.vault_cash() returns bigint
language sql stable set search_path = ''
as $$
  select coalesce(sum(case side when 'debit' then amount else -amount end), 0)::bigint
  from core.journal_lines where bank_id = core.current_bank() and gl_code = '1010';
$$;

create function core.cash_entries(p_kind text, p_account bigint, p_amount bigint) returns core.entry[]
language sql immutable set search_path = ''
as $$
  select case p_kind
    when 'cash_deposit' then array[('1020', null, 'debit', p_amount), (null, p_account, 'credit', p_amount)]::core.entry[]
    when 'cash_withdrawal' then array[(null, p_account, 'debit', p_amount), ('1020', null, 'credit', p_amount)]::core.entry[]
  end;
$$;

-- Tells the account's owner that their balance changed at the counter.
create function core.signal_account(p_account bigint) returns void
language sql set search_path = ''
as $$
  select core.signal(customer_id, null, 'posted') from core.accounts
  where bank_id = core.current_bank() and id = p_account;
$$;

-- A cash deposit or withdrawal. From the limit up, a supervisor decides first:
-- a withdrawal is put on hold, a deposit has not moved any money yet.
create function core.counter_cash(p_key text, p_kind text, p_account bigint, p_amount bigint,
  p_staff bigint, p_at timestamptz default null) returns jsonb
language plpgsql set search_path = ''
as $$
declare
  v_bank uuid := core.current_bank();
  v_actor text := 'staff:' || p_staff;
  v_saved jsonb := core.claim(p_key, p_kind, jsonb_build_object('account', p_account, 'amount', p_amount), v_actor);
  v_drawer core.cash_drawers;
  v_status text;
  v_hold bigint;
  v_code text;
  v_posting core.posting;
begin
  if v_saved is not null then
    return v_saved;
  end if;
  v_drawer := core.lock_drawer(p_staff);
  select status into v_status from core.accounts where bank_id = v_bank and id = p_account;
  v_code := case
    when p_amount is null or p_amount <= 0 then 'invalid_amount'
    when p_amount % 100 <> 0 then 'not_cash_amount'
    when v_drawer.id is null then 'no_drawer'
    when v_drawer.status = 'counting' then 'drawer_counting'
    when v_status is null then 'account_not_found'
    when p_kind = 'cash_deposit' and v_status in ('pending', 'closed') then 'recipient_not_active'
    when p_kind = 'cash_withdrawal' and core.drawer_cash(v_drawer.id) < p_amount then 'drawer_short'
  end;
  if v_code is not null then
    return core.finish(p_key, jsonb_build_object('code', v_code));
  end if;

  if p_amount >= (select approval_from from core.limits where bank_id = v_bank and transfer_kind = 'cash') then
    if p_kind = 'cash_withdrawal' then
      select h.code, h.hold_id into v_code, v_hold from core.place_hold(p_account, p_amount, 'approval') as h;
      if v_code <> 'ok' then
        return core.finish(p_key, jsonb_build_object('code', v_code));
      end if;
      perform core.signal_account(p_account);
    end if;
    return core.finish(p_key, core.new_request(p_kind, p_amount, v_actor, p_at, p_account, v_hold, v_drawer.id));
  end if;

  v_posting := core.post_journal(p_key, p_kind, case p_kind when 'cash_deposit' then 'DEP' else 'WDR' end,
    core.cash_entries(p_kind, p_account, p_amount), v_actor, p_posted_at => p_at, p_drawer => v_drawer.id);
  if v_posting.code = 'ok' then
    perform core.signal_account(p_account);
  end if;
  return core.finish(p_key, core.posting_json(v_posting));
end;
$$;

-- Why cash cannot move between the vault and a teller now, or null. Checked
-- when it is asked for and again when it is approved. Locks the drawer.
create function core.check_vault_transfer(p_direction text, p_amount bigint, p_staff bigint) returns text
language plpgsql set search_path = ''
as $$
declare
  v_drawer core.cash_drawers := core.lock_drawer(p_staff);
begin
  return case
    when p_amount is null or p_amount <= 0 then 'invalid_amount'
    when p_amount % 100 <> 0 then 'not_cash_amount'
    when p_direction = 'open' and v_drawer.id is not null then 'drawer_already_open'
    when p_direction <> 'open' and v_drawer.id is null then 'no_drawer'
    when v_drawer.status = 'counting' then 'drawer_counting'
    when p_direction = 'return' and core.drawer_cash(v_drawer.id) < p_amount then 'drawer_short'
    when p_direction <> 'return' and core.vault_cash() < p_amount then 'vault_short'
  end;
end;
$$;

-- A teller asks to open a drawer, for more cash, or to bring some back.
create function core.request_vault_transfer(p_key text, p_direction text, p_amount bigint,
  p_staff bigint, p_at timestamptz default null) returns jsonb
language plpgsql set search_path = ''
as $$
declare
  v_actor text := 'staff:' || p_staff;
  v_saved jsonb := core.claim(p_key, 'vault_transfer',
    jsonb_build_object('direction', p_direction, 'amount', p_amount), v_actor);
  v_code text;
begin
  if v_saved is not null then
    return v_saved;
  end if;
  v_code := case when p_direction in ('open', 'top_up', 'return')
    then core.check_vault_transfer(p_direction, p_amount, p_staff) else 'not_allowed' end;
  if v_code is null and p_direction = 'open' and exists (
    select 1 from core.approval_requests
    where bank_id = core.current_bank() and status = 'pending' and kind = 'vault_transfer'
      and requested_by = v_actor
  ) then
    v_code := 'already_requested';
  end if;
  if v_code is not null then
    return core.finish(p_key, jsonb_build_object('code', v_code));
  end if;
  return core.finish(p_key, core.new_request('vault_transfer', p_amount, v_actor, p_at,
    p_drawer => (core.lock_drawer(p_staff)).id, p_data => jsonb_build_object('direction', p_direction)));
end;
$$;

-- The value of a count, or null when it names something that is not a rupiah
-- note or coin.
create function core.count_value(p_notes jsonb) returns bigint
language sql immutable set search_path = ''
as $$
  select case when jsonb_typeof(p_notes) = 'object' and not exists (
      select 1 from jsonb_each_text(case jsonb_typeof(p_notes) when 'object' then p_notes else '{}' end) as n
      where n.key not in ('100000', '50000', '20000', '10000', '5000', '2000', '1000', '500', '200', '100')
        or n.value !~ '^[0-9]{1,6}$')
    then (select coalesce(sum(n.key::bigint * n.value::bigint), 0)::bigint from jsonb_each_text(p_notes) as n) end;
$$;

-- All counted cash goes back to the vault. What is missing or left over is
-- posted, so the drawer ends at exactly zero.
create function core.post_closing(p_key text, p_count core.cash_counts, p_actor text,
  p_approved_by text, p_at timestamptz) returns core.posting
language plpgsql set search_path = ''
as $$
declare
  v_difference bigint := p_count.counted - p_count.expected;
  v_posting core.posting;
begin
  if p_count.expected = 0 and p_count.counted = 0 then
    v_posting.code := 'ok';
  else
    v_posting := core.post_journal(p_key, 'drawer_close', 'CLS', array(
      select e::core.entry from (values
        ('1010', null::bigint, 'debit', p_count.counted),
        ('5020', null, 'debit', -v_difference),
        ('1020', null, 'credit', p_count.expected),
        ('4040', null, 'credit', v_difference)) as e (gl_code, account_id, side, amount)
      where e.amount > 0), p_actor, p_approved_by, p_posted_at => p_at, p_drawer => p_count.drawer_id);
  end if;
  if v_posting.code = 'ok' then
    update core.cash_drawers set status = 'closed', closed_at = coalesce(p_at, clock_timestamp())
    where bank_id = p_count.bank_id and id = p_count.drawer_id;
    update core.cash_counts set status = 'accepted' where bank_id = p_count.bank_id and id = p_count.id;
  end if;
  return v_posting;
end;
$$;

-- Closes the teller's drawer with a count. Without a difference it closes now;
-- with one, a supervisor decides.
create function core.close_drawer(p_key text, p_notes jsonb, p_staff bigint, p_at timestamptz default null)
returns jsonb
language plpgsql set search_path = ''
as $$
declare
  v_bank uuid := core.current_bank();
  v_actor text := 'staff:' || p_staff;
  v_saved jsonb := core.claim(p_key, 'drawer_close', coalesce(p_notes, 'null'), v_actor);
  v_drawer core.cash_drawers;
  v_counted bigint := core.count_value(p_notes);
  v_count core.cash_counts;
  v_request jsonb;
  v_code text;
begin
  if v_saved is not null then
    return v_saved;
  end if;
  v_drawer := core.lock_drawer(p_staff);
  v_code := case
    when v_counted is null then 'invalid_count'
    when v_drawer.id is null then 'no_drawer'
    when v_drawer.status = 'counting' then 'drawer_counting'
    when exists (select 1 from core.approval_requests where bank_id = v_bank
      and drawer_id = v_drawer.id and status = 'pending') then 'requests_waiting'
  end;
  if v_code is not null then
    return core.finish(p_key, jsonb_build_object('code', v_code));
  end if;

  insert into core.cash_counts (bank_id, drawer_id, notes, expected, counted, status, counted_at)
  values (v_bank, v_drawer.id, p_notes, core.drawer_cash(v_drawer.id), v_counted, 'waiting',
    coalesce(p_at, clock_timestamp()))
  returning * into v_count;
  if v_count.counted = v_count.expected then
    return core.finish(p_key, core.posting_json(core.post_closing(p_key, v_count, v_actor, null, p_at)));
  end if;

  update core.cash_drawers set status = 'counting' where bank_id = v_bank and id = v_drawer.id;
  v_request := core.new_request('drawer_close', abs(v_count.counted - v_count.expected), v_actor, p_at,
    p_drawer => v_drawer.id,
    p_data => jsonb_build_object('expected', v_count.expected, 'counted', v_count.counted));
  update core.cash_counts set request_id = (v_request ->> 'requestId')::bigint
  where bank_id = v_bank and id = v_count.id;
  return core.finish(p_key, v_request);
end;
$$;
grant update (request_id) on core.cash_counts to bank_api;

-- Why a journal cannot be reversed, or null. Cash can only be put back while
-- the drawer it came from is open.
create function core.check_reversal(p_journal bigint) returns text
language sql stable set search_path = ''
as $$
  select coalesce((
    select case
      when j.kind not in ('transfer', 'cash_deposit', 'cash_withdrawal') then 'not_reversible'
      when exists (select 1 from core.journals as r where r.bank_id = j.bank_id and r.reversal_of = j.id) then 'already_reversed'
      when j.drawer_id is not null and d.status <> 'open' then 'drawer_closed'
      else 'ok' end
    from core.journals as j
    left join core.cash_drawers as d on d.bank_id = j.bank_id and d.id = j.drawer_id
    where j.bank_id = core.current_bank() and j.id = p_journal), 'journal_not_found');
$$;

create or replace function core.reverse_journal(p_key text, p_journal bigint, p_reason text, p_actor text,
  p_approved_by text default null) returns jsonb
language plpgsql set search_path = ''
as $$
declare
  v_bank uuid := core.current_bank();
  v_saved jsonb := core.claim(p_key, 'reverse_journal',
    jsonb_build_object('journal', p_journal, 'reason', p_reason), p_actor);
  v_journal core.journals;
  v_code text;
  v_posting core.posting;
  t record;
begin
  if v_saved is not null then
    return v_saved;
  end if;

  -- One reversal at a time for this journal.
  perform pg_advisory_xact_lock(hashtextextended(v_bank::text || ':reverse:' || p_journal, 0));
  select * into v_journal from core.journals where bank_id = v_bank and id = p_journal;
  perform 1 from core.cash_drawers where bank_id = v_bank and id = v_journal.drawer_id for update;
  v_code := core.check_reversal(p_journal);
  if v_code = 'ok' and v_journal.kind = 'cash_deposit' and core.drawer_cash(v_journal.drawer_id) < v_journal.total then
    v_code := 'drawer_short';
  end if;
  if v_code <> 'ok' then
    return core.finish(p_key, jsonb_build_object('code', v_code));
  end if;

  v_posting := core.post_journal(p_key, 'reversal', 'REV', (
      select array_agg((case when l.account_id is null then l.gl_code end, l.account_id,
        case l.side when 'debit' then 'credit' else 'debit' end, l.amount)::core.entry order by l.id)
      from core.journal_lines as l where l.bank_id = v_bank and l.journal_id = p_journal),
    p_actor, p_approved_by, p_journal, p_drawer => v_journal.drawer_id);
  if v_posting.code <> 'ok' then
    return core.finish(p_key, jsonb_build_object('code', v_posting.code));
  end if;

  update core.transfers set status = 'returned', reason = 'reversed'
  where bank_id = v_bank and journal_id = p_journal;
  -- Both sides of a transfer hear about it, each with the other's name.
  for t in
    select x.id, x.amount, a.customer_id, o.full_name as other, a.id = x.from_account_id as sender
    from core.transfers as x
    join core.accounts as a on a.bank_id = x.bank_id and a.id in (x.from_account_id, x.to_account_id)
    join core.accounts as b on b.bank_id = x.bank_id and b.id in (x.from_account_id, x.to_account_id) and b.id <> a.id
    join core.customers as o on o.bank_id = b.bank_id and o.id = b.customer_id
    where x.bank_id = v_bank and x.journal_id = p_journal
  loop
    perform core.notify(t.customer_id, 'transfer_returned', t.id,
      jsonb_build_object('name', t.other, 'amount', t.amount, 'direction', case when t.sender then 'in' else 'out' end));
    perform core.signal(t.customer_id, t.id, 'returned');
  end loop;
  if v_journal.kind <> 'transfer' then
    perform core.signal_account(account_id) from core.journal_lines
    where bank_id = v_bank and journal_id = p_journal and account_id is not null;
  end if;
  perform core.audit(p_actor, 'journal.reversed', 'journal:' || p_journal, null,
    jsonb_build_object('reversal', v_posting.journal_id, 'reason', p_reason, 'approvedBy', p_approved_by));
  return core.finish(p_key, core.posting_json(v_posting));
end;
$$;

create function core.request_reversal(p_key text, p_journal bigint, p_reason text, p_actor text) returns jsonb
language plpgsql set search_path = ''
as $$
declare
  v_bank uuid := core.current_bank();
  v_saved jsonb := core.claim(p_key, 'request_reversal',
    jsonb_build_object('journal', p_journal, 'reason', p_reason), p_actor);
  v_journal core.journals;
  v_code text;
begin
  if v_saved is not null then
    return v_saved;
  end if;
  perform pg_advisory_xact_lock(hashtextextended(v_bank::text || ':reverse:' || p_journal, 0));
  v_code := case
    when coalesce(trim(p_reason), '') = '' then 'reason_required'
    when exists (select 1 from core.approval_requests where bank_id = v_bank and kind = 'reversal'
      and target_journal_id = p_journal and status = 'pending') then 'already_requested'
    else core.check_reversal(p_journal)
  end;
  if v_code <> 'ok' then
    return core.finish(p_key, jsonb_build_object('code', v_code));
  end if;
  select * into v_journal from core.journals where bank_id = v_bank and id = p_journal;
  return core.finish(p_key, core.new_request('reversal', v_journal.total, p_actor, null,
    p_drawer => v_journal.drawer_id, p_target => p_journal, p_data => jsonb_build_object('reason', p_reason)));
end;
$$;

-- A waiting transfer must not count against its own daily limit when the rules
-- are checked again.
drop function core.sent_today(bigint);
create function core.sent_today(p_customer bigint, p_except bigint default null) returns bigint
language plpgsql stable set search_path = ''
as $$
declare
  v_bank uuid := core.current_bank();
  -- Read first, so the search below can use the index on account and date.
  v_date date := (select business_date from core.banks where id = v_bank);
  v_accounts bigint[] := array(select id from core.accounts where bank_id = v_bank and customer_id = p_customer);
begin
  return (
    select coalesce(sum(amount), 0) from core.transfers
    where bank_id = v_bank and from_account_id = any (v_accounts) and business_date = v_date
      and kind = 'internal' and status in ('held', 'processing', 'completed')
      and id is distinct from p_except);
end;
$$;

drop function core.check_transfer(bigint, text, bigint);
create function core.check_transfer(p_from bigint, p_to_number text, p_amount bigint,
  p_except bigint default null) returns jsonb
language plpgsql stable set search_path = ''
as $$
declare
  v_bank uuid := core.current_bank();
  v_from core.accounts;
  v_to core.accounts;
  v_limits core.limits;
  v_left bigint;
  v_code text;
begin
  select * into v_from from core.accounts where bank_id = v_bank and id = p_from;
  select * into v_to from core.accounts where bank_id = v_bank and number = p_to_number;
  select * into strict v_limits from core.limits where bank_id = v_bank and transfer_kind = 'internal';
  v_code := case
    when p_amount is null or p_amount <= 0 then 'invalid_amount'
    when v_from.id is null then 'account_not_found'
    when v_to.id is null then 'recipient_not_found'
    when v_to.id = p_from then 'same_account'
    when v_from.status <> 'active' then 'account_not_active'
    when v_to.status in ('pending', 'closed') then 'recipient_not_active'
  end;
  if v_code is not null then
    return jsonb_build_object('code', v_code);
  end if;
  v_left := greatest(v_limits.max_daily - core.sent_today(v_from.customer_id, p_except), 0);
  if p_amount > v_left then
    return jsonb_build_object('code', 'daily_limit', 'remaining', v_left);
  end if;
  return jsonb_build_object('code', 'ok', 'to', v_to.id, 'toCustomer', v_to.customer_id,
    'review', p_amount >= v_limits.approval_from);
end;
$$;

-- Tells both sides about a completed transfer. After an approval, the sender
-- also gets a notification, because they were waiting for it.
create or replace function core.announce_transfer(p_transfer bigint) returns void
language plpgsql set search_path = ''
as $$
declare
  t record;
begin
  select x.id, x.amount, j.posted_at, j.approved_by is not null as approved, f.customer_id as sender,
    r.customer_id as receiver, c.full_name as sender_name, rc.full_name as receiver_name
  into strict t
  from core.transfers as x
  join core.journals as j on j.bank_id = x.bank_id and j.id = x.journal_id
  join core.accounts as f on f.bank_id = x.bank_id and f.id = x.from_account_id
  join core.accounts as r on r.bank_id = x.bank_id and r.id = x.to_account_id
  join core.customers as c on c.bank_id = f.bank_id and c.id = f.customer_id
  join core.customers as rc on rc.bank_id = r.bank_id and rc.id = r.customer_id
  where x.bank_id = core.current_bank() and x.id = p_transfer;
  if t.approved then
    perform core.notify(t.sender, 'transfer_approved', t.id,
      jsonb_build_object('name', t.receiver_name, 'amount', t.amount), t.posted_at);
  end if;
  perform core.signal(t.sender, t.id, 'completed');
  if t.receiver <> t.sender then
    perform core.notify(t.receiver, 'transfer_received', t.id,
      jsonb_build_object('name', t.sender_name, 'amount', t.amount), t.posted_at);
    perform core.signal(t.receiver, t.id, 'completed');
  end if;
end;
$$;

-- Carries out an approved request. Every rule is checked again, because things
-- may have changed while it waited. Only its own hold is left out of that.
create function core.run_request(q core.approval_requests, p_approver text, p_at timestamptz)
returns core.posting
language plpgsql set search_path = ''
as $$
declare
  v_key text := 'approval:' || q.id;
  v_staff bigint := case when q.requested_by like 'staff:%' then split_part(q.requested_by, ':', 2)::bigint end;
  v_drawer core.cash_drawers;
  v_transfer core.transfers;
  v_check jsonb;
  v_result core.posting;
begin
  if q.kind = 'reversal' then
    v_check := core.reverse_journal(v_key, q.target_journal_id, q.data ->> 'reason', q.requested_by, p_approver);
    return (v_check ->> 'code', (v_check ->> 'journalId')::bigint, v_check ->> 'reference')::core.posting;
  end if;

  perform core.claim(v_key, 'approval', jsonb_build_object('request', q.id), p_approver);
  if q.kind = 'transfer' then
    select * into strict v_transfer from core.transfers where bank_id = q.bank_id and id = q.transfer_id;
    perform 1 from core.customers where bank_id = q.bank_id and id = (
      select customer_id from core.accounts where bank_id = q.bank_id and id = v_transfer.from_account_id)
    for no key update;
    v_check := core.check_transfer(v_transfer.from_account_id,
      (select number from core.accounts where bank_id = q.bank_id and id = v_transfer.to_account_id),
      v_transfer.amount, v_transfer.id);
    v_result.code := v_check ->> 'code';
    if v_result.code = 'ok' then
      perform core.end_hold(v_transfer.hold_id, 'captured');
      v_result := core.post_journal(v_key, 'transfer', 'TRF', array[
        (null, v_transfer.from_account_id, 'debit', v_transfer.amount),
        (null, v_transfer.to_account_id, 'credit', v_transfer.amount)]::core.entry[],
        q.requested_by, p_approver, p_posted_at => p_at);
    end if;
    if v_result.code = 'ok' then
      update core.transfers set status = 'completed', journal_id = v_result.journal_id
      where bank_id = q.bank_id and id = q.transfer_id;
      perform core.announce_transfer(q.transfer_id);
    end if;

  elsif q.kind in ('cash_deposit', 'cash_withdrawal') then
    select * into strict v_drawer from core.cash_drawers where bank_id = q.bank_id and id = q.drawer_id for update;
    v_result.code := case
      when v_drawer.status <> 'open' then 'drawer_closed'
      when q.kind = 'cash_withdrawal' and core.drawer_cash(v_drawer.id) < q.amount then 'drawer_short'
      else 'ok' end;
    if v_result.code = 'ok' then
      if q.hold_id is not null then
        perform core.end_hold(q.hold_id, 'captured');
      end if;
      v_result := core.post_journal(v_key, q.kind, case q.kind when 'cash_deposit' then 'DEP' else 'WDR' end,
        core.cash_entries(q.kind, q.account_id, q.amount), q.requested_by, p_approver,
        p_posted_at => p_at, p_drawer => v_drawer.id);
    end if;
    if v_result.code = 'ok' then
      perform core.signal_account(q.account_id);
    end if;

  elsif q.kind = 'vault_transfer' then
    -- Locks the drawer. Then one vault movement at a time, so two approvals
    -- cannot both use its last cash.
    v_drawer := core.lock_drawer(v_staff);
    perform pg_advisory_xact_lock(hashtextextended(q.bank_id::text || ':vault', 0));
    v_result.code := coalesce(core.check_vault_transfer(q.data ->> 'direction', q.amount, v_staff), 'ok');
    if v_result.code = 'ok' then
      if v_drawer.id is null then
        insert into core.cash_drawers (bank_id, staff_id, business_date)
        select id, v_staff, business_date from core.banks where id = q.bank_id
        returning * into v_drawer;
        update core.approval_requests set drawer_id = v_drawer.id where bank_id = q.bank_id and id = q.id;
      end if;
      v_result := core.post_journal(v_key, 'vault_transfer', 'VLT', case q.data ->> 'direction'
        when 'return' then array[('1010', null, 'debit', q.amount), ('1020', null, 'credit', q.amount)]::core.entry[]
        else array[('1020', null, 'debit', q.amount), ('1010', null, 'credit', q.amount)]::core.entry[] end,
        q.requested_by, p_approver, p_posted_at => p_at, p_drawer => v_drawer.id);
    end if;

  elsif q.kind = 'drawer_close' then
    perform 1 from core.cash_drawers where bank_id = q.bank_id and id = q.drawer_id for update;
    v_result := core.post_closing(v_key, (select c from core.cash_counts as c
      where c.bank_id = q.bank_id and c.request_id = q.id), q.requested_by, p_approver, p_at);
  end if;

  perform core.finish(v_key, core.posting_json(v_result));
  return v_result;
end;
$$;

-- Puts everything back when a request is rejected, fails, or expires.
create function core.undo_request(q core.approval_requests, p_outcome text, p_reason text) returns void
language plpgsql set search_path = ''
as $$
declare
  t record;
begin
  if q.kind = 'transfer' then
    select x.id, x.hold_id, x.amount, f.customer_id, c.full_name as recipient into strict t
    from core.transfers as x
    join core.accounts as f on f.bank_id = x.bank_id and f.id = x.from_account_id
    join core.accounts as r on r.bank_id = x.bank_id and r.id = x.to_account_id
    join core.customers as c on c.bank_id = r.bank_id and c.id = r.customer_id
    where x.bank_id = q.bank_id and x.id = q.transfer_id;
    perform core.release_hold(t.hold_id);
    update core.transfers set status = case p_outcome when 'expired' then 'expired' else 'rejected' end, reason = p_reason
    where bank_id = q.bank_id and id = t.id;
    -- The customer learns the outcome. The supervisor's note stays with staff.
    perform core.notify(t.customer_id, case p_outcome when 'expired' then 'transfer_expired' else 'transfer_rejected' end,
      t.id, jsonb_build_object('name', t.recipient, 'amount', t.amount));
    perform core.signal(t.customer_id, t.id, case p_outcome when 'expired' then 'expired' else 'rejected' end);
  elsif q.kind = 'cash_withdrawal' then
    perform core.release_hold(q.hold_id);
    perform core.signal_account(q.account_id);
  elsif q.kind = 'drawer_close' then
    update core.cash_counts set status = 'refused' where bank_id = q.bank_id and request_id = q.id;
    update core.cash_drawers set status = 'open' where bank_id = q.bank_id and id = q.drawer_id;
  end if;
end;
$$;

-- Releases a hold, also one that was captured for a posting that was then refused.
create function core.release_hold(p_hold bigint) returns void
language plpgsql set search_path = ''
as $$
begin
  if not core.end_hold(p_hold, 'released') then
    update core.holds set status = 'released'
    where bank_id = core.current_bank() and id = p_hold and status = 'captured';
  end if;
end;
$$;

create function core.decision_json(q core.approval_requests) returns jsonb
language sql immutable set search_path = ''
as $$
  select jsonb_strip_nulls(jsonb_build_object('code', 'ok', 'requestId', q.id, 'status', q.status,
    'reason', case when q.status = 'failed' then q.reason end, 'journalId', q.journal_id));
$$;

-- A supervisor's decision. Repeating it returns the first outcome.
create function core.decide_request(p_request bigint, p_approve boolean, p_reason text, p_staff bigint,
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
  perform core.audit(v_actor, 'request.' || v_status, 'request:' || q.id, null,
    jsonb_strip_nulls(jsonb_build_object('kind', q.kind, 'amount', q.amount, 'reason', v_reason)));
  return core.decision_json(q);
end;
$$;

-- Requests nobody decided in time. Runs every minute, across all banks.
create or replace function core.expire_approvals() returns int
language plpgsql set search_path = ''
as $$
declare
  q core.approval_requests;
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
    perform core.audit('system', 'request.expired', 'request:' || q.id);
    v_count := v_count + 1;
  end loop;
  perform set_config('app.bank_id', '', true);
  return v_count;
end;
$$;

-- Live updates for staff: one private channel per role. A message is only an ID
-- and a status; the page then loads the details with its own rights.
create function core.role_channel(p_bank uuid, p_role text) returns text
language sql immutable set search_path = ''
as $$ select 'bank:' || p_bank || ':role:' || p_role $$;

create function core.tell_staff() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if exists (select 1 from core.banks where id = new.bank_id and kind = 'sandbox') then
    perform realtime.send(jsonb_build_object('requestId', new.id, 'status', new.status),
      'request', core.role_channel(new.bank_id, r.role), true)
    from (
      select unnest(array['supervisor', 'auditor']) as role
      union
      select role from core.staff where bank_id = new.bank_id and 'staff:' || id = new.requested_by
    ) as r;
  end if;
  return null;
end;
$$;
create trigger tell_staff_new after insert on core.approval_requests
  for each row when (new.status = 'pending') execute function core.tell_staff();
create trigger tell_staff_decided after update on core.approval_requests
  for each row when (old.status <> new.status) execute function core.tell_staff();

grant execute on function
  core.post_request(text, text, text, core.entry[], text, timestamptz, bigint), core.posting_json(core.posting),
  core.new_request(text, bigint, text, timestamptz, bigint, bigint, bigint, bigint, jsonb),
  core.lock_drawer(bigint), core.vault_cash(), core.cash_entries(text, bigint, bigint), core.signal_account(bigint),
  core.counter_cash(text, text, bigint, bigint, bigint, timestamptz),
  core.check_vault_transfer(text, bigint, bigint),
  core.request_vault_transfer(text, text, bigint, bigint, timestamptz), core.count_value(jsonb),
  core.post_closing(text, core.cash_counts, text, text, timestamptz),
  core.close_drawer(text, jsonb, bigint, timestamptz), core.check_reversal(bigint),
  core.request_reversal(text, bigint, text, text), core.sent_today(bigint, bigint),
  core.check_transfer(bigint, text, bigint, bigint),
  core.run_request(core.approval_requests, text, timestamptz),
  core.undo_request(core.approval_requests, text, text), core.release_hold(bigint),
  core.decision_json(core.approval_requests), core.decide_request(bigint, boolean, text, bigint, timestamptz),
  core.role_channel(uuid, text)
  to bank_api;
