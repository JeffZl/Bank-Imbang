import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../bank_data.dart';
import '../l10n/l10n.dart';
import '../money.dart';
import '../screens/home_screen.dart';
import '../theme/theme.dart';
import 'layout.dart';

/// The whole rupiah typed in an [AmountField]. Zero while it is empty.
int rupiahOf(TextEditingController amount) => int.tryParse(amount.text.replaceAll('.', '')) ?? 0;

/// What an [AmountField] shows for an amount.
String typedRupiah(int amount) => formatRupiah(amount).substring(2);

class AmountField extends StatelessWidget {
  const AmountField({
    required this.controller,
    required this.onChanged,
    this.label,
    this.error,
    this.helper,
    this.autofocus = false,
    super.key,
  });

  final TextEditingController controller;
  final VoidCallback onChanged;
  final String? label;
  final String? error;
  final String? helper;
  final bool autofocus;

  @override
  // A node of its own. A single field on a screen would otherwise take the text
  // around it as its name.
  Widget build(BuildContext context) => Semantics(
    container: true,
    child: TextField(
      controller: controller,
      autofocus: autofocus,
      keyboardType: TextInputType.number,
      inputFormatters: [_RupiahFormatter()],
      style: context.text.titleLarge!.money,
      decoration: InputDecoration(
        labelText: label ?? L10n.of(context).amountLabel,
        prefixText: 'Rp',
        errorText: error,
        helperText: helper,
      ),
      onChanged: (_) => onChanged(),
    ),
  );
}

/// Dots while typing: 1250000 becomes 1.250.000.
class _RupiahFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final digits = newValue.text.replaceAll(RegExp('[^0-9]'), '');
    // Twelve digits is far above any limit and still an exact number.
    if (digits.length > 12) return oldValue;
    final amount = int.tryParse(digits);
    final text = amount == null || amount == 0 ? '' : typedRupiah(amount);
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}

/// Which account to use. Nothing to choose with only one.
class AccountChoices extends StatelessWidget {
  const AccountChoices({
    required this.accounts,
    required this.value,
    required this.onChanged,
    this.title,
    super.key,
  });

  final List<Account> accounts;
  final int? value;
  final void Function(int id) onChanged;
  final String? title;

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    if (accounts.length < 2) return const SizedBox.shrink();
    return Choices<int>(
      title: title ?? t.fromAccount,
      value: value ?? accounts.first.id,
      options: {
        for (final a in accounts)
          a.id: '${productName(t, a.product)} ${a.number}\n${formatRupiah(a.available)}',
      },
      onChanged: onChanged,
    );
  }
}
