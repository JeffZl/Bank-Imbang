import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../bank_data.dart';
import '../l10n/l10n.dart';
import '../messages.dart';
import '../money.dart';
import '../theme/theme.dart';
import '../transfer.dart';
import '../widgets/amount_field.dart';
import '../widgets/async_body.dart';
import '../widgets/flow_page.dart';
import '../widgets/layout.dart';
import '../widgets/money_flow.dart';
import '../widgets/screen.dart';
import '../widgets/setting_flow.dart';
import '../widgets/states.dart';

/// The virtual debit card: its number, its limits, and what can be done.
class CardScreen extends ConsumerStatefulWidget {
  const CardScreen({super.key});

  @override
  ConsumerState<CardScreen> createState() => _CardScreenState();
}

class _CardScreenState extends ConsumerState<CardScreen> {
  bool _busy = false;
  Json? _refusal;

  /// Without a PIN: someone who lost their card is in a hurry.
  Future<void> _block() async {
    setState(() {
      _busy = true;
      _refusal = null;
    });
    Json reply;
    try {
      reply = await ref.read(bankProvider).call('block_card');
    } on ApiException catch (error) {
      reply = {'code': error.problem.name};
    }
    if (!mounted) return;
    ref.invalidate(cardProvider);
    setState(() {
      _busy = false;
      _refusal = reply['code'] == 'ok' ? null : reply;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    final online = ref.watch(onlineProvider);
    return RefreshIndicator(
      onRefresh: () => ref.refresh(cardProvider.future).then((_) {}, onError: (_) {}),
      child: ScreenBody(
        title: t.navCard,
        children: [
          AsyncBody(
            value: ref.watch(cardProvider),
            onRetry: () => ref.invalidate(cardProvider),
            rows: 5,
            builder: (data) {
              final card = data['card'] as Json?;
              if (card == null) {
                return StateMessage(kind: .empty, title: t.cardNone, body: t.cardNoneBody);
              }
              final blocked = card['status'] == 'blocked';
              final byBank = card['blockedBy'] == 'staff';
              return Columns(gap: 28, [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 12,
                  children: [
                    _CardFace(card, name: data['name'] as String),
                    Text(
                      t.cardNotReal,
                      style: context.text.bodySmall!.copyWith(color: context.colors.mutedText),
                    ),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 16,
                  children: [
                    if (blocked)
                      StateMessage(
                        kind: .error,
                        title: t.cardBlocked,
                        body: byBank ? t.cardBlockedByBank : t.cardBlockedBody,
                      )
                    else
                      FilledButton(
                        onPressed: online ? () => context.push('/card/purchase') : null,
                        child: Text(t.tryPurchase),
                      ),
                    Panel(
                      child: Column(
                        children: [
                          DetailRow(t.cardAccount, card['account'] as String),
                          DetailRow(t.cardLimitEach, formatRupiah(card['limitEach'] as int)),
                          DetailRow(t.cardLimitDaily, formatRupiah(card['limitDaily'] as int)),
                          DetailRow(t.cardUsed, formatRupiah(card['usedToday'] as int)),
                        ],
                      ),
                    ),
                    if (_refusal case final refusal?) ErrorText(replyMessage(context, refusal)),
                    OutlinedButton(
                      onPressed: online ? () => context.push('/card/limits') : null,
                      child: Text(t.cardLimits),
                    ),
                    if (!blocked)
                      OutlinedButton(
                        onPressed: online && !_busy ? _block : null,
                        child: Text(t.cardBlock),
                      )
                    else if (!byBank)
                      OutlinedButton(
                        onPressed: online ? () => context.push('/card/unblock') : null,
                        child: Text(t.cardUnblock),
                      ),
                  ],
                ),
              ]);
            },
          ),
        ],
      ),
    );
  }
}

/// A flat card in the bank's color, with the center line of the slip.
class _CardFace extends StatelessWidget {
  const _CardFace(this.card, {required this.name});

  final Json card;
  final String name;

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    final c = context.colors;
    final number = (card['number'] as String).replaceAllMapped(
      RegExp(r'.{4}(?=.)'),
      (m) => '${m[0]} ',
    );
    final small = context.text.bodySmall!.copyWith(color: c.onPrimary);
    final expires = DateFormat('MM/yy').format(DateTime.parse(card['expiresOn'] as String));
    return MergeSemantics(
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: c.primary,
          borderRadius: BorderRadius.circular(BankSize.radius),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 12,
              runSpacing: 4,
              children: [
                Text(t.appName, style: context.text.titleMedium!.copyWith(color: c.onPrimary)),
                Text(t.simulation, style: small.copyWith(fontWeight: FontWeight.w600)),
              ],
            ),
            Text(
              '${t.cardName}, ${card['status'] == 'blocked' ? t.cardBlocked : t.cardActive}',
              style: small,
            ),
            const SizedBox(height: 28),
            Align(
              alignment: Alignment.centerLeft,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  number,
                  semanticsLabel: '${t.cardNumber} $number',
                  style: context.text.titleLarge!.money.copyWith(color: c.onPrimary),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(name, style: context.text.bodyLarge!.copyWith(color: c.onPrimary)),
            Text(t.cardExpires(expires), style: small),
          ],
        ),
      ),
    );
  }
}

/// Fictional shops ask for money through the card, as a terminal would.
class PurchaseScreen extends ConsumerWidget {
  const PurchaseScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = L10n.of(context);
    final online = ref.watch(onlineProvider);
    return MoneyFlow(
      title: t.tryPurchase,
      onDone: () => leaveFlow(context),
      builder: (review) => AsyncBody(
        value: ref.watch(cardProvider),
        onRetry: () => ref.invalidate(cardProvider),
        builder: (data) {
          final account = (data['card'] as Json?)?['account'] as String?;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 20,
            children: [
              Text(t.tryPurchaseBody, style: context.text.bodyMedium),
              RowList([
                for (final shop in (data['shops'] as List).cast<Json>())
                  TapRow(
                    title: shop['name'] as String,
                    amount: formatRupiah(shop['price'] as int),
                    onTap: !online || account == null
                        ? null
                        : () => review(_draft(context, t, shop, account)),
                  ),
              ]),
            ],
          );
        },
      ),
    );
  }

  static MoneyDraft _draft(BuildContext context, L10n t, Json shop, String account) {
    final name = shop['name'] as String;
    final price = shop['price'] as int;
    return MoneyDraft(
      heading: t.payReview,
      rows: [
        DetailRow(t.company, name, strong: true),
        DetailRow(t.slipFrom, account),
        const Divider(height: 16),
        DetailRow(t.amountLabel, formatRupiah(price)),
        DetailRow(t.slipFee, t.free),
        DetailRow(t.slipTotal, formatRupiah(price), strong: true),
        DetailRow(t.arrival, t.arrivalNow),
      ],
      button: t.payAmount(formatRupiah(price)),
      request: (key) => MoneyRequest(
        key: key,
        action: .purchase,
        amount: price,
        name: name,
        function: 'try_purchase',
        args: {'p_shop': shop['code']},
      ),
    );
  }
}

class CardLimitsScreen extends ConsumerStatefulWidget {
  const CardLimitsScreen({super.key});

  @override
  ConsumerState<CardLimitsScreen> createState() => _CardLimitsScreenState();
}

class _CardLimitsScreenState extends ConsumerState<CardLimitsScreen> {
  final _each = TextEditingController();
  final _daily = TextEditingController();
  bool _filled = false;

  @override
  void dispose() {
    _each.dispose();
    _daily.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    return SettingFlow(
      title: t.cardLimits,
      function: 'set_card_limits',
      doneTitle: t.cardLimitsSaved,
      builder: (save, message) => AsyncBody(
        value: ref.watch(cardProvider),
        onRetry: () => ref.invalidate(cardProvider),
        builder: (data) {
          final card = data['card'] as Json?;
          if (card == null) {
            return StateMessage(kind: .empty, title: t.cardNone, body: t.cardNoneBody);
          }
          if (!_filled) {
            _filled = true;
            _each.text = typedRupiah(card['limitEach'] as int);
            _daily.text = typedRupiah(card['limitDaily'] as int);
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 20,
            children: [
              AmountField(
                controller: _each,
                label: t.cardLimitEach,
                helper: t.cardLimitMaximum(formatRupiah(data['maxEach'] as int)),
                onChanged: () => setState(() {}),
              ),
              AmountField(
                controller: _daily,
                label: t.cardLimitDaily,
                helper: t.cardLimitMaximum(formatRupiah(data['maxDaily'] as int)),
                onChanged: () => setState(() {}),
              ),
              if (message != null) ErrorText(message),
              FilledButton(
                onPressed: ref.watch(onlineProvider) && rupiahOf(_each) > 0 && rupiahOf(_daily) > 0
                    ? () => save({'p_each': rupiahOf(_each), 'p_daily': rupiahOf(_daily)})
                    : null,
                child: Text(t.next),
              ),
            ],
          );
        },
      ),
    );
  }
}

class UnblockCardScreen extends StatelessWidget {
  const UnblockCardScreen({super.key});

  @override
  Widget build(BuildContext context) => SettingFlow(
    title: L10n.of(context).cardUnblock,
    function: 'unblock_card',
    doneTitle: L10n.of(context).cardUnblocked,
  );
}

/// What a customer allows themselves in one day, on top of the bank's limits.
class DailyLimitScreen extends ConsumerStatefulWidget {
  const DailyLimitScreen({super.key});

  @override
  ConsumerState<DailyLimitScreen> createState() => _DailyLimitScreenState();
}

class _DailyLimitScreenState extends ConsumerState<DailyLimitScreen> {
  final _limit = TextEditingController();

  @override
  void dispose() {
    _limit.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    final online = ref.watch(onlineProvider);
    return SettingFlow(
      title: t.dailyLimit,
      function: 'set_daily_limit',
      doneTitle: t.dailyLimitSaved,
      builder: (save, message) => AsyncBody(
        value: ref.watch(dailyLimitProvider),
        onRetry: () => ref.invalidate(dailyLimitProvider),
        builder: (data) {
          final limit = data['limit'] as int?;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 20,
            children: [
              Text(t.dailyLimitBody, style: context.text.bodyMedium),
              Panel(
                child: Column(
                  children: [
                    DetailRow(
                      t.dailyLimitNow,
                      limit == null ? t.dailyLimitOff : formatRupiah(limit),
                      strong: true,
                    ),
                    DetailRow(t.dailyLimitUsed, formatRupiah(data['used'] as int)),
                    DetailRow(t.dailyLimitBank, formatRupiah(data['bankLimit'] as int)),
                  ],
                ),
              ),
              AmountField(
                controller: _limit,
                label: t.dailyLimitNew,
                error: message,
                onChanged: () => setState(() {}),
              ),
              FilledButton(
                onPressed: online && rupiahOf(_limit) > 0
                    ? () => save({'p_limit': rupiahOf(_limit)})
                    : null,
                child: Text(t.dailyLimitSave),
              ),
              if (limit != null)
                OutlinedButton(
                  onPressed: online ? () => save(const {'p_limit': null}) : null,
                  child: Text(t.dailyLimitRemove),
                ),
            ],
          );
        },
      ),
    );
  }
}
