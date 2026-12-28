-- What both apps call for transfers to other banks.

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

-- What a customer sees -------------------------------------------------------

create or replace function core.customer_activity(p_customer bigint) returns setof core.activity
language sql stable set search_path = ''
as $$
  -- "s" is the transfer whose money came back.
  select 'l' || l.id, coalesce('t' || coalesce(t.id, s.id), 'j' || j.id), j.kind,
    case l.side when 'credit' then 'in' else 'out' end, l.amount,
    coalesce(oc.full_name, t.other_name, s.other_name), coalesce(o.number, t.other_number, s.other_number),
    coalesce(t.note, ''), coalesce(t.status, 'completed'), j.posted_at, a.number
  from core.accounts as a
  join core.journal_lines as l on l.bank_id = a.bank_id and l.account_id = a.id
  join core.journals as j on j.bank_id = l.bank_id and j.id = l.journal_id
  left join core.transfers as t on t.bank_id = j.bank_id and t.journal_id = j.id
  left join core.accounts as o on o.bank_id = t.bank_id
    and o.id = case l.side when 'credit' then t.from_account_id else t.to_account_id end
  left join core.customers as oc on oc.bank_id = o.bank_id and oc.id = o.customer_id
  left join core.clearing_items as i on i.bank_id = j.bank_id and i.journal_id = j.id
  left join core.transfers as s on s.bank_id = i.bank_id and s.id = i.transfer_id
  where a.bank_id = core.current_bank() and a.customer_id = p_customer
  union all
  select 't' || t.id, 't' || t.id, case t.kind when 'internal' then 'transfer' else 'transfer_out' end, 'out',
    t.amount + t.fee, coalesce(oc.full_name, t.other_name), coalesce(o.number, t.other_number),
    t.note, t.status, t.created_at, a.number
  from core.accounts as a
  join core.transfers as t on t.bank_id = a.bank_id and t.from_account_id = a.id and t.journal_id is null
  left join core.accounts as o on o.bank_id = t.bank_id and o.id = t.to_account_id
  left join core.customers as oc on oc.bank_id = o.bank_id and oc.id = o.customer_id
  where a.bank_id = core.current_bank() and a.customer_id = p_customer;
$$;

create or replace function core.customer_slip(p_customer bigint, p_slip text) returns jsonb
language plpgsql stable set search_path = ''
as $$
declare
  v_bank uuid := core.current_bank();
  v_id bigint := case when p_slip ~ '^[tj][0-9]{1,18}$' then substr(p_slip, 2)::bigint end;
begin
  if p_slip like 't%' then
    return (
      select jsonb_build_object('id', p_slip, 'kind', 'transfer', 'transferKind', t.kind, 'status', t.status,
        'direction', case when f.customer_id = p_customer then 'out' else 'in' end,
        'from', core.transfer_side(t.from_account_id, t), 'to', core.transfer_side(t.to_account_id, t),
        'amount', t.amount, 'fee', t.fee, 'total', t.amount + t.fee, 'note', t.note,
        'at', t.created_at, 'reference', j.reference, 'expiresAt', coalesce(q.expires_at, t.review_until),
        -- Where the money is: with us until the batch goes out, then with the other bank.
        'clearing', i.status, 'answeredAt', i.answered_at)
      from core.transfers as t
      left join core.accounts as f on f.bank_id = t.bank_id and f.id = t.from_account_id
      left join core.accounts as r on r.bank_id = t.bank_id and r.id = t.to_account_id
      left join core.journals as j on j.bank_id = t.bank_id and j.id = t.journal_id
      left join core.clearing_items as i on i.bank_id = t.bank_id and i.transfer_id = t.id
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

create or replace function api.transfer_options() returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
  v_bank uuid := core.current_bank();
  v_limits core.limits;
begin
  if v_customer is null then
    return core.no_customer();
  end if;
  select * into strict v_limits from core.limits where bank_id = v_bank and transfer_kind = 'internal';
  return jsonb_build_object('code', 'ok', 'at', now(),
    'accounts', core.accounts_of(v_customer),
    'recipients', (
      select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'name', coalesce(c.full_name, r.other_name),
        'number', coalesce(a.number, r.other_number), 'bank', r.other_bank) order by r.last_used_at desc), '[]')
      from core.recipients as r
      left join core.accounts as a on a.bank_id = r.bank_id and a.id = r.account_id
      left join core.customers as c on c.bank_id = a.bank_id and c.id = a.customer_id
      where r.bank_id = v_bank and r.customer_id = v_customer),
    'banks', (select jsonb_agg(jsonb_build_object('code', code, 'name', name) order by prefix)
      from core.other_banks where bank_id = v_bank),
    -- How money can reach another bank.
    'kinds', (select jsonb_agg(jsonb_build_object('kind', transfer_kind, 'fee', fee, 'minimum', min_each,
        'maximum', max_each, 'reviewFrom', approval_from) || case when transfer_kind = 'high_value' then
          jsonb_build_object('open', core.high_value_open(now()), 'opensAt', core.setting('high_value_from'),
            'closesAt', core.setting('high_value_to')) else '{"open": true}' end order by fee)
      from core.limits where bank_id = v_bank and transfer_kind in ('instant', 'clearing', 'high_value')),
    'demoRecipients', core.demo_recipients(),
    'dailyLimit', v_limits.max_daily,
    'dailyLeft', greatest(v_limits.max_daily - core.sent_today(v_customer), 0),
    'reviewFrom', v_limits.approval_from);
end;
$$;

drop function api.find_recipient(text);
create function api.find_recipient(p_number text, p_bank text default null) returns jsonb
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
  elsif p_bank is not null then
    select b.code, b.name as bank, o.name into v_found
    from core.other_banks as b, core.other_account(b.code, p_number) as o
    where b.bank_id = core.current_bank() and b.code = p_bank and o.name is not null;
    return case when found then jsonb_build_object('code', 'ok', 'name', v_found.name, 'number', p_number,
      'bank', v_found.code) else '{"code": "recipient_not_found"}' end;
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

drop function api.review_transfer(bigint, text, bigint);
create function api.review_transfer(p_from bigint, p_to_number text, p_amount bigint,
  p_kind text default 'internal', p_bank text default null) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
  v_account jsonb;
  v_check jsonb;
  v_total bigint;
begin
  if v_customer is null then
    return core.no_customer();
  end if;
  select a into v_account from jsonb_array_elements(core.accounts_of(v_customer)) as a
  where (a ->> 'id')::bigint = p_from;
  if v_account is null then
    return '{"code": "account_not_found"}';
  end if;
  v_check := core.check_sending(p_from, p_kind, p_bank, p_to_number, p_amount);
  if v_check ->> 'code' <> 'ok' then
    return v_check;
  end if;
  v_total := p_amount + (v_check ->> 'fee')::bigint;
  if (v_account ->> 'available')::bigint < v_total then
    return jsonb_build_object('code', 'insufficient_funds', 'available', v_account -> 'available',
      'fee', v_check -> 'fee');
  end if;
  return jsonb_build_object('code', 'ok', 'fee', v_check -> 'fee', 'total', v_total,
    'review', v_check -> 'review', 'name', v_check -> 'name');
end;
$$;

drop function api.request_transfer(uuid, bigint, text, bigint, text, text);
create function api.request_transfer(p_key uuid, p_from bigint, p_to_number text, p_amount bigint,
  p_note text, p_pin text, p_kind text default 'internal', p_bank text default null) returns jsonb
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

  v_result := core.send_transfer(v_key, p_from, p_kind, p_bank, p_to_number, p_amount, v_note, 'customer:' || v_customer);
  if v_result ->> 'code' in ('ok', 'held') and p_kind = 'internal' then
    insert into core.recipients (bank_id, customer_id, account_id)
    select v_bank, v_customer, a.id from core.accounts as a
    where a.bank_id = v_bank and a.number = p_to_number and a.customer_id <> v_customer
    on conflict (bank_id, customer_id, account_id) do update set last_used_at = excluded.last_used_at;
  elsif v_result ->> 'code' in ('ok', 'held') then
    insert into core.recipients (bank_id, customer_id, other_bank, other_number, other_name)
    select v_bank, v_customer, p_bank, p_to_number, name from core.other_account(p_bank, p_to_number)
    on conflict (bank_id, customer_id, other_bank, other_number) where account_id is null
      do update set last_used_at = excluded.last_used_at;
  end if;
  return core.with_slip(v_customer, v_result);
end;
$$;

-- What staff see -------------------------------------------------------------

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
    'account', core.account_json(q.account_id),
    'to', case when q.kind = 'close_account' then core.account_json((q.data ->> 'to')::bigint) end,
    'target', (select jsonb_build_object('id', id, 'reference', reference, 'kind', kind)
      from core.journals where bank_id = q.bank_id and id = q.target_journal_id))
    || coalesce((select jsonb_build_object('from', core.account_json(t.from_account_id),
        'to', coalesce(core.account_json(t.to_account_id), core.transfer_side(null, t)),
        'transferKind', t.kind, 'fee', t.fee, 'note', nullif(t.note, ''))
      from core.transfers as t where t.bank_id = q.bank_id and t.id = q.transfer_id), '{}');
$$;

select pg_temp.patch('core.case_json(core.fraud_cases)', $q$'to', r.full_name, 'posted'$q$,
  $q$'to', coalesce(r.full_name, t.other_name), 'toBank', core.transfer_side(t.to_account_id, t) -> 'bank', 'posted'$q$);
select pg_temp.patch('core.case_json(core.fraud_cases)',
  'join core.accounts as a on a.bank_id = t.bank_id and a.id = t.to_account_id',
  'left join core.accounts as a on a.bank_id = t.bank_id and a.id = t.to_account_id');
select pg_temp.patch('core.case_json(core.fraud_cases)',
  'join core.customers as r on r.bank_id = a.bank_id and r.id = a.customer_id',
  'left join core.customers as r on r.bank_id = a.bank_id and r.id = a.customer_id');

-- The people behind a journal, also when only one of them is a customer here.
create or replace function core.journal_row(p_journal bigint) returns jsonb
language sql stable set search_path = ''
as $$
  select jsonb_build_object('id', j.id, 'reference', j.reference, 'kind', j.kind, 'date', j.business_date,
    'at', j.posted_at, 'total', j.total, 'by', core.person_json(j.created_by),
    'status', case when exists (select 1 from core.journals as r where r.bank_id = j.bank_id and r.reversal_of = j.id)
      then 'reversed' else 'posted' end,
    'party', case when j.kind in ('transfer_out', 'transfer_settled', 'transfer_return', 'transfer_in') then (
      select (core.transfer_side(t.from_account_id, t) ->> 'name') || ' → ' || (core.transfer_side(t.to_account_id, t) ->> 'name')
      from core.journal_transfer(j.id) as t)
    else (select string_agg(c.full_name, ' → ' order by l.id) from core.journal_lines as l
      join core.accounts as a on a.bank_id = l.bank_id and a.id = l.account_id
      join core.customers as c on c.bank_id = a.bank_id and c.id = a.customer_id
      where l.bank_id = j.bank_id and l.journal_id = j.id) end)
  from core.journals as j where j.bank_id = core.current_bank() and j.id = p_journal;
$$;

select pg_temp.patch('api.journal(text)', $q$      'reversalOf', (select$q$,
  $q$      -- The other half of a transfer that went through clearing.
      'clearing', (select jsonb_build_object('status', i.status, 'bank', core.transfer_side(null, t) -> 'bank',
          'sent', (select jsonb_build_object('id', id, 'reference', reference) from core.journals
            where bank_id = i.bank_id and id = t.journal_id and id <> j.id),
          'closed', (select jsonb_build_object('id', id, 'reference', reference) from core.journals
            where bank_id = i.bank_id and id = i.journal_id and id <> j.id))
        from core.journal_transfer(j.id) as t
        join core.clearing_items as i on i.bank_id = t.bank_id and i.transfer_id = t.id),
      'reversalOf', (select$q$);

select pg_temp.patch('core.target_json(text)', $q$    when 'request' then$q$,
  $q$    when 'transfer' then (select jsonb_build_object('label', c.full_name, 'customerId', c.id)
      from core.transfers as t
      join core.accounts as a on a.bank_id = t.bank_id and a.id = t.from_account_id
      join core.customers as c on c.bank_id = a.bank_id and c.id = a.customer_id
      where t.bank_id = core.current_bank() and t.id = x.id)
    when 'batch' then (select jsonb_build_object('label', reference)
      from core.clearing_batches where bank_id = core.current_bank() and id = x.id)
    when 'request' then$q$);

create function core.clearing_json(i core.clearing_items) returns jsonb
language sql stable set search_path = ''
as $$
  select jsonb_build_object('id', t.id, 'kind', t.kind, 'amount', t.amount, 'fee', t.fee,
    'status', case when core.is_stuck(i) then 'stuck' else i.status end,
    'from', core.account_json(t.from_account_id), 'to', core.transfer_side(null, t),
    'createdAt', t.created_at, 'sentAt', i.sent_at, 'answeredAt', i.answered_at,
    -- Someone asked, and the answer is on its way.
    'askedAt', i.asked_at, 'askedBy', core.person_json(i.asked_by),
    'asking', i.status = 'sent' and i.asked_at is not null and i.answer_at is not null,
    'batch', (select reference from core.clearing_batches where bank_id = i.bank_id and id = i.batch_id),
    'journalId', t.journal_id, 'closingJournalId', i.journal_id)
  from core.transfers as t where t.bank_id = i.bank_id and t.id = i.transfer_id;
$$;

create function api.clearing() returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('operations', 'finance', 'supervisor', 'auditor');
  v_bank uuid := core.current_bank();
begin
  if v_staff.id is null then
    return core.no_staff();
  end if;
  return jsonb_build_object('code', 'ok', 'at', now(), 'canAct', v_staff.role = 'operations',
    -- The ledger's own number beside the transfers that explain it.
    'balance', (select core.gl_balance('liability', coalesce(sum(case side when 'debit' then amount else -amount end), 0))
      from core.journal_lines where bank_id = v_bank and gl_code = '2310'),
    'explained', (select coalesce(sum(t.amount), 0) from core.clearing_items as i
      join core.transfers as t on t.bank_id = i.bank_id and t.id = i.transfer_id
      where i.bank_id = v_bank and i.status in ('waiting', 'sent')),
    'open', (select coalesce(jsonb_agg(core.clearing_json(i) order by coalesce(i.sent_at, 'infinity'), i.transfer_id), '[]')
      from core.clearing_items as i where i.bank_id = v_bank and i.status in ('waiting', 'sent')),
    'closed', (select coalesce(jsonb_agg(core.clearing_json(x::core.clearing_items) order by x.answered_at desc, x.transfer_id desc), '[]')
      from (select * from core.clearing_items where bank_id = v_bank and status in ('accepted', 'rejected')
        order by answered_at desc, transfer_id desc limit 20) as x),
    'incoming', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'amount', x.amount, 'at', x.created_at,
        'from', core.transfer_side(null, x::core.transfers), 'to', core.account_json(x.to_account_id),
        'journalId', x.journal_id) order by x.id desc), '[]')
      from (select * from core.transfers where bank_id = v_bank and kind = 'incoming' order by id desc limit 20) as x),
    'batches', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'reference', x.reference, 'at', x.sent_at,
        'items', x.items, 'total', x.total, 'by', core.person_json(x.sent_by)) order by x.id desc), '[]')
      from (select * from core.clearing_batches where bank_id = v_bank order by id desc limit 10) as x));
end;
$$;

create function api.send_batch() returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('operations');
begin
  if v_staff.id is null then
    return core.no_staff();
  end if;
  return core.send_batch('staff:' || v_staff.id);
end;
$$;

create function api.ask_bank(p_transfer bigint) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('operations');
begin
  if v_staff.id is null then
    return core.no_staff();
  end if;
  return core.ask_bank(p_transfer, 'staff:' || v_staff.id);
end;
$$;

-- Lets a visitor see money arrive. In a real bank only the other bank can start this.
create function api.simulate_incoming(p_key uuid, p_number text, p_amount bigint) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('operations');
begin
  if v_staff.id is null then
    return core.no_staff();
  elsif p_key is null then
    return '{"code": "invalid_key"}';
  end if;
  return core.receive_transfer(core.staff_key(v_staff.id, p_key), p_number, p_amount, 'sungai',
    '710000008' || core.luhn_digit('710000008'), '', 'system');
end;
$$;

-- Operations starts with what is stuck and what waits for the batch.
select pg_temp.patch('api.staff_home()', $q$      when 'finance' then jsonb_build_object($q$,
  $q$      when 'operations' then jsonb_build_object(
        'waitingForBatch', (select count(*) from core.clearing_items where bank_id = v_bank and status = 'waiting'),
        'stuck', (select coalesce(jsonb_agg(core.clearing_json(i) order by i.sent_at), '[]') from core.clearing_items as i
          where i.bank_id = v_bank and i.status = 'sent' and core.is_stuck(i)))
      when 'finance' then jsonb_build_object($q$);

grant execute on function core.clearing_json(core.clearing_items) to bank_api;
grant create on schema api to bank_api;
do $$
declare
  f regprocedure;
begin
  foreach f in array array['api.find_recipient(text, text)', 'api.review_transfer(bigint, text, bigint, text, text)',
    'api.request_transfer(uuid, bigint, text, bigint, text, text, text, text)', 'api.clearing()', 'api.send_batch()',
    'api.ask_bank(bigint)', 'api.simulate_incoming(uuid, text, bigint)']::regprocedure[]
  loop
    execute format('alter function %s owner to bank_api', f);
    execute format('revoke execute on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
end;
$$;
revoke create on schema api from bank_api;
