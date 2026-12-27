-- core.settle() may wait for a transfer that is still running. Its slip must be
-- read in a later statement, because one statement only sees what was committed
-- before it started.
create or replace function api.settle_transfer(p_key uuid) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_customer bigint := core.enter_customer();
  v_result jsonb;
begin
  if v_customer is null then
    return core.no_customer();
  elsif p_key is null then
    return '{"code": "invalid_key"}';
  end if;
  v_result := core.settle('app:' || v_customer || ':' || p_key, 'customer:' || v_customer);
  return core.with_slip(v_customer, v_result);
end;
$$;
