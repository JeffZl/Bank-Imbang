-- Changing a PIN, the devices a customer uses, and closing an account.

-- Whether it is the demo PIN that the app shows on screen.
alter table core.pins add column is_demo boolean not null default true;
grant update (hash, changed_at, is_demo) on core.pins to bank_api;

create function core.set_pin(p_customer bigint, p_pin text) returns void
language sql set search_path = ''
as $$
  insert into core.pins (bank_id, customer_id, hash, changed_at, is_demo)
  values (core.current_bank(), p_customer, extensions.crypt(p_pin, extensions.gen_salt('bf', 8)),
    clock_timestamp(), p_pin = '123456')
  on conflict (bank_id, customer_id) do update set hash = excluded.hash, changed_at = excluded.changed_at,
    is_demo = excluded.is_demo, wrong_attempts = 0, locked_until = null;
$$;

-- "phone", "browser", and so on, as the app reports it. Only a description.
create function core.platform() returns text
language sql stable set search_path = ''
as $$
  select case when p in ('android', 'ios', 'windows', 'macos', 'linux') then p else 'web' end
  from (select lower(substring(
    nullif(current_setting('request.headers', true), '')::jsonb ->> 'x-client-info' from 'platform=([A-Za-z]+)'))) as h (p);
$$;

-- This visitor's device now belongs to this customer.
create function core.use_device(p_customer bigint) returns void
language sql set search_path = ''
as $$
  insert into core.devices (bank_id, customer_id, user_id, platform)
  values (core.current_bank(), p_customer, core.user_id(), core.platform())
  on conflict (bank_id, customer_id, user_id) do update
    set last_seen_at = clock_timestamp(), platform = excluded.platform;
$$;

-- Closing --------------------------------------------------------------------

alter table core.journals
  drop constraint journals_kind_check,
  add constraint journals_kind_check check (kind in ('opening', 'vault_transfer', 'drawer_close',
    'cash_deposit', 'cash_withdrawal', 'transfer', 'reversal', 'account_close'));

-- Closing an account takes everything, so the minimum balance does not hold it back.
do $$
declare
  v_post text := pg_get_functiondef(
    'core.post_journal(text, text, text, core.entry[], text, text, bigint, timestamptz, bigint)'::regprocedure);
  c_minimum constant text := 'case when v_reversal then 0 else p.min_balance end';
begin
  if position(c_minimum in v_post) = 0 then
    raise exception 'post_journal is not as expected';
  end if;
  execute replace(v_post, c_minimum, $q$case when v_reversal or p_kind = 'account_close' then 0 else p.min_balance end$q$);
end;
$$;

-- Why an account cannot be closed, or null. Checked when it is asked for and
-- again when it is approved. The rest of the money goes to p_to.
create function core.check_closing(p_account bigint, p_to bigint) returns text
language sql stable set search_path = ''
as $$
  select case
    when a.id is null then 'account_not_found'
    when a.status <> 'active' then 'account_not_active'
    when b.held > 0 then 'money_on_hold'
    when t.id is null then 'last_account'
  end
  from (select 1) as one
  left join core.accounts as a on a.bank_id = core.current_bank() and a.id = p_account
  left join core.account_balances as b on b.bank_id = a.bank_id and b.account_id = a.id
  left join core.accounts as t on t.bank_id = a.bank_id and t.id = p_to and t.id <> a.id
    and t.customer_id = a.customer_id and t.status = 'active';
$$;

create function core.request_closing(p_key text, p_account bigint, p_reason text, p_actor text) returns jsonb
language plpgsql set search_path = ''
as $$
declare
  v_bank uuid := core.current_bank();
  v_saved jsonb := core.claim(p_key, 'request_closing',
    jsonb_build_object('account', p_account, 'reason', p_reason), p_actor);
  v_customer bigint;
  v_to bigint;
  v_ledger bigint;
  v_code text;
begin
  if v_saved is not null then
    return v_saved;
  end if;
  select customer_id into v_customer from core.accounts where bank_id = v_bank and id = p_account;
  perform 1 from core.customers where bank_id = v_bank and id = v_customer for no key update;
  -- The customer's oldest other account.
  select min(id) into v_to from core.accounts
  where bank_id = v_bank and customer_id = v_customer and id <> p_account and status = 'active';
  select ledger into v_ledger from core.account_balances where bank_id = v_bank and account_id = p_account for update;
  v_code := case
    when coalesce(p_reason, '') = '' then 'reason_required'
    when exists (select 1 from core.approval_requests where bank_id = v_bank and account_id = p_account
      and kind in ('unfreeze', 'close_account') and status = 'pending') then 'already_requested'
    else core.check_closing(p_account, v_to)
  end;
  return core.finish(p_key, case when v_code is not null then jsonb_build_object('code', v_code)
    else core.new_request('close_account', v_ledger, p_actor, null, p_account,
      p_data => jsonb_build_object('reason', p_reason, 'to', v_to)) end);
end;
$$;

-- What an approval does. The caller claimed the key.
create function core.close_account(p_key text, q core.approval_requests, p_approver text, p_at timestamptz)
returns core.posting
language plpgsql set search_path = ''
as $$
declare
  v_to bigint := (q.data ->> 'to')::bigint;
  v_ledger bigint;
  v_result core.posting;
begin
  perform 1 from core.customers where bank_id = q.bank_id and id = (
    select customer_id from core.accounts where bank_id = q.bank_id and id = q.account_id) for no key update;
  perform 1 from core.account_balances where bank_id = q.bank_id and account_id in (q.account_id, v_to)
  order by account_id for update;
  v_result.code := coalesce(core.check_closing(q.account_id, v_to), 'ok');
  if v_result.code <> 'ok' then
    return v_result;
  end if;
  select ledger into v_ledger from core.account_balances where bank_id = q.bank_id and account_id = q.account_id;
  if v_ledger > 0 then
    v_result := core.post_journal(p_key, 'account_close', 'CLO', array[
      (null, q.account_id, 'debit', v_ledger), (null, v_to, 'credit', v_ledger)]::core.entry[],
      q.requested_by, p_approver, p_posted_at => p_at);
  end if;
  if v_result.code = 'ok' then
    v_result.code := core.set_account_status(q.account_id, 'closed', q.data ->> 'reason', p_approver, p_at);
    perform core.signal_account(v_to);
  end if;
  return v_result;
end;
$$;

grant execute on function core.set_pin(bigint, text), core.platform(), core.use_device(bigint),
  core.check_closing(bigint, bigint), core.request_closing(text, bigint, text, text),
  core.close_account(text, core.approval_requests, text, timestamptz) to bank_api;

-- What the phone app calls ---------------------------------------------------

create function api.change_pin(p_old text, p_new text) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
  v_check jsonb;
begin
  if v_customer is null then
    return core.no_customer();
  elsif coalesce(p_new, '') !~ '^[0-9]{6}$' then
    return '{"code": "invalid_pin"}';
  end if;
  v_check := core.verify_pin(v_customer, p_old);
  if v_check ->> 'code' <> 'ok' then
    return v_check;
  elsif p_old = p_new then
    return '{"code": "same_pin"}';
  end if;
  perform core.set_pin(v_customer, p_new);
  perform core.audit('customer:' || v_customer, 'pin.changed', 'customer:' || v_customer);
  return '{"code": "ok"}';
end;
$$;

create function api.devices() returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
  v_new interval;
begin
  if v_customer is null then
    return core.no_customer();
  end if;
  perform core.use_device(v_customer);
  v_new := make_interval(mins => core.setting('fraud_new_minutes')::int);
  return jsonb_build_object('code', 'ok', 'items', (
    select jsonb_agg(jsonb_build_object('id', id, 'platform', platform, 'addedAt', added_at, 'lastSeenAt', last_seen_at,
      'isNew', coalesce(new_since > now() - v_new, false), 'current', user_id = core.user_id())
      order by user_id = core.user_id() desc, last_seen_at desc)
    from core.devices where bank_id = core.current_bank() and customer_id = v_customer));
end;
$$;

-- Signs another device out. It asks who the visitor wants to be again.
create function api.remove_device(p_id bigint) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
  v_user uuid;
begin
  if v_customer is null then
    return core.no_customer();
  end if;
  delete from core.devices where bank_id = core.current_bank() and customer_id = v_customer
    and id = p_id and user_id <> core.user_id()
  returning user_id into v_user;
  if v_user is null then
    return '{"code": "not_found"}';
  end if;
  update core.sessions set customer_id = null
  where bank_id = core.current_bank() and user_id = v_user and customer_id = v_customer;
  perform core.audit('customer:' || v_customer, 'device.removed', 'customer:' || v_customer);
  perform core.signal(v_customer, null, 'device');
  return '{"code": "ok"}';
end;
$$;

-- Lets a visitor see what the bank does about a device it does not know yet.
create function api.simulate_new_device() returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
begin
  if v_customer is null then
    return core.no_customer();
  end if;
  perform core.use_device(v_customer);
  update core.devices set new_since = clock_timestamp()
  where bank_id = core.current_bank() and customer_id = v_customer and user_id = core.user_id();
  perform core.audit('customer:' || v_customer, 'device.added', 'customer:' || v_customer);
  return '{"code": "ok"}';
end;
$$;

-- As before, and the device is remembered.
create or replace function api.choose_person(p_kind text, p_id bigint) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_session core.sessions := core.enter();
begin
  if v_session.user_id is null then
    return jsonb_build_object('code', 'no_sandbox');
  end if;
  if not coalesce(case p_kind
    when 'customer' then exists (select 1 from core.customers where bank_id = v_session.bank_id and id = p_id and playable)
    when 'staff' then exists (select 1 from core.staff where bank_id = v_session.bank_id and id = p_id)
  end, false) then
    return jsonb_build_object('code', 'person_not_found');
  end if;
  update core.sessions
  set customer_id = case p_kind when 'customer' then p_id end,
      staff_id = case p_kind when 'staff' then p_id end
  where user_id = v_session.user_id;
  if p_kind = 'customer' then
    perform core.use_device(p_id);
  end if;
  perform core.audit(core.actor(v_session), 'session.person', p_kind || ':' || p_id);
  return jsonb_build_object('code', 'ok');
end;
$$;

create or replace function api.open_own_account(p_seed int) returns jsonb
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
    perform core.use_device((v_result ->> 'customerId')::bigint);
  end if;
  return v_result;
end;
$$;

-- What customer service calls ------------------------------------------------

-- For a forgotten PIN. Back to the demo PIN, and it counts as a new one.
create function api.reset_pin(p_customer bigint) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('customer_service');
begin
  if v_staff.id is null then
    return core.no_staff();
  elsif not exists (select 1 from core.customers where bank_id = v_staff.bank_id and id = p_customer) then
    return '{"code": "not_found"}';
  end if;
  perform core.set_pin(p_customer, '123456');
  perform core.audit('staff:' || v_staff.id, 'pin.reset', 'customer:' || p_customer);
  perform core.signal(p_customer, null, 'pin');
  return '{"code": "ok"}';
end;
$$;

create function api.request_closing(p_key uuid, p_account bigint, p_reason text) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('customer_service');
begin
  if v_staff.id is null then
    return core.no_staff();
  elsif p_key is null then
    return '{"code": "invalid_key"}';
  end if;
  return core.request_closing(core.staff_key(v_staff.id, p_key), p_account,
    left(trim(coalesce(p_reason, '')), 200), 'staff:' || v_staff.id);
end;
$$;
