import 'dart:io';

import 'package:tencent_cloud_chat_sdk/tencent_cloud_chat_sdk_platform_interface.dart';
import 'package:test/test.dart';
import 'package:tim2tox_dart/sdk/tim2tox_sdk_platform.dart';

import '../test_fixtures.dart';
import '../test_helper.dart';

void main() {
  test(
    'Receiver cancels a pending file and sender reports transfer failure',
    () async {
      await setupTestEnvironment();
      addTearDown(teardownTestEnvironment);
      final root = await Directory.systemTemp.createTemp('tim2tox-cancel-');
      addTearDown(() => root.delete(recursive: true));
      if (shouldRunVirtual) await VirtualClock.enableEarly();
      final scenario = await createTestScenario(['alice', 'bob']);
      addTearDown(scenario.dispose);
      await scenario.initAllNodes();
      if (shouldRunVirtual) await VirtualClock.enableForScenario(scenario);
      final alice = scenario.getNode('alice')!;
      final bob = scenario.getNode('bob')!;
      await Future.wait([alice.login(), bob.login()]);
      await configureLocalBootstrapVirtual(scenario);
      await establishFriendshipVirtual(scenario, alice, bob);
      await pumpFriendConnectionVirtual(scenario, alice, bob);

      final platform =
          TencentCloudChatSdkPlatform.instance as Tim2ToxSdkPlatform;
      final service = platform.ffiService;
      final prefs = service.preferencesService!;
      final previousLimit = await prefs.getAutoDownloadSizeLimit();
      await prefs.setAutoDownloadSizeLimit(1);
      addTearDown(() => prefs.setAutoDownloadSizeLimit(previousLimit));
      final file = File('${root.path}/cancel_me.bin');
      final writer = await file.open(mode: FileMode.write);
      await writer.truncate(2 * 1024 * 1024);
      await writer.close();

      int? fileNumber;
      final requests = service.fileRequests.listen((event) {
        if (event.fileName == 'cancel_me.bin' &&
            event.instanceId == bob.testInstanceHandle) {
          fileNumber = event.fileNumber;
        }
      });
      addTearDown(requests.cancel);
      final failed = <String?>{};
      final completed = <String?>{};
      final progress = service.progressUpdates.listen((event) {
        if (event.isSend && event.received == event.total)
          completed.add(event.msgID);
      });
      addTearDown(progress.cancel);
      final messages = service.messages.listen((row) {
        if (row.isSelf && row.isFailed) failed.add(row.msgID);
      });
      addTearDown(messages.cancel);

      final outgoing = await alice.runWithInstanceAsync(
        () => service.sendFile(bob.getToxId(), file.path),
      );
      expect(outgoing?.msgID, isNotNull);
      await waitUntilWithVirtualPump(
        scenario,
        () => fileNumber != null,
        description: 'Bob receives a pending manual download',
      );
      await bob.runWithInstanceAsync(
        () => service.cancelFileTransfer(alice.getPublicKey(), fileNumber!),
      );
      await waitUntilWithVirtualPump(
        scenario,
        () => failed.contains(outgoing!.msgID),
        description: 'Alice observes the peer cancellation',
      );
      expect(completed, isNot(contains(outgoing!.msgID)));
    },
    timeout: const Timeout(Duration(seconds: 120)),
  );
}
