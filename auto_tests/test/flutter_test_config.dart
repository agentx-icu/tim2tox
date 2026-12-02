import 'dart:async';
import 'dart:io';

import 'test_fixtures.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  if (Platform.environment.containsKey('TIM2TOX_TEST_LIBRARY')) {
    setupNativeLibraryForTim2Tox();
  }
  await testMain();
}
