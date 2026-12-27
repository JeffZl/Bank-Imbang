import 'package:material_ui/material_ui.dart';

import '../theme/theme.dart';

/// A plain surface with a border.
class Panel extends StatelessWidget {
  const Panel({required this.child, this.padding = const EdgeInsets.all(16), super.key});

  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Material(
    color: context.colors.surface,
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(
      side: BorderSide(color: context.colors.border),
      borderRadius: BorderRadius.circular(BankSize.radius),
    ),
    child: Padding(padding: padding, child: child),
  );
}

class Section extends StatelessWidget {
  const Section({required this.title, required this.child, this.action, super.key});

  final String title;
  final Widget child;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 12,
    children: [
      Row(
        children: [
          Expanded(
            child: Semantics(header: true, child: Text(title, style: context.text.titleMedium)),
          ),
          ?action,
        ],
      ),
      child,
    ],
  );
}

/// One column on a phone, two from tablet width.
class Columns extends StatelessWidget {
  const Columns(this.children, {this.gap = 16, super.key});

  final List<Widget> children;
  final double gap;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final columns = constraints.maxWidth >= 600 ? 2 : 1;
      final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [for (final child in children) SizedBox(width: width, child: child)],
      );
    },
  );
}

/// Text on the left and an amount on the right. The amount shrinks rather than
/// breaking, and takes at most half of the row.
class AmountRow extends StatelessWidget {
  const AmountRow({
    required this.children,
    required this.amount,
    this.trailing,
    this.crossAxisAlignment = CrossAxisAlignment.center,
    super.key,
  });

  final List<Widget> children;
  final Widget amount;
  final Widget? trailing;
  final CrossAxisAlignment crossAxisAlignment;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Row(
      crossAxisAlignment: crossAxisAlignment,
      spacing: 12,
      children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
        ),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: constraints.maxWidth * 0.5),
          child: FittedBox(fit: BoxFit.scaleDown, child: amount),
        ),
        ?trailing,
      ],
    ),
  );
}

/// A label and its value on one line.
class DetailRow extends StatelessWidget {
  const DetailRow(this.label, this.value, {this.strong = false, super.key});

  final String label;
  final String value;
  final bool strong;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: LayoutBuilder(
        builder: (context, constraints) => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 16,
          children: [
            // As wide as its text, so the value gets the rest of the line.
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: constraints.maxWidth * 0.45),
              child: Text(
                label,
                style: context.text.bodySmall!.copyWith(color: context.colors.mutedText),
              ),
            ),
            Expanded(
              child: Text(
                value,
                textAlign: TextAlign.end,
                style: context.text.bodySmall!.money.copyWith(
                  fontWeight: strong ? FontWeight.w600 : null,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// A list where one option is chosen.
class Choices<T> extends StatelessWidget {
  const Choices({
    required this.title,
    required this.value,
    required this.options,
    required this.onChanged,
    super.key,
  });

  final String title;
  final T value;
  final Map<T, String> options;

  /// Null while a choice cannot be made.
  final void Function(T value)? onChanged;

  @override
  Widget build(BuildContext context) => Section(
    title: title,
    child: Panel(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          for (final MapEntry(:key, value: label) in options.entries)
            Semantics(
              inMutuallyExclusiveGroup: true,
              checked: key == value,
              child: ListTile(
                title: Text(label, style: context.text.bodyLarge),
                trailing: key == value ? Icon(Icons.check, color: context.colors.primary) : null,
                onTap: onChanged == null ? null : () => onChanged!(key),
              ),
            ),
        ],
      ),
    ),
  );
}
