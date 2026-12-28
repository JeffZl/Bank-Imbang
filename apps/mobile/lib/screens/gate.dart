import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../l10n/l10n.dart';
import '../messages.dart';
import '../sandbox.dart';
import '../session.dart';
import '../theme/theme.dart';
import '../widgets/async_body.dart';
import '../widgets/layout.dart';
import '../widgets/screen.dart';

/// Bank screens open once the visitor has a sandbox and has chosen a person.
class SandboxGate extends ConsumerWidget {
  const SandboxGate({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sandbox = ref.watch(sandboxProvider);
    if (sandbox.value?.person != null) return child;
    // The same page as the shell or on its own, so it brings its own surface.
    return Material(
      color: context.colors.background,
      child: sandbox.hasValue
          ? sandbox.value == null
                ? const _StartScreen()
                : _PersonScreen(sandbox.value!)
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                AsyncBody(
                  value: sandbox,
                  // Signs in again when that was the problem.
                  onRetry: () => ref.invalidate(
                    ref.read(sessionProvider).hasError ? sessionProvider : sandboxProvider,
                  ),
                  builder: (_) => const SizedBox.shrink(),
                ),
              ],
            ),
    );
  }
}

class _StartScreen extends StatelessWidget {
  const _StartScreen();

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    return ScreenBody(
      title: t.startTitle,
      children: [
        Text(t.startBody, style: context.text.bodyMedium),
        const SizedBox(height: 20),
        const _StartButton(),
        const SizedBox(height: 32),
        const JoinForm(),
      ],
    );
  }
}

class _StartButton extends ConsumerStatefulWidget {
  const _StartButton();

  @override
  ConsumerState<_StartButton> createState() => _StartButtonState();
}

class _StartButtonState extends ConsumerState<_StartButton> {
  bool _busy = false;
  Json? _refusal;

  Future<void> _start() async {
    setState(() => _busy = true);
    final reply = await ref.read(sandboxProvider.notifier).start();
    if (mounted) {
      setState(() {
        _busy = false;
        _refusal = reply['code'] == 'ok' ? null : reply;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        FilledButton(
          onPressed: _busy ? null : _start,
          child: Text(_busy ? t.starting : t.startDemo),
        ),
        if (_refusal case final refusal?) ErrorText(replyMessage(context, refusal)),
      ],
    );
  }
}

/// Joins the sandbox that the staff website shows a code for.
class JoinForm extends ConsumerStatefulWidget {
  const JoinForm({this.title, super.key});

  final String? title;

  @override
  ConsumerState<JoinForm> createState() => _JoinFormState();
}

class _JoinFormState extends ConsumerState<JoinForm> {
  static const _length = 6;
  final _code = TextEditingController();
  bool _busy = false;
  Json? _refusal;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _join() async {
    if (_busy || _code.text.length != _length) return;
    setState(() => _busy = true);
    final reply = await ref.read(sandboxProvider.notifier).join(_code.text);
    if (!mounted) return;
    if (reply['code'] == 'ok') _code.clear();
    setState(() {
      _busy = false;
      _refusal = reply['code'] == 'ok' ? null : reply;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    return Section(
      title: widget.title ?? t.codeTitle,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Text(t.codeBody, style: context.text.bodyMedium),
          TextField(
            controller: _code,
            enabled: !_busy,
            autocorrect: false,
            enableSuggestions: false,
            textCapitalization: TextCapitalization.characters,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp('[a-zA-Z0-9]')),
              LengthLimitingTextInputFormatter(_length),
              TextInputFormatter.withFunction(
                (_, value) => value.copyWith(text: value.text.toUpperCase()),
              ),
            ],
            style: context.text.titleLarge!.copyWith(letterSpacing: 4),
            decoration: InputDecoration(
              labelText: t.codeLabel,
              errorText: switch (_refusal) {
                final refusal? => replyMessage(context, refusal),
                null => null,
              },
            ),
            onChanged: (_) => setState(() => _refusal = null),
            onSubmitted: (_) => _join(),
          ),
          OutlinedButton(
            onPressed: _busy || _code.text.length != _length ? null : _join,
            child: Text(_busy ? t.joining : t.join),
          ),
        ],
      ),
    );
  }
}

class _PersonScreen extends StatelessWidget {
  const _PersonScreen(this.sandbox);

  final Sandbox sandbox;

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    return ScreenBody(
      title: t.personTitle,
      children: [
        Text(t.personBody, style: context.text.bodyMedium),
        const SizedBox(height: 20),
        PersonChoice(sandbox),
      ],
    );
  }
}

/// Budi, Sari, or anyone the visitor added.
class PersonChoice extends ConsumerStatefulWidget {
  const PersonChoice(this.sandbox, {super.key});

  final Sandbox sandbox;

  @override
  ConsumerState<PersonChoice> createState() => _PersonChoiceState();
}

class _PersonChoiceState extends ConsumerState<PersonChoice> {
  bool _busy = false;
  Json? _refusal;

  Future<void> _choose(Person person) async {
    if (person == widget.sandbox.person) return;
    setState(() => _busy = true);
    final reply = await ref.read(sandboxProvider.notifier).choose(person);
    if (mounted) {
      setState(() {
        _busy = false;
        _refusal = reply['code'] == 'ok' ? null : reply;
      });
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 12,
    children: [
      Choices<Person?>(
        title: L10n.of(context).person,
        value: widget.sandbox.person,
        options: {for (final person in widget.sandbox.customers) person: person.name},
        onChanged: _busy ? null : (person) => _choose(person!),
      ),
      if (_refusal case final refusal?) ErrorText(replyMessage(context, refusal)),
      OutlinedButton(
        onPressed: _busy ? null : () => context.push('/open-account'),
        child: Text(L10n.of(context).openAccountNew),
      ),
    ],
  );
}
