-- Copying a bank takes a second or two, and visitors who start together waited
-- for each other. Now only the count of places is taken one at a time.
create or replace function core.new_sandbox() returns jsonb
language plpgsql set search_path = ''
as $$
declare
  c_max constant int := 20;
  v_template uuid;
  v_bank uuid;
  v_full jsonb;
begin
  select id into v_template from core.banks where kind = 'template';
  if v_template is null then
    return jsonb_build_object('code', 'no_template');
  end if;
  v_full := core.no_place(c_max);
  if v_full is not null then
    return v_full;
  end if;
  v_bank := core.copy_bank(v_template, now() + interval '24 hours');
  -- Held until commit, so the others are counted once they are really there.
  perform pg_advisory_xact_lock(hashtext('core.new_sandbox'));
  v_full := core.no_place(c_max, v_bank);
  if v_full is not null then
    perform core.delete_bank(v_bank);
    return v_full;
  end if;
  perform core.refresh_statistics();
  return jsonb_build_object('code', 'ok', 'bank', v_bank);
end;
$$;

-- When all places are taken: the answer that says when one is free.
create function core.no_place(p_max int, p_mine uuid default null) returns jsonb
language sql volatile set search_path = ''
as $$
  select case when count(*) >= p_max then jsonb_build_object('code', 'full', 'freeAt', min(expires_at)) end
  from core.banks where kind = 'sandbox' and expires_at > now() and id is distinct from p_mine;
$$;
grant execute on function core.no_place(int, uuid) to bank_admin;

create or replace function api.start_sandbox() returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_new jsonb;
begin
  if core.user_id() is null then
    raise exception 'not signed in' using errcode = 'insufficient_privilege';
  end if;
  -- Two taps by one visitor make one sandbox.
  perform pg_advisory_xact_lock(hashtextextended('sandbox:' || core.user_id(), 0));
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

create or replace function api.reset_sandbox() returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_old uuid;
  v_new jsonb;
begin
  select s.bank_id into v_old from core.sessions as s join core.banks as b on b.id = s.bank_id
  where s.user_id = core.user_id() and b.expires_at > now();
  if v_old is null then
    return jsonb_build_object('code', 'no_sandbox');
  end if;
  -- The old one makes room for the new one.
  update core.banks set expires_at = now() where id = v_old;
  if not found then
    -- Another device started over at the same moment and took this one along.
    return jsonb_build_object('code', 'ok');
  end if;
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
