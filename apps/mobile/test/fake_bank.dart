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
  final otherDevices = [2, 3];

  /// The status of a slip that is opened or loaded again.
  String slipStatus = 'completed';
  Json? startReply;

  /// Holds back the answer to a transfer until it completes.
  Completer<void>? gate;
  final calls = <String>[];
  final sent = <Json>[];
  final events = StreamController<String?>.broadcast();
  final _keys = <String, Json>{};
  Json? _late;

  final people = [
    {'id': 1, 'name': 'Budi Santoso'},
    {'id': 2, 'name': 'Sari Wijaya'},
  ];
  static const sari = {'id': 7, 'name': 'Sari Wijaya', 'number': '1058568088'};

  String get channel => '$bank:customer:$person';

  @override
  Stream<String?> listen(String channel) => events.stream;

  @override
  Future<Json> call(String function, Json args) async {
    calls.add(function);
    if (offline) throw const ApiException(.offline);
    if (function == 'request_transfer') {
      switch (fault) {
        case .none:
          break;
        case .requestLost:
          throw const ApiException(.offline);
        case .answerLost:
          _transfer(args);
          throw const ApiException(.offline);
        case .late:
          _late = args;
          throw const ApiException(.offline);
      }
    }
    final reply = _answer(function, args);
    if (function == 'request_transfer') await gate?.future;
    return reply;
  }

  /// The delayed request reaches the bank after all.
  Json deliverLate() => _transfer(_late!);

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
                  .map((p) => {'kind': 'customer', ...p, 'demoPin': pin == '123456'})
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
      'recipients': [sari],
      'dailyLimit': 100000000,
      'dailyLeft': 100000000,
      'reviewFrom': 25000000,
    },
    'find_recipient' =>
      args['p_number'] == sari['number'] ? {'code': 'ok', ...sari} : {'code': 'invalid_number'},
    'review_transfer' =>
      (args['p_amount'] as int) > available
          ? {'code': 'insufficient_funds', 'available': available}
          : {
              'code': 'ok',
              'fee': 0,
              'total': args['p_amount'],
              'review': (args['p_amount'] as int) >= 25000000,
              'name': sari['name'],
            },
    'request_transfer' => _transfer(args),
    'settle_transfer' => _keys.putIfAbsent(args['p_key'] as String, () => {'code': 'not_sent'}),
    'check_pin' => _pin(args['p_pin'] as String) ?? {'code': 'ok'},
    'change_pin' => _change(args),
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
    'slip' => {
      'code': 'ok',
      'slip': slip(sent.lastOrNull?['p_amount'] as int? ?? 150000, slipStatus),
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
    return {'code': 'ok'};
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
    available -= amount;
    sent.add(args);
    final held = amount >= 25000000;
    return _keys[key] = {
      'code': held ? 'held' : 'ok',
      'transferId': sent.length,
      'slip': slip(amount, held ? 'held' : 'completed'),
    };
  }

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

  static Json slip(int amount, String status) => {
    'id': 't1',
    'kind': 'transfer',
    'status': status,
    'direction': 'out',
    'from': {'name': 'Budi Santoso', 'number': '1084880218'},
    'to': {'name': 'Raden Ayu Kusumaningtyas Wulandari', 'number': '1058568088'},
    'amount': amount,
    'fee': 0,
    'total': amount,
    'note': 'Uang muka ruko',
    'at': '2026-01-15T03:42:00Z',
    'reference': status == 'held' ? null : 'TRF-20260115-000482',
    'expiresAt': status == 'held' ? '2026-01-15T05:42:00Z' : null,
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
