-- Counts an amount in notes, largest first. Only for building the template.
create function pg_temp.notes(p_amount bigint) returns jsonb language plpgsql as $$
declare
  v_note bigint;
  v_left bigint := p_amount;
  v_notes jsonb := '{}';
begin
  foreach v_note in array array[100000, 50000, 20000, 10000, 5000, 2000, 1000, 500, 200, 100] loop
    if v_left >= v_note then
      v_notes := v_notes || jsonb_build_object(v_note::text, v_left / v_note);
      v_left := v_left % v_note;
    end if;
  end loop;
  return v_notes;
end;
$$;

-- An account number: nine digits and their check digit.
create function pg_temp.numbered(p_digits text) returns text language sql as $$
  select p_digits || core.luhn_digit(p_digits);
$$;
grant execute on function pg_temp.numbered(text) to bank_api;

-- Builds the template bank that every sandbox is copied from: 30 customers and
-- 90 days of activity. Every rupiah moves through core.post_journal, as the
-- restricted role the apps use. The seed is fixed, so each build is the same.

do $$
declare
  c_days constant int := 90;
  c_zone constant text := 'Asia/Jakarta';
  c_names constant text[] := array[
    'Budi Santoso', 'Sari Wijaya', 'Agus Pranoto', 'Dewi Lestariningsih', 'Eko Nurcahyo',
    'Fitri Handayani', 'Galih Prakoso', 'Hana Maharani', 'Indra Kusnadi', 'Joko Purwadi',
    'Kartika Ramadhani', 'Lukman Hidayat', 'Maya Anggraini', 'Nanda Firmansyah', 'Oki Setiabudi',
    'Putri Melati', 'Raden Ayu Kusumaningtyas Wulandari', 'Rizky Maulana', 'Siti Nurhaliyah', 'Taufan Wibisono',
    'Umi Kalsumawati', 'Vina Oktaviani', 'Wahyu Nugraheni', 'Yanti Suryaningsih', 'Yusuf Ramdani',
    'Zahra Khairunnisa', 'Bambang Sutrisna', 'Citra Purnamasari', 'Dimas Aryaputra', 'Endang Sulastri'];
  c_near_limit constant int := 5;   -- has sent Rp96 million of Rp100 million today
  c_frozen constant int := 9;
  c_shortage constant int := 61;   -- the day a drawer was Rp20.000 short
  c_waiting constant int := 14;     -- waits for a supervisor to approve Rp40 million
  c_stuck constant int := 17;       -- the other bank never answered; the next one waits for a batch
  v_bank uuid;
  v_first date := (now() at time zone c_zone)::date - (c_days - 1);
  v_day date;
  v_at timestamptz;
  v_customer bigint;
  v_account bigint;
  v_accounts bigint[] := '{}';
  v_numbers text[] := '{}';
  v_main bigint[] := '{}';
  v_teller bigint;
  v_supervisor bigint;
  v_fraud text;
  v_officer bigint;
  v_late bigint;    -- pays a loan from an account that is almost empty
  v_cash bigint;
  v_notes jsonb;
  v_n int := 0;
  v_ops int;
  v_pick float;
  v_from int;
  v_to int;
  v_amount bigint;
  v_actor text;
  v_operations text;
  v_sent bigint;
  v_offset int := 0;
  v_diff bigint;
  v_result jsonb;
begin
  perform setseed(0.42);
  v_bank := core.new_bank('draft', v_first);
  perform set_config('app.bank_id', v_bank::text, true);

  insert into core.staff (bank_id, full_name, role) values
    (v_bank, 'Ratna Kusumadewi', 'customer_service'), (v_bank, 'Bayu Adiputra', 'teller'),
    (v_bank, 'Lina Hartati', 'supervisor'), (v_bank, 'Surya Darmawangsa', 'fraud_officer'),
    (v_bank, 'Mega Puspitasari', 'loan_officer'), (v_bank, 'Hendra Wijanarko', 'finance'),
    (v_bank, 'Tika Rahmawati', 'operations'), (v_bank, 'Arif Budiharjo', 'auditor');
  select id into v_teller from core.staff where bank_id = v_bank and role = 'teller';
  select id into v_supervisor from core.staff where bank_id = v_bank and role = 'supervisor';
  select 'staff:' || id into v_operations from core.staff where bank_id = v_bank and role = 'operations';
  select id into v_officer from core.staff where bank_id = v_bank and role = 'loan_officer';
  select 'staff:' || id into v_fraud from core.staff where bank_id = v_bank and role = 'fraud_officer';

  for i in 1 .. cardinality(c_names) loop
    insert into core.customers (bank_id, cif, full_name, national_id, birth_date, playable)
    values (v_bank, 'CIF' || lpad(i::text, 6, '0'), c_names[i],
      '00' || lpad(floor(random() * 1e14)::bigint::text, 14, '0'),
      date '1960-01-01' + floor(random() * 15000)::int, i <= 2)
    returning id into v_customer;

    set local role bank_api;
    v_account := core.open_account(v_customer, 'savings');
    v_main := v_main || v_account;
    v_accounts := v_accounts || v_account;
    if i > 2 and i % 4 = 0 then
      v_accounts := v_accounts || core.open_account(v_customer, 'current');
    end if;
    reset role;
  end loop;
  set local role bank_api;
  perform core.add_companies();
  reset role;
  -- Takes no part in the everyday activity below, so nothing refills the account.
  insert into core.customers (bank_id, cif, full_name, national_id, birth_date)
  values (v_bank, 'CIF000099', 'Slamet Riyanto', '0012840517003144', date '1984-05-17')
  returning id into v_customer;
  set local role bank_api;
  v_late := core.open_account(v_customer, 'savings');
  reset role;
  select array_agg(a.number order by x.position) into v_numbers
  from unnest(v_accounts) with ordinality as x (id, position)
  join core.accounts as a on a.bank_id = v_bank and a.id = x.id;

  -- Opening day: capital, cash for the counter, and everyone's first deposit.
  v_at := (v_first + time '07:30') at time zone c_zone;
  set local role bank_api;
  v_result := core.post_request('template:capital', 'opening', 'OPN', array[
    ('1110', null, 'debit', 20000000000), ('1010', null, 'debit', 5000000000),
    ('3010', null, 'credit', 25000000000)]::core.entry[], 'system', v_at);
  assert v_result ->> 'code' = 'ok', v_result::text;
  v_result := core.request_vault_transfer('template:drawer:0', 'open', 500000000, v_teller, v_at + interval '10 minutes');
  v_result := core.decide_request((v_result ->> 'requestId')::bigint, true, null, v_supervisor, v_at + interval '12 minutes');
  assert v_result ->> 'status' = 'approved', v_result::text;
  for i in 1 .. cardinality(v_accounts) loop
    v_amount := case v_accounts[i]
      when v_main[1] then 108000000 when v_main[2] then 24500000 when v_main[c_near_limit] then 148000000
      when v_main[c_waiting] then 85000000
      else (30 + floor(random() * 300)::bigint) * 100000 end;
    v_result := core.counter_cash('template:first-deposit:' || i, 'cash_deposit', v_accounts[i], v_amount,
      v_teller, v_at + make_interval(mins => 30 + i * 5));
    if v_result ->> 'code' = 'held' then
      v_result := core.decide_request((v_result ->> 'requestId')::bigint, true, null, v_supervisor,
        v_at + make_interval(mins => 32 + i * 5));
    end if;
    assert v_result ->> 'code' = 'ok', v_result::text;
  end loop;
  reset role;

  for d in 1 .. c_days - 1 loop
    -- Yesterday's drawer closes, today's opens. The last one stays open.
    v_at := (v_first + d - 1 + time '17:30') at time zone c_zone;
    select core.drawer_cash(id) into v_cash from core.cash_drawers where bank_id = v_bank and status = 'open';
    v_notes := pg_temp.notes(case when d = c_shortage then v_cash - 20000 else v_cash end);
    set local role bank_api;
    if d = c_shortage then
      v_result := core.close_drawer('template:close:' || d, v_notes, v_teller, v_at);
      v_result := core.decide_request((v_result ->> 'requestId')::bigint, true, null, v_supervisor, v_at + interval '9 minutes');
    else
      v_result := core.close_drawer('template:close:' || d, v_notes, v_teller, v_at);
    end if;
    assert v_result ->> 'code' = 'ok', v_result::text;
    -- The day closes as it does for a visitor: interest, month end, and all checks.
    v_result := core.start_closing(v_operations, v_first + d - 1, v_at + interval '15 minutes');
    assert v_result ->> 'code' = 'ok', v_result::text;
    perform core.continue_closing(60, v_at + interval '20 minutes');
    reset role;

    v_day := v_first + d;
    assert (select business_date = v_day and day_status = 'open' from core.banks where id = v_bank), 'a day did not close';
    v_at := (v_day + time '07:40') at time zone c_zone;
    set local role bank_api;
    v_result := core.request_vault_transfer('template:drawer:' || d, 'open', 500000000, v_teller, v_at);
    v_result := core.decide_request((v_result ->> 'requestId')::bigint, true, null, v_supervisor, v_at + interval '4 minutes');
    assert v_result ->> 'status' = 'approved', v_result::text;
    reset role;
    -- The tables grow from nothing here, so refresh what the planner knows.
    if d in (2, 10, 40) then
      analyze core.accounts, core.account_balances, core.customers, core.idempotency_keys,
        core.journals, core.journal_lines, core.transfers, core.interest_accruals, core.gl_daily_totals, core.eod_steps;
    end if;
    -- Quieter at weekends.
    v_ops := case when extract(isodow from v_day) >= 6 then 12 else 24 end + floor(random() * 16)::int;
    set local role bank_api;
    for k in 1 .. v_ops loop
      v_n := v_n + 1;
      v_at := (v_day + time '08:00' + make_interval(secs => (k - random()) * 32400 / v_ops)) at time zone c_zone;
      v_from := 1 + floor(random() * cardinality(v_accounts))::int;
      v_to := 1 + floor(random() * cardinality(v_accounts))::int;
      -- Mostly small amounts, now and then a few million.
      v_amount := (2 + floor(random() ^ 3 * 600)::bigint) * 5000;
      v_pick := random();
      -- Refusals are fine here: some people do run out of money.
      if v_pick < 0.7 then
        v_result := core.transfer_internal('template:' || v_n, v_accounts[v_from], v_numbers[v_to], v_amount,
          (array['', '', 'Makan siang', 'Patungan', 'Uang kos', 'Belanja', 'Arisan'])[1 + floor(random() * 7)::int],
          'customer:' || (select customer_id from core.accounts where bank_id = v_bank and id = v_accounts[v_from]), v_at);
      elsif v_pick < 0.88 then
        v_result := core.counter_cash('template:' || v_n, 'cash_deposit', v_accounts[v_to], v_amount * 2, v_teller, v_at);
      else
        v_result := core.counter_cash('template:' || v_n, 'cash_withdrawal', v_accounts[v_from], v_amount, v_teller, v_at);
      end if;
    end loop;
    -- Budi's deposit ends a few days from now. Sari's has been renewed with its interest.
    if d in (1, 5) then
      v_from := case d when 1 then 1 else 2 end;
      v_result := core.open_deposit('template:deposit:' || v_from, (select customer_id from core.accounts
          where bank_id = v_bank and id = v_main[v_from]), v_main[v_from], (array[10000000, 8000000])[v_from],
        (array[3, 1])[v_from], (array['payout', 'renew_all'])[v_from], v_at);
      assert v_result ->> 'code' = 'ok', v_result::text;
    end if;
    -- Budi's loan has its third installment a few days from now. The other one
    -- was spent at once, so its installments are late.
    if d in (1, 18) then
      v_account := case d when 1 then v_main[1] else v_late end;
      v_result := core.apply_for_loan('template:loan:' || d, (select customer_id from core.accounts
          where bank_id = v_bank and id = v_account), v_account, (array[24000000, 15000000])[1 + d / 18], 12,
        (array['business', 'vehicle'])[1 + d / 18], (array[12000000, 8000000])[1 + d / 18], 500000, v_at + interval '2 minutes');
      v_result := core.review_application((v_result ->> 'applicationId')::bigint, true, 'Penghasilan cukup, tidak ada tunggakan',
        v_officer, v_at + interval '12 minutes');
      v_result := core.decide_request((v_result ->> 'requestId')::bigint, true, null, v_supervisor, v_at + interval '20 minutes');
      assert v_result ->> 'status' = 'approved', v_result::text;
      if d = 18 then
        v_result := core.counter_cash('template:spent', 'cash_withdrawal', v_late, 14800000, v_teller, v_at + interval '25 minutes');
        assert v_result ->> 'code' = 'ok', v_result::text;
      end if;
    end if;
    -- Now and then, money goes to other banks or comes from them.
    v_n := v_n + 1;
    v_from := 13 + d % 15;
    v_actor := 'customer:' || (select customer_id from core.accounts where bank_id = v_bank and id = v_main[v_from]);
    if d % 3 = 1 then
      v_result := core.send_transfer('template:' || v_n, v_main[v_from], 'instant', 'sungai', pg_temp.numbered('71000' || 1000 + d),
        (1 + d % 9) * 250000, (array['', 'Sewa', 'Belanja'])[1 + d % 3], v_actor, v_at + interval '1 minute');
      if v_result ->> 'code' = 'ok' then
        -- One in eight comes back.
        assert core.answer_transfer((v_result ->> 'transferId')::bigint, d % 8 <> 0, v_at + interval '61 seconds') = 'ok';
      end if;
    elsif d % 3 = 2 then
      v_result := core.send_transfer('template:' || v_n, v_main[v_from], 'clearing', 'karang', pg_temp.numbered('72000' || 1000 + d),
        (1 + d % 5) * 400000, '', v_actor, v_at + interval '1 minute');
      if v_result ->> 'code' = 'ok' and d < c_days - 1 then
        assert core.send_batch(v_operations, v_at + interval '10 minutes') ->> 'code' = 'ok';
        assert core.answer_transfer((v_result ->> 'transferId')::bigint, true, v_at + interval '11 minutes') = 'ok';
      end if;
    else
      v_result := core.receive_transfer('template:' || v_n, v_numbers[1 + d % 25], (1 + d % 8) * 300000, 'rimba',
        pg_temp.numbered('73000' || 1000 + d), 'Honor', 'system', v_at + interval '1 minute');
    end if;
    if d = c_days - 12 then
      assert core.set_account_status(v_main[c_frozen], 'frozen', 'Pola transfer tidak biasa', v_fraud, v_at) = 'ok';
    end if;
    reset role;
  end loop;

  -- The last day: round balances for the two people a visitor can be. Available
  -- is the ledger less Rp50.000. More than half an hour before the end, so what
  -- a visitor sends does not look like money passing through.
  set local role bank_api;
  -- Budi has paid Sari before, so a large transfer to Sari is not to someone new.
  v_result := core.transfer_internal('template:known', v_main[1], v_numbers[2], 250000, 'Patungan',
    'customer:' || (select customer_id from core.accounts where bank_id = v_bank and id = v_main[1]),
    v_at + interval '1 minute');
  assert v_result ->> 'code' = 'ok', v_result::text;
  -- What the two playable people have besides an account: a card, bills, a goal,
  -- and scheduled transfers. Others have some too, and one cannot be paid.
  for i in 1 .. 2 loop
    select customer_id into v_customer from core.accounts where bank_id = v_bank and id = v_main[i];
    perform core.add_extras(v_customer, v_main[i]);
    v_result := core.card_purchase('template:card:' || i, v_customer, 'kopi');
    assert v_result ->> 'code' = 'ok', v_result::text;
    v_result := core.create_goal('template:goal:' || i, v_customer, (array['Liburan ke Bromo', 'Laptop baru'])[i],
      (array[5000000, 9000000])[i]);
    v_result := core.move_goal('template:saved:' || i, v_customer, (v_result ->> 'goalId')::bigint, v_main[i], 'in',
      (array[1250000, 900000])[i]);
    assert v_result ->> 'code' = 'ok', v_result::text;
  end loop;
  select id into v_account from core.accounts as a join core.account_balances as b on b.bank_id = a.bank_id and b.account_id = a.id
  where a.bank_id = v_bank and a.id = any (v_main[15:30]) order by b.ledger, a.id limit 1;
  for i in 1 .. 4 loop
    v_from := (array[v_main[1], v_main[1], v_main[11], v_account])[i];
    select customer_id into v_customer from core.accounts where bank_id = v_bank and id = v_from;
    v_result := core.create_schedule('template:schedule:' || i, v_customer, v_from,
      case when i = 2 then 'instant' else 'internal' end, case when i = 2 then 'sungai' end,
      case i when 1 then v_numbers[2] when 2 then pg_temp.numbered('710000001') else (select number from core.accounts where bank_id = v_bank and id = v_main[12]) end,
      (array[100000, 1500000, 350000, 24900000])[i], (array['Uang jajan', 'Kos', 'Arisan', 'Pelunasan'])[i],
      (array['weekly', 'monthly', 'monthly', 'once'])[i], v_day + case when i = 2 then 5 else 0 end);
    assert v_result ->> 'code' = 'ok', v_result::text;
  end loop;
  for i in 1 .. 2 loop
    select (array[125800000, 18300000])[i] - ledger into v_diff
    from core.account_balances where bank_id = v_bank and account_id = v_main[i];
    -- Interest leaves odd amounts that cash cannot make up, so the last part
    -- comes from another bank.
    if v_diff < 0 then
      v_amount := ceil(-v_diff / 100000.0) * 100000;
      v_result := core.counter_cash('template:round:' || i, 'cash_withdrawal', v_main[i], v_amount, v_teller, v_at + interval '2 minutes');
      assert v_result ->> 'code' = 'ok', v_result::text;
      v_diff := v_diff + v_amount;
    end if;
    if v_diff > 0 then
      v_result := core.receive_transfer('template:rest:' || i, v_numbers[i], v_diff, 'rimba',
        pg_temp.numbered('730002001'), 'Ganti ongkos', 'system', v_at + interval '3 minutes');
      assert v_result ->> 'code' = 'ok', v_result::text;
    end if;
  end loop;
  -- One customer close to the daily limit, whose three transfers just below the
  -- approval limit raise a real fraud alert.
  select coalesce(sum(t.amount), 0) into v_sent from core.transfers as t
  join core.accounts as a on a.bank_id = t.bank_id and a.id = t.from_account_id
  join core.accounts as m on m.bank_id = a.bank_id and m.customer_id = a.customer_id and m.id = v_main[c_near_limit]
  where t.bank_id = v_bank and t.business_date = v_day and t.status = 'completed';
  foreach v_amount in array array[24000000, 23000000, 22000000, 14000000, 13000000 - v_sent] loop
    v_n := v_n + 1;
    v_offset := v_offset + 7;
    v_result := core.transfer_internal('template:' || v_n, v_main[c_near_limit], v_numbers[c_near_limit + 7],
      v_amount, 'Pembayaran barang', 'customer:' || (select customer_id from core.accounts
        where bank_id = v_bank and id = v_main[c_near_limit]), v_at + make_interval(mins => v_offset));
    assert v_result ->> 'code' = 'ok', v_result::text;
  end loop;
  v_result := core.transfer_internal('template:waiting', v_main[c_waiting], v_numbers[c_waiting + 9], 40000000,
    'Uang muka ruko', 'customer:' || (select customer_id from core.accounts
      where bank_id = v_bank and id = v_main[c_waiting]), v_at + interval '56 minutes');
  assert v_result ->> 'code' = 'held', v_result::text;
  -- One transfer that the other bank never answered, and one for the next batch.
  v_result := core.send_transfer('template:stuck', v_main[c_stuck], 'instant', 'sungai', pg_temp.numbered('710000005'),
    3500000, 'Uang muka motor', 'customer:' || (select customer_id from core.accounts
      where bank_id = v_bank and id = v_main[c_stuck]), v_at + interval '57 minutes');
  assert v_result ->> 'code' = 'ok', v_result::text;
  v_result := core.send_transfer('template:batch', v_main[c_stuck + 1], 'clearing', 'karang', pg_temp.numbered('720000117'),
    1750000, 'Kontrakan', 'customer:' || (select customer_id from core.accounts
      where bank_id = v_bank and id = v_main[c_stuck + 1]), v_at + interval '58 minutes');
  assert v_result ->> 'code' = 'ok', v_result::text;
  -- One application that waits for the loan officer.
  v_result := core.apply_for_loan('template:application', (select customer_id from core.accounts where bank_id = v_bank and id = v_main[8]),
    v_main[8], 36000000, 24, 'home', 8000000, 1000000, v_at + interval '50 minutes');
  assert v_result ->> 'code' = 'ok', v_result::text;
  assert (select count(*) from core.loans as l where l.bank_id = v_bank and core.days_late(l.id) between 31 and 60) = 1,
    'the template needs one overdue loan';
  assert (select count(*) = 1 and bool_and(l.rule = 'near_limit' and cardinality(l.transfers) = 3)
    from core.fraud_alerts as l where l.bank_id = v_bank), 'the template needs exactly one fraud alert';
  assert (select bool_and(ok) and count(*) = 10 from core.check_books()), 'the template books do not balance';
  reset role;

  -- What the two playable people see in the app. The demo PIN is shown on screen.
  update core.approval_requests set expires_at = 'infinity' where bank_id = v_bank;
  insert into core.pins (bank_id, customer_id, hash)
  select bank_id, id, extensions.crypt('123456', extensions.gen_salt('bf', 8))
  from core.customers where bank_id = v_bank and playable;
  insert into core.recipients (bank_id, customer_id, account_id, last_used_at)
  select v_bank, a.customer_id, v_main[x.recipient], v_at - make_interval(days => x.days)
  from (values (1, 2, 0), (1, 4, 3), (1, 17, 9), (2, 1, 1), (2, 6, 5)) as x (owner, recipient, days)
  join core.accounts as a on a.bank_id = v_bank and a.id = v_main[x.owner];
  update core.notifications set read_at = created_at
  where bank_id = v_bank and id not in (
    select max(id) from core.notifications where bank_id = v_bank group by customer_id);

  -- Replace the previous template only now that the new one is right.
  perform core.delete_bank(id) from core.banks where kind = 'template';
  -- A visitor sees the steps of the days they close themselves.
  delete from core.eod_steps where bank_id = v_bank;
  delete from core.idempotency_keys where bank_id = v_bank;
  update core.banks set kind = 'template' where id = v_bank;
end;
$$;

-- Without this the planner does not know the new template, and copying it takes twice as long.
select core.refresh_statistics();
analyze core.interest_accruals, core.gl_daily_totals, core.audit_logs;
