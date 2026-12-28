import 'package:bank_imbang/api.dart';
import 'package:bank_imbang/app.dart';
import 'package:bank_imbang/session.dart';
import 'package:bank_imbang/settings.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Runs on a real device against the development server. `pnpm test:android`
/// starts it, switches airplane mode when a line starting with "HOST:" asks for
/// it, and removes the sandbox afterwards.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('airplane mode in the middle of a transfer never sends money twice', (tester) async {
    await initializeSupabase();
    final server = _CuttingServer(ProviderContainer().read(bankServerProvider));
    final preferences = await loadPreferences();
    Widget app() => ProviderScope(
      key: UniqueKey(),
      retry: (_, _) => null,
      overrides: [
        preferencesProvider.overrideWithValue(preferences),
        bankServerProvider.overrideWithValue(server),
      ],
      child: const BankApp(),
    );

    Future<void> until(Finder finder, {int seconds = 60}) async {
      final end = DateTime.now().add(Duration(seconds: seconds));
      while (finder.evaluate().isEmpty) {
        if (DateTime.now().isAfter(end)) {
          final shown = find.byType(Text).evaluate().map((e) => (e.widget as Text).data);
          fail('$finder did not appear. On screen: $shown');
        }
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pump(const Duration(milliseconds: 400));
    }

    Future<void> tap(Finder finder) async {
      await until(finder);
      await tester.ensureVisible(finder.first);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(finder.first);
      await tester.pump(const Duration(milliseconds: 400));
    }

    Future<void> send(String amount) async {
      await tap(find.widgetWithText(FilledButton, 'Transfer'));
      await tap(find.text('Sari Wijaya'));
      await until(find.text('How much?'));
      await tester.enterText(find.byType(TextField).first, amount);
      await tester.pump(const Duration(milliseconds: 200));
      await tap(find.text('Continue'));
      await tap(find.textContaining('Send Rp'));
      for (final digit in '123456'.split('')) {
        await tap(find.widgetWithText(OutlinedButton, digit));
      }
    }

    await preferences.setString('locale', 'en');
    await tester.pumpWidget(app());
    await tap(find.text('Start demo'));
    debugPrint('HOST: user ${Supabase.instance.client.auth.currentUser!.id}');
    await tap(find.text('Budi Santoso'));
    await until(find.text('Hello, Budi Santoso'));
    expect(find.text('Rp125.750.000'), findsWidgets);

    // 1. A normal transfer.
    await send('150000');
    await until(find.text('Transfer complete'));
    await tap(find.text('Done'));
    await until(find.text('Rp125.600.000'));

    // 2. The network goes before the request can leave the phone.
    server.cut = _Cut.before;
    await send('200000');
    await until(find.text('Status not known yet'));
    expect(find.textContaining('No connection'), findsWidgets);
    await _host('online');
    await until(find.text('Transfer not sent'));
    await tap(find.text('Done'));
    await until(find.text('Rp125.600.000'));

    // 3. The bank carries it out, but the network goes before the answer. Then
    // the app is closed and opened again, still without a connection.
    server.cut = _Cut.after;
    await send('50000000');
    await until(find.text('Status not known yet'));
    await tester.pumpWidget(app());
    await until(find.text('Hello, Budi Santoso'));
    await until(find.text('Status not known yet'));
    await _host('online');
    await until(find.text('Transfer under review'));
    await until(find.text('Rp75.600.000'));
    expect(server.requests, 3);
  }, timeout: const Timeout(Duration(minutes: 4)));
}

enum _Cut { before, after }

/// Asks the computer running the test to switch the phone's network.
Future<void> _host(String state) async {
  debugPrint('HOST: $state');
  await Future<void>.delayed(const Duration(seconds: 3));
}

/// The real server, with airplane mode switched on around one request.
class _CuttingServer implements BankServer {
  _CuttingServer(this._server);

  final BankServer _server;
  _Cut? cut;
  int requests = 0;

  @override
  Stream<String?> listen(String channel) => _server.listen(channel);

  @override
  Future<Json> call(String function, Json args) async {
    if (function != 'request_transfer') return _server.call(function, args);
    requests++;
    final now = cut;
    cut = null;
    if (now == .before) await _host('offline');
    final reply = await _server.call(function, args);
    if (now == .after) {
      await _host('offline');
      throw const ApiException(.offline);
    }
    return reply;
  }
}
