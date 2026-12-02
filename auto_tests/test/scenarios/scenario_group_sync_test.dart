// Group Sync Test — virtual-clock variant
//
// Tests group synchronization: topic sync, member list sync.
// Reference: c-toxcore/auto_tests/scenarios/scenario_group_sync_test.c

import 'package:test/test.dart';
import 'package:tencent_cloud_chat_sdk/native_im/adapter/tim_manager.dart';
import 'package:tencent_cloud_chat_sdk/native_im/adapter/tim_group_manager.dart';
import 'package:tencent_cloud_chat_sdk/native_im/adapter/tim_message_manager.dart';
import 'package:tencent_cloud_chat_sdk/enum/V2TimAdvancedMsgListener.dart';
import 'package:tencent_cloud_chat_sdk/enum/group_member_filter_enum.dart';
import 'package:tencent_cloud_chat_sdk/models/v2_tim_group_info.dart';
import 'package:tencent_cloud_chat_sdk/tencent_cloud_chat_sdk_platform_interface.dart';
import 'package:tim2tox_dart/sdk/tim2tox_sdk_platform.dart';
import '../test_helper.dart';
import '../test_fixtures.dart';

void main() {
  group('Group Sync Tests', () {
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
      // Refresh the per-instance flag inherited from initAllNodes' early lease.
      if (shouldRunVirtual) await VirtualClock.enableForScenario(scenario);

      await Future.wait([alice.login(), bob.login()]);

      await waitUntil(() => alice.loggedIn && bob.loggedIn);

      // Configure local bootstrap via virtual-clock helper.
      await configureLocalBootstrapVirtual(scenario);
      await establishFriendshipVirtual(scenario, alice, bob);
      await pumpFriendConnectionVirtual(scenario, alice, bob);
    });

    tearDownAll(() async {
      await scenario.dispose();
      await teardownTestEnvironment();
    });

    test(
      'Both peers see the same members and Bob reads the changed topic',
      () async {
        final created = await alice.runWithInstanceAsync(
          () => TIMGroupManager.instance.createGroup(
            groupType: 'group',
            groupName: 'Sync fixture',
          ),
        );
        expect(created.code, 0);
        final groupId = created.data!;
        await inviteUserToGroupWithRetry(
          scenario,
          alice,
          bob,
          groupId,
          context: 'group sync',
          timeout: const Duration(seconds: 20),
        );
        final joined = await bob.runWithInstanceAsync(
          () => TIMManager.instance.joinGroup(groupID: groupId, message: ''),
        );
        expect(joined.code, 0);

        Future<List<String>> members(TestNode node) async {
          final result = await node.runWithInstanceAsync(
            () => TIMGroupManager.instance.getGroupMemberList(
              groupID: groupId,
              filter: GroupMemberFilterTypeEnum.V2TIM_GROUP_MEMBER_FILTER_ALL,
              nextSeq: '0',
            ),
          );
          expect(result.code, 0);
          return result.data?.memberInfoList
                  ?.map((member) => member.userID)
                  .toList() ??
              [];
        }

        final ready = Stopwatch()..start();
        List<String> aliceMembers;
        List<String> bobMembers;
        do {
          await pumpGroupPeerDiscoveryVirtual(
            scenario,
            alice,
            bob,
            duration: const Duration(seconds: 1),
          );
          aliceMembers = await members(alice);
          bobMembers = await members(bob);
        } while ((aliceMembers.length != 2 || bobMembers.length != 2) &&
            ready.elapsed < const Duration(seconds: 25));
        expect(aliceMembers, hasLength(2));
        expect(bobMembers, hasLength(2));
        // The roster reports self by account key and remote peers by their
        // NGC identity, so compare each remote entry to an inbound sender.
        String remoteMember(List<String> roster, TestNode self) {
          final selfKey = self.getPublicKey().toUpperCase();
          expect(roster.map((key) => key.toUpperCase()), contains(selfKey));
          return roster.singleWhere((key) => key.toUpperCase() != selfKey);
        }

        final bobGroupKey = remoteMember(aliceMembers, alice);
        final aliceGroupKey = remoteMember(bobMembers, bob);
        expect(aliceGroupKey, isNot(equals(bobGroupKey)));

        final platform =
            TencentCloudChatSdkPlatform.instance as Tim2ToxSdkPlatform;
        const fromAlice = 'Group roster sync check from Alice';
        const fromBob = 'Group roster sync check from Bob';
        final aliceReceived = <String>{};
        final bobReceived = <String>{};
        V2TimAdvancedMsgListener listenerFor(String text, Set<String> from) =>
            V2TimAdvancedMsgListener(
              onRecvNewMessage: (message) {
                if (message.groupID == groupId &&
                    message.textElem?.text == text &&
                    message.isSelf != true) {
                  from.add((message.sender ?? '').toUpperCase());
                }
              },
            );
        final aliceListener = listenerFor(fromBob, aliceReceived);
        final bobListener = listenerFor(fromAlice, bobReceived);
        alice.runWithInstance(
          () =>
              TIMMessageManager.instance.addAdvancedMsgListener(aliceListener),
        );
        addTearDown(
          () => alice.runWithInstance(
            () => TIMMessageManager.instance.removeAdvancedMsgListener(
              listener: aliceListener,
            ),
          ),
        );
        bob.runWithInstance(
          () => TIMMessageManager.instance.addAdvancedMsgListener(bobListener),
        );
        addTearDown(
          () => bob.runWithInstance(
            () => TIMMessageManager.instance.removeAdvancedMsgListener(
              listener: bobListener,
            ),
          ),
        );
        await alice.runWithInstanceAsync(
          () => platform.ffiService.sendGroupText(groupId, fromAlice),
        );
        await bob.runWithInstanceAsync(
          () => platform.ffiService.sendGroupText(groupId, fromBob),
        );
        await waitUntilWithVirtualPump(
          scenario,
          () => aliceReceived.isNotEmpty && bobReceived.isNotEmpty,
          description:
              'each native receive listener gets the other peer’s text',
        );
        expect(aliceReceived, {bobGroupKey.toUpperCase()});
        expect(bobReceived, {aliceGroupKey.toUpperCase()});

        const topic = 'Topic delivered to the other instance';
        final updated = await alice.runWithInstanceAsync(
          () => TIMGroupManager.instance.setGroupInfo(
            info: V2TimGroupInfo(
              groupID: groupId,
              groupType: 'group',
              notification: topic,
            ),
          ),
        );
        expect(updated.code, 0);
        final deadline = Stopwatch()..start();
        String? remoteTopic;
        do {
          await pumpTestTick(
            scenario,
            advanceMs: 1000,
            iterationsPerInstance: 20,
            wallSleep: const Duration(milliseconds: 50),
          );
          final remote = await bob.runWithInstanceAsync(
            () =>
                TIMGroupManager.instance.getGroupsInfo(groupIDList: [groupId]),
          );
          if (remote.data?.isNotEmpty == true)
            remoteTopic = remote.data!.single.groupInfo?.notification;
        } while (remoteTopic != topic &&
            deadline.elapsed < const Duration(seconds: 30));
        expect(remoteTopic, topic);
      },
      timeout: const Timeout(Duration(seconds: 120)),
    );
  });
}
