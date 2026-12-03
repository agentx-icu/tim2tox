import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:test/test.dart';
import 'package:tim2tox_dart/ffi/tim2tox_ffi.dart';
import 'package:tim2tox_dart/interfaces/group_identity_preferences_service.dart';
import 'package:tim2tox_dart/service/ffi_chat_service.dart';

import '../test_fixtures.dart';

void main() {
  test(
    'NGC rebinds the saved ID after a cold SDK restart (wall clock)',
    () async {
      await setupTestEnvironment();
      addTearDown(teardownTestEnvironment);
      final root = await Directory.systemTemp.createTemp('tim2tox-group-save-');
      addTearDown(() => root.delete(recursive: true));
      final profile = await Directory('${root.path}/profile').create();
      final prefsFile = File('${root.path}/group-prefs.json');
      final library = Tim2ToxFfi.open();

      FfiChatService newSession(_GroupPrefs prefs) => FfiChatService(
        preferencesService: prefs,
        historyDirectory: '${root.path}/history',
        fileRecvPath: '${root.path}/receive',
        queueFilePath: '${root.path}/queue.json',
        ffiForTesting: library,
      );

      final firstPrefs = _GroupPrefs(prefsFile);
      final first = newSession(firstPrefs);
      addTearDown(first.dispose);
      await first.init(profileDirectory: profile.path);
      await first.login(userId: 'group-save-fixture', userSig: '');
      final account = first.getSelfToxId();
      expect(account, hasLength(76));

      final groupId = await first.createGroup(
        'Cold start group',
        groupType: 'Private',
      );
      expect(groupId, isNotNull);
      final id = groupId!;
      await first.syncGroupIdentitiesFromNative();
      expect(await firstPrefs.getGroups(), {id});
      expect(await firstPrefs.getGroupType(id), 'Private');
      final chatId = await firstPrefs.getGroupChatId(id);
      expect(chatId, matches(RegExp(r'^[a-f0-9]{64}$', caseSensitive: false)));
      expect(first.canSetGroupTopic(id), isTrue);

      await first.dispose();
      expect(library.isInstanceInitialized(0), 0);
      expect(
        await File('${profile.path}/tox_profile.tox').length(),
        greaterThan(0),
      );

      final restarted = newSession(_GroupPrefs(prefsFile));
      addTearDown(restarted.dispose);
      await restarted.init(profileDirectory: profile.path);
      await restarted.login(userId: 'group-save-fixture', userSig: '');
      expect(restarted.getSelfToxId(), account);
      expect(restarted.knownGroups, {id});
      final relayPath = (await Directory(
        '${root.path}/bootstrap',
      ).create()).path.toNativeUtf8();
      final int bootstrap;
      try {
        bootstrap = library.createBootstrapInstanceNative(relayPath, 0);
      } finally {
        malloc.free(relayPath);
      }
      expect(bootstrap, greaterThan(0));
      addTearDown(() => library.destroyTestInstance(bootstrap));
      expect(library.getCurrentInstanceId(), 0);

      _bootstrapLoopback(library, from: 0, to: bootstrap);
      _bootstrapLoopback(library, from: bootstrap, to: 0);
      // Exercise the production SDK's background iterate and rejoin workers.
      // This scenario is recorded as wall-clock even in a RUN_VIRTUAL suite.
      final timer = Stopwatch()..start();
      while (timer.elapsed < const Duration(seconds: 30) &&
          (library.getSelfConnectionStatus() == 0 ||
              restarted.canSetGroupTopic(id) == null)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(library.getSelfConnectionStatus(), greaterThan(0));

      expect(restarted.getGroupChatId(id), chatId);
      // Query toxcore for the live group role. A metadata-only restoration
      // can return the stored chat ID but cannot answer this query.
      expect(restarted.canSetGroupTopic(id), isNotNull);
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );
}

void _bootstrapLoopback(
  Tim2ToxFfi library, {
  required int from,
  required int to,
}) {
  final host = '127.0.0.1'.toNativeUtf8();
  final dht = calloc<ffi.Int8>(65);
  try {
    expect(library.getDhtIdForInstanceNative(to, dht, 65), 64);
    final port = library.getUdpPort(to);
    expect(port, greaterThan(0));
    expect(library.addBootstrapNode(from, host, port, dht.cast<Utf8>()), 1);
  } finally {
    calloc.free(dht);
    malloc.free(host);
  }
}

class _GroupPrefs extends MockPreferencesService
    implements GroupIdentityPreferencesService {
  _GroupPrefs(this.file);

  final File file;

  Map<String, dynamic> _load() => file.existsSync()
      ? (jsonDecode(file.readAsStringSync()) as Map<String, dynamic>)
      : <String, dynamic>{};

  Future<void> _write(String key, Object value) async {
    // Keep fixture read/modify/write in one turn when native group callbacks
    // and the explicit sync both persist identity metadata.
    final data = _load();
    data[key] = value;
    file.writeAsStringSync(jsonEncode(data), flush: true);
  }

  @override
  Future<Set<String>> getGroups() async =>
      (_load()['groups'] as List<dynamic>? ?? const []).cast<String>().toSet();

  @override
  Future<void> setGroups(Set<String> groups) =>
      _write('groups', groups.toList());

  @override
  Future<String?> getGroupChatId(String id) async =>
      _load()['chat:$id'] as String?;

  @override
  Future<void> setGroupChatId(String id, String chatId) =>
      _write('chat:$id', chatId);

  @override
  Future<String?> getGroupType(String id) async =>
      _load()['type:$id'] as String?;

  @override
  Future<void> setGroupType(String id, String type) => _write('type:$id', type);

  @override
  Future<void> removeGroupIdentity(String id) async {
    final data = _load()
      ..remove('chat:$id')
      ..remove('type:$id');
    file.writeAsStringSync(jsonEncode(data), flush: true);
  }
}
