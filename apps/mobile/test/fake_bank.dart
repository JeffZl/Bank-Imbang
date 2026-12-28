import 'dart:async';

import 'package:bank_imbang/api.dart';
import 'package:bank_imbang/store.dart';

/// How the connection behaves for the next money request.
enum Fault {
  none,

  /// The request never arrives.
  requestLost,

  /// It arrives and is carried out, but the answer does not come back.
  answerLost,

  /// The app gives up first. The request arrives when [FakeBank.deliverLate] is called.
  late,
}

/// A small bank in memory, with the server's rules for keys and PINs.
class FakeBank implements BankServer {
  bool offline = false;
  Fault fault = Fault.none;
  bool hasSandbox = true;
  int? person = 1;
  String bank = 'bank:a';
  int available = 125750000;
  int unread = 0;
  int wrongPins = 0;
  String pin = '123456';
  bool newDevice = false;

  /// This device's key for opening the app without the PIN.
  String? unlockKey;
  bool hasSpent = true;
  final otherDevices = [2, 3];

  /// The status of a slip that is opened or loaded again.
  String slipStatus = 'completed';

  /// Set for a transfer to another bank: waiting, sent, accepted, or rejected.
  String? clearing;
  Json? startReply;

  /// What every bill payment is answered with instead of being paid.
  Json? refusal;

  /// Holds back the answer to a transfer until it completes.
  Completer<void>? gate;
  final calls = <String>[];
  final sent = <Json>[];
  final events = StreamController<String?>.broadcast();
  final _keys = <String, Json>{};
  (String, Json)? _late;

  /// Everything that carries a key.
  static const _money = {
    'request_transfer',
    'create_schedule',
    'pay_bill',
    'top_up',
    'try_purchase',
    'move_goal',
    'open_deposit',
    'withdraw_deposit',
    'apply_for_loan',
    'pay_loan',
  };

  /// Null for a customer without a card.
  Json? card = {
    'number': '0000001481915356',
    'expiresOn': '2029-01-15',
    'status': 'active',
    'blockedBy': null,
    'limitEach': 5000000,
    'limitDaily': 10000000,
    'usedToday': 38000,
    'account': '1084880218',
  };
  int? dailyLimit;
  bool billPaid = false;
  bool scheduleActive = true;
  int saved = 1250000;
  bool hasGoal = true;

  final people = [
    {'id': 1, 'name': 'Budi Santoso'},
    {'id': 2, 'name': 'Sari Wijaya'},
  ];
  static const sari = {'id': 7, 'name': 'Sari Wijaya', 'number': '1058568088', 'bank': null};
  static const elsewhere = {
    'id': 8,
    'name': 'Raden Ayu Kusumaningtyas Wulandari',
    'number': '7100000012',
    'bank': 'sungai',
  };

  String get channel => '$bank:customer:$person';

  @override
  Stream<String?> listen(String channel) => events.stream;

  @override
  Future<Json> call(String function, Json args) async {
    calls.add(function);
    if (offline) throw const ApiException(.offline);
    if (_money.contains(function)) {
      switch (fault) {
        case .none:
          break;
        case .requestLost:
          throw const ApiException(.offline);
        case .answerLost:
          _answer(function, args);
          throw const ApiException(.offline);
        case .late:
          _late = (function, args);
          throw const ApiException(.offline);
      }
    }
    final reply = _answer(function, args);
    if (_money.contains(function)) await gate?.future;
    return reply;
  }

  /// The delayed request reaches the bank after all.
  Json deliverLate() => _answer(_late!.$1, _late!.$2);

  Json _answer(String function, Json args) => switch (function) {
    'session_state' =>
      hasSandbox
          ? {
              'code': 'ok',
              'businessDate': '2026-01-15',
              'expiresAt': '2026-01-16T03:42:00Z',
              'channel': person == null ? null : channel,
              'person': people
                  .where((p) => p['id'] == person)
                  .map(
                    (p) => {
                      'kind': 'customer',
                      ...p,
                      'demoPin': pin == '123456',
                      'quickUnlock': unlockKey != null,
                    },
                  )
                  .firstOrNull,
              'customers': people,
            }
          : {'code': 'no_sandbox'},
    'start_sandbox' => _start(),
    'join_sandbox' => args['p_demo_code'] == 'K7PM4X' ? _start() : {'code': 'code_not_found'},
    'choose_person' => _choose(args['p_id'] as int),
    _ when !hasSandbox => {'code': 'no_sandbox'},
    'new_identity' => {
      'code': 'ok',
      'name': 'Raden Ayu Kusumaningtyas Wulandari',
      'birthDate': '1988-06-26',
      'nationalId': '0068717079161326',
    },
    'open_own_account' => _register(),
    _ when person == null => {'code': 'no_person'},
    'home' => {
      'code': 'ok',
      'at': '2026-01-15T03:42:00Z',
      'channel': channel,
      'name': people.firstWhere((p) => p['id'] == person)['name'],
      'available': available,
      'unread': unread,
      'accounts': accounts,
      'goals': goals,
      'deposits': deposits,
      'loans': loans,
      'upcoming': [
        {'kind': 'loan', 'id': 1, 'name': null, 'amount': 1066185, 'date': '2026-01-17'},
        {
          'kind': 'schedule',
          'id': 1,
          'name': elsewhere['name'],
          'amount': 24999999,
          'date': '2026-01-15',
        },
        {'kind': 'bill', 'id': 1, 'name': 'Listrik Contoh', 'amount': 201500, 'date': '2026-01-20'},
      ],
      'recent': [item(1, party: 'Sari Wijaya'), item(2, incoming: true, status: 'completed')],
    },
    'activity' => {
      'code': 'ok',
      'at': '2026-01-15T03:42:00Z',
      'items': args['p_before_id'] == null
          ? [item(1), item(2, status: 'held'), item(3, day: '2026-01-14', incoming: true)]
          : [item(4, day: '2026-01-02', status: 'expired')],
      'next': args['p_before_id'] == null ? {'at': '2026-01-14T03:00:00Z', 'id': 'l3'} : null,
    },
    'transfer_options' => {
      'code': 'ok',
      'at': '2026-01-15T03:42:00Z',
      'accounts': accounts,
      'recipients': [sari, elsewhere],
      'banks': [
        {'code': 'sungai', 'name': 'Bank Sungai'},
        {'code': 'karang', 'name': 'Bank Karang'},
        {'code': 'rimba', 'name': 'Bank Rimba'},
      ],
      'kinds': [
        {'kind': 'instant', 'fee': 2500, 'minimum': null, 'maximum': 250000000, 'open': true},
        {'kind': 'clearing', 'fee': 2900, 'minimum': null, 'maximum': 1000000000, 'open': true},
        {
          'kind': 'high_value',
          'fee': 25000,
          'minimum': 100000000,
          'maximum': null,
          'open': false,
          'opensAt': '08:00',
          'closesAt': '16:00',
        },
      ],
      'demoRecipients': [
        for (final (i, outcome) in ['accept', 'slow', 'reject', 'silent'].indexed)
          {
            'bank': const ['sungai', 'karang', 'rimba', 'rimba'][i],
            'number': '710000001$i',
            'name': 'Okta Rahayu',
            'outcome': outcome,
          },
      ],
      'dailyLimit': 100000000,
      'dailyLeft': 100000000,
      'ownLeft': dailyLimit,
      'today': '2026-01-15',
      'reviewFrom': 25000000,
    },
    'find_recipient' =>
      args['p_bank'] == null && args['p_number'] == sari['number']
          ? {'code': 'ok', ...sari}
          : args['p_bank'] == 'sungai' && args['p_number'] == elsewhere['number']
          ? {'code': 'ok', ...elsewhere}
          : {'code': 'invalid_number'},
    'review_transfer' =>
      (args['p_amount'] as int) > available
          ? {'code': 'insufficient_funds', 'available': available}
          : args['p_kind'] == 'high_value'
          ? {'code': 'outside_hours', 'opensAt': '08:00', 'closesAt': '16:00'}
          : {
              'code': 'ok',
              'fee': _fee(args),
              'total': (args['p_amount'] as int) + _fee(args),
              'review': (args['p_amount'] as int) >= 25000000,
              'name': sari['name'],
            },
    'request_transfer' => _transfer(args),
    'my_qr' => {
      'code': 'ok',
      'text': 'IMBANG:1084880218${args['p_amount'] == null ? '' : ':${args['p_amount']}'}',
      'number': '1084880218',
      'amount': args['p_amount'],
      'name': 'Raden Ayu Kusumaningtyas Wulandari',
    },
    'read_qr' => switch (args['p_text']) {
      'IMBANG:1058568088' => {'code': 'ok', ...sari, 'amount': null},
      'IMBANG:1058568088:75000' => {'code': 'ok', ...sari, 'amount': 75000},
      _ => {'code': 'invalid_qr'},
    },
    'review_schedule' =>
      (args['p_amount'] as int) >= 25000000
          ? {'code': 'too_large_to_schedule', 'below': 25000000}
          : {
              'code': 'ok',
              'fee': _fee(args),
              'total': (args['p_amount'] as int) + _fee(args),
              'name': sari['name'],
              'dates': ['2026-01-31', '2026-02-28', '2026-03-31'],
            },
    'create_schedule' => _once(args, () => {'code': 'ok', 'scheduleId': 9}),
    'schedules' => {
      'code': 'ok',
      'items': [
        for (final (i, code) in [null, 'ok', 'insufficient_funds'].indexed)
          {
            'id': i + 1,
            'kind': i == 0 ? 'instant' : 'internal',
            'amount': 24999999,
            'note': i == 0 ? 'Uang sewa kos bulanan' : '',
            'repeat': const ['monthly', 'weekly', 'once'][i],
            'nextDate': i < 2 && scheduleActive ? '2026-01-31' : null,
            'status': i == 2
                ? 'finished'
                : scheduleActive
                ? 'active'
                : 'cancelled',
            'lastDate': code == null ? null : '2026-01-14',
            'lastCode': code,
            'lastTransferId': code == 'ok' ? 4 : null,
            'to': i == 0 ? {...elsewhere, 'bank': 'Bank Sungai'} : sari,
          },
      ],
    },
    'cancel_schedule' => () {
      scheduleActive = false;
      return {'code': 'ok'};
    }(),
    'bills' => {
      'code': 'ok',
      'accounts': accounts,
      'unpaid': [
        if (!billPaid) bill(1, 'Listrik Contoh', 'electricity', 199000, 2500),
        bill(2, 'Kampus Contoh', 'account', 1300000, 1000),
      ],
      'paid': [
        if (billPaid) {...bill(1, 'Listrik Contoh', 'electricity', 199000, 2500), 'transferId': 5},
      ],
      'topUp': {
        'company': 'Seluler Contoh',
        'number': 'SC-205385',
        'choices': [
          for (final amount in [25000, 50000, 100000, 200000])
            {'amount': amount, 'fee': 0, 'total': amount},
        ],
      },
    },
    'pay_bill' => _once(args, () {
      billPaid = true;
      return _pay(201500, 'bill', 'Listrik Contoh');
    }),
    'top_up' => _once(args, () => _pay(args['p_amount'] as int, 'bill', 'Seluler Contoh')),
    'card' => {
      'code': 'ok',
      'card': card,
      'name': 'Raden Ayu Kusumaningtyas Wulandari',
      'maxEach': 10000000,
      'maxDaily': 20000000,
      'shops': [
        {'code': 'kopi', 'name': 'Kopi Contoh', 'price': 38000},
        {'code': 'elektronik', 'name': 'Elektronik Contoh', 'price': 7250000},
      ],
    },
    'block_card' => _setCard({'status': 'blocked', 'blockedBy': 'customer'}),
    'unblock_card' =>
      _pin(args['p_pin'] as String) ?? _setCard({'status': 'active', 'blockedBy': null}),
    'set_card_limits' =>
      (args['p_each'] as int) > 10000000
          ? {'code': 'limit_too_high', 'maxEach': 10000000, 'maxDaily': 20000000}
          : _pin(args['p_pin'] as String) ??
                _setCard({'limitEach': args['p_each'], 'limitDaily': args['p_daily']}),
    'try_purchase' => _once(
      args,
      () => args['p_shop'] == 'kopi'
          ? _pay(38000, 'card', 'Kopi Contoh')
          : {'code': 'card_limit_each', 'maximum': 5000000},
    ),
    'goals' => {'code': 'ok', 'goals': goals, 'accounts': accounts, 'maximum': 5},
    'create_goal' => () {
      hasGoal = true;
      return {'code': 'ok', 'goalId': 1};
    }(),
    'move_goal' => _once(args, () => _moveGoal(args)),
    'statement_months' => {
      'code': 'ok',
      'months': [
        if (hasStatements) ...['2025-12-01', '2025-11-01'],
      ],
    },
    'statement' =>
      args['p_month'] == '2025-11-01' ? {'code': 'statement_not_ready'} : statement(entries: 60),
    'loans' => {
      'code': 'ok',
      'loans': loans,
      'applications': [
        if (applied) application,
        if (hasLoan) {...application, 'id': 2, 'status': 'rejected', 'canCancel': false},
      ],
      'accounts': accounts,
      'minimum': 5000000,
      'maximum': 200000000,
      'maxRatio': 35,
      'lateFee': 50000,
      'lateDays': 3,
      'incomes': [3000000, 5000000, 8000000, 12000000, 20000000, 40000000],
      'debts': [0, 500000, 1000000, 2500000, 5000000],
      'terms': [
        for (final months in [6, 12, 24, 36]) {'months': months, 'rate': 12},
      ],
    },
    'simulate_loan' =>
      (args['p_amount'] as int) < 5000000
          ? {'code': 'amount_too_small', 'minimum': 5000000}
          : {'code': 'ok', ..._loanQuote(args), 'schedule': _schedule(0)},
    'review_loan' =>
      applied
          ? {'code': 'already_applied'}
          : {
              'code': 'ok',
              ..._loanQuote(args),
              'income': args['p_income'],
              'otherDebts': args['p_debts'],
              'loanDebts': 0,
              'ratio': (args['p_income'] as int) < 5000000 ? 35.6 : 8.9,
              'maxRatio': 35,
              'fits': (args['p_income'] as int) >= 5000000,
            },
    'apply_for_loan' => _once(args, () {
      applied = true;
      return {'code': 'ok', 'applicationId': 1};
    }),
    'cancel_application' => () {
      if (args['p_id'] != 1 || !applied) return {'code': 'already_decided'};
      applied = false;
      return {'code': 'ok'};
    }(),
    'pay_loan' =>
      loanChanged
          ? _once(args, () => {'code': 'amount_changed'})
          : _once(args, () => _payLoan(args)),
    'deposits' => {
      'code': 'ok',
      'deposits': deposits,
      'accounts': accounts,
      'minimum': 8000000,
      'maximum': 5,
      'penalty': 0.5,
      'terms': [
        for (final (months, rate) in [(1, 3), (3, 3.25), (6, 3.5), (12, 4)])
          {'months': months, 'rate': rate},
      ],
    },
    'review_deposit' =>
      (args['p_amount'] as int) < 8000000
          ? {'code': 'amount_too_small', 'minimum': 8000000}
          : {
              'code': 'ok',
              'amount': args['p_amount'],
              'months': args['p_months'],
              'rate': 3.25,
              'startsOn': '2026-01-15',
              'maturesOn': '2026-04-15',
              'interest': 80136,
              'tax': 16027,
              'total': (args['p_amount'] as int) + 64109,
              'penalty': 50000,
            },
    'open_deposit' => _once(args, () => _deposit(args['p_amount'] as int, incoming: false)),
    'withdraw_deposit' =>
      depositChanged
          ? _once(args, () => {'code': 'amount_changed'})
          : _once(args, () => _deposit(args['p_total'] as int, incoming: true)),
    'set_deposit_end' => () {
      depositEnd = args['p_at_maturity'] as String;
      return {'code': 'ok'};
    }(),
    'daily_limit' => {
      'code': 'ok',
      'limit': dailyLimit,
      'used': 499000,
      'left': dailyLimit,
      'bankLimit': 100000000,
    },
    'set_daily_limit' =>
      _pin(args['p_pin'] as String) ??
          () {
            dailyLimit = args['p_limit'] as int?;
            return {'code': 'ok'};
          }(),
    'settle_transfer' => _keys.putIfAbsent(args['p_key'] as String, () => {'code': 'not_sent'}),
    'check_pin' => _pin(args['p_pin'] as String) ?? {'code': 'ok'},
    'change_pin' => _change(args),
    'enable_quick_unlock' =>
      _pin(args['p_pin'] as String) ?? {'code': 'ok', 'key': unlockKey = 'key-1'},
    'disable_quick_unlock' => () {
      unlockKey = null;
      return {'code': 'ok'};
    }(),
    'quick_unlock' => {'code': args['p_key'] == unlockKey ? 'ok' : 'quick_unlock_off'},
    'spending' => _spending(args['p_month'] as String? ?? '2026-01-01'),
    'simulate_new_device' => _simulate(),
    'remove_device' => _remove(args['p_id'] as int),
    'devices' => {
      'code': 'ok',
      'items': [
        for (final id in [1, ...otherDevices])
          {
            'id': id,
            'platform': const ['web', 'android', 'windows'][id - 1],
            'lastSeenAt': '2026-01-15T03:42:00Z',
            'isNew': id == 1 && newDevice,
            'current': id == 1,
          },
      ],
    },
    'slip' when args['p_id'] == 'j9' => {'code': 'ok', 'slip': interestSlip},
    'slip' => {
      'code': 'ok',
      'slip': slip(sent.lastOrNull?['p_amount'] as int? ?? 150000, slipStatus, clearing: clearing),
    },
    'read_notifications' => {
      'code': 'ok',
      'at': '2026-01-15T03:42:00Z',
      'items': [
        for (final (i, kind) in [
          'transfer_received',
          'transfer_expired',
          'transfer_approved',
          'transfer_rejected',
          'transfer_returned',
          'transfer_delivered',
          'transfer_refused',
        ].indexed)
          {
            'id': i,
            'kind': kind,
            'data': {
              'name': 'Raden Ayu Kusumaningtyas Wulandari',
              'amount': 50000000,
              'direction': 'out',
            },
            'slip': 't1',
            'at': '2026-01-15T03:42:00Z',
            'unread': kind == 'transfer_received',
          },
        for (final (i, (kind, reason)) in [
          ('schedule_paid', 'ok'),
          ('schedule_failed', 'insufficient_funds'),
          ('schedule_failed', 'own_limit'),
          ('card_blocked', null),
          ('card_unblocked', null),
          ('interest_paid', null),
          ('deposit_matured', null),
          ('deposit_renewed', null),
          ('loan_approved', null),
          ('loan_rejected', null),
          ('loan_due', null),
          ('loan_paid', null),
          ('loan_missed', null),
          ('loan_late_fee', null),
          ('loan_finished', null),
        ].indexed)
          {
            'id': 20 + i,
            'kind': kind,
            'data': {
              if (const {'interest_paid', 'deposit_matured'}.contains(kind)) ...{
                'amount': 165370,
                'account': '1084880218',
              },
              if (kind.startsWith('loan_')) ...{
                'amount': 24000000,
                'account': '1084880218',
                'date': '2026-12-31',
                'number': 11,
                'months': 12,
              },
              if (kind == 'deposit_renewed') ...{
                'amount': 1250000000,
                'interest': 165370,
                'date': '2026-12-31',
              },
              if (reason != null) ...{
                'name': 'Raden Ayu Kusumaningtyas Wulandari',
                'amount': 24999999,
                'reason': reason,
              },
            },
            'slip': reason == 'ok' ? 't1' : null,
            'at': '2026-01-15T03:42:00Z',
            'unread': false,
          },
      ],
    },
    _ => {'code': 'ok'},
  };

  Json _start() {
    if (startReply case final reply?) return reply;
    hasSandbox = true;
    person = null;
    return {'code': 'ok'};
  }

  Json _register() {
    if (startReply case final reply?) return reply;
    people.add({'id': 3, 'name': 'Raden Ayu Kusumaningtyas Wulandari'});
    available = 0;
    return _choose(3);
  }

  Json _choose(int id) {
    person = id;
    return {'code': 'ok'};
  }

  Json _change(Json args) {
    if (_pin(args['p_old'] as String) case final refusal?) return refusal;
    pin = args['p_new'] as String;
    unlockKey = null;
    return {'code': 'ok'};
  }

  Json _spending(String month) {
    final name = elsewhere['name'] as String?;
    final now = month == '2026-01-01';
    Json item(int id, String kind, String? party, int amount) => {
      'id': 'l$id',
      'slip': 't1',
      'kind': kind,
      'direction': 'out',
      'amount': amount,
      'party': party,
      'note': id == 1 ? 'Uang sewa kos bulanan' : '',
      'status': 'completed',
      'at': '2026-01-14T03:42:00Z',
      'day': '2026-01-14',
      'account': '1084880218',
    };
    Json group(String kind, int amount, int count, int percent, List<Json> items) => {
      'kind': kind,
      'amount': amount,
      'count': count,
      'percent': percent,
      'items': items,
    };
    return {
      'code': 'ok',
      'at': '2026-01-15T03:42:00Z',
      'month': month,
      'months': ['2026-01-01', '2025-12-01'],
      'running': now,
      'before': now ? 9852370 : null,
      'total': hasSpent ? 1254254370 : 0,
      'groups': [
        if (hasSpent) ...[
          group('transfers', 1250000000, 61, 100, [
            item(1, 'transfer', name, 1249000000),
            item(2, 'transfer_out', name, 1000000),
          ]),
          group('loans', 2132370, 1, 0, [item(3, 'loan_payment', null, 2132370)]),
          group('cash', 1880000, 1, 0, [item(4, 'cash_withdrawal', null, 1880000)]),
          group('bills', 201500, 1, 0, [item(5, 'bill_payment', 'Listrik Contoh', 201500)]),
          group('card', 38000, 1, 0, [item(6, 'card_purchase', 'Kopi Contoh', 38000)]),
          group('fees', 2500, 1, 0, [item(2, 'transfer_out', name, 2500)]),
        ],
      ],
    };
  }

  Json _simulate() {
    newDevice = true;
    return {'code': 'ok'};
  }

  Json _remove(int id) => {'code': otherDevices.remove(id) ? 'ok' : 'not_found'};

  Json? _pin(String pin) {
    if (wrongPins >= 3) return {'code': 'pin_locked', 'until': '2026-01-15T03:57:00Z'};
    if (pin == this.pin) {
      wrongPins = 0;
      return null;
    }
    wrongPins++;
    return wrongPins >= 3
        ? {'code': 'pin_locked', 'until': '2026-01-15T03:57:00Z'}
        : {'code': 'wrong_pin', 'attemptsLeft': 3 - wrongPins};
  }

  Json _transfer(Json args) {
    final key = args['p_key'] as String;
    if (_keys[key] case final first?) return first;
    if (_pin(args['p_pin'] as String) case final refusal?) return refusal;
    final amount = args['p_amount'] as int;
    available -= amount + _fee(args);
    sent.add(args);
    final held = amount >= 25000000;
    if (args['p_kind'] != 'internal' && !held) {
      clearing ??= args['p_kind'] == 'clearing' ? 'waiting' : 'sent';
      slipStatus = 'processing';
      return _keys[key] = {
        'code': 'ok',
        'transferId': sent.length,
        'slip': slip(amount, 'processing', clearing: clearing),
      };
    }
    return _keys[key] = {
      'code': held ? 'held' : 'ok',
      'transferId': sent.length,
      'slip': slip(amount, held ? 'held' : 'completed'),
    };
  }

  /// The first answer to a key is the only one. A wrong PIN is not an answer.
  Json _once(Json args, Json Function() carryOut) {
    final key = args['p_key'] as String;
    if (_keys[key] case final first?) return first;
    if (args.containsKey('p_pin')) {
      if (_pin(args['p_pin'] as String) case final refusal?) return refusal;
    }
    sent.add(args);
    return _keys[key] = carryOut();
  }

  Json _pay(int total, String kind, String name) {
    if (refusal case final refusal?) return refusal;
    available -= total;
    return {
      'code': 'ok',
      'transferId': 5,
      'journalId': 50,
      'slip': {
        ...slip(total, 'completed'),
        'id': 't5',
        'to': {'name': name, 'number': '1096108319', 'bank': null},
        'transferKind': kind,
        'note': kind == 'bill' ? 'LC-205385' : '',
      },
    };
  }

  Json _moveGoal(Json args) {
    final action = args['p_action'] as String;
    final amount = args['p_amount'] as int? ?? saved;
    if (action != 'in' && amount > saved) return {'code': 'insufficient_funds'};
    available += action == 'in' ? -amount : amount;
    saved += action == 'in' ? amount : -amount;
    if (action == 'close') hasGoal = false;
    return {
      'code': 'ok',
      'journalId': 60,
      'slip': {
        ...slip(amount, 'completed'),
        'id': 'j60',
        'kind': action == 'in' ? 'goal_in' : 'goal_out',
      }..remove('transferKind'),
    };
  }

  Json _setCard(Json values) {
    card = {...card!, ...values};
    return {'code': 'ok'};
  }

  bool hasStatements = true;

  /// A month with [entries] movements of every kind, long names, and a note in Chinese.
  static Json statement({required int entries, bool chinese = true}) {
    const kinds = [
      'transfer',
      'interest',
      'interest_tax',
      'account_fee',
      'cash_deposit',
      'deposit_in',
      'deposit_out',
      'bill_payment',
    ];
    var balance = 1250000000;
    var (moneyIn, moneyOut) = (0, 0);
    final rows = <Json>[];
    for (var i = 0; i < entries; i++) {
      final incoming = i.isOdd;
      final amount = 111111 * (i + 1);
      balance += incoming ? amount : -amount;
      incoming ? moneyIn += amount : moneyOut += amount;
      rows.add({
        'id': i,
        'date': '2025-12-${'${1 + i * 30 ~/ entries}'.padLeft(2, '0')}',
        'kind': kinds[i % kinds.length],
        'direction': incoming ? 'in' : 'out',
        'amount': amount,
        'party': const {0, 7}.contains(i % kinds.length)
            ? 'Raden Ayu Kusumaningtyas Wulandari'
            : null,
        'note': i == 0 && chinese
            ? '十二月的房租和水电费，谢谢'
            : i == 8
            ? 'Uang muka ruko, termasuk biaya notaris dan pajak pembelian yang belum dibayar'
            : '',
        'reference': 'TRF-20251201-${'$i'.padLeft(6, '0')}',
        'balance': balance,
      });
    }
    return {
      'code': 'ok',
      'at': '2026-01-15T03:42:00Z',
      'name': 'Raden Ayu Kusumaningtyas Wulandari',
      'number': '1084880218',
      'product': 'savings',
      'month': '2025-12-01',
      'from': '2025-12-01',
      'to': '2025-12-31',
      'opening': 1250000000,
      'closing': balance,
      'moneyIn': moneyIn,
      'moneyOut': moneyOut,
      'countIn': entries ~/ 2,
      'countOut': entries - entries ~/ 2,
      'entries': rows,
    };
  }

  /// Rp12 million over 12 months at 12%. The first installment is paid.
  bool hasLoan = true;
  bool applied = false;
  bool loanChanged = false;
  String loanStatus = 'running';
  int loanPaid = 1;
  int daysLate = 0;
  bool mayPayLoan = true;
  static const _principals = [946185, 955647, 965203, 974855, 984604, 994450];

  static Json get application => {
    'id': 1,
    'status': 'review',
    'canCancel': true,
    'amount': 12000000,
    'months': 12,
    'purpose': 'education',
    'appliedOn': '2026-01-15',
  };

  static Json _loanQuote(Json args) => {
    'amount': args['p_amount'],
    'months': args['p_months'],
    'rate': 12,
    'installment': 1066185,
    'last': 1066187,
    'interest': 794222,
    'total': (args['p_amount'] as int) + 794222,
    'firstDue': '2026-02-15',
  };

  List<Json> _schedule(int paid) => [
    for (var i = 1; i <= 12; i++)
      {
        'number': i,
        'dueOn': '${i + 1 > 12 ? 2027 : 2026}-${'${i % 12 + 1}'.padLeft(2, '0')}-15',
        'principal': _principals[(i - 1) % 6],
        'interest': 1066185 - _principals[(i - 1) % 6],
        'lateFee': i == paid + 1 && daysLate > 3 ? 50000 : 0,
        'total': 1066185 + (i == paid + 1 && daysLate > 3 ? 50000 : 0),
        'balance': 12000000 - 946185 * i,
        'paidOn': i <= paid || loanStatus == 'paid' ? '2026-01-15' : null,
        'settled': i > paid && loanStatus == 'paid',
        'status': i <= paid || loanStatus == 'paid'
            ? 'paid'
            : i > paid + 1
            ? 'open'
            : daysLate > 0
            ? 'late'
            : 'next',
      },
  ];

  Json _owed(int principal, int interest) {
    final fee = daysLate > 3 ? 50000 : 0;
    return {
      'number': loanPaid + 1,
      'principal': principal,
      'interest': interest,
      'lateFee': fee,
      'total': principal + interest + fee,
      'mayPay': mayPayLoan,
      'dueOn': '2026-03-15',
    };
  }

  List<Json> get loans => [
    if (hasLoan)
      {
        'id': 1,
        'status': loanStatus,
        'amount': 12000000,
        'months': 12,
        'rate': 12,
        'installment': 1066185,
        'startedOn': '2026-01-15',
        'endedOn': loanStatus == 'running' ? null : '2026-01-15',
        'writtenOff': null,
        'account': '1084880218',
        'accountId': 1,
        'accountStatus': 'active',
        'paid': loanStatus == 'paid' ? 12 : loanPaid,
        'principalLeft': loanStatus == 'paid' ? 0 : 11053815,
        'daysLate': daysLate,
        'next': loanStatus == 'running' ? _owed(955647, 110538) : null,
        'payoff': loanStatus == 'running' ? _owed(11053815, 53486) : null,
        'schedule': _schedule(loanPaid),
      },
  ];

  Json _payLoan(Json args) {
    final all = args['p_all'] as bool;
    final owed = (all ? loans.single['payoff'] : loans.single['next']) as Json;
    final total = owed['total'] as int;
    available -= total;
    if (all) {
      loanStatus = 'paid';
    } else {
      loanPaid++;
    }
    daysLate = 0;
    return {
      'code': 'ok',
      'journalId': 80,
      'slip': {
        ...slip(total, 'completed'),
        'id': 'j80',
        'kind': 'loan_payment',
        'transferKind': null,
        'to': null,
        'fee': 0,
        'total': total,
        'note': '',
        'loan': {
          'kind': all ? 'payoff' : 'installment',
          'number': owed['number'],
          'months': 12,
          'principal': owed['principal'],
          'interest': owed['interest'],
          'lateFee': owed['lateFee'],
        },
      },
    };
  }

  /// One that has not matured yet.
  bool hasDeposit = true;
  bool depositMatured = false;
  bool depositChanged = false;
  String depositStatus = 'active';
  String depositEnd = 'payout';
  List<Json> get deposits => [
    if (hasDeposit)
      {
        'id': 1,
        'accountId': 9,
        'number': '1037019757',
        'status': depositStatus,
        'amount': 10000000,
        'months': 3,
        'rate': 3.25,
        'atMaturity': depositEnd,
        'openedOn': '2025-10-15',
        'startsOn': '2025-10-15',
        'maturesOn': '2026-01-15',
        'renewals': 2,
        'payout': '1084880218',
        'earned': 79246,
        'interest': 81918,
        'tax': 16383,
        'withdraw': depositMatured
            ? {
                'early': false,
                'amount': 10000000,
                'penalty': 0,
                'lost': 0,
                'interest': 81918,
                'tax': 16383,
                'total': 10065535,
              }
            : {
                'early': true,
                'amount': 10000000,
                'penalty': 50000,
                'lost': 79246,
                'interest': 0,
                'tax': 0,
                'total': 9950000,
              },
      },
  ];

  Json _deposit(int amount, {required bool incoming}) {
    available += incoming ? amount : -amount;
    if (incoming) hasDeposit = false;
    final penalty = incoming && !depositMatured ? 50000 : 0;
    return {
      'code': 'ok',
      'journalId': 70,
      'slip': {
        ...slip(amount + penalty, 'completed'),
        'id': 'j70',
        'kind': incoming ? 'deposit_out' : 'deposit_in',
        'transferKind': null,
        'direction': incoming ? 'in' : 'out',
        'fee': penalty,
        'total': amount,
        'note': '',
      },
    };
  }

  List<Json> get goals => [
    if (hasGoal)
      {
        'id': 1,
        'name': 'Liburan keluarga ke Bromo dan Banyuwangi',
        'target': 5000000,
        'saved': saved,
        'left': 5000000 - saved,
        'percent': saved * 100 ~/ 5000000,
        'accountId': 9,
        'number': '1038235535',
        'status': 'active',
      },
  ];

  static Json bill(int id, String company, String kind, int amount, int fee) => {
    'id': id,
    'company': company,
    'kind': kind,
    'number': 'LC-205385',
    'amount': amount,
    'fee': fee,
    'total': amount + fee,
    'dueDate': '2026-01-20',
    'transferId': null,
  };

  static int _fee(Json args) => switch (args['p_kind']) {
    'instant' => 2500,
    'clearing' => 2900,
    _ => 0,
  };

  List<Json> get accounts => [
    {
      'id': 1,
      'number': '1084880218',
      'product': 'savings',
      'status': 'active',
      'ledger': available + 50000,
      'held': 0,
      'minimum': 50000,
      'available': available,
    },
  ];

  static Json slip(int amount, String status, {String? clearing}) => {
    'id': 't1',
    'kind': 'transfer',
    'status': status,
    'direction': 'out',
    'from': {'name': 'Budi Santoso', 'number': '1084880218'},
    'to': {
      'name': 'Raden Ayu Kusumaningtyas Wulandari',
      'number': '1058568088',
      'bank': clearing == null ? null : 'Bank Sungai',
    },
    'transferKind': clearing == null ? 'internal' : 'instant',
    'clearing': clearing,
    'amount': amount,
    'fee': clearing == null ? 0 : 2500,
    'total': clearing == null ? amount : amount + 2500,
    'note': 'Uang muka ruko',
    'at': '2026-01-15T03:42:00Z',
    'reference': status == 'held' ? null : 'TRF-20260115-000482',
    'expiresAt': status == 'held' ? '2026-01-15T05:42:00Z' : null,
  };

  /// Interest that was paid when the bank closed 31 January, on 15 January.
  static const interestSlip = {
    'id': 'j9',
    'kind': 'interest',
    'status': 'completed',
    'direction': 'in',
    'from': null,
    'to': {'name': 'Raden Ayu Kusumaningtyas Wulandari', 'number': '1084880218'},
    'amount': 206712,
    'tax': 41342,
    'fee': 0,
    'total': 165370,
    'note': '',
    'at': '2026-01-15T03:42:00Z',
    'date': '2026-01-31',
    'reference': 'INT-20260131-000482',
    'expiresAt': null,
  };

  static Json item(
    int id, {
    String day = '2026-01-15',
    bool incoming = false,
    String status = 'completed',
    String party = 'Raden Ayu Kusumaningtyas Wulandari',
  }) => {
    'id': 'l$id',
    'slip': 't$id',
    'kind': 'transfer',
    'direction': incoming ? 'in' : 'out',
    'amount': 50000000 + id,
    'party': party,
    'note': 'Uang muka ruko',
    'status': status,
    'at': '${day}T03:42:00Z',
    'day': day,
    'account': '1084880218',
  };
}

/// Survives a restart of the app when the same one is passed again.
class MemoryStore implements LocalStore {
  final values = <String, String>{};

  /// Makes saving fail, like a full or broken disk.
  bool broken = false;

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    if (broken) throw StateError('cannot save');
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async => values.remove(key);
}
