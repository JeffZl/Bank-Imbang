import 'package:bank_imbang/session.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

void main() {
  setUpAll(loadFonts);

  test('a first visit signs in once', () async {
    final backend = FakeBackend(users: ['new']);
    expect(await connect(backend), 'new');
    expect(backend.calls, ['signIn']);
  });

  test('a saved session is reused without signing in', () async {
    final backend = FakeBackend(hasSession: true, users: ['old']);
    expect(await connect(backend), 'old');
    expect(backend.calls, isEmpty);
  });

  test('a session whose user was deleted starts again', () async {
    final backend = FakeBackend(hasSession: true, users: [null, 'new']);
    expect(await connect(backend), 'new');
    expect(backend.calls, ['forget', 'signIn']);
  });

  test('it never loops when the server keeps refusing', () async {
    final backend = FakeBackend(hasSession: true, users: [null, null, 'never reached']);
    await expectLater(connect(backend), throwsA(isA<SessionException>()));
    expect(backend.calls, ['forget', 'signIn']);
  });

  testWidgets('a working session shows no notice', (tester) async {
    await pumpBank(tester, saved: {'locale': 'en'});
    expect(find.text('Try again'), findsNothing);
  });

  testWidgets('a failed sign-in is explained and can be tried again', (tester) async {
    final backend = FakeBackend(problem: SessionProblem.failed);
    await pumpBank(tester, saved: {'locale': 'en'}, backend: backend);
    expect(find.text('Could not connect to the simulation server.'), findsOneWidget);
    expect(backend.calls, ['signIn'], reason: 'it must not retry by itself');

    backend.problem = null;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Try again'), findsNothing);
  });
}
