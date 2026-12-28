import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api.dart';
import 'sandbox.dart';
import 'store.dart';
import 'widgets/status_label.dart';

/// Amounts are whole rupiah from the server. The app never works them out.
class Account {
  Account.fromJson(Json json)
    : id = json['id'] as int,
      number = json['number'] as String,
      product = json['product'] as String,
      status = json['status'] as String,
      available = json['available'] as int,
      ledger = json['ledger'] as int,
      held = json['held'] as int,
      minimum = json['minimum'] as int;

  final int id;
  final String number;
  final String product;
  final String status;
  final int available;
  final int ledger;
  final int held;
  final int minimum;
}

/// A sum put aside for one purpose. What is left and how far it is comes from
/// the server.
class Goal {
  Goal.fromJson(Json json)
    : id = json['id'] as int,
      name = json['name'] as String,
      target = json['target'] as int,
      saved = json['saved'] as int,
      left = json['left'] as int,
      percent = json['percent'] as int;

  final int id;
  final String name;
  final int target;
  final int saved;
  final int left;
  final int percent;
}

/// Money set aside for a fixed term. Every amount comes from the server.
class Deposit {
  Deposit.fromJson(Json json)
    : id = json['id'] as int,
      number = json['number'] as String,
      status = json['status'] as String,
      amount = json['amount'] as int,
      months = json['months'] as int,
      rate = json['rate'] as num,
      atMaturity = json['atMaturity'] as String,
      startsOn = json['startsOn'] as String,
      maturesOn = json['maturesOn'] as String,
      renewals = json['renewals'] as int,
      payout = json['payout'] as String,
      earned = json['earned'] as int,
      interest = json['interest'] as int,
      tax = json['tax'] as int,
      withdraw = json['withdraw'] as Json;

  final int id;
  final String number;
  final String status;
  final int amount;
  final int months;

  /// Percent a year.
  final num rate;
  final String atMaturity;
  final String startsOn;
  final String maturesOn;
  final int renewals;

  /// The account that gets the money.
  final String payout;
  final int earned;
  final int interest;
  final int tax;

  /// What leaving today gives.
  final Json withdraw;
}

/// A loan. Every amount comes from the server.
class Loan {
  Loan.fromJson(Json json)
    : id = json['id'] as int,
      status = json['status'] as String,
      amount = json['amount'] as int,
      months = json['months'] as int,
      rate = json['rate'] as num,
      installment = json['installment'] as int,
      startedOn = json['startedOn'] as String,
      endedOn = json['endedOn'] as String?,
      account = json['account'] as String,
      accountId = json['accountId'] as int,
      paid = json['paid'] as int,
      principalLeft = json['principalLeft'] as int,
      daysLate = json['daysLate'] as int,
      next = json['next'] as Json?,
      payoff = json['payoff'] as Json?,
      schedule = (json['schedule'] as List? ?? const []).cast<Json>();

  final int id;

  /// running, paid, or written_off.
  final String status;
  final int amount;
  final int months;

  /// Percent a year.
  final num rate;
  final int installment;
  final String startedOn;
  final String? endedOn;

  /// The account that pays the installments.
  final String account;
  final int accountId;
  final int paid;
  final int principalLeft;
  final int daysLate;

  /// The next installment, and what settles everything today.
  final Json? next;
  final Json? payoff;
  final List<Json> schedule;
}

class ActivityItem {
  ActivityItem.fromJson(Json json)
    : id = json['id'] as String,
      slip = json['slip'] as String,
      kind = json['kind'] as String,
      incoming = json['direction'] == 'in',
      amount = json['amount'] as int,
      party = json['party'] as String?,
      note = json['note'] as String,
      status = TransferStatus.values.byName(json['status'] as String),
      day = json['day'] as String,
      at = DateTime.parse(json['at'] as String);

  final String id;
  final String slip;
  final String kind;
  final bool incoming;
  final int amount;
  final String? party;
  final String note;
  final TransferStatus status;

  /// The date in Jakarta, as yyyy-mm-dd.
  final String day;
  final DateTime at;
}

List<ActivityItem> _items(Object? json) => [
  for (final item in json! as List) ActivityItem.fromJson(item as Json),
];

class Home {
  Home.fromJson(Json json)
    : at = DateTime.parse(json['at'] as String),
      name = json['name'] as String,
      channel = json['channel'] as String,
      available = json['available'] as int,
      unread = json['unread'] as int,
      accounts = accountsOf(json),
      goals = goalsOf(json),
      deposits = depositsOf(json),
      loans = loansOf(json),
      upcoming = [for (final u in json['upcoming'] as List? ?? const []) u as Json],
      recent = _items(json['recent']);

  /// When the server answered.
  final DateTime at;
  final String name;
  final String channel;
  final int available;
  final int unread;
  final List<Account> accounts;
  final List<Goal> goals;
  final List<Deposit> deposits;
  final List<Loan> loans;

  /// Bills, installments, and scheduled transfers, soonest first.
  final List<Json> upcoming;
  final List<ActivityItem> recent;
}

List<Account> accountsOf(Json json) => [
  for (final a in json['accounts'] as List) Account.fromJson(a as Json),
];

List<Goal> goalsOf(Json json) => [
  for (final g in json['goals'] as List? ?? const []) Goal.fromJson(g as Json),
];

List<Deposit> depositsOf(Json json) => [
  for (final d in json['deposits'] as List? ?? const []) Deposit.fromJson(d as Json),
];

List<Loan> loansOf(Json json) => [
  for (final l in json['loans'] as List? ?? const []) Loan.fromJson(l as Json),
];

/// Waits for a chosen person. Without one it stops here and asks nothing: the
/// answer would reload the sandbox, which would ask again, without end.
Future<Sandbox> readySandbox(Ref ref) async {
  final sandbox = await ref.watch(sandboxProvider.future);
  if (sandbox?.person == null) throw const ApiException(.failed);
  return sandbox!;
}

/// Shows the saved answer at once through [onSaved], then returns the server's.
/// Without a connection the saved one stays.
Future<Json> _loadSaved(Ref ref, String function, void Function(Json) onSaved) async {
  final sandbox = await readySandbox(ref);
  final store = ref.read(storeProvider);
  final bank = ref.read(bankProvider);
  final entry = await store.readJson('saved.$function');
  // Never another person's data.
  final saved = entry?['channel'] == sandbox.channel ? entry!['reply'] as Json : null;
  if (saved != null && ref.mounted) onSaved(saved);
  try {
    final reply = await bank.call(function);
    if (reply['code'] != 'ok') throw const ApiException(.failed);
    await store.writeJson('saved.$function', {'channel': sandbox.channel, 'reply': reply});
    return reply;
  } on ApiException catch (error) {
    if (saved == null || error.problem != .offline) rethrow;
    return saved;
  }
}

final homeProvider = AsyncNotifierProvider<HomeNotifier, Home>(HomeNotifier.new);

class HomeNotifier extends AsyncNotifier<Home> {
  @override
  Future<Home> build() async {
    final home = Home.fromJson(
      await _loadSaved(ref, 'home', (saved) => state = AsyncData(Home.fromJson(saved))),
    );
    // The sandbox was started over on another device.
    if (ref.mounted && ref.read(onlineProvider)) {
      final channel = ref.read(sandboxProvider).value?.channel;
      if (channel != null && channel != home.channel) ref.invalidate(sandboxProvider);
    }
    return home;
  }
}

typedef ActivityFilter = ({String search, String? direction});

final activityFilterProvider = NotifierProvider<ActivityFilterNotifier, ActivityFilter>(
  ActivityFilterNotifier.new,
);

class ActivityFilterNotifier extends Notifier<ActivityFilter> {
  Timer? _typing;

  @override
  ActivityFilter build() {
    ref.onDispose(() => _typing?.cancel());
    return (search: '', direction: null);
  }

  /// Waits for a pause in typing, so not every letter asks the server.
  void search(String text) {
    _typing?.cancel();
    _typing = Timer(
      const Duration(milliseconds: 350),
      () => state = (search: text.trim(), direction: state.direction),
    );
  }

  void direction(String? value) => state = (search: state.search, direction: value);
}

typedef ActivityPage = ({List<ActivityItem> items, Json? next, DateTime at});

final activityProvider = AsyncNotifierProvider<ActivityNotifier, ActivityPage>(
  ActivityNotifier.new,
);

class ActivityNotifier extends AsyncNotifier<ActivityPage> {
  @override
  Future<ActivityPage> build() async {
    final filter = ref.watch(activityFilterProvider);
    if (filter == (search: '', direction: null)) {
      return _page(await _loadSaved(ref, 'activity', (saved) => state = AsyncData(_page(saved))));
    }
    await readySandbox(ref);
    return _page(await _fetch(filter));
  }

  /// Adds the following page. Returns false when that did not work.
  Future<bool> more() async {
    final current = state.value;
    if (current?.next == null) return true;
    try {
      final page = _page(await _fetch(ref.read(activityFilterProvider), current!.next));
      // A new filter or a refresh replaced the list in the meantime.
      if (ref.mounted && identical(state.value?.items, current.items)) {
        state = AsyncData((items: [...current.items, ...page.items], next: page.next, at: page.at));
      }
      return true;
    } on ApiException {
      return false;
    }
  }

  Future<Json> _fetch(ActivityFilter filter, [Json? after]) async {
    final reply = await ref.read(bankProvider).call('activity', {
      'p_search': filter.search,
      'p_direction': filter.direction,
      if (after != null) ...{'p_before_at': after['at'], 'p_before_id': after['id']},
    });
    if (reply['code'] != 'ok') throw const ApiException(.failed);
    return reply;
  }

  static ActivityPage _page(Json reply) => (
    items: _items(reply['items']),
    next: reply['next'] as Json?,
    at: DateTime.parse(reply['at'] as String),
  );
}

/// One transaction's slip, as the server sends it.
final slipProvider = FutureProvider.autoDispose.family<Json, String>((ref, id) async {
  await readySandbox(ref);
  final reply = await ref.read(bankProvider).call('slip', {'p_id': id});
  if (reply['code'] != 'ok') throw const ApiException(.failed);
  return reply['slip'] as Json;
});

/// What one function of the server says about this customer.
Future<Json> _ask(Ref ref, String function, [Json args = const {}]) async {
  await readySandbox(ref);
  final reply = await ref.read(bankProvider).call(function, args);
  if (reply['code'] != 'ok') throw const ApiException(.failed);
  return reply;
}

final billsProvider = FutureProvider.autoDispose<Json>((ref) => _ask(ref, 'bills'));
final goalsProvider = FutureProvider.autoDispose<Json>((ref) => _ask(ref, 'goals'));
final depositsProvider = FutureProvider.autoDispose<Json>((ref) => _ask(ref, 'deposits'));
final loansProvider = FutureProvider.autoDispose<Json>((ref) => _ask(ref, 'loans'));
final schedulesProvider = FutureProvider.autoDispose<Json>((ref) => _ask(ref, 'schedules'));
final cardProvider = FutureProvider.autoDispose<Json>((ref) => _ask(ref, 'card'));

/// One month's spending, or this month's for null.
final spendingProvider = FutureProvider.autoDispose.family<Json, String?>(
  (ref, month) => _ask(ref, 'spending', {'p_month': month}),
);
final dailyLimitProvider = FutureProvider.autoDispose<Json>((ref) => _ask(ref, 'daily_limit'));

/// The months of an account that are over, newest first, as yyyy-mm-01.
final statementMonthsProvider = FutureProvider.autoDispose.family<List<String>, int>(
  (ref, account) async =>
      ((await _ask(ref, 'statement_months', {'p_account': account}))['months'] as List)
          .cast<String>(),
);

/// The code that others scan to pay into one account.
final qrProvider = FutureProvider.autoDispose.family<Json, ({int account, int? amount})>(
  (ref, code) => _ask(ref, 'my_qr', {'p_account': code.account, 'p_amount': code.amount}),
);

/// Opening the list marks everything in it as read.
final notificationsProvider = FutureProvider.autoDispose<List<Json>>((ref) async {
  await readySandbox(ref);
  final reply = await ref.read(bankProvider).call('read_notifications');
  if (reply['code'] != 'ok') throw const ApiException(.failed);
  if (ref.mounted) ref.invalidate(homeProvider);
  return (reply['items'] as List).cast<Json>();
});

/// Where this customer is signed in, this device first.
final devicesProvider = FutureProvider.autoDispose<List<Json>>((ref) async {
  await readySandbox(ref);
  final reply = await ref.read(bankProvider).call('devices');
  if (reply['code'] != 'ok') throw const ApiException(.failed);
  return (reply['items'] as List).cast<Json>();
});

/// After money moved or a live update arrived.
void refreshBankData(Ref ref) {
  ref.invalidate(homeProvider);
  ref.invalidate(activityProvider);
  ref
    ..invalidate(slipProvider)
    ..invalidate(notificationsProvider)
    ..invalidate(billsProvider)
    ..invalidate(goalsProvider)
    ..invalidate(depositsProvider)
    ..invalidate(loansProvider)
    ..invalidate(statementMonthsProvider)
    ..invalidate(schedulesProvider)
    ..invalidate(cardProvider)
    ..invalidate(spendingProvider)
    ..invalidate(dailyLimitProvider);
}

/// Loads new data when the server says that something changed.
final liveUpdatesProvider = Provider<void>((ref) {
  final channel = ref.watch(sandboxProvider.select((s) => s.value?.channel));
  if (channel == null) return;
  final updates = ref.watch(bankServerProvider).listen(channel).listen((status) {
    // Someone reset the PIN or signed a device out. All data depends on this.
    if (status == 'pin' || status == 'device') {
      ref
        ..invalidate(sandboxProvider)
        ..invalidate(devicesProvider);
    } else {
      refreshBankData(ref);
    }
  });
  ref.onDispose(updates.cancel);
});
