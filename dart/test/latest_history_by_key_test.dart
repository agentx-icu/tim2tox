import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tim2tox_dart/models/chat_message.dart';
import 'package:tim2tox_dart/utils/message_history_persistence.dart';

ChatMessage row(String id, String sender, int ticks) => ChatMessage(
  text: 'snapshot',
  fromUserId: sender,
  isSelf: false,
  timestamp: DateTime.utc(2026).add(Duration(seconds: ticks)),
  msgID: id,
);

void main() {
  test(
    'latest rows per requested key merge recent history and a streaming archive',
    () async {
      final dir = await Directory.systemTemp.createTemp('latest-history-test-');
      addTearDown(() => dir.delete(recursive: true));
      final persistence = MessageHistoryPersistence(historyDirectory: dir.path);
      addTearDown(persistence.dispose);
      await File('${dir.path}/chat.archive.jsonl').writeAsString(
        [
          row('old-a', 'A', 1),
          row('wanted-b', 'B', 5),
          row('new-a', 'A', 8),
          row('older-b', 'B', 2),
          row('unwanted', 'C', 9),
          row('tie-low', 'B', 5),
        ].map((item) => jsonEncode(item.toJson())).join('\n'),
      );
      await persistence.appendHistory('chat', row('latest-a', 'A', 9));
      await persistence.appendHistory('chat', row('old-live-b', 'B', 3));

      final latest = await persistence.latestHistoryByKey(
        'chat',
        keys: {'A', 'B'},
        keyOf: (message) => message.fromUserId,
      );
      expect(latest.map((key, value) => MapEntry(key, value.msgID)), {
        'A': 'latest-a',
        'B': 'wanted-b',
      });
    },
  );

  test('cancellation discards results of an in-flight archive scan', () async {
    final dir = await Directory.systemTemp.createTemp('latest-history-test-');
    addTearDown(() => dir.delete(recursive: true));
    final persistence = MessageHistoryPersistence(historyDirectory: dir.path);
    addTearDown(persistence.dispose);
    await File('${dir.path}/chat.archive.jsonl').writeAsString(
      [
        row('first', 'A', 1),
        row('second', 'A', 2),
      ].map((item) => jsonEncode(item.toJson())).join('\n'),
    );
    var current = true;
    final latest = await persistence.latestHistoryByKey(
      'chat',
      keys: {'A'},
      isCurrent: () => current,
      keyOf: (message) {
        current = false;
        return message.fromUserId;
      },
    );
    expect(latest, isEmpty);
  });
}
