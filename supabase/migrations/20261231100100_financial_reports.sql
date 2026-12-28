-- The balance sheet and the profit and loss of any closed day, from the totals
-- that were saved when each day closed. They are never worked out from a day
-- that can still change.

create function core.financial_reports(p_date date) returns jsonb
language sql stable set search_path = ''
as $$
  with days as (
    select min(business_date) as first, max(business_date) as last from core.eod_runs
    where bank_id = core.current_bank() and status = 'done'
  ), day as (
    select first, last, least(greatest(coalesce(p_date, last), first), last) as date from days
  ), account as (
    -- Each account in the direction it normally has: costs and assets are debits.
    select g.code, g.key, g.type,
      coalesce(sum(x.net), 0)::bigint as total,
      coalesce(sum(x.net) filter (where t.business_date = d.date), 0)::bigint as day,
      coalesce(sum(x.net) filter (where t.business_date >= date_trunc('month', d.date)), 0)::bigint as month,
      coalesce(sum(x.net) filter (where t.business_date >= date_trunc('year', d.date)), 0)::bigint as year
    from day as d
    join core.gl_accounts as g on g.bank_id = core.current_bank()
    left join core.gl_daily_totals as t on t.bank_id = g.bank_id and t.gl_code = g.code and t.business_date <= d.date
    left join lateral (select case when g.type in ('asset', 'expense') then t.debit - t.credit else t.credit - t.debit end as net) as x on true
    group by g.code, g.key, g.type
  ), profit as (
    select coalesce(sum(case type when 'income' then total else -total end), 0)::bigint as total,
      coalesce(sum(case type when 'income' then day else -day end), 0)::bigint as day,
      coalesce(sum(case type when 'income' then month else -month end), 0)::bigint as month,
      coalesce(sum(case type when 'income' then year else -year end), 0)::bigint as year
    from account where type in ('income', 'expense')
  ), side as (
    select coalesce(sum(total) filter (where type = 'asset'), 0)::bigint as assets,
      coalesce(sum(total) filter (where type = 'liability'), 0)::bigint as liabilities,
      coalesce(sum(total) filter (where type = 'equity'), 0)::bigint as equity
    from account
  )
  select case when d.date is null then '{"code": "no_closed_day"}' else jsonb_build_object('code', 'ok', 'at', now(),
    'date', d.date, 'firstDate', d.first, 'lastDate', d.last,
    'balance', jsonb_build_object(
      'accounts', (select jsonb_agg(jsonb_build_object('code', code, 'key', key, 'type', type, 'amount', total) order by code)
        from account where type in ('asset', 'liability', 'equity')),
      'assets', s.assets, 'liabilities', s.liabilities,
      -- The books are not closed at the end of a year, so the profit is shown
      -- beside the capital: what earlier years made, and this one.
      'profitBefore', p.total - p.year, 'profitYear', p.year,
      'equity', s.equity + p.total, 'liabilitiesAndEquity', s.liabilities + s.equity + p.total),
    'result', jsonb_build_object(
      'accounts', (select jsonb_agg(jsonb_build_object('code', code, 'key', key, 'type', type,
          'day', day, 'month', month, 'year', year) order by code) from account where type in ('income', 'expense')),
      'income', (select jsonb_build_object('day', coalesce(sum(day), 0)::bigint, 'month', coalesce(sum(month), 0)::bigint,
        'year', coalesce(sum(year), 0)::bigint) from account where type = 'income'),
      'expense', (select jsonb_build_object('day', coalesce(sum(day), 0)::bigint, 'month', coalesce(sum(month), 0)::bigint,
        'year', coalesce(sum(year), 0)::bigint) from account where type = 'expense'),
      'profit', jsonb_build_object('day', p.day, 'month', p.month, 'year', p.year))) end
  from day as d, side as s, profit as p;
$$;

create function api.financial_reports(p_date date default null) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_staff core.staff := core.enter_staff('finance', 'auditor');
begin
  return case when v_staff.id is null then core.no_staff() else core.financial_reports(p_date) end;
end;
$$;

grant execute on function core.financial_reports(date) to bank_api;
grant create on schema api to bank_api;
alter function api.financial_reports(date) owner to bank_api;
revoke execute on function api.financial_reports(date) from public, anon;
grant execute on function api.financial_reports(date) to authenticated;
revoke create on schema api from bank_api;
