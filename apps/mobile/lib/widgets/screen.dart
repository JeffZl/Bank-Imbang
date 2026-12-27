import 'package:material_ui/material_ui.dart';

import '../theme/theme.dart';

/// A scrolling screen with a title and even spacing.
class ScreenBody extends StatelessWidget {
  const ScreenBody({required this.title, required this.children, super.key});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(16, 20, 16, 32),
    children: [
      Semantics(header: true, child: Text(title, style: context.text.titleLarge)),
      const SizedBox(height: 16),
      ...children,
    ],
  );
}
