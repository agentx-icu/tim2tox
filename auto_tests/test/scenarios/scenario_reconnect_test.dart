/// Reconnect Test — virtual-clock variant
///
/// Mirrors scenario_reconnect_test.dart 1:1 but drives the harness via the
/// virtual-clock helpers (VirtualClock + pumpTestTick + *Virtual helpers).

import 'package:test/test.dart';
import 'package:tencent_cloud_chat_sdk/native_im/adapter/tim_manager.dart';
import 'package:ffi/ffi.dart';
import 'package:tim2tox_dart/ffi/tim2tox_ffi.dart';
import '../test_helper.dart';
import '../test_fixtures.dart';

void main() {
  group('Reconnect Tests', () {
    late TestScenario scenario;
    late TestNode alice;
    late TestNode bob;

    setUpAll(() async {
      await setupTestEnvironment();
      if (shouldRunVirtual) await VirtualClock.enableEarly();
      scenario = await createTestScenario(['alice', 'bob']);
      alice = scenario.getNode('alice')!;
      bob = scenario.getNode('bob')!;

      await scenario.initAllNodes();
      if (shouldRunVirtual) await VirtualClock.enableForScenario(scenario);

      await Future.wait([alice.login(), bob.login()]);
      await waitUntil(
        () => alice.loggedIn && bob.loggedIn,
        timeout: const Duration(seconds: 10),
        description: 'both nodes logged in',
      );

      await configureLocalBootstrapVirtual(scenario);
    });

    tearDownAll(() async {
      await scenario.dispose();
      await teardownTestEnvironment();
    });

    setUp(() async {
      // Most tests don't need cleanup since they use shared scenario
    });

    test(
      'Friend transport goes offline and reconnects for the same peer',
      () async {
        await establishFriendshipVirtual(
          scenario,
          alice,
          bob,
          timeout: const Duration(seconds: 45),
        );
        final aliceHandle = alice.testInstanceHandle!;
        final bobKey = bob.getPublicKey().toNativeUtf8();
        final ffi = Tim2ToxFfi.open();
        final int friendNumber;
        try {
          friendNumber = ffi.getFriendNumberByUserIdForInstanceNative(
            aliceHandle,
            bobKey,
          );
        } finally {
          malloc.free(bobKey);
        }
        expect(friendNumber, greaterThanOrEqualTo(0));

        int connection() =>
            ffi.getFriendConnectionStatusNative(aliceHandle, friendNumber);
        await waitUntilWithVirtualPump(
          scenario,
          () => connection() > 0,
          description: 'Alice sees Bob online before the interruption',
        );
        final aliceOnly = TestScenario(virtualMode: true)..nodes.add(alice);
        await waitUntilWithVirtualPump(
          aliceOnly,
          () => connection() == 0,
          timeout: const Duration(seconds: 90),
          description: 'Alice sees Bob offline while Bob stops iterating',
          advanceMs: 250,
        );
        await waitUntilWithVirtualPump(
          scenario,
          () => connection() > 0,
          timeout: const Duration(seconds: 90),
          description: 'Alice sees the same Bob reconnect after resuming',
        );
      },
      skip: shouldRunVirtual ? false : 'requires a controllable peer loop',
      timeout: const Timeout(Duration(seconds: 120)),
    );

    test(
      'Reconnection after logout and login',
      () async {
        // Logout
        await alice.logout();
        expect(alice.loggedIn, isFalse);

        // Login again
        await alice.login();
        expect(alice.loggedIn, isTrue);
        await configureLocalBootstrapVirtual(scenario);

        // Wait for connection to be restored after re-login. The virtual clock
        // continues across login/logout, so use the virtual variant.
        await waitForConnectionVirtual(
          scenario,
          alice,
          timeout: const Duration(seconds: 15),
        );

        final loginUser = alice.runWithInstance(
          () => TIMManager.instance.getLoginUser(),
        );
        expect(loginUser, equals(alice.userId));
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );
  });
}
