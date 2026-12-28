import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../bank_data.dart';
import '../dates.dart';
import '../l10n/l10n.dart';
import '../messages.dart';
import '../quick_unlock.dart';
import '../sandbox.dart';
import '../theme/theme.dart';
import '../widgets/async_body.dart';
import '../widgets/flow_page.dart';
import '../widgets/layout.dart';
import '../widgets/pin_pad.dart';
import '../widgets/screen.dart';
import '../widgets/states.dart';

/// The way to these screens, on the profile.
class SecurityLinks extends StatelessWidget {
  const SecurityLinks({super.key});

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    Widget link(String title, IconData icon, String path) => ListTile(
      leading: Icon(icon, color: context.colors.primary),
      title: Text(title, style: context.text.bodyLarge),
      trailing: Icon(Icons.chevron_right, color: context.colors.mutedText),
      onTap: () => context.push(path),
    );
    return Section(
      title: t.security,
      child: Panel(
        padding: EdgeInsets.zero,
        child: Column(
          children: [
            link(t.changePin, Icons.pin_outlined, '/change-pin'),
            link(t.quickUnlock, Icons.fingerprint, '/quick-unlock'),
            link(t.dailyLimit, Icons.speed_outlined, '/daily-limit'),
            link(t.devices, Icons.devices_outlined, '/devices'),
          ],
        ),
      ),
    );
  }
}

enum _Step { old, choose, repeat, done, unknown }

/// The old PIN, then the new one twice. Only the server knows either of them.
class ChangePinScreen extends ConsumerStatefulWidget {
  const ChangePinScreen({super.key});

  @override
  ConsumerState<ChangePinScreen> createState() => _ChangePinScreenState();
}

class _ChangePinScreenState extends ConsumerState<ChangePinScreen> {
  _Step _step = .old;
  String _old = '';
  String _new = '';
  String? _message;

  void _go(_Step step, [String? message]) => setState(() {
    _step = step;
    _message = message;
  });

  Future<void> _enter(String pin) async {
    final t = L10n.of(context);
    switch (_step) {
      case .old:
        final reply = await _call('check_pin', {'p_pin': pin});
        if (!mounted) return;
        if (reply['code'] != 'ok') return _go(.old, replyMessage(context, reply));
        _old = pin;
        _go(.choose);
      case .choose:
        if (pin == _old) return _go(.choose, t.pinSame);
        _new = pin;
        _go(.repeat);
      case .repeat:
        if (pin != _new) return _go(.choose, t.pinDifferent);
        final reply = await _call('change_pin', {'p_old': _old, 'p_new': _new});
        if (!mounted) return;
        switch (reply['code']) {
          case 'ok':
            ref.invalidate(sandboxProvider);
            _go(.done);
          // No answer came, so it may have changed.
          case 'offline':
            _go(.unknown);
          default:
            _go(.old, replyMessage(context, reply));
        }
      case .done || .unknown:
        break;
    }
  }

  Future<Json> _call(String function, Json args) async {
    try {
      return await ref.read(bankProvider).call(function, args);
    } on ApiException catch (error) {
      return {'code': error.problem.name};
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    final online = ref.watch(onlineProvider);
    return FlowPage(
      title: t.changePin,
      children: switch (_step) {
        .done => [
          StateMessage(kind: .done, title: t.pinChanged, body: t.pinChangedBody),
          const SizedBox(height: 20),
          FilledButton(onPressed: () => leaveFlow(context), child: Text(t.finish)),
        ],
        .unknown => [
          StateMessage(kind: .waiting, title: t.pinUnknown, body: t.pinUnknownBody),
          const SizedBox(height: 20),
          OutlinedButton(onPressed: () => _go(.old), child: Text(t.tryAgainPin)),
        ],
        _ => [
          Text(switch (_step) {
            .old => t.pinOld,
            .choose => t.pinNew,
            _ => t.pinRepeat,
          }, style: context.text.titleMedium),
          if (_step == .choose) ...[
            const SizedBox(height: 4),
            Text(
              t.pinNotReal,
              style: context.text.bodyMedium!.copyWith(color: context.colors.mutedText),
            ),
          ],
          const SizedBox(height: 24),
          PinPad(
            // Each step starts with an empty field.
            key: ValueKey(_step),
            onDone: _enter,
            enabled: online,
            showHint: _step == .old,
            message: online ? _message : t.needConnection,
          ),
        ],
      },
    );
  }
}

/// Opening the app with a finger or face. Money still asks for the PIN.
class QuickUnlockScreen extends ConsumerStatefulWidget {
  const QuickUnlockScreen({super.key});

  @override
  ConsumerState<QuickUnlockScreen> createState() => _QuickUnlockScreenState();
}

class _QuickUnlockScreenState extends ConsumerState<QuickUnlockScreen> {
  /// The phone recognized the customer, so the PIN is next.
  bool _confirmed = false;
  bool _busy = false;
  String? _message;

  Future<void> _confirm() async {
    final t = L10n.of(context);
    setState(() {
      _busy = true;
      _message = null;
    });
    final confirmed = await ref.read(biometricsProvider).confirm(t);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _confirmed = confirmed;
      _message = confirmed ? null : t.quickUnlockNotConfirmed;
    });
  }

  Future<void> _turnOn(String pin) async {
    final reply = await ref.read(quickUnlockProvider.notifier).turnOn(pin);
    if (!mounted) return;
    setState(() {
      _confirmed = reply['code'] != 'ok';
      _message = reply['code'] == 'ok' ? null : replyMessage(context, reply);
    });
  }

  Future<void> _turnOff() async {
    setState(() => _busy = true);
    final reply = await ref.read(quickUnlockProvider.notifier).turnOff();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _message = reply['code'] == 'ok' ? null : replyMessage(context, reply);
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    final online = ref.watch(onlineProvider);
    final on = ref.watch(quickUnlockProvider).value != null;
    return FlowPage(
      title: t.quickUnlock,
      children: [
        AsyncBody(
          value: ref.watch(biometricsReadyProvider),
          onRetry: () => ref.invalidate(biometricsReadyProvider),
          rows: 2,
          builder: (ready) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 20,
            children: [
              if (on) ...[
                StateMessage(kind: .done, title: t.quickUnlockOn, body: t.quickUnlockBody),
                OutlinedButton(
                  onPressed: online && !_busy ? _turnOff : null,
                  child: Text(t.quickUnlockTurnOff),
                ),
              ] else if (!ready)
                StateMessage(kind: .empty, title: t.quickUnlockNone, body: t.quickUnlockNoneBody)
              else if (_confirmed) ...[
                Text(t.quickUnlockPin, style: context.text.titleMedium),
                PinPad(
                  onDone: _turnOn,
                  enabled: online,
                  message: online ? _message : t.needConnection,
                ),
              ] else ...[
                Text(t.quickUnlockBody, style: context.text.bodyMedium),
                FilledButton.icon(
                  onPressed: online && !_busy ? _confirm : null,
                  icon: const Icon(Icons.fingerprint),
                  label: Text(t.quickUnlockTurnOn),
                ),
              ],
              if (_message case final message? when !_confirmed) ErrorText(message),
            ],
          ),
        ),
      ],
    );
  }
}

/// Where this customer is signed in.
class DevicesScreen extends ConsumerStatefulWidget {
  const DevicesScreen({super.key});

  @override
  ConsumerState<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends ConsumerState<DevicesScreen> {
  bool _busy = false;
  Json? _refusal;

  Future<void> _do(String function, [Json args = const {}]) async {
    setState(() {
      _busy = true;
      _refusal = null;
    });
    Json reply;
    try {
      reply = await ref.read(bankProvider).call(function, args);
    } on ApiException catch (error) {
      reply = {'code': error.problem.name};
    }
    if (!mounted) return;
    ref.invalidate(devicesProvider);
    setState(() {
      _busy = false;
      // Already gone is what the visitor wanted.
      _refusal = const {'ok', 'not_found'}.contains(reply['code']) ? null : reply;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    final online = ref.watch(onlineProvider);
    final muted = context.text.bodySmall!.copyWith(color: context.colors.mutedText);
    return FlowPage(
      title: t.devices,
      children: [
        AsyncBody(
          value: ref.watch(devicesProvider),
          onRetry: () => ref.invalidate(devicesProvider),
          builder: (devices) {
            final mine = devices.firstWhere((d) => d['current'] as bool, orElse: () => const {});
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 20,
              children: [
                Panel(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final device in devices)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 12,
                            children: [
                              Icon(_icon(device['platform']), color: context.colors.primary),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  spacing: 4,
                                  children: [
                                    Text(
                                      _name(t, device['platform']),
                                      style: context.text.bodyLarge,
                                    ),
                                    Text(
                                      device['current'] as bool
                                          ? t.thisDevice
                                          : t.lastUsed(
                                              formatDateTime(
                                                context,
                                                DateTime.parse(device['lastSeenAt'] as String),
                                              ),
                                            ),
                                      style: muted,
                                    ),
                                    if (device['isNew'] as bool)
                                      Text(
                                        t.newDevice,
                                        style: context.text.bodySmall!.copyWith(
                                          color: context.colors.waiting,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    if (!(device['current'] as bool))
                                      OutlinedButton(
                                        onPressed: online && !_busy
                                            ? () => _do('remove_device', {'p_id': device['id']})
                                            : null,
                                        child: Text(t.removeDevice),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                if (_refusal case final refusal?) ErrorText(replyMessage(context, refusal)),
                if (mine['isNew'] == true)
                  StateMessage(kind: .waiting, title: t.newDeviceTitle, body: t.newDeviceBody)
                else
                  Section(
                    title: t.simulateTitle,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 12,
                      children: [
                        Text(t.simulateBody, style: context.text.bodyMedium),
                        OutlinedButton(
                          onPressed: online && !_busy ? () => _do('simulate_new_device') : null,
                          child: Text(t.simulateNewDevice),
                        ),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  static IconData _icon(Object? platform) => switch (platform) {
    'android' || 'ios' => Icons.smartphone,
    'web' => Icons.language,
    _ => Icons.computer,
  };

  static String _name(L10n t, Object? platform) => switch (platform) {
    'android' => 'Android',
    'ios' => 'iPhone',
    'windows' => 'Windows',
    'macos' => 'Mac',
    'linux' => 'Linux',
    _ => t.browser,
  };
}
