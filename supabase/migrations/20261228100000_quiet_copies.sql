-- Copying a bank fills the same tables, but nothing happens in it.

create or replace function core.audit_request() returns trigger
language plpgsql set search_path = ''
as $$
declare
  v_after jsonb := jsonb_strip_nulls(jsonb_build_object('kind', new.kind, 'amount', new.amount,
    'reason', case when tg_op = 'UPDATE' then new.reason end));
begin
  -- A bank that is being copied brings its own log.
  if new.bank_id is distinct from core.current_bank() then
    return null;
  end if;
  if tg_op = 'INSERT' then
    perform core.audit(new.requested_by, 'request.created', 'request:' || new.id, null, v_after, new.requested_at);
  else
    perform core.audit(coalesce(new.decided_by, 'system'), 'request.' || new.status, 'request:' || new.id,
      null, v_after, new.decided_at);
  end if;
  return null;
end;
$$;

create or replace function core.audit_journal() returns trigger
language plpgsql set search_path = ''
as $$
begin
  -- A bank that is being copied brings its own log.
  if new.bank_id is distinct from core.current_bank() then
    return null;
  end if;
  perform core.audit(new.created_by, 'journal.posted', 'journal:' || new.id, null,
    jsonb_build_object('kind', new.kind, 'amount', new.total), new.posted_at);
  return null;
end;
$$;

create or replace function core.tell_fraud() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_case bigint := case tg_table_name when 'fraud_cases' then (to_jsonb(new) ->> 'id')::bigint
    else (to_jsonb(new) ->> 'case_id')::bigint end;
begin
  -- A bank that is being copied brings its own log.
  if new.bank_id is distinct from core.current_bank() then
    return null;
  end if;
  if exists (select 1 from core.banks where id = new.bank_id and kind = 'sandbox') then
    perform realtime.send(jsonb_build_object('caseId', v_case), 'case', core.role_channel(new.bank_id, role), true)
    from unnest(array['fraud_officer', 'supervisor', 'auditor']) as role;
  end if;
  return null;
end;
$$;
