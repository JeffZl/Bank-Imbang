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

/// Why something did not work, read aloud when it appears.
class ErrorText extends StatelessWidget {
  const ErrorText(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Text(message, style: context.text.bodyMedium!.copyWith(color: context.colors.error)),
  );
}
