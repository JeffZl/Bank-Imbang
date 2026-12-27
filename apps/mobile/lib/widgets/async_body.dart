import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../l10n/l10n.dart';
import '../session.dart';
import 'states.dart';

/// Loading, error, and offline in one place. Data that is already there stays
/// on screen while newer data loads.
class AsyncBody<T> extends StatelessWidget {
  const AsyncBody({
    required this.value,
    required this.onRetry,
    required this.builder,
    this.rows = 3,
    super.key,
  });

  final AsyncValue<T> value;
  final VoidCallback onRetry;
  final Widget Function(T data) builder;
  final int rows;

  @override
  Widget build(BuildContext context) {
    if (value case AsyncValue(hasValue: true, :final value)) return builder(value as T);
    if (value.isLoading || !value.hasError) return LoadingRows(rows: rows);
    final t = L10n.of(context);
    final offline = switch (value.error) {
      ApiException(problem: .offline) || SessionException(problem: .offline) => true,
      _ => false,
    };
    return StateMessage(
      kind: offline ? .offline : .error,
      title: offline ? t.offlineTitle : t.loadFailedTitle,
      body: switch (value.error) {
        SessionException(problem: .rateLimited) => t.sessionRateLimited,
        SessionException(problem: .unconfigured) => t.sessionUnconfigured,
        SessionException(problem: .failed) => t.sessionFailed,
        _ when offline => t.needConnection,
        _ => t.loadFailedBody,
      },
      action: OutlinedButton(onPressed: onRetry, child: Text(t.retry)),
    );
  }
}
