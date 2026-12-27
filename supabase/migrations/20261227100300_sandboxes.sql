-- Demo sandboxes: each visitor gets a private copy of the template bank.

create table core.demo_codes (
  bank_id uuid not null references core.banks,
  code text not null unique check (code ~ '^[2-9A-HJ-NP-Z]{6}$'),
  expires_at timestamptz not null,
  joins int not null default 0 check (joins between 0 and 3),
  primary key (bank_id)
);
select core.protect_table('core.demo_codes');
grant update on core.demo_codes to bank_admin;

-- Wrong codes per visitor. Not tied to a bank: the visitor has none yet.
create table core.code_attempts (
  user_id uuid primary key references auth.users on delete cascade,
  wrong int not null default 0,
  since timestamptz not null default now()
);
alter table core.code_attempts enable row level security;
alter table core.code_attempts force row level security;
create policy every_visitor on core.code_attempts to bank_admin using (true) with check (true);
grant select, insert, update on core.code_attempts to bank_admin;

-- Copies a bank and moves its dates so the last day is today. IDs stay the same,
-- because every key includes the bank. The deferred balance checks still run.
create function core.copy_bank(p_source uuid, p_expires_at timestamptz) returns uuid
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
      least(resolved_at + make_interval(days => v_shift), now())
    from core.holds where bank_id = p_source;

  -- Today's entries must not lie in the future, whatever time the visitor
  -- arrives, so they are spaced backwards from now.
  insert into core.journals (bank_id, id, business_date, posted_at, kind, reference, total, line_count,
    reversal_of, request_key, created_by, approved_by)
  select v_new, j.id, j.business_date + v_shift,
    case when j.business_date = v_last
      then now() - make_interval(mins => 9 * (row_number() over (partition by j.business_date order by j.id desc))::int)
      else j.posted_at + make_interval(days => v_shift) end,
    j.kind,
    split_part(j.reference, '-', 1) || '-' || to_char(j.business_date + v_shift, 'YYYYMMDD')
      || '-' || split_part(j.reference, '-', 3),
    j.total, j.line_count, j.reversal_of, j.request_key, j.created_by, j.approved_by
  from core.journals as j where j.bank_id = p_source;
  insert into core.journal_lines (bank_id, id, journal_id, gl_code, account_id, side, amount, business_date)
    select v_new, id, journal_id, gl_code, account_id, side, amount, business_date + v_shift
    from core.journal_lines where bank_id = p_source;
  insert into core.transfers (bank_id, id, kind, status, from_account_id, to_account_id, amount, fee,
    note, journal_id, hold_id, reason, request_key, created_by, business_date, created_at)
  select v_new, t.id, t.kind, t.status, t.from_account_id, t.to_account_id, t.amount, t.fee, t.note,
    t.journal_id, t.hold_id, t.reason, t.request_key, t.created_by, t.business_date + v_shift,
    coalesce(j.posted_at, least(t.created_at + make_interval(days => v_shift), now()))
  from core.transfers as t
  left join core.journals as j on j.bank_id = v_new and j.id = t.journal_id
  where t.bank_id = p_source;
  insert into core.audit_logs (bank_id, id, at, actor, action, target, before, after)
    select v_new, id, least(at + make_interval(days => v_shift), now()), actor, action, target, before, after
    from core.audit_logs where bank_id = p_source;
  return v_new;
end;
$$;

-- Removes a whole bank. The only way posted journals ever disappear.
create function core.delete_bank(p_bank uuid) returns void
language plpgsql security definer set search_path = ''
as $$
begin
  delete from core.demo_codes where bank_id = p_bank;
  delete from core.sessions where bank_id = p_bank;
  delete from core.audit_logs where bank_id = p_bank;
  delete from core.transfers where bank_id = p_bank;
  delete from core.holds where bank_id = p_bank;
  delete from core.journal_lines where bank_id = p_bank;
  delete from core.journals where bank_id = p_bank;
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

-- Joins the caller's session to their bank for the rest of the transaction.
-- Returns null when they have no sandbox, or it has expired.
create function core.enter() returns core.sessions
language plpgsql set search_path = ''
as $$
declare
  v_session core.sessions;
begin
  if core.user_id() is null then
    raise exception 'not signed in' using errcode = 'insufficient_privilege';
  end if;
  select * into v_session from core.sessions where user_id = core.user_id();
  perform set_config('app.bank_id', coalesce(v_session.bank_id::text, ''), true);
  if not exists (select 1 from core.banks where id = v_session.bank_id and expires_at > now()) then
    perform set_config('app.bank_id', '', true);
    return null;
  end if;
  return v_session;
end;
$$;

create function core.actor(p_session core.sessions) returns text
language sql immutable set search_path = ''
as $$
  select coalesce('customer:' || p_session.customer_id, 'staff:' || p_session.staff_id, 'system');
$$;

-- What a screen needs to know about the visitor's sandbox.
create function api.session_state() returns jsonb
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

create function api.choose_person(p_kind text, p_id bigint) returns jsonb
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
  perform core.audit(core.actor(v_session), 'session.person', p_kind || ':' || p_id);
  return jsonb_build_object('code', 'ok');
end;
$$;

-- One lock for everything that creates a bank, so the limit of 20 holds.
create function core.new_sandbox() returns jsonb
language plpgsql set search_path = ''
as $$
declare
  c_max constant int := 20;
  v_template uuid;
begin
  select id into v_template from core.banks where kind = 'template';
  if v_template is null then
    return jsonb_build_object('code', 'no_template');
  end if;
  if (select count(*) from core.banks where kind = 'sandbox' and expires_at > now()) >= c_max then
    return jsonb_build_object('code', 'full', 'freeAt',
      (select min(expires_at) from core.banks where kind = 'sandbox' and expires_at > now()));
  end if;
  return jsonb_build_object('code', 'ok', 'bank', core.copy_bank(v_template, now() + interval '24 hours'));
end;
$$;

create function api.start_sandbox() returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_new jsonb;
begin
  if core.user_id() is null then
    raise exception 'not signed in' using errcode = 'insufficient_privilege';
  end if;
  perform pg_advisory_xact_lock(hashtext('core.new_sandbox'));
  if exists (select 1 from core.sessions as s join core.banks as b on b.id = s.bank_id
             where s.user_id = core.user_id() and b.expires_at > now()) then
    return jsonb_build_object('code', 'ok');
  end if;
  v_new := core.new_sandbox();
  if v_new ->> 'code' = 'ok' then
    insert into core.sessions (user_id, bank_id) values (core.user_id(), (v_new ->> 'bank')::uuid)
    on conflict (user_id) do update
      set bank_id = excluded.bank_id, customer_id = null, staff_id = null, joined_at = now();
  end if;
  return v_new - 'bank';
end;
$$;

-- A fresh copy. Every device in the old sandbox moves along and keeps its person.
create function api.reset_sandbox() returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_old uuid;
  v_new jsonb;
begin
  perform pg_advisory_xact_lock(hashtext('core.new_sandbox'));
  select s.bank_id into v_old from core.sessions as s join core.banks as b on b.id = s.bank_id
  where s.user_id = core.user_id() and b.expires_at > now();
  if v_old is null then
    return jsonb_build_object('code', 'no_sandbox');
  end if;
  -- The old one makes room for the new one.
  update core.banks set expires_at = now() where id = v_old;
  v_new := core.new_sandbox();
  if v_new ->> 'code' <> 'ok' then
    raise exception 'reset failed: %', v_new ->> 'code';
  end if;
  update core.sessions as s
  set bank_id = (v_new ->> 'bank')::uuid,
      customer_id = (select c.id from core.customers as c where c.bank_id = (v_new ->> 'bank')::uuid and c.id = s.customer_id),
      staff_id = (select f.id from core.staff as f where f.bank_id = (v_new ->> 'bank')::uuid and f.id = s.staff_id)
  where s.bank_id = v_old;
  perform core.delete_bank(v_old);
  return jsonb_build_object('code', 'ok');
end;
$$;

-- A new code replaces the last one. Letters and digits that look alike are left out.
create function api.create_demo_code() returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  c_letters constant text := '23456789ABCDEFGHJKLMNPQRSTUVWXYZ';
  v_bank uuid;
  v_code text;
  v_expires timestamptz := now() + interval '15 minutes';
begin
  select s.bank_id into v_bank from core.sessions as s join core.banks as b on b.id = s.bank_id
  where s.user_id = core.user_id() and b.expires_at > now();
  if v_bank is null then
    return jsonb_build_object('code', 'no_sandbox');
  end if;
  loop
    -- 32 letters, so every byte maps to one without bias.
    select string_agg(substr(c_letters, get_byte(b, i) % 32 + 1, 1), '')
    into v_code from (select extensions.gen_random_bytes(6) as b) as r, generate_series(0, 5) as i;
    exit when not exists (select 1 from core.demo_codes where code = v_code);
  end loop;
  insert into core.demo_codes (bank_id, code, expires_at) values (v_bank, v_code, v_expires)
  on conflict (bank_id) do update set code = excluded.code, expires_at = excluded.expires_at, joins = 0;
  return jsonb_build_object('code', 'ok', 'demoCode', v_code, 'expiresAt', v_expires);
end;
$$;

-- Refusals are returned, never raised: an exception would undo the attempt counter.
create function api.join_sandbox(p_demo_code text) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  c_max_wrong constant int := 5;
  v_user uuid := core.user_id();
  v_attempts core.code_attempts;
  v_code core.demo_codes;
begin
  if v_user is null then
    raise exception 'not signed in' using errcode = 'insufficient_privilege';
  end if;
  -- Locks this visitor's row, so parallel guesses are counted one by one.
  insert into core.code_attempts (user_id) values (v_user)
  on conflict (user_id) do update set
    wrong = case when code_attempts.since < now() - interval '15 minutes' then 0 else code_attempts.wrong end,
    since = case when code_attempts.since < now() - interval '15 minutes' then now() else code_attempts.since end
  returning * into v_attempts;
  if v_attempts.wrong >= c_max_wrong then
    return jsonb_build_object('code', 'too_many_attempts', 'retryAt', v_attempts.since + interval '15 minutes');
  end if;

  select c.* into v_code from core.demo_codes as c
  join core.banks as b on b.id = c.bank_id and b.expires_at > now()
  where c.code = upper(trim(p_demo_code)) and c.expires_at > now()
  for update of c;
  if not found then
    update core.code_attempts set wrong = wrong + 1 where user_id = v_user;
    return jsonb_build_object('code', 'code_not_found');
  end if;
  if exists (select 1 from core.sessions where user_id = v_user and bank_id = v_code.bank_id) then
    return jsonb_build_object('code', 'ok');
  end if;
  if v_code.joins >= 3 then
    return jsonb_build_object('code', 'code_used_up');
  end if;
  update core.demo_codes set joins = joins + 1 where bank_id = v_code.bank_id;
  insert into core.sessions (user_id, bank_id) values (v_user, v_code.bank_id)
  on conflict (user_id) do update
    set bank_id = excluded.bank_id, customer_id = null, staff_id = null, joined_at = now();
  return jsonb_build_object('code', 'ok');
end;
$$;

-- Every ten minutes: expired sandboxes, then visitors who no longer have one.
create function core.clean_up() returns int
language plpgsql set search_path = ''
as $$
declare
  v_bank uuid;
  v_count int := 0;
begin
  for v_bank in select id from core.banks where kind = 'sandbox' and expires_at <= now() loop
    perform core.delete_bank(v_bank);
    v_count := v_count + 1;
  end loop;
  delete from auth.users as u
  where u.is_anonymous and u.created_at < now() - interval '2 days'
    and not exists (select 1 from core.sessions as s where s.user_id = u.id);
  return v_count;
end;
$$;

create index on core.sessions (bank_id, customer_id);
create index on core.sessions (bank_id, staff_id);

-- Give each function to the role whose rights it needs. A new owner must be able
-- to create in the schema at that moment, but not afterwards.
grant usage on schema api to bank_api, bank_admin;
grant usage on schema extensions to bank_admin;
grant create on schema api to bank_api, bank_admin;
grant create on schema core to bank_cleaner;
alter function api.session_state() owner to bank_api;
alter function api.choose_person(text, bigint) owner to bank_api;
alter function api.start_sandbox() owner to bank_admin;
alter function api.reset_sandbox() owner to bank_admin;
alter function api.create_demo_code() owner to bank_admin;
alter function api.join_sandbox(text) owner to bank_admin;
alter function core.delete_bank(uuid) owner to bank_cleaner;
revoke create on schema api from bank_api, bank_admin;
revoke create on schema core from bank_cleaner;

grant execute on function core.enter(), core.actor(core.sessions) to bank_api;
grant execute on function core.new_sandbox(), core.copy_bank(uuid, timestamptz), core.delete_bank(uuid) to bank_admin;

revoke execute on all functions in schema api from public, anon;
grant execute on function api.session_state(), api.choose_person(text, bigint), api.start_sandbox(),
  api.reset_sandbox(), api.create_demo_code(), api.join_sandbox(text) to authenticated;

create extension if not exists pg_cron;
select cron.schedule('clean-up-sandboxes', '*/10 * * * *', 'select core.clean_up()');
