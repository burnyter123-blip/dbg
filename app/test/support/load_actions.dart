import 'package:flutter_test/flutter_test.dart';
import 'package:rdbg_app/app_state.dart';

import 'fake_backend.dart';

/// Does what the app does when it starts, but in real time.
Future<void> loadActions(WidgetTester tester, AppState state) async {
  await tester.runAsync(
    () => state.actions.load((state.platform as FakePlatform).data),
  );
  await tester.pump();
}
