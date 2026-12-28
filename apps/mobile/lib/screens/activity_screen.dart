import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../bank_data.dart';
import '../dates.dart';
import '../l10n/l10n.dart';
import '../lock.dart';
import '../widgets/async_body.dart';
import '../widgets/layout.dart';
import '../widgets/screen.dart';
import '../widgets/states.dart';
import 'home_screen.dart';

class ActivityScreen extends ConsumerStatefulWidget {
  const ActivityScreen({super.key});

  @override
  ConsumerState<ActivityScreen> createState() => _ActivityScreenState();
}

class _ActivityScreenState extends ConsumerState<ActivityScreen> {
  bool _loadingMore = false;
  bool _failed = false;

  Future<void> _more() async {
    setState(() => _loadingMore = true);
    final ok = await ref.read(activityProvider.notifier).more();
    if (mounted) {
      setState(() {
        _loadingMore = false;
        _failed = !ok;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = L10n.of(context);
    final filter = ref.watch(activityFilterProvider);
    final filters = ref.read(activityFilterProvider.notifier);
    final online = ref.watch(onlineProvider);
    final now = ref.watch(clockProvider)();
    return RefreshIndicator(
      onRefresh: () => ref.refresh(activityProvider.future).then((_) {}, onError: (_) {}),
      child: ScreenBody(
        title: t.navActivity,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: () => context.push('/spending'),
              icon: const Icon(Icons.bar_chart),
              label: Text(t.spending),
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            // Searching needs the server.
            enabled: online,
            onChanged: filters.search,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              labelText: t.searchHint,
              prefixIcon: const Icon(Icons.search),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (value, label) in [
                (null, t.filterAll),
                ('in', t.filterIn),
                ('out', t.filterOut),
              ])
                ChoiceChip(
                  label: Text(label),
                  selected: filter.direction == value,
                  onSelected: online ? (_) => filters.direction(value) : null,
                ),
            ],
          ),
          const SizedBox(height: 20),
          AsyncBody(
            value: ref.watch(activityProvider),
            onRetry: () => ref.invalidate(activityProvider),
            rows: 6,
            builder: (page) {
              if (page.items.isEmpty) {
                return filter == (search: '', direction: null)
                    ? StateMessage(kind: .empty, title: t.emptyTitle, body: t.emptyBody)
                    : StateMessage(kind: .empty, title: t.noResultsTitle, body: t.noResultsBody);
              }
              final days = <String, List<ActivityItem>>{};
              for (final item in page.items) {
                (days[item.day] ??= []).add(item);
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 24,
                children: [
                  for (final MapEntry(key: day, value: items) in days.entries)
                    Section(title: formatDay(context, day, now), child: MovementList(items)),
                  if (_failed) ErrorText(t.loadMoreFailed),
                  if (page.next != null)
                    OutlinedButton(
                      onPressed: _loadingMore || !online ? null : _more,
                      child: Text(_loadingMore ? t.loading : t.loadMore),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
