-- What the Operations page and customer service can call.

create function core.closing_json(p_can_act boolean) returns jsonb
language sql stable set search_path = ''
as $$
  select jsonb_build_object('code', 'ok', 'at', now(), 'canAct', p_can_act, 'date', b.business_date, 'status', b.day_status,
    'monthEnd', (date_trunc('month', b.business_date) + interval '1 month - 1 day')::date,
    -- Who still has a drawer open. The day cannot close before they do.
    'tellers', (select coalesce(jsonb_agg(s.full_name order by s.id), '[]') from core.cash_drawers as d
      join core.staff as s on s.bank_id = d.bank_id and s.id = d.staff_id
      where d.bank_id = b.id and d.status <> 'closed'),
    'waiting', (select count(*) from core.approval_requests where bank_id = b.id and status = 'pending'),
    'run', (
      select jsonb_build_object('date', r.business_date, 'until', r.until, 'status', r.status,
        'by', core.person_json(r.started_by), 'startedAt', r.started_at, 'finishedAt', r.finished_at,
        'steps', (select coalesce(jsonb_object_agg(e.step, jsonb_build_object('status', e.status, 'result', e.result, 'at', e.at)), '{}')
          from core.eod_steps as e where e.bank_id = b.id and e.business_date = r.business_date))
      from core.eod_runs as r where r.bank_id = b.id
        -- The latest day that was closed here, not one from the demo's history.
        and exists (select 1 from core.eod_steps as e where e.bank_id = b.id and e.business_date = r.business_date
          union all select 1 where r.status <> 'done')
      order by r.business_date desc limit 1),
    'months', (
      select coalesce(jsonb_agg(m.result || jsonb_build_object('date', m.business_date) order by m.business_date desc), '[]')
      from (select business_date, result from core.eod_steps where bank_id = b.id and step = 'month_end'
        and status = 'done' and not result ? 'skipped' order by business_date desc limit 12) as m))
  from core.banks as b where b.id = core.current_bank();
$$;

create function api.day_closing() returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('operations', 'auditor');
begin
  return case when v_staff.id is null then core.no_staff() else core.closing_json(v_staff.role = 'operations') end;
end;
$$;

create function api.close_day(p_to_month_end boolean) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('operations');
  v_result jsonb;
begin
  if v_staff.id is null then
    return core.no_staff();
  end if;
  v_result := core.start_closing('staff:' || v_staff.id, (
    select case when p_to_month_end then (date_trunc('month', business_date) + interval '1 month - 1 day')::date
      else business_date end from core.banks where id = v_staff.bank_id));
  if v_result ->> 'code' <> 'ok' then
    return v_result;
  end if;
  return core.closing_json(true);
end;
$$;

-- Called again and again until the day is open. Stopping in between is safe.
create function api.continue_closing() returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('operations');
  v_from date;
begin
  if v_staff.id is null then
    return core.no_staff();
  end if;
  select business_date into v_from from core.banks where id = v_staff.bank_id;
  perform core.continue_closing(1.5);
  if (select business_date > v_from from core.banks where id = v_staff.bank_id) then
    perform core.signal(id, null, 'posted') from core.customers where bank_id = v_staff.bank_id and playable;
  end if;
  return core.closing_json(true);
end;
$$;

-- The customer came by, so the account is in use again.
create function api.wake_account(p_account bigint) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('customer_service');
begin
  if v_staff.id is null then
    return core.no_staff();
  elsif not exists (select 1 from core.accounts where bank_id = v_staff.bank_id and id = p_account and status = 'dormant') then
    return '{"code": "not_dormant"}';
  end if;
  return jsonb_build_object('code', core.set_account_status(p_account, 'active', 'customer_returned', 'staff:' || v_staff.id));
end;
$$;

grant execute on function core.closing_json(boolean) to bank_api;
grant create on schema api to bank_api;
do $$
declare
  f regprocedure;
begin
  foreach f in array array['api.day_closing()', 'api.close_day(boolean)', 'api.continue_closing()', 'api.wake_account(bigint)']::regprocedure[]
  loop
    execute format('alter function %s owner to bank_api', f);
    execute format('revoke execute on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
end;
$$;
revoke create on schema api from bank_api;
