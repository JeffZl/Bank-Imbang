import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../dates.dart';
import '../l10n/l10n.dart';
import '../lock.dart';
import '../messages.dart';
import '../sandbox.dart';
import '../theme/theme.dart';
import '../widgets/async_body.dart';
import '../widgets/flow_page.dart';
import '../widgets/layout.dart';
import '../widgets/screen.dart';

/// An invented person. The same seed is always the same person.
final _identityProvider = FutureProvider.autoDispose.family<Json, int>((ref, seed) async {
  final reply = await ref.read(bankProvider).call('new_identity', {'p_seed': seed});
  if (reply['code'] != 'ok') throw const ApiException(.failed);
  return reply;
});

/// Opens an account for an invented person. There is no field for real details
/// on purpose.
class OpenAccountScreen extends ConsumerStatefulWidget {
  const OpenAccountScreen({super.key});

  @override
  ConsumerState<OpenAccountScreen> createState() => _OpenAccountScreenState();
}

class _OpenAccountScreenState extends ConsumerState<OpenAccountScreen> {
  static final _random = Random.secure();
  static int _newSeed() => _random.nextInt(0x7fffffff);

  int _seed = _newSeed();
  bool _busy = false;
  Json? _refusal;

  Future<void> _open() async {
    setState(() {
      _busy = true;
      _refusal = null;
    });
    // The same seed never opens a second account, so trying again is safe.
    final reply = await ref.read(sandboxProvider.notifier).openAccount(_seed);
    if (!mounted) return;
    if (reply['code'] == 'ok') return context.go('/home');
    setState(() {
      _busy = false;
      _refusal = reply;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    return FlowPage(
      title: t.openAccount,
      canGoBack: !_busy,
      children: [
        Text(t.openAccountBody, style: context.text.bodyMedium),
        const SizedBox(height: 20),
        AsyncBody(
          value: ref.watch(_identityProvider(_seed)),
          onRetry: () => ref.invalidate(_identityProvider(_seed)),
          builder: (person) {
            final name = person['name'] as String;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 16,
              children: [
                Panel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 12,
                    children: [
                      Text(name, style: context.text.titleLarge),
                      DetailRow(
                        t.birthDate,
                        formatDay(
                          context,
                          person['birthDate'] as String,
                          ref.read(clockProvider)(),
                        ),
                      ),
                      DetailRow(t.nationalId, person['nationalId'] as String),
                    ],
                  ),
                ),
                OutlinedButton(
                  onPressed: _busy ? null : () => setState(() => _seed = _newSeed()),
                  child: Text(t.otherIdentity),
                ),
                Text(t.openAccountPin, style: context.text.bodyMedium),
                if (_refusal case final refusal?) ErrorText(replyMessage(context, refusal)),
                FilledButton(
                  onPressed: _busy ? null : _open,
                  child: Text(_busy ? t.openingAccount : t.openAccountFor(name)),
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}
