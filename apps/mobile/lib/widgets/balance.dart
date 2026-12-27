import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import '../money.dart';
import '../theme/theme.dart';

/// The available balance, with a button to hide it.
class Balance extends StatelessWidget {
  const Balance({required this.amount, required this.hidden, required this.onToggle, super.key});

  final int amount;
  final bool hidden;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          t.availableBalance,
          style: context.text.bodySmall!.copyWith(color: context.colors.mutedText),
        ),
        Row(
          spacing: 8,
          children: [
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  hidden ? 'Rp••••••' : formatRupiah(amount),
                  semanticsLabel: hidden ? t.balanceHidden : null,
                  style: context.text.displayLarge!.money,
                ),
              ),
            ),
            IconButton(
              tooltip: hidden ? t.showBalance : t.hideBalance,
              onPressed: onToggle,
              icon: Icon(hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined),
            ),
          ],
        ),
      ],
    );
  }
}
