import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import '../widgets/screen.dart';
import '../widgets/states.dart';

/// Stands in for a screen that a later phase builds.
class NotReadyScreen extends StatelessWidget {
  const NotReadyScreen({required this.title, super.key});

  final String Function(L10n t) title;

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    return ScreenBody(
      title: title(t),
      children: [StateMessage(kind: .empty, title: t.notReadyTitle, body: t.notReadyBody)],
    );
  }
}
