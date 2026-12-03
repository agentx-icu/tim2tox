// Ported from c-toxcore scenario_conference_double_invite_test.c

import 'dart:async';

import 'package:test/test.dart';
import 'package:tencent_cloud_chat_sdk/native_im/adapter/tim_manager.dart';
import 'package:tencent_cloud_chat_sdk/tencent_cloud_chat_sdk_platform_interface.dart';
import 'package:tencent_cloud_chat_sdk/native_im/adapter/tim_group_manager.dart';
import 'package:tencent_cloud_chat_sdk/enum/group_member_filter_enum.dart';
import '../test_helper.dart';
import '../test_fixtures.dart';

void main() {
  group('Conference Double Invite Tests', () {
    late TestScenario scenario;

    setUpAll(() async {
      await setupTestEnvironment();
      if (shouldRunVirtual) await VirtualClock.enableEarly();
      scenario = await createTestScenario(['alice', 'bob']);
      await scenario.initAllNodes();
      if (shouldRunVirtual) await VirtualClock.enableForScenario(scenario);

      final alice = scenario.getNode('alice')!;
      final bob = scenario.getNode('bob')!;
      await Future.wait([alice.login(), bob.login()]);
      await waitUntil(() => alice.loggedIn && bob.loggedIn);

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
      'Second invite to already-joined conference is handled gracefully',
      () async {
        final alice = scenario.getNode('alice')!;
        final bob = scenario.getNode('bob')!;

        await establishFriendshipVirtual(
          scenario,
          alice,
          bob,
          timeout: const Duration(seconds: 20),
        );

        final createResult = await alice.runWithInstanceAsync(
          () => TencentCloudChatSdkPlatform.instance.createGroup(
            groupType: 'conference',
            groupName: 'Double Invite Conference',
          ),
        );
        expect(
          createResult.code,
          equals(0),
          reason: 'createGroup failed with code ${createResult.code}',
        );
        expect(createResult.data, isNotNull);
        final groupId = createResult.data!;

        final alicePublicKey = alice.getPublicKey().toUpperCase();
        final bobPublicKey = bob.getPublicKey().toUpperCase();
        bob.clearCallbackReceived('onGroupInvited');
        String? bobGroupId;
        for (var attempt = 1; attempt <= 3 && bobGroupId == null; attempt++) {
          final invite = await alice.runWithInstanceAsync(
            () => TIMGroupManager.instance.inviteUserToGroup(
              groupID: groupId,
              userList: [bobPublicKey],
            ),
          );
          expect(invite.code, 0, reason: invite.desc);
          try {
            await waitUntilWithVirtualPump(
              scenario,
              () => bob.callbackReceived['onGroupInvited'] == true,
              timeout: const Duration(seconds: 10),
              description: 'Bob receives the legacy conference invitation',
              advanceMs: 100,
            );
            bobGroupId = bob.getLastCallbackGroupId('onGroupInvited');
            expect(bobGroupId, isNotNull);
          } on TimeoutException {
            if (attempt == 3) rethrow;
          }
        }
        final joinResult = await bob.runWithInstanceAsync(
          () =>
              TIMManager.instance.joinGroup(groupID: bobGroupId!, message: ''),
        );
        expect(joinResult.code, 0, reason: joinResult.desc);

        await pumpGroupPeerDiscoveryVirtual(
          scenario,
          alice,
          bob,
          duration: const Duration(seconds: 5),
        );
        Future<List<String>> roster(TestNode node, String id) async {
          final list = await node.runWithInstanceAsync(
            () => TIMGroupManager.instance.getGroupMemberList(
              groupID: id,
              filter: GroupMemberFilterTypeEnum.V2TIM_GROUP_MEMBER_FILTER_ALL,
              nextSeq: '0',
            ),
          );
          expect(list.code, 0);
          return list.data?.memberInfoList
                  ?.map((member) => member.userID.toUpperCase())
                  .toList() ??
              [];
        }

        final timer = Stopwatch()..start();
        List<String> aliceRoster;
        List<String> bobRoster;
        do {
          await pumpGroupPeerDiscoveryVirtual(
            scenario,
            alice,
            bob,
            duration: const Duration(seconds: 1),
          );
          aliceRoster = await roster(alice, groupId);
          bobRoster = await roster(bob, bobGroupId!);
        } while ((aliceRoster.length < 2 || bobRoster.length < 2) &&
            timer.elapsed < const Duration(seconds: 20));
        final expected = unorderedEquals([alicePublicKey, bobPublicKey]);
        expect(aliceRoster, expected);
        expect(bobRoster, expected);

        final second = await alice.runWithInstanceAsync(
          () => TIMGroupManager.instance.inviteUserToGroup(
            groupID: groupId,
            userList: [bobPublicKey],
          ),
        );
        expect(second.code, 0, reason: second.desc);
        expect(
          second.data?.map((result) => result.memberID),
          unorderedEquals([bobPublicKey]),
        );

        await pumpTestTick(scenario, advanceMs: 3000, iterationsPerInstance: 1);
        expect(await roster(alice, groupId), expected);
        expect(await roster(bob, bobGroupId!), expected);
      },
      timeout: const Timeout(Duration(seconds: 90)),
    );
  });
}
