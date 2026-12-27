-- The app learns its live channel together with its state. When the sandbox is
-- replaced, the channel changes, and the app notices on its next refresh.
create or replace function api.session_state() returns jsonb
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
      'channel', core.customer_channel(b.id, v_session.customer_id),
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

create or replace function api.home() returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
  v_accounts jsonb;
begin
  if v_customer is null then
    return core.no_customer();
  end if;
  v_accounts := core.accounts_of(v_customer);
  return jsonb_build_object(
    'code', 'ok',
    'at', now(),
    'channel', core.customer_channel(core.current_bank(), v_customer),
    'name', (select full_name from core.customers where bank_id = core.current_bank() and id = v_customer),
    'available', (select coalesce(sum((a ->> 'available')::bigint), 0) from jsonb_array_elements(v_accounts) as a),
    'accounts', v_accounts,
    'recent', (select coalesce(jsonb_agg(core.activity_json(a::core.activity) order by a.at desc, a.id desc), '[]')
      from (select * from core.customer_activity(v_customer) order by at desc, id desc limit 5) as a),
    'unread', (select count(*) from core.notifications
      where bank_id = core.current_bank() and customer_id = v_customer and read_at is null));
end;
$$;
