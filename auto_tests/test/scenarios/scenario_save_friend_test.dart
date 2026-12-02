import 'package:test/test.dart';

import '../test_fixtures.dart';
import '../test_helper.dart';

void main() {
  test(
    'Friend identity survives SDK teardown and reload',
    () async {
      await setupTestEnvironment();
      addTearDown(teardownTestEnvironment);
      final dataDir = await getTestDataDir('saved-friend');
      addTearDown(() => cleanupTestDataDir('saved-friend'));
      if (shouldRunVirtual) await VirtualClock.enableEarly();
      final scenario = await createTestScenario(['alice', 'bob']);
      addTearDown(scenario.dispose);
      final alice = scenario.getNode('alice')!;
      final bob = scenario.getNode('bob')!;
      await Future.wait([alice.initSDK(initPath: dataDir), bob.initSDK()]);
      if (shouldRunVirtual) await VirtualClock.enableForScenario(scenario);
      await Future.wait([alice.login(), bob.login()]);
      await configureLocalBootstrapVirtual(scenario);
      await establishFriendshipVirtual(scenario, alice, bob);
      final peer = bob.getPublicKey();
      expect(
        await alice.getFriendList(useCache: false),
        contains(startsWith(peer)),
      );

      await alice.logout();
      await alice.unInitSDK();
      await alice.initSDK(initPath: dataDir);
      if (shouldRunVirtual) await VirtualClock.enableForScenario(scenario);
      await alice.login();
      expect(
        await alice.getFriendList(useCache: false),
        contains(startsWith(peer)),
      );
    },
    timeout: const Timeout(Duration(seconds: 120)),
  );
}
