-- The planner knows nothing about a bank that was just copied. It assumes the
-- bank is almost empty and picks plans that take seconds. Refreshing the
-- statistics is part of making a sandbox, so its first screen is fast.
create function core.refresh_statistics() returns void
language plpgsql security definer set search_path = ''
as $$
begin
  analyze core.customers, core.accounts, core.account_balances, core.journals,
    core.journal_lines, core.transfers, core.notifications;
end;
$$;
grant execute on function core.refresh_statistics() to bank_admin;

create or replace function core.new_sandbox() returns jsonb
language plpgsql set search_path = ''
as $$
declare
  c_max constant int := 20;
  v_template uuid;
  v_bank uuid;
begin
  select id into v_template from core.banks where kind = 'template';
  if v_template is null then
    return jsonb_build_object('code', 'no_template');
  end if;
  if (select count(*) from core.banks where kind = 'sandbox' and expires_at > now()) >= c_max then
    return jsonb_build_object('code', 'full', 'freeAt',
      (select min(expires_at) from core.banks where kind = 'sandbox' and expires_at > now()));
  end if;
  v_bank := core.copy_bank(v_template, now() + interval '24 hours');
  perform core.refresh_statistics();
  return jsonb_build_object('code', 'ok', 'bank', v_bank);
end;
$$;
