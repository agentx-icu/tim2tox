import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tencent_cloud_chat_sdk/enum/V2TimConversationListener.dart';
import 'package:tencent_cloud_chat_sdk/native_im/adapter/tim_manager.dart';
import 'package:tim2tox_dart/ffi/tim2tox_ffi.dart';
import 'package:tim2tox_dart/models/chat_message.dart';
import 'package:tim2tox_dart/sdk/tim2tox_sdk_platform.dart';
import 'package:tim2tox_dart/service/ffi_chat_service.dart';
import 'package:tim2tox_dart/utils/message_history_persistence.dart';

class _ColdReadPersistence extends MessageHistoryPersistence {
  _ColdReadPersistence({required super.historyDirectory});

  final started = Completer<void>();
  final emptyDiskSnapshot = Completer<List<ChatMessage>>();

  @override
  Future<List<ChatMessage>> loadHistory(String id, {Set<String>? quitGroups}) {
    if (!started.isCompleted) started.complete();
    return emptyDiskSnapshot.future;
  }

  @override
  Future<bool> historyFileExists(String conversationId) async => false;
}

class _HistoryPlatform extends Tim2ToxSdkPlatform {
  _HistoryPlatform({required super.ffiService});

  @override
  Future<void> addConversationListener({
    required V2TimConversationListener listener,
  }) async {}
}

class _TestClock extends TIMManager {
  @override
  int getServerTime() => 1;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('an empty cold read preserves messages appended before it finishes',
      () async {
    final originalManager = TIMManager.instance;
    TIMManager.instance = _TestClock();
    addTearDown(() => TIMManager.instance = originalManager);
    final dir = await Directory.systemTemp.createTemp('tim2tox-history-read-');
    addTearDown(() => dir.delete(recursive: true));
    final persistence = _ColdReadPersistence(historyDirectory: dir.path);
    addTearDown(persistence.dispose);
    final platform = _HistoryPlatform(
      ffiService: FfiChatService(
        messageHistoryPersistence: persistence,
        ffiForTesting: Tim2ToxFfi.forTesting(),
      ),
    );
    addTearDown(platform.dispose);
    final peer = 'A' * 64;
    final response =
        platform.getHistoryMessageListV2(getType: 4, userID: peer, count: 20);
    await persistence.started.future;
    final saved = persistence.appendHistory(
      peer,
      ChatMessage(
        text: 'sent while the initial history read was in flight',
        fromUserId: 'self',
        isSelf: true,
        timestamp: DateTime.now(),
        msgID: 'sent-during-read',
      ),
    );
    persistence.emptyDiskSnapshot.complete([]);

    final page = await response;
    expect(page.code, 0, reason: page.desc);
    expect(page.data!.messageList!.map((message) => message.msgID),
        ['sent-during-read']);
    expect(persistence.getHistory(peer).map((message) => message.msgID),
        ['sent-during-read']);
    await saved;
    expect(await File('${dir.path}/$peer.json').exists(), isTrue);

    await persistence.clearHistory(peer);
    final cleared = await platform.getHistoryMessageListV2(
        getType: 4, userID: peer, count: 20);
    expect(cleared.code, 0, reason: cleared.desc);
    expect(cleared.data!.messageList, isEmpty);
  });
}
