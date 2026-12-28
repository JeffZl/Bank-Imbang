import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'l10n/l10n.dart';

/// The bank's clock is always Jakarta (UTC+7, no summer time), wherever the
/// phone is.
DateTime _jakarta(DateTime at) => at.toUtc().add(const Duration(hours: 7));

String _locale(BuildContext context) => Localizations.localeOf(context).toString();

String formatTime(BuildContext context, DateTime at) =>
    DateFormat.Hm(_locale(context)).format(_jakarta(at));

/// For lists: the bank's day, which can run ahead of the clock, and the time.
String formatShort(BuildContext context, String day, DateTime at) =>
    '${DateFormat.MMMd(_locale(context)).format(DateTime.parse(day))} ${formatTime(context, at)}';

/// Whether the bank had already moved on to another date.
bool isOtherDay(String day, DateTime at) => _jakarta(at).toIso8601String().substring(0, 10) != day;

String formatDateTime(BuildContext context, DateTime at) =>
    '${DateFormat.yMMMd(_locale(context)).add_Hm().format(_jakarta(at))} WIB';

/// A heading for one day: "Hari ini", "Kemarin", or the date.
String formatDay(BuildContext context, String day, DateTime now) {
  final t = L10n.of(context);
  final date = DateTime.parse('${day}T00:00:00Z');
  final today = _jakarta(now);
  final daysAgo = DateTime.utc(today.year, today.month, today.day).difference(date).inDays;
  return switch (daysAgo) {
    0 => t.today,
    1 => t.yesterday,
    _ => DateFormat.yMMMMd(_locale(context)).format(date),
  };
}

/// Percent a year, as the server says it: 3,25% or 3.25%.
String formatRate(BuildContext context, num rate) =>
    '${NumberFormat('0.##', _locale(context)).format(rate)}%';

/// A calendar day from the server, yyyy-mm-dd.
String formatDate(BuildContext context, String day) =>
    DateFormat.yMMMd(_locale(context)).format(DateTime.parse(day));

/// A month from its first day: "November 2026".
String formatMonth(BuildContext context, String day) =>
    DateFormat.yMMMM(_locale(context)).format(DateTime.parse(day));
