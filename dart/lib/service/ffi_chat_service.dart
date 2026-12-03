import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';
import 'package:ffi/ffi.dart' as pkgffi;
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'package:crypto/crypto.dart';
import '../ffi/tim2tox_ffi.dart';
import 'rendezvous_transport.dart';
import 'ffi_live_location_transport.dart';
import '../live_location/live_location.dart';
import '../models/chat_message.dart';
import '../models/send_control_result.dart';
import '../interfaces/preferences_service.dart';
import '../interfaces/extended_preferences_service.dart';
import '../interfaces/draft_preferences_service.dart';
import '../interfaces/group_identity_preferences_service.dart';
import '../interfaces/logger_service.dart';
import '../interfaces/bootstrap_service.dart';
import '../interfaces/scratch_file_service.dart';
import '../utils/conversation_id_utils.dart';
import '../utils/control_message_envelope.dart';
import '../utils/binary_replacement_history_hook.dart';
import '../utils/message_history_persistence.dart';
import '../utils/offline_message_queue_persistence.dart';
import '../utils/profile_storage_codec.dart';
import 'polling_event_ownership.dart';
import 'file_receive_cleanup.dart';
import 'file_receive_failure.dart';
import 'scratch_file_manager.dart';
import 'package:tencent_cloud_chat_sdk/native_im/bindings/native_library_manager.dart';
import 'package:tencent_cloud_chat_sdk/native_im/adapter/tim_message_manager.dart';
import 'package:tencent_cloud_chat_sdk/native_im/adapter/tim_group_manager.dart';
import 'package:tencent_cloud_chat_sdk/native_im/tools.dart';
import 'package:tencent_cloud_chat_sdk/models/v2_tim_callback.dart';

typedef _init_c = ffi.Int32 Function();
typedef _set_file_recv_dir_c = ffi.Int32 Function(ffi.Pointer<pkgffi.Utf8>);
typedef _login_c = ffi.Int32 Function(
    ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>);
// R-08: Async login callback (C signature for NativeCallable)
typedef _login_callback_native = ffi.Void Function(
    ffi.Int32 success,
    ffi.Int32 error_code,
    ffi.Pointer<pkgffi.Utf8> error_message,
    ffi.Pointer<ffi.Void> user_data);
typedef _add_friend_c = ffi.Int32 Function(
    ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>);
typedef _send_text_c = ffi.Int32 Function(
    ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>);
typedef _poll_text_c = ffi.Int32 Function(ffi.Pointer<ffi.Int8>, ffi.Int32);
typedef _get_login_user_c = ffi.Int32 Function(
    ffi.Pointer<ffi.Int8>, ffi.Int32);
typedef _uninit_c = ffi.Void Function();
typedef _get_friend_list_c = ffi.Int32 Function(
    ffi.Pointer<ffi.Int8>, ffi.Int32);
typedef _set_self_info_c = ffi.Int32 Function(
    ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>);
typedef _get_friend_apps_c = ffi.Int32 Function(
    ffi.Pointer<ffi.Int8>, ffi.Int32);
typedef _accept_friend_c = ffi.Int32 Function(ffi.Pointer<pkgffi.Utf8>);
typedef _delete_friend_c = ffi.Int32 Function(ffi.Pointer<pkgffi.Utf8>);
typedef _set_callback_c = ffi.Void Function(
    ffi.Pointer<ffi.NativeFunction<_event_cb_native>>, ffi.Pointer<ffi.Void>);
typedef _event_cb_native = ffi.Void Function(
    ffi.Int32, // event_type
    ffi.Pointer<pkgffi.Utf8>, // sender
    ffi.Pointer<ffi.Uint8>, // payload
    ffi.Int32, // payload_len
    ffi.Pointer<ffi.Void> // user
    );
typedef _set_typing_c = ffi.Int32 Function(ffi.Pointer<pkgffi.Utf8>, ffi.Int32);
typedef _create_group_c = ffi.Int32 Function(
    ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<ffi.Int8>, ffi.Int32);
typedef _join_group_c = ffi.Int32 Function(
    ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>);
typedef _send_group_text_c = ffi.Int32 Function(
    ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>);
typedef _send_c2c_custom_c = ffi.Int32 Function(
    ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<ffi.Uint8>, ffi.Int32);
typedef _send_group_custom_c = ffi.Int32 Function(
    ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<ffi.Uint8>, ffi.Int32);
typedef _send_file_c = ffi.Int32 Function(
    ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>);
typedef _file_control_c = ffi.Int32 Function(
    ffi.Pointer<pkgffi.Utf8>, ffi.Uint32, ffi.Int32);
typedef _get_self_connection_status_c = ffi.Int32 Function();
typedef _add_bootstrap_node_c = ffi.Int32 Function(
    ffi.Pointer<pkgffi.Utf8>, ffi.Int32, ffi.Pointer<pkgffi.Utf8>);
typedef _irc_connect_channel_c = ffi.Int32 Function(
    ffi.Pointer<pkgffi.Utf8>,
    ffi.Int32,
    ffi.Pointer<pkgffi.Utf8>,
    ffi.Pointer<pkgffi.Utf8>,
    ffi.Pointer<pkgffi.Utf8>,
    ffi.Pointer<pkgffi.Utf8>,
    ffi.Pointer<pkgffi.Utf8>,
    ffi.Int32,
    ffi.Pointer<pkgffi.Utf8>);
typedef _irc_disconnect_channel_c = ffi.Int32 Function(
    ffi.Pointer<pkgffi.Utf8>);
typedef _irc_send_message_c = ffi.Int32 Function(
    ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>);
typedef _irc_is_connected_c = ffi.Int32 Function(ffi.Pointer<pkgffi.Utf8>);
typedef _irc_load_library_c = ffi.Int32 Function(ffi.Pointer<pkgffi.Utf8>);
typedef _irc_unload_library_c = ffi.Int32 Function();
typedef _irc_is_library_loaded_c = ffi.Int32 Function();

// IRC callback types
typedef _irc_connection_status_callback_native = ffi.Void Function(
  ffi.Pointer<pkgffi.Utf8>, // channel
  ffi.Int32, // status
  ffi.Pointer<pkgffi.Utf8>, // message
  ffi.Pointer<ffi.Void>, // user_data
);
typedef _irc_user_list_callback_native = ffi.Void Function(
  ffi.Pointer<pkgffi.Utf8>, // channel
  ffi.Pointer<pkgffi.Utf8>, // users (comma-separated)
  ffi.Pointer<ffi.Void>, // user_data
);
typedef _irc_user_join_part_callback_native = ffi.Void Function(
  ffi.Pointer<pkgffi.Utf8>, // channel
  ffi.Pointer<pkgffi.Utf8>, // nickname
  ffi.Int32, // joined (1 if joined, 0 if parted)
  ffi.Pointer<ffi.Void>, // user_data
);
typedef _irc_set_connection_status_callback_c = ffi.Void Function(
  ffi.Pointer<ffi.NativeFunction<_irc_connection_status_callback_native>>,
  ffi.Pointer<ffi.Void>,
);
typedef _irc_set_user_list_callback_c = ffi.Void Function(
  ffi.Pointer<ffi.NativeFunction<_irc_user_list_callback_native>>,
  ffi.Pointer<ffi.Void>,
);
typedef _irc_set_user_join_part_callback_c = ffi.Void Function(
  ffi.Pointer<ffi.NativeFunction<_irc_user_join_part_callback_native>>,
  ffi.Pointer<ffi.Void>,
);

// Use Tim2ToxFfi from tim2tox_ffi.dart instead of defining a duplicate class here

// DHT nodes response callback type (matching tim2tox_ffi.dart)
typedef _dht_nodes_response_callback_native = ffi.Void Function(
  ffi.Pointer<pkgffi.Utf8>, // public_key (hex string)
  ffi.Pointer<pkgffi.Utf8>, // ip
  ffi.Uint16, // port
  ffi.Pointer<ffi.Void>, // user_data
);

// Global map for instance ID -> FfiChatService routing (for multi-instance support)
final Map<int, FfiChatService> _instanceServices = {};
final Object _instanceServicesLock = Object(); // Simple lock for thread safety
// Instance IDs that have registered (for multi-instance poll: single shared FfiChatService must poll all)
final Set<int> _knownInstanceIds = {};

// Single shared NativeCallable.listener for DHT nodes response. The C side is
// called on Tox's background event_thread, which has no Dart isolate; a
// synchronous Pointer.fromFunction would crash with "Cannot invoke native
// callback outside an isolate". A listener marshals the call to the isolate
// that created it. One instance is enough because the trampoline routes to
// the per-instance FfiChatService via the userData (instance_id) pointer.
ffi.NativeCallable<_dht_nodes_response_callback_native>?
    _dhtNodesResponseCallable;
ffi.Pointer<ffi.NativeFunction<_dht_nodes_response_callback_native>>
    _dhtNodesResponseNativeFunction() {
  _dhtNodesResponseCallable ??=
      ffi.NativeCallable<_dht_nodes_response_callback_native>.listener(
    _dhtNodesResponseTrampoline,
  );
  return _dhtNodesResponseCallable!.nativeFunction;
}

// Trampoline for DHT nodes response callback.
//
// Invoked by NativeCallable.listener — runs on the registering isolate's event
// loop, NOT on Tox's background event_thread. Because of the async hop, the
// C-side allocates heap copies of the hex public_key and IP strings via
// strdup() and transfers ownership here; we must free() them after reading.
// userData encodes the instance_id directly in the pointer address. Do not
// dereference it: listener callbacks may be queued after unregister, so a
// heap-owned pointer would be vulnerable to use-after-free.
@pragma('vm:entry-point')
void _dhtNodesResponseTrampoline(ffi.Pointer<pkgffi.Utf8> publicKeyPtr,
    ffi.Pointer<pkgffi.Utf8> ipPtr, int port, ffi.Pointer<ffi.Void> userData) {
  String? publicKey;
  String? ip;
  try {
    if (publicKeyPtr.address != 0) {
      publicKey = publicKeyPtr.cast<pkgffi.Utf8>().toDartString();
    }
    if (ipPtr.address != 0) {
      ip = ipPtr.cast<pkgffi.Utf8>().toDartString();
    }
    if (publicKey == null || ip == null) {
      return;
    }

    final instanceId = userData.address;

    // Route to the correct service instance based on instance ID.
    FfiChatService? targetService;
    synchronized(_instanceServicesLock, () {
      targetService = _instanceServices[instanceId];
    });

    if (targetService != null) {
      targetService!._onDhtNodesResponse(publicKey, ip, port);
    } else if (instanceId == 0) {
      // Fallback to global service for default instance (backward compatibility).
      _globalService?._onDhtNodesResponse(publicKey, ip, port);
    }
    // If instanceId != 0 and no service found, silently ignore (service may
    // have been disposed).
  } catch (_) {
    // Silently ignore errors in callback to prevent crashes. This can happen
    // if the service was disposed or if there's a race condition.
  } finally {
    // C side strdup'd these buffers; ownership was transferred to us. Free
    // with the matching libc free() to avoid leaks. package:ffi's calloc.free
    // dispatches to free() under the hood, which is the correct counterpart
    // of strdup().
    if (publicKeyPtr.address != 0) {
      pkgffi.calloc.free(publicKeyPtr);
    }
    if (ipPtr.address != 0) {
      pkgffi.calloc.free(ipPtr);
    }
  }
}

// Helper function for synchronized access (simple mutex-like behavior)
T synchronized<T>(Object lock, T Function() action) {
  return action(); // In Dart, we rely on single-threaded execution, but this provides structure for future thread safety
}

// Trampoline for native callback
FfiChatService?
    _globalService; // Kept for backward compatibility with default instance
void _nativeEventTrampoline(int eventType, ffi.Pointer<pkgffi.Utf8> sender,
    ffi.Pointer<ffi.Uint8> payload, int len, ffi.Pointer<ffi.Void> user) {
  final s = sender.cast<pkgffi.Utf8>().toDartString();
  final data = (len > 0) ? payload.cast<pkgffi.Utf8>().toDartString() : '';
  _globalService?._onNativeEvent(eventType, s, data);
}

final _nativeCbPtr =
    ffi.Pointer.fromFunction<_event_cb_native>(_nativeEventTrampoline);

// IRC callback trampolines
@pragma('vm:entry-point')
void _ircConnectionStatusTrampoline(ffi.Pointer<pkgffi.Utf8> channel,
    int status, ffi.Pointer<pkgffi.Utf8> message, ffi.Pointer<ffi.Void> user) {
  try {
    final ch =
        channel.address != 0 ? channel.cast<pkgffi.Utf8>().toDartString() : '';
    final msg = message.address != 0
        ? message.cast<pkgffi.Utf8>().toDartString()
        : null;
    _ircCallbacksOwner?._onIrcConnectionStatus(ch, status, msg);
  } finally {
    if (channel.address != 0) {
      pkgffi.calloc.free(channel);
    }
    if (message.address != 0) {
      pkgffi.calloc.free(message);
    }
  }
}

@pragma('vm:entry-point')
void _ircUserListTrampoline(ffi.Pointer<pkgffi.Utf8> channel,
    ffi.Pointer<pkgffi.Utf8> users, ffi.Pointer<ffi.Void> user) {
  try {
    final ch =
        channel.address != 0 ? channel.cast<pkgffi.Utf8>().toDartString() : '';
    final usersStr =
        users.address != 0 ? users.cast<pkgffi.Utf8>().toDartString() : '';
    final usersList = usersStr.isEmpty ? <String>[] : usersStr.split(',');
    _ircCallbacksOwner?._onIrcUserList(ch, usersList);
  } finally {
    if (channel.address != 0) {
      pkgffi.calloc.free(channel);
    }
    if (users.address != 0) {
      pkgffi.calloc.free(users);
    }
  }
}

@pragma('vm:entry-point')
void _ircUserJoinPartTrampoline(ffi.Pointer<pkgffi.Utf8> channel,
    ffi.Pointer<pkgffi.Utf8> nickname, int joined, ffi.Pointer<ffi.Void> user) {
  try {
    final ch =
        channel.address != 0 ? channel.cast<pkgffi.Utf8>().toDartString() : '';
    final nick = nickname.address != 0
        ? nickname.cast<pkgffi.Utf8>().toDartString()
        : '';
    _ircCallbacksOwner?._onIrcUserJoinPart(ch, nick, joined != 0);
  } finally {
    if (channel.address != 0) {
      pkgffi.calloc.free(channel);
    }
    if (nickname.address != 0) {
      pkgffi.calloc.free(nickname);
    }
  }
}

ffi.NativeCallable<_irc_connection_status_callback_native>?
    _ircConnectionStatusCallable;
ffi.NativeCallable<_irc_user_list_callback_native>? _ircUserListCallable;
ffi.NativeCallable<_irc_user_join_part_callback_native>?
    _ircUserJoinPartCallable;
FfiChatService? _ircCallbacksOwner;

ffi.Pointer<ffi.NativeFunction<_irc_connection_status_callback_native>>
    _ircConnectionStatusNativeFunction() {
  _ircConnectionStatusCallable ??=
      ffi.NativeCallable<_irc_connection_status_callback_native>.listener(
    _ircConnectionStatusTrampoline,
  );
  return _ircConnectionStatusCallable!.nativeFunction;
}

ffi.Pointer<ffi.NativeFunction<_irc_user_list_callback_native>>
    _ircUserListNativeFunction() {
  _ircUserListCallable ??=
      ffi.NativeCallable<_irc_user_list_callback_native>.listener(
    _ircUserListTrampoline,
  );
  return _ircUserListCallable!.nativeFunction;
}

ffi.Pointer<ffi.NativeFunction<_irc_user_join_part_callback_native>>
    _ircUserJoinPartNativeFunction() {
  _ircUserJoinPartCallable ??=
      ffi.NativeCallable<_irc_user_join_part_callback_native>.listener(
    _ircUserJoinPartTrampoline,
  );
  return _ircUserJoinPartCallable!.nativeFunction;
}

/// Resolves on-disk paths for [FfiChatService] without coupling tim2tox to
/// any particular client (toxee, examples, auto_tests). When an integrator
/// wants paths routed through its own central path authority (e.g. toxee's
/// `AppPaths`), it implements this and passes it to the constructor.
///
/// Implementations must return **non-empty absolute directory paths**. The
/// caller will create the directory if it does not exist. Returning a
/// relative path, empty string, or null is a contract violation and triggers
/// an [ArgumentError] — this guards against path-traversal-shaped bugs (e.g.
/// `"../../etc"`) and silent fall-through to a misconfigured default.
///
/// Returning the [FfiChatPathResolver] argument as null (or omitting the
/// parameter entirely) makes [FfiChatService] fall back to its built-in
/// `getApplicationSupportDirectory()` defaults, so this stays optional for
/// tim2tox standalone tests.
///
/// Note for integrators upgrading from the legacy `_fileRecvPath` /
/// `_avatarsPath` constructor parameters: existing on-disk files at the old
/// location are **not** migrated automatically when a resolver is introduced.
/// If the resolver returns a different directory, surface the migration in
/// the integrator's account/bootstrap layer.
/// Sentinel raised by the offline-drain path when the friend goes offline
/// again between the trigger and our send call. The drain loop catches
/// this specifically so it can leave the queue item and pending bubble
/// untouched for the next online transition — distinct from a real send
/// failure which removes the item and marks the bubble failed.
class _OfflineDuringDrain implements Exception {
  const _OfflineDuringDrain();
}

final class _InvalidTextTransportPayload extends ArgumentError {
  _InvalidTextTransportPayload(String message) : super(message);
}

final class _TextTransportSendError extends StateError {
  _TextTransportSendError(super.message);
}

abstract class FfiChatPathResolver {
  /// Directory where tox file_recv puts incoming file transfers.
  /// Default fallback: `<appSupport>/file_recv`.
  Future<String> resolveFileRecvDirectory();

  /// Directory where the service places avatar images it has copied.
  /// Default fallback: `<appSupport>/avatars`.
  Future<String> resolveAvatarsDirectory();
}

/// Validate a resolver-returned directory path. Throws [ArgumentError] if the
/// returned path is empty or not absolute — both are contract violations of
/// [FfiChatPathResolver]. Returns [path] unchanged on success.
String _assertResolverPath(String path, String which) {
  if (path.isEmpty) {
    throw ArgumentError(
      'FfiChatPathResolver.$which returned an empty string; '
      'must be a non-empty absolute directory path.',
    );
  }
  // p.isAbsolute is platform-aware and handles both POSIX and Windows roots.
  if (!p.isAbsolute(path)) {
    throw ArgumentError(
      'FfiChatPathResolver.$which returned a non-absolute path "$path"; '
      'must be an absolute directory path (e.g. /Users/.../foo or C:\\foo).',
    );
  }
  return path;
}

/// Result of a [FfiChatService.addFriend] call.
///
/// `resultCode == 0` is the only success signal. Non-zero codes come from the
/// V2TIMFriendOperationResult the C++ layer surfaces via the
/// `friendAddResult` Dart callback — most notably `6770` for
/// "Friend add requires full Tox address". `dispatched == false` means the
/// synchronous FFI dispatch failed (SDK not initialized, native lib not
/// loaded, etc.) and no async callback ever arrived; `resultCode == -1` and
/// [resultInfo] describes the failure.
class AddFriendResult {
  const AddFriendResult({
    required this.resultCode,
    required this.userId,
    required this.resultInfo,
    required this.dispatched,
  });

  /// 0 = success; non-zero = V2TIM operation failure code (e.g. 6770).
  /// `-1` means the call never reached the V2TIM layer.
  final int resultCode;

  /// The user_id the caller passed to [FfiChatService.addFriend]; echoed back
  /// from C++ so concurrent calls don't get crossed.
  final String userId;

  /// Human-readable description from V2TIMFriendOperationResult.resultInfo,
  /// or a Dart-side reason when [dispatched] is false. May be empty on
  /// success.
  final String resultInfo;

  /// `true` if the sync FFI dispatch returned non-zero (i.e. the request
  /// reached the V2TIM layer and an async result arrived).
  final bool dispatched;

  bool get isSuccess => dispatched && resultCode == 0;
}

DraftPreferencesService? _draftServiceFrom(Object? value) {
  return value is DraftPreferencesService ? value : null;
}

/// Why toxcore refused a `tox_dht_send_nodes_request`.
///
/// Mirrors `Tox_Err_Dht_Send_Nodes_Request` (c-toxcore `tox_private.h`) in
/// declaration order — `tim2tox_ffi_dht_send_nodes_request` returns the enum
/// value negated — plus [notReady] for a refusal by the FFI itself, before
/// toxcore was ever asked (native 0).
enum DhtSendNodesRequestError {
  /// The FFI refused before reaching toxcore (native return 0): the SDK is not
  /// initialized / there is no usable instance, an argument was null, or a
  /// public key was not 64 hex chars.
  notReady,

  /// `TOX_ERR_DHT_SEND_NODES_REQUEST_UDP_DISABLED`: this instance has UDP
  /// disabled, so it cannot query the DHT at all.
  udpDisabled,

  /// `TOX_ERR_DHT_SEND_NODES_REQUEST_NULL`.
  nullArgument,

  /// `TOX_ERR_DHT_SEND_NODES_REQUEST_BAD_PORT`.
  badPort,

  /// `TOX_ERR_DHT_SEND_NODES_REQUEST_BAD_IP`: the host neither parsed as an IP
  /// nor resolved.
  badIp,

  /// `TOX_ERR_DHT_SEND_NODES_REQUEST_FAIL`: the packet could not be sent.
  fail;

  /// Decode a `tim2tox_ffi_dht_send_nodes_request` return value; `null` means
  /// the request was accepted.
  static DhtSendNodesRequestError? fromNative(int result) {
    if (result == 1) return null;
    if (result == 0) return DhtSendNodesRequestError.notReady;
    switch (-result) {
      case 1:
        return DhtSendNodesRequestError.udpDisabled;
      case 2:
        return DhtSendNodesRequestError.nullArgument;
      case 3:
        return DhtSendNodesRequestError.badPort;
      case 4:
        return DhtSendNodesRequestError.badIp;
      default:
        return DhtSendNodesRequestError.fail;
    }
  }

  /// True when the refusal describes the node descriptor rather than this
  /// device — a probe may hold it against the node.
  bool get isDescriptorProblem =>
      this == DhtSendNodesRequestError.badIp ||
      this == DhtSendNodesRequestError.badPort;
}

class FfiChatService {
  // Static counter for msgID sequence to ensure uniqueness
  static int _msgIDSequence = 0;

  /// Register an instance ID for polling (e.g. test nodes). Ensures file_request and other
  /// instance-scoped events are consumed when using a single shared FfiChatService.
  static void registerInstanceForPolling(int instanceId) {
    if (instanceId != 0) {
      synchronized(_instanceServicesLock, () {
        _knownInstanceIds.add(instanceId);
      });
    }
  }

  /// Unregister an instance ID from polling.
  /// Important for tests: prevents poll loop from iterating destroyed instance IDs.
  static void unregisterInstanceForPolling(int instanceId) {
    if (instanceId != 0) {
      synchronized(_instanceServicesLock, () {
        _knownInstanceIds.remove(instanceId);
        _instanceServices.remove(instanceId);
      });
    }
  }

  /// Test-only helper: clear polling registry to avoid stale instance IDs between scenarios.
  static void clearPollingRegistryForTests() {
    synchronized(_instanceServicesLock, () {
      _knownInstanceIds.clear();
      _instanceServices.clear();
    });
  }

  /// [ffiForTesting] is only for deterministic binding fakes created with
  /// [Tim2ToxFfi.forTesting]. Production callers must leave it unset.
  FfiChatService({
    ExtendedPreferencesService? preferencesService,
    DraftPreferencesService? draftPreferencesService,
    LoggerService? loggerService,
    BootstrapService? bootstrapService,
    MessageHistoryPersistence? messageHistoryPersistence,
    OfflineMessageQueuePersistence? offlineMessageQueuePersistence,
    String? historyDirectory,
    String? queueFilePath,
    String? fileRecvPath,
    String? avatarsPath,
    FfiChatPathResolver? pathResolver,
    ScratchFileService? scratchFileService,
    Tim2ToxFfi? ffiForTesting,
  })  : _ffi = ffiForTesting ?? Tim2ToxFfi.open(),
        _prefs = preferencesService,
        _draftPrefs =
            draftPreferencesService ?? _draftServiceFrom(preferencesService),
        _logger = loggerService,
        _bootstrap = bootstrapService,
        // X11: forward the injected logger so the no-historyDirectory
        // warning emitted from MessageHistoryPersistence's constructor lands
        // in the integrator's structured log rather than just stderr.
        _messageHistoryPersistence = messageHistoryPersistence ??
            (historyDirectory != null && historyDirectory.isNotEmpty
                ? MessageHistoryPersistence(
                    historyDirectory: historyDirectory,
                    logger: loggerService,
                  )
                : _createMessageHistoryPersistence(logger: loggerService)),
        _offlineQueuePersistence = offlineMessageQueuePersistence ??
            (queueFilePath != null && queueFilePath.isNotEmpty
                ? OfflineMessageQueuePersistence(queueFilePath: queueFilePath)
                : OfflineMessageQueuePersistence()),
        _fileRecvPath = fileRecvPath,
        _avatarsPath = avatarsPath,
        _pathResolver = pathResolver,
        _scratchFiles = ScratchFileManager(
          scratchFileService: scratchFileService,
        ) {
    try {
      final id = _ffi.getCurrentInstanceId();
      if (id != 0) _instanceId = id;
    } catch (_) {}
    // A retry whose failure is being cleared durably is on its way out: a
    // stale failure copy must not land on it either.
    _messageHistoryPersistence.sentThisSession = (id) =>
        _dispatchedSends.contains(id) || _clearingRetryFailures.contains(id);
  }

  /// Create MessageHistoryPersistence with instance ID support
  static MessageHistoryPersistence _createMessageHistoryPersistence(
      {LoggerService? logger}) {
    try {
      final ffi = Tim2ToxFfi.open();
      final instanceId = ffi.getCurrentInstanceId();
      // Use instanceId if it's not 0 (default instance), otherwise use null
      return MessageHistoryPersistence(
        instanceId: instanceId != 0 ? instanceId : null,
        logger: logger,
      );
    } catch (e) {
      // If we can't get instance ID, create without it (will use default directory)
      return MessageHistoryPersistence(logger: logger);
    }
  }

  final Tim2ToxFfi _ffi;

  /// Transport-only rendezvous groups (people-nearby cells). Fed from the
  /// poll loop BEFORE any message branch; see RendezvousTransport.
  late final RendezvousTransport rendezvous = RendezvousTransport(_ffi);

  FfiLiveLocationTransport? _liveLocation;

  FfiLiveLocationTransport get _liveLocationTransport =>
      _liveLocation ??= FfiLiveLocationTransport(
        _ffi,
        instanceId: _serviceInstanceId,
        sessionEpoch: () => _sessionClosed ||
                _profileStorageInstanceId != _serviceInstanceId
            ? 0
            : _profileSessionEpoch,
      );

  /// Live location uses a separate native memory queue, never a message.
  LiveLocationTransport get liveLocation => _liveLocationTransport;

  Stream<LiveLocationRevocation> get liveLocationRevocations =>
      _liveLocationTransport.revocations;

  /// Resolves the active NGC chat ID without persisting aliases or history.
  String? liveLocationGroupChatId(String groupId) =>
      _liveLocationTransport.groupChatId(groupId);

  /// Authenticated, connected per-group keys, excluding self. Null means
  /// native could not verify the group, so the caller must withhold sharing.
  Set<String>? liveLocationGroupRoster(String chatId) =>
      _liveLocationTransport.groupRoster(chatId);

  final ExtendedPreferencesService? _prefs;
  final DraftPreferencesService? _draftPrefs;
  final LoggerService? _logger;
  final BootstrapService? _bootstrap;
  final MessageHistoryPersistence _messageHistoryPersistence;
  final OfflineMessageQueuePersistence _offlineQueuePersistence;
  final ScratchFileManager _scratchFiles;

  /// Per-account file receive directory (when set, used instead of app support file_recv).
  ///
  /// Not `final`: [installAccountStorage] re-points it for services that had
  /// to be constructed before the account identity was known.
  String? _fileRecvPath;

  /// P1-2: Resolved file_recv directory once init has run (whatever path the
  /// constructor arg, resolver, or fallback ended up with). Used to anchor the
  /// "receiving_*" temp path on disk instead of hard-coding `/tmp`, which is
  /// world-writable on POSIX and the wrong shape on Windows.
  String? _fileRecvDir;

  /// Per-account avatars directory (when set, used instead of app support avatars).
  ///
  /// Not `final`: see [_fileRecvPath] / [installAccountStorage].
  String? _avatarsPath;

  /// The per-account storage [installAccountStorage] bound this service to, or
  /// null when it was never called. Guards a second call for a DIFFERENT
  /// account (see that method). Claimed SYNCHRONOUSLY, before the rebinds
  /// start, so two concurrent installs cannot both see "not installed".
  ({String historyDirectory, String queueFilePath})? _installedAccountStorage;

  /// The install currently rebinding and reloading, so a concurrent caller for
  /// the SAME account waits for it instead of returning "already installed"
  /// while the stores are still mid-rebind.
  Future<void>? _accountStorageInstall;

  /// Whether the last install for [_installedAccountStorage] failed part-way.
  /// The claim survives (no other account may take it), but a retry with the
  /// same paths re-runs the work instead of reporting success.
  bool _accountStorageInstallFailed = false;

  /// Optional path resolver injected by the integrating client. When set,
  /// overrides the `getApplicationSupportDirectory()` defaults used for
  /// file_recv / avatars fallbacks. Lets toxee route these through `AppPaths`
  /// without tim2tox depending on toxee (X6 from the 2026-05-18 review).
  final FfiChatPathResolver? _pathResolver;

  /// Expose FFI instance for ToxAVService creation (named to avoid shadowing dart:ffi)
  Tim2ToxFfi get tim2toxFfi => _ffi;

  /// Instance ID for this service (set when registered); used for poll_text so the correct instance gets its events.
  int? _instanceId;

  int get _serviceInstanceId => _instanceId ?? 0;

  bool _ownsEventInstance(int eventInstanceId) => acceptsPollingEvent(
        serviceInstanceId: _serviceInstanceId,
        eventInstanceId: eventInstanceId,
        isKnownEventInstance: synchronized(_instanceServicesLock,
            () => _knownInstanceIds.contains(eventInstanceId)),
      );

  /// Whether a native group notification (stamped `instance_id` /
  /// `session_epoch`, see [acceptsNativeSessionNotification]) belongs to this
  /// service's live session. Tim2ToxSdkPlatform's process-global custom
  /// callback handler drops every one this returns false for, so a delayed
  /// notification from another node or from the previous account cannot
  /// mutate this service's state or the current account's preferences.
  bool ownsNativeSessionNotification(Map<String, dynamic> data) =>
      acceptsNativeSessionNotification(
        data: data,
        ownsInstance: _ownsEventInstance,
        liveSessionEpoch: (instanceId) => _ffi.getSessionEpoch(instanceId),
      );

  /// R-08: Async login: completer completed when native login callback fires.
  Completer<({int success, int code, String message})>? _pendingLoginCompleter;
  ffi.NativeCallable<_login_callback_native>? _loginNativeCallable;
  int? _dhtNodesResponseRegisteredInstanceId;
  final Set<Future<void>> _historyLoads = <Future<void>>{};
  final Map<String, Future<void>> _historyLoadsByConversationId =
      <String, Future<void>>{};
  final Set<String> _historyLoadLoggedKeys = <String>{};

  /// In-flight fire-and-forget read-barrier writes started by [setActivePeer].
  ///
  /// [setActivePeer] is synchronous ON PURPOSE — opening a conversation is UI
  /// navigation and must not block on disk — so its `markConversationViewed`
  /// write is unawaited. Untracked, that write can still be in flight when
  /// [dispose] tears the persistence layer down (logout / account switch /
  /// shutdown right after opening a conversation), which loses the read barrier
  /// and brings the conversation back UNREAD on the next start. Tracking it
  /// here lets [dispose] drain it, exactly like [_drainTrackedHistoryLoadsForDispose]
  /// does for history loads.
  final Set<Future<void>> _readBarrierWrites = <Future<void>>{};

  /// Get the preferences service (for use by SDK Platform)
  ExtendedPreferencesService? get preferencesService => _prefs;

  /// Public accessor for the injected logger. Surfaces the same
  /// [LoggerService] used internally so collaborators like
  /// [Tim2ToxSdkPlatform] can route their errors through the host app's
  /// logging pipeline instead of plain print().
  LoggerService? get logger => _logger;

  /// Get the message history persistence service
  MessageHistoryPersistence get messageHistoryPersistence =>
      _messageHistoryPersistence;

  /// Get the offline message queue persistence service
  OfflineMessageQueuePersistence get offlineMessageQueuePersistence =>
      _offlineQueuePersistence;

  /// Installs the account scratch owner for a service created before account
  /// paths were available. Must be called before the first scratch operation.
  void installScratchFileService(ScratchFileService service) {
    _scratchFiles.installScratchFileService(service);
  }

  /// Re-point this service's per-account storage after construction.
  ///
  /// WHY THIS EXISTS: the account's storage paths are keyed by the Tox ID, and
  /// a host with a legacy account row that carries no Tox ID cannot know it
  /// until `init()` has opened the profile and `login()` has published the
  /// address. Such a service therefore has to be constructed WITHOUT
  /// `historyDirectory` / `queueFilePath` / `fileRecvPath` / `avatarsPath`,
  /// which lands it on the shared `<AppSupport>` defaults that every account
  /// on the device would share. This is the late-binding counterpart of
  /// [installScratchFileService] and of the host injecting its per-account
  /// preferences prefix once `getSelfToxId()` answers.
  ///
  /// THE WINDOW: pre-boot only — after `init()` + `login()`, before
  /// [startPolling] and before the app has read or written any history of its
  /// own. Called later it throws [StateError] rather than quietly leaving the
  /// service on the shared defaults; a silent no-op here is indistinguishable
  /// from the bug it fixes.
  ///
  /// WHAT IT DOES: flushes everything still owed to the previous location,
  /// drops all in-memory history/queue state so nothing read from the shared
  /// default can leak into the account directory, re-points the four stores,
  /// and reloads history, unread counts and the offline queue from the new
  /// location. `init()` has already loaded from the old location by the time
  /// this runs, which is exactly why the reload is not optional.
  ///
  /// The caller is responsible for creating the directories and for adopting
  /// any legacy data that belongs to this account (toxee:
  /// `AppPaths.migrateAccountDataFromLegacy`) BEFORE calling this — the
  /// reload below is what makes the adopted data visible.
  ///
  /// Calling it twice with the same paths is a no-op; twice with different
  /// paths throws [StateError] (two accounts cannot share one service).
  Future<void> installAccountStorage({
    required String historyDirectory,
    required String queueFilePath,
    String? fileRecvPath,
    String? avatarsPath,
  }) async {
    _assertAccountStoragePath(historyDirectory, 'historyDirectory');
    _assertAccountStoragePath(queueFilePath, 'queueFilePath');
    if (fileRecvPath != null) {
      _assertAccountStoragePath(fileRecvPath, 'fileRecvPath');
    }
    if (avatarsPath != null) {
      _assertAccountStoragePath(avatarsPath, 'avatarsPath');
    }

    // The binding is claimed SYNCHRONOUSLY below, before the first await, and
    // an install already in flight is awaited rather than reported as done.
    // Both matter: the claim used to be recorded only after the rebinds and
    // the reload, so two concurrent calls with DIFFERENT paths both passed
    // this check, interleaved their rebinds, and the loser returned success
    // on a service pointing at the other account's files — while an
    // equal-paths caller returned success while the stores were still mid
    // rebind.
    final installed = _installedAccountStorage;
    if (installed != null) {
      if (installed.historyDirectory != historyDirectory ||
          installed.queueFilePath != queueFilePath) {
        throw StateError(
          'FfiChatService.installAccountStorage: this service is already bound '
          'to ${installed.historyDirectory}; re-binding it to '
          '$historyDirectory would mix two accounts in one session. Create a '
          'new service for the other account.',
        );
      }
      final inFlight = _accountStorageInstall;
      if (inFlight != null) {
        await inFlight;
        return;
      }
      // A previous attempt for THESE paths failed part-way; retry it below
      // (every step is idempotent) instead of reporting a success that never
      // happened.
      if (!_accountStorageInstallFailed) return;
    }
    if (_pollingStarted) {
      throw StateError(
        'FfiChatService.installAccountStorage: refused — polling has already '
        'started, so history and the offline queue are live and may already '
        'have been written to the previous location. Account storage must be '
        'installed in the pre-boot window (after login(), before '
        'startPolling()).',
      );
    }
    if (_disposing || _sessionClosed) {
      throw StateError(
        'FfiChatService.installAccountStorage: refused — the session is '
        'closed or being disposed.',
      );
    }

    _installedAccountStorage = (
      historyDirectory: historyDirectory,
      queueFilePath: queueFilePath,
    );
    _accountStorageInstallFailed = false;
    final install = _runAccountStorageInstall(
      historyDirectory: historyDirectory,
      queueFilePath: queueFilePath,
      fileRecvPath: fileRecvPath,
      avatarsPath: avatarsPath,
    );
    _accountStorageInstall = install;
    try {
      await install;
    } catch (_) {
      // Keep the claim: a partially applied rebind must not let a DIFFERENT
      // account install over it. A retry with the same paths re-runs the work.
      _accountStorageInstallFailed = true;
      rethrow;
    } finally {
      if (identical(_accountStorageInstall, install)) {
        _accountStorageInstall = null;
      }
    }
  }

  /// The body of [installAccountStorage], run as a single in-flight future so
  /// concurrent callers can await the one install instead of racing it.
  Future<void> _runAccountStorageInstall({
    required String historyDirectory,
    required String queueFilePath,
    String? fileRecvPath,
    String? avatarsPath,
  }) async {
    await _messageHistoryPersistence.rebindHistoryDirectory(historyDirectory);
    await _offlineQueuePersistence.rebindQueueFile(queueFilePath);
    if (fileRecvPath != null) _fileRecvPath = fileRecvPath;
    if (avatarsPath != null) _avatarsPath = avatarsPath;

    // Conversation previews were derived from the OLD location's rows; drop
    // them with the rest of the state the rebind discarded.
    _lastByPeer.clear();
    if (fileRecvPath != null) {
      await _applyFileRecvDirectory();
    }
    await _loadAllHistories();
    await _restoreUnreadCounts();
    await _loadOfflineQueue();
  }

  /// Test seam: flips the flag [installAccountStorage] refuses after, without
  /// running the real poll loop (which needs a live native instance). Tests
  /// only — production code reaches this state through [startPolling].
  void debugMarkPollingStartedForTest() => _pollingStarted = true;

  static void _assertAccountStoragePath(String path, String which) {
    if (path.isEmpty) {
      throw ArgumentError.value(
        path,
        which,
        'must be a non-empty absolute path',
      );
    }
    if (!p.isAbsolute(path)) {
      throw ArgumentError.value(
        path,
        which,
        'must be absolute; a relative path resolves against the process '
            'working directory, which is not the app sandbox',
      );
    }
  }

  /// Writes short-lived helper bytes through the host's scratch owner, or an
  /// isolated Tim2Tox fallback when no owner was injected.
  Future<String> writeBytesToScratch(
    Uint8List bytes, {
    required String category,
    required String suggestedFileName,
  }) {
    return _scratchFiles.writeBytesToScratch(
      bytes,
      category: category,
      suggestedFileName: suggestedFileName,
    );
  }

  /// Copies a helper file through the host's scratch owner without taking
  /// ownership of [sourcePath].
  Future<String> copyFileToScratch(
    String sourcePath, {
    required String category,
    required String suggestedFileName,
  }) {
    return _scratchFiles.copyFileToScratch(
      sourcePath,
      category: category,
      suggestedFileName: suggestedFileName,
    );
  }

  /// Loads history for a conversation and tracks the in-flight work so
  /// disposal waits for it.
  Future<void> loadHistory(String id) {
    return _trackHistoryLoad(_canonicalSelfAware(id));
  }

  /// Deletes a path previously returned by a scratch write/copy operation.
  Future<void> deleteScratchFile(String path) {
    return _scratchFiles.deleteScratchFile(path);
  }

  /// Normalizes a Tox friend/user ID to 64 characters (public key length).
  ///
  /// Preserves caller-provided casing (Tox IDs are hex; case-sensitive map
  /// lookups elsewhere depend on this), trims whitespace, and strips the
  /// nospam+checksum suffix when the input is a full 76-char Tox ID.
  /// New call sites that also want lowercase canonicalisation should use
  /// [toToxPublicKey].
  String normalizeToxId(String id) {
    final trimmed = id.trim();
    if (trimmed.length == 76) return trimmed.substring(0, 64);
    if (trimmed.length > 64) return trimmed.substring(0, 64);
    return trimmed;
  }

  /// Parses an event emitted as either
  /// `file_done:<uid>:<kind>:<path>` or
  /// `file_done:<instance_id>:<uid>:<kind>:<path>`.
  ///
  /// The path is the trailing field and may contain colons. A fifth split
  /// field alone is not enough to identify the instance-prefixed format: a
  /// legacy path may itself contain a colon.
  static ({int instanceId, String uid, int fileKind, String path})?
      parseFileDoneEvent(String event) {
    if (!event.startsWith('file_done:')) return null;

    final parts = event.split(':');
    var instanceId = 0;
    var uidIdx = 1;
    if (parts.length >= 5 && int.tryParse(parts[1]) != null) {
      instanceId = int.parse(parts[1]);
      uidIdx = 2;
    }
    if (parts.length < uidIdx + 3) return null;

    return (
      instanceId: instanceId,
      uid: parts[uidIdx],
      fileKind: int.tryParse(parts[uidIdx + 1]) ?? 0,
      path: parts.sublist(uidIdx + 2).join(':'),
    );
  }

  static ({
    int instanceId,
    String sender,
    int fileNumber,
    int size,
    String fileId,
  })? parseAvatarRequestEvent(String event) {
    const prefix = 'avatar_request:';
    if (!event.startsWith(prefix)) return null;
    final parts = event.split(':');
    if (parts.length != 6) return null;

    final instanceId = int.tryParse(parts[1]);
    final fileNumber = int.tryParse(parts[3]);
    final size = int.tryParse(parts[4]);
    final sender = parts[2];
    final fileId = parts[5];
    if (instanceId == null || instanceId < 0) return null;
    if (fileNumber == null || fileNumber < 0) return null;
    if (size == null || size < 0) return null;
    if (!_toxPublicKeyPattern.hasMatch(sender)) return null;
    if (!_toxPublicKeyPattern.hasMatch(fileId)) return null;
    return (
      instanceId: instanceId,
      sender: sender,
      fileNumber: fileNumber,
      size: size,
      fileId: fileId.toLowerCase(),
    );
  }

  /// Parses one atomic C2C custom event from the dynamically-sized text queue.
  ///
  /// Native emits `c2cbin:<64-hex sender>:<route byte + hex payload>`. Keeping
  /// sender, route, and payload in one event avoids the race and 4096-byte
  /// truncation of the legacy `pollCustom` side queue. Invalid envelopes,
  /// routes, hex, or UTF-8 are rejected without exposing contents to logs.
  static ({String sender, int route, String payload})? parseC2cBinaryEvent(
      String event) {
    const prefix = 'c2cbin:';
    if (!event.startsWith(prefix)) return null;

    final payloadSeparator = event.indexOf(':', prefix.length);
    if (payloadSeparator < 0) return null;
    final sender = event.substring(prefix.length, payloadSeparator);
    if (!_toxPublicKeyPattern.hasMatch(sender)) return null;

    final hexPayload = event.substring(payloadSeparator + 1);
    if (hexPayload.isEmpty || hexPayload.length.isOdd) return null;
    if (!_hexPayloadPattern.hasMatch(hexPayload)) return null;

    try {
      final bytes = Uint8List(hexPayload.length ~/ 2);
      for (var i = 0; i < hexPayload.length; i += 2) {
        bytes[i ~/ 2] = int.parse(hexPayload.substring(i, i + 2), radix: 16);
      }
      final route = bytes.first;
      // 4 is tolerated (a briefly-shipped experiment id) — see ingest.
      if (route > 4) return null;
      return (
        sender: sender,
        route: route,
        payload: utf8.decode(bytes.sublist(1)),
      );
    } on FormatException {
      return null;
    }
  }

  static ({String groupId, String sender, String payload})?
      parseGroupCustomBinaryEvent(String event) {
    const prefix = 'gcustombin:';
    if (!event.startsWith(prefix)) return null;

    final payloadSeparator = event.indexOf(':', prefix.length);
    if (payloadSeparator < 0) return null;
    final header = event.substring(prefix.length, payloadSeparator);
    final groupSeparator = header.indexOf('|');
    if (groupSeparator <= 0 || groupSeparator == header.length - 1) return null;
    final groupId = header.substring(0, groupSeparator);
    final sender = header.substring(groupSeparator + 1);
    if (sender.isEmpty || !_toxPublicKeyPattern.hasMatch(sender)) return null;

    final hexPayload = event.substring(payloadSeparator + 1);
    if (hexPayload.isEmpty || hexPayload.length.isOdd) return null;
    if (!_hexPayloadPattern.hasMatch(hexPayload)) return null;

    try {
      final bytes = Uint8List(hexPayload.length ~/ 2);
      for (var i = 0; i < hexPayload.length; i += 2) {
        bytes[i ~/ 2] = int.parse(hexPayload.substring(i, i + 2), radix: 16);
      }
      return (
        groupId: groupId,
        sender: sender,
        payload: utf8.decode(bytes, allowMalformed: true),
      );
    } on FormatException {
      return null;
    }
  }

  /// Splits a `gtext:` / `gaction:` header into its parts.
  ///
  /// The header is `<groupId>|<sender>` with an OPTIONAL trailing
  /// `|m<pseudoId>` segment carrying toxcore's `Tox_Group_Message_Id` — the
  /// one identity a group message shares across peers (the sender mints it and
  /// packs it into the broadcast). Routes that have no such id (legacy
  /// conference, custom packets) emit the two-segment form, and so does any
  /// older native library, so BOTH forms must keep parsing forever.
  ///
  /// Returns null when the header is malformed. A present-but-unparsable
  /// pseudo id segment is treated as absent rather than as a parse failure —
  /// a garbled id must never cost us the message itself.
  static ({String groupId, String sender, int? pseudoMsgId})? parseGroupHeader(
    String header,
  ) {
    final firstSeparator = header.indexOf('|');
    if (firstSeparator <= 0 || firstSeparator == header.length - 1) return null;
    final groupId = header.substring(0, firstSeparator);
    final rest = header.substring(firstSeparator + 1);

    final secondSeparator = rest.indexOf('|');
    if (secondSeparator < 0) {
      return (groupId: groupId, sender: rest, pseudoMsgId: null);
    }
    final sender = rest.substring(0, secondSeparator);
    if (sender.isEmpty) return null;
    final tail = rest.substring(secondSeparator + 1);
    if (!tail.startsWith('m')) {
      // Unknown future segment: keep the sender, ignore what we don't know.
      return (groupId: groupId, sender: sender, pseudoMsgId: null);
    }
    final parsed = int.tryParse(tail.substring(1));
    return (
      groupId: groupId,
      sender: sender,
      pseudoMsgId: (parsed != null && parsed >= 0) ? parsed : null,
    );
  }

  /// The cross-peer alias for one group message, scoped so that a 32-bit
  /// random pseudo id cannot collide across groups or authors.
  static String groupMessageAlias({
    required String groupId,
    required String senderPk,
    required int pseudoMsgId,
  }) =>
      // Single definition shared with MessageConverter (binary-replacement
      // path), so both inbound copies of one message derive the same alias.
      toxGroupMessageAlias(
        groupId: groupId,
        senderPk: senderPk,
        pseudoMsgId: pseudoMsgId,
      );

  /// Parses an event emitted as either
  /// `progress_recv:<uid>:<received>:<total>:<path>` or
  /// `progress_recv:<instance_id>:<uid>:<received>:<total>:<path>`.
  static ({
    int instanceId,
    String uid,
    int received,
    int total,
    String path,
  })? parseProgressRecvEvent(String event) {
    if (!event.startsWith('progress_recv:')) return null;

    final parts = event.split(':');
    var instanceId = 0;
    var uidIdx = 1;
    if (parts.length >= 6 && int.tryParse(parts[1]) != null) {
      instanceId = int.parse(parts[1]);
      uidIdx = 2;
    }
    if (parts.length < uidIdx + 4) return null;

    return (
      instanceId: instanceId,
      uid: parts[uidIdx],
      received: int.tryParse(parts[uidIdx + 1]) ?? 0,
      total: int.tryParse(parts[uidIdx + 2]) ?? 0,
      path: parts.sublist(uidIdx + 3).join(':'),
    );
  }

  final _messages = StreamController<ChatMessage>.broadcast();
  final _connectionStatus = StreamController<bool>.broadcast();
  Timer? _poller;

  /// Guards [startPolling] against being run twice in the same session.
  /// [Tim2ToxSdkPlatform.login] and toxee's [AppBootstrapCoordinator.boot]
  /// both end with `startPolling()`; without this guard the second call
  /// re-emits the current connection status (causing UI flicker) and
  /// re-creates the profile-save timer (leaking one Timer per call).
  bool _pollingStarted = false;

  /// Periodic save of tox_profile.tox to reduce data loss on crash (every 60s when running).
  Timer? _profileSaveTimer;
  // ---- X4 in-memory history cache (single source of truth) ----
  //
  // Previously this class kept its own `_historyByIdInternal` map and lazily
  // merged from MessageHistoryPersistence's cache, which let the two drift.
  // We now treat MessageHistoryPersistence as the sole owner of the in-memory
  // map and route all reads/writes through it.
  //
  // `_historyById` is kept as a private shim that returns the persistence
  // cache as a Map<String, List<ChatMessage>> view. Each contained list is
  // the persistence layer's actual mutable list (mutations are observable
  // through getHistory/cache). External callers should prefer
  // `getHistory(id)` for defensive-copy reads.
  Map<String, List<ChatMessage>> get _historyById =>
      _messageHistoryPersistence.cache;

  String _selfId = '';
  String get selfId => _selfId;

  /// TEST-ONLY: pin the login user id without a native login, so unit tests
  /// can exercise the self/other split in the ingestion seams (a self-authored
  /// group row must not count as unread, must not be receipted, ...). Callers
  /// must gate this behind a test seam; production never sets it.
  void debugSetSelfId(String id) => _selfId = id;

  /// One-shot cloudCustomData (the V2TIM reply-quote / forward metadata) for the
  /// NEXT [sendText]/[sendGroupText]. The desktop reply flow builds the
  /// `{"messageReply":{...}}` payload and routes the send through
  /// `ChatMessageProvider.sendText(userID, groupID, text)`, whose interface
  /// carries no cloudCustomData — so the quote was dropped and the sent bubble
  /// had empty cloudCustomData. The platform `sendMessage` ARMS this immediately
  /// before that provider call; [sendText]/[sendGroupText] consume + clear it
  /// (their explicit `cloudCustomData` arg, when given, still wins). Sequential
  /// (single-isolate) so there is no cross-send race.
  String? _armedSendCloudCustomData;
  void armNextSendCloudCustomData(String? data) {
    _armedSendCloudCustomData = (data != null && data.isNotEmpty) ? data : null;
  }

  String? _consumeArmedCloudCustomData(String? explicit) {
    if (explicit != null && explicit.isNotEmpty) {
      _armedSendCloudCustomData = null;
      return explicit;
    }
    final armed = _armedSendCloudCustomData;
    _armedSendCloudCustomData = null;
    return armed;
  }

  /// One-shot read-receipt intent for the NEXT sendText/sendGroupText, armed
  /// by Tim2ToxSdkPlatform.sendMessage right before it dispatches (same
  /// pattern as [armNextSendCloudCustomData]). Every send branch consumes it:
  /// online sends and the group offline branch stamp it on the row (drain
  /// flips the pending row in place); the offline C2C and self branches drop
  /// it (the composer only derives intent for groups, and nobody can receipt
  /// a note to self).
  bool _armedSendNeedReadReceipt = false;
  void armNextSendNeedReadReceipt(bool value) {
    _armedSendNeedReadReceipt = value;
  }

  bool _consumeArmedNeedReadReceipt() {
    final v = _armedSendNeedReadReceipt;
    _armedSendNeedReadReceipt = false;
    return v;
  }

  /// Returns the 76-hex-char Tox address (self public key + nospam + checksum)
  /// for this account, or `null` when the underlying Tox instance has no
  /// loaded profile yet or the FFI call fails. Available before [login], offline.
  ///
  /// **Use this when persisting an account identity or showing the Tox ID to
  /// the user** — [selfId] returns the V2TIM login `userId` string passed to
  /// [login], which integrators commonly pass as a placeholder (e.g. toxee
  /// passes `'FlutterUIKitClient'`) and therefore does NOT identify the Tox
  /// account.
  ///
  /// Returning `null` (vs an empty string) forces callers to make the
  /// "missing identity" branch explicit — a silent empty value previously
  /// flowed through `Prefs.addAccount(toxId: '')` and downstream string
  /// comparisons as if it were a valid identifier.
  String? getSelfToxId() {
    final instanceId = _ffi.getCurrentInstanceId();
    final cached = _selfToxIdCacheByInstance[instanceId];
    if (cached != null) return cached;
    final buf = pkgffi.malloc.allocate<ffi.Int8>(256);
    try {
      final n = _ffi.getSelfToxId(buf, 256);
      if (n <= 0) return null;
      final s = buf.cast<pkgffi.Utf8>().toDartString();
      if (s.isEmpty) return null;
      // Only a WELL-FORMED address is latched — see [_selfToxIdCacheByInstance].
      if (_accountScopeToxIdPattern.hasMatch(s)) {
        _selfToxIdCacheByInstance[instanceId] = s;
      }
      return s;
    } finally {
      pkgffi.malloc.free(buf);
    }
  }

  // ---------------------------------------------------------------------------
  // The SELF conversation ("note to self").
  //
  // A C2C conversation keyed by our OWN public key: everything sent to it is a
  // local row only. toxcore cannot befriend its own key (Messenger.c
  // `m_addfriend` -> FAERR_OWNKEY), so without these guards a self send would
  // fall into the offline queue forever. Every C2C outbound chokepoint below
  // (text, file, typing, control, reaction, receipts, file control, group
  // invite queue, offline-queue drain) short-circuits on [isSelfPeer], so no
  // byte addressed to self ever reaches native code; history, archive, unread
  // and clear work unchanged under the canonical key [selfPublicKey].
  // ---------------------------------------------------------------------------

  /// Our own 64-hex public key exactly as native reports it (the history key
  /// of the self conversation), or null before an identity is loaded.
  /// NOT [selfId]: that is the login alias, not the Tox account.
  String? get selfPublicKey {
    final String? id;
    try {
      id = getSelfToxId();
    } catch (_) {
      // History reads consult this on every call; an identity that cannot be
      // read (no native session / binding) must never break them.
      return null;
    }
    if (id == null || id.length < 64) return null;
    final key = normalizeToxId(id);
    return _toxPublicKeyPattern.hasMatch(key) ? key : null;
  }

  /// Whether [peerId] addresses the self conversation: our public key in any
  /// case, as a 76-hex address, or `c2c_`-prefixed.
  bool isSelfPeer(String peerId) {
    final self = selfPublicKey;
    if (self == null) return false;
    final key = ConversationIdUtils.normalize(peerId.trim());
    return key.length == 64 && key.toUpperCase() == self.toUpperCase();
  }

  /// Why a destructive operation refused the self conversation. The self
  /// conversation is the user's local notebook: it is never a friend (toxcore
  /// refuses the own key), so friend deletion cannot apply, and it is never
  /// deleted — only its history can be cleared, explicitly.
  static const String selfConversationUndeletable =
      'the self conversation cannot be deleted';

  void _refuseSelf(String peerId, String name) {
    if (isSelfPeer(peerId)) {
      throw ArgumentError.value(peerId, name, selfConversationUndeletable);
    }
  }

  /// [id] mapped onto the canonical self key when it addresses self, else
  /// returned unchanged — so every case/format alias reaches one history file.
  String _canonicalSelfAware(String id) =>
      isSelfPeer(id) ? selfPublicKey! : id;

  /// The local-only row for a send to self: persisted and streamed exactly
  /// like a delivered send, never handed to native code or the offline queue.
  ChatMessage _appendSelfRow(ChatMessage msg) {
    final key = selfPublicKey!;
    _lastByPeer[key] = msg;
    _appendHistory(key, msg);
    _messages.add(msg);
    // What an older build queued for self (it was "an offline friend":
    // messages, group invites) is reconciled locally; nothing else triggers
    // that because self never comes online. Swept once per session, and again
    // whenever self messages are still queued.
    if (!_selfLegacySwept ||
        _offlineQueuePersistence.getPeerIds().any(isSelfPeer)) {
      unawaited(_reconcileLegacySelfQueue());
    }
    return msg;
  }

  Future<void>? _selfQueueReconcile;
  bool _selfLegacySwept = false;

  /// Turns what an older build parked in the offline queue for self into
  /// delivered local rows — no native call, no pacing, serialised.
  ///
  /// Crash-safe order: the reconciled history is saved durably BEFORE the
  /// queue items are removed, so a crash in between leaves a queue item whose
  /// row already exists (matched by msgID next time), never a lost note. Bound
  /// to the identity and session it started on: an account switch or dispose
  /// in between stops it before it writes anything.
  Future<void> _reconcileLegacySelfQueue() =>
      _selfQueueReconcile ??= _reconcileLegacySelfQueueOnce()
          .whenComplete(() => _selfQueueReconcile = null);

  Future<void> _reconcileLegacySelfQueueOnce() async {
    final self = selfPublicKey;
    if (self == null || _sessionClosed) return;
    bool stillOurs() => !_sessionClosed && selfPublicKey == self;

    await _dropQueuedSelfGroupInvites();
    final aliases =
        _offlineQueuePersistence.getPeerIds().where(isSelfPeer).toList();
    if (aliases.isEmpty) {
      _selfLegacySwept = stillOurs();
      return;
    }
    await loadHistory(self);
    if (!stillOurs()) return;

    final reconciled = <(String, OfflineMessageItem)>[];
    for (final alias in aliases) {
      for (final item in List<OfflineMessageItem>.of(
          _offlineQueuePersistence.getMessages(alias))) {
        await _reconcileSelfItem(self, item);
        if (!stillOurs()) return;
        reconciled.add((alias, item));
      }
    }
    final rows = _messageHistoryPersistence.getCachedList(self);
    if (rows != null && rows.isNotEmpty) {
      try {
        await _messageHistoryPersistence.saveHistory(self, rows);
      } catch (e, st) {
        // Not durable: keep the queue items; the next self send retries.
        _logger?.logError('[FfiChatService] self queue reconcile: history '
            'save failed; queue kept', e, st);
        return;
      }
    }
    if (!stillOurs()) return;
    for (final (alias, item) in reconciled) {
      await _offlineQueuePersistence.removeItem(alias, item);
    }
    _selfLegacySwept = stillOurs();
  }

  /// One queued item for self -> its delivered row: flips the matching
  /// pending row in place (msgID-first, see [_offlineRowMatchesItem]) or,
  /// when the queue item outlived its row, recreates the row with the item's
  /// own msgID, timestamp and file metadata.
  Future<void> _reconcileSelfItem(String self, OfflineMessageItem item) async {
    final isFile = item.kind == 'file' ||
        (item.filePath != null && item.filePath!.isNotEmpty);
    final itemMs = item.timestamp.millisecondsSinceEpoch;
    final history = _messageHistoryPersistence.getCachedList(self);
    if (history != null) {
      for (var i = history.length - 1; i >= 0; i--) {
        final row = history[i];
        // Same content as well as identity: a legacy item without msgID is
        // matched by timestamp, and two notes can share a millisecond.
        final sameKind = isFile
            ? row.filePath == item.filePath
            : row.filePath == null &&
                row.text == item.text &&
                row.contentKind == item.contentKind;
        if (row.isSelf && sameKind && _offlineRowMatchesItem(row, item, itemMs)) {
          if (row.isPending) {
            final delivered = row.copyWith(isPending: false);
            history[i] = delivered;
            _updateSelfPreview(self, delivered);
            _messages.add(delivered);
          }
          return;
        }
      }
    }
    final itemMsgID = item.msgID;
    final msgID = itemMsgID != null && itemMsgID.isNotEmpty
        ? itemMsgID
        : '${itemMs}_${_msgIDSequence++}_$_selfId';
    final ChatMessage row;
    if (isFile) {
      final path = item.filePath!;
      final file = File(path);
      row = ChatMessage(
        text: '',
        fromUserId: _selfId,
        isSelf: true,
        timestamp: item.timestamp,
        groupId: null,
        filePath: path,
        fileName: item.fileName ?? p.basename(path),
        mediaKind: _detectKind(path),
        fileSize: await file.exists() ? await file.length() : null,
        isPending: false,
        msgID: msgID,
      );
    } else {
      row = ChatMessage(
        text: item.text,
        fromUserId: _selfId,
        isSelf: true,
        timestamp: item.timestamp,
        groupId: null,
        isPending: false,
        msgID: msgID,
        cloudCustomData: item.cloudCustomData,
        contentKind: item.contentKind,
      );
    }
    unawaited(_messageHistoryPersistence.appendHistory(self, row));
    _updateSelfPreview(self, row);
    _messages.add(row);
  }

  /// A reconciled OLD row must not replace a newer conversation preview.
  void _updateSelfPreview(String self, ChatMessage row) {
    final current = _lastByPeer[self];
    if (current == null || !row.timestamp.isBefore(current.timestamp)) {
      _lastByPeer[self] = row;
    }
  }

  static final RegExp _toxPublicKeyPattern = RegExp(r'^[0-9a-fA-F]{64}$');
  static final RegExp _fullToxIdPattern = RegExp(r'^[0-9a-fA-F]{76}$');
  static final RegExp _hexPayloadPattern = RegExp(r'^[0-9a-fA-F]+$');

  /// Memoised [getSelfToxId] result.
  ///
  /// WHY IT IS SAFE TO CACHE: a Tox address is `public key || nospam ||
  /// checksum`, all three derived from the profile that [init] opened and the
  /// nospam value stored in it. This package exposes no `tox_self_set_nospam`
  /// binding, so the address of one initialised instance is CONSTANT. The only
  /// three events that can change the answer are [init] (a different profile
  /// is opened on this object), [login] (a new session is established — the C++
  /// side only publishes `GetSelfToxAddress()` from `login`, so this is also
  /// where "no identity" flips to "identity") and [dispose] (the instance is
  /// torn down). All three clear this field.
  ///
  /// WHY ONLY WELL-FORMED VALUES ARE LATCHED: `tim2tox_ffi_get_self_tox_id`
  /// returns 0 bytes until the C++ manager has an identity, i.e. before
  /// [login]. Caching that "no identity" answer — or a truncated/garbled one —
  /// would pin every later prefs lookup to the wrong scope for the rest of the
  /// session. Anything that does not match [_accountScopeToxIdPattern] is
  /// therefore re-probed on the next call rather than latched.
  ///
  /// WHY IT EXISTS AT ALL: [prefsAccountScopeToxId] is consulted on per-message
  /// (`_setFaceUrlForMsg`) and per-conversation (`_mapConv`, rebuilt every few
  /// seconds) paths. Each uncached call is a 256-byte malloc + FFI hop + free.
  ///
  /// WHY IT IS KEYED BY INSTANCE: the auto_tests harness routes MANY tox
  /// instances through ONE shared service (runWithInstance switches the
  /// process-global current instance). A single latched string served the
  /// FIRST caller's address to every other instance — so a wire receipt's
  /// `sender` field carried the wrong identity, failed the receiver's
  /// sender==envelope validator, and every receipt the shared service sent
  /// was silently rejected. Production uses one instance (the default, id 0)
  /// and behaves exactly as the single-string cache did.
  final Map<int, String> _selfToxIdCacheByInstance = {};

  /// The account identity that must be handed to the `userToxId` parameter of
  /// [ExtendedPreferencesService]'s per-account key families (blacklist,
  /// per-peer/per-group receive options).
  ///
  /// **This is deliberately NOT [selfId].** [selfId] is the V2TIM login alias
  /// (`GetLoginUser()`), which integrators pass as a constant placeholder —
  /// toxee passes the literal `'FlutterUIKitClient'` from all three of its
  /// login paths. Scoping persisted per-account state by that string parks
  /// EVERY local account's mutes and blacklist in ONE shared slot that no
  /// account-teardown path can collect. [selfId] remains correct for MESSAGE
  /// identity (`isSelf`, `fromUserId`, msgID composition) because the SDK
  /// stamps outbound messages with the very same value — those uses are
  /// internally consistent and are intentionally left alone.
  ///
  /// `null` means "this account has no resolvable identity yet" (before
  /// [login]). Callers must NOT substitute a fallback of their own: passing
  /// `null` through to the `userToxId` parameter lets the host resolve its own
  /// active account (toxee's `Prefs._recvOptScope` /
  /// `SharedPreferencesAdapter._recvOptScope` both do exactly that, and refuse
  /// the read/write when they cannot), whereas inventing a placeholder here is
  /// the defect this getter exists to remove. The blacklist family is the one
  /// exception — its key builders turn a null scope into a shared global slot —
  /// so blacklist call sites must skip entirely on `null` instead of passing it
  /// down.
  String? get prefsAccountScopeToxId => accountScopeFromToxId(getSelfToxId());

  /// The pure decision rule behind [prefsAccountScopeToxId], exposed so it can
  /// be exercised without an initialised Tox instance.
  ///
  /// Returns [rawToxId] VERBATIM when it is a usable account scope, else null.
  /// No case folding and no length normalisation:
  /// `lib/util/prefs/scoped_key.dart` (toxee) documents that every producer of
  /// these ids emits uppercase hex and that folding would orphan every existing
  /// entry. The host records the SAME string as the account's id when it
  /// registers the account, so byte-identity is exactly what makes the UI read
  /// path and this write path address one slot.
  ///
  /// The rejection that matters: a V2TIM login alias such as
  /// `'FlutterUIKitClient'` is NOT a Tox identity and must never become a
  /// persistence scope.
  static String? accountScopeFromToxId(String? rawToxId) {
    final id = rawToxId?.trim();
    if (id == null || id.isEmpty) return null;
    return _accountScopeToxIdPattern.hasMatch(id) ? id : null;
  }

  /// Shapes accepted as an account scope by [prefsAccountScopeToxId].
  ///
  /// 76 is the normal Tox address. 64 is the degenerate form
  /// `V2TIMManagerImpl::Login` falls back to when `ToxManager::getAddress()`
  /// comes back short (it stores the bare public key): still a stable,
  /// account-unique identifier whose first 16 chars — the part every scoped
  /// key actually uses — are identical to the 76-char form's. Refusing it
  /// would drop the blacklist entirely for that session, which is a worse
  /// outcome than accepting a shorter but equally unique id. Anything else
  /// (notably a login alias such as `'FlutterUIKitClient'`) is rejected.
  static final RegExp _accountScopeToxIdPattern =
      RegExp(r'^(?:[0-9a-fA-F]{64}|[0-9a-fA-F]{76})$');
  final StreamController<ConversationDraft> _conversationDraftChanges =
      StreamController<ConversationDraft>.broadcast();
  Future<void> _draftOperationTail = Future<void>.value();
  bool _draftDisposing = false;

  /// Whether this service has a durable draft storage capability.
  bool get supportsConversationDrafts => _draftPrefs != null;

  /// Draft changes emitted only after the corresponding storage mutation has
  /// completed successfully. An empty [ConversationDraft.text] means removal.
  Stream<ConversationDraft> get conversationDraftChanges =>
      _conversationDraftChanges.stream;

  String _resolveDraftAccountToxId() {
    final accountToxId = getSelfToxId()?.trim();
    if (accountToxId == null || !_fullToxIdPattern.hasMatch(accountToxId)) {
      throw StateError(
        'Conversation drafts require a full 76-character Tox account ID',
      );
    }
    return accountToxId.toUpperCase();
  }

  String _validatedConversationID(String conversationID) {
    final value = conversationID.trim();
    if (value.isEmpty) {
      throw ArgumentError.value(
        conversationID,
        'conversationID',
        'must not be empty',
      );
    }
    return value;
  }

  Future<T> _enqueueDraftOperation<T>(Future<T> Function() operation) {
    final completer = Completer<T>();
    _draftOperationTail = _draftOperationTail.then((_) async {
      try {
        completer.complete(await operation());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  /// Loads one durable draft after all previously submitted draft mutations.
  Future<ConversationDraft?> loadConversationDraft(
    String conversationID,
  ) {
    if (_draftDisposing) {
      return Future<ConversationDraft?>.error(
        StateError('FfiChatService is disposing'),
      );
    }
    final draftPrefs = _draftPrefs;
    if (draftPrefs == null) return Future<ConversationDraft?>.value();
    final validatedConversationID = _validatedConversationID(conversationID);

    return _enqueueDraftOperation(() async {
      try {
        final draft = await draftPrefs.loadConversationDraft(
          accountToxId: _resolveDraftAccountToxId(),
          conversationID: validatedConversationID,
        );
        if (draft == null || draft.text.isEmpty) {
          return null;
        }
        if (draft.conversationID != validatedConversationID) {
          throw StateError('Draft storage returned a mismatched conversation');
        }
        return draft;
      } catch (_) {
        _logger?.logWarning(
          '[FfiChatService] Conversation draft load failed',
        );
        rethrow;
      }
    });
  }

  /// Persists or clears a draft and emits a change only after durable success.
  Future<ConversationDraft> setConversationDraft({
    required String conversationID,
    String? draftText,
  }) {
    if (_draftDisposing) {
      return Future<ConversationDraft>.error(
        StateError('FfiChatService is disposing'),
      );
    }
    final draftPrefs = _draftPrefs;
    if (draftPrefs == null) {
      return Future<ConversationDraft>.error(
        StateError('Conversation draft persistence is unavailable'),
      );
    }
    final validatedConversationID = _validatedConversationID(conversationID);

    return _enqueueDraftOperation(() async {
      final change = ConversationDraft(
        conversationID: validatedConversationID,
        text: draftText ?? '',
        timestamp: DateTime.now().millisecondsSinceEpoch ~/ 1000,
      );
      try {
        final accountToxId = _resolveDraftAccountToxId();
        if (change.text.isEmpty) {
          await draftPrefs.removeConversationDraft(
            accountToxId: accountToxId,
            conversationID: validatedConversationID,
          );
        } else {
          await draftPrefs.saveConversationDraft(
            accountToxId: accountToxId,
            draft: change,
          );
        }
        _conversationDraftChanges.add(change);
        _logger?.log('[FfiChatService] Conversation draft persisted');
        return change;
      } catch (_) {
        _logger?.logWarning(
          '[FfiChatService] Conversation draft persistence failed',
        );
        rethrow;
      }
    });
  }

  Stream<ChatMessage> get messages => _messages.stream;

  final _messageUpdates = StreamController<ChatMessage>.broadcast();

  /// Metadata updates for existing messages, without a new-message event.
  Stream<ChatMessage> get messageUpdates => _messageUpdates.stream;

  static const _annotationLifetime = Duration(seconds: 30);
  static const _maxTrackedAnnotations = 64;
  static const _maxAnnotationBytes = 1200;
  final _inboundAnnotations = <({String conversation, String id}),
      ({bool receivedText, String? data, DateTime expiry})>{};

  static bool _validAnnotation(String data) {
    if (data.length > _maxAnnotationBytes ||
        utf8.encode(data).length > _maxAnnotationBytes) {
      return false;
    }
    try {
      return jsonDecode(data) is Map<String, dynamic>;
    } on FormatException {
      return false;
    }
  }

  static void _validateOutgoingAnnotation(String? data) {
    if (data == null || data.isEmpty) return;
    if (!_validAnnotation(data)) {
      throw ArgumentError('Message annotation must be a JSON object of at most '
          '$_maxAnnotationBytes UTF-8 bytes.');
    }
  }

  void _trackAnnotation(String conversation, String id, {String? data}) {
    final now = DateTime.now();
    _inboundAnnotations.removeWhere((_, slot) => !slot.expiry.isAfter(now));
    final key = (conversation: conversation, id: id);
    final previous = _inboundAnnotations[key];
    if (previous == null && _inboundAnnotations.length == _maxTrackedAnnotations) {
      _inboundAnnotations.remove(_inboundAnnotations.keys.first);
    }
    if ((data == null && previous?.receivedText == true) ||
        (data != null && previous?.data != null)) {
      return;
    }
    final receivedText = data == null || previous?.receivedText == true;
    final annotation = data ?? previous?.data;
    _inboundAnnotations[key] = (
      receivedText: receivedText,
      data: annotation,
      expiry: previous?.expiry ?? now.add(_annotationLifetime),
    );
    if (!receivedText || annotation == null) return;
    // The target was observed during this live session. Find it by identity,
    // never by content or by its current position in the history window.
    final rows = _messageHistoryPersistence.getCachedList(conversation);
    if (rows == null) return;
    final index = rows.lastIndexWhere((row) => !row.isSelf &&
        (row.msgID == id || row.altMsgIds.contains(id)));
    if (index == -1) return;
    final row = rows[index];
    final update = row.copyWith(cloudCustomData: annotation);
    rows[index] = update;
    if (_lastByPeer[conversation]?.msgID == row.msgID) {
      _lastByPeer[conversation] = update;
    }
    unawaited(_saveHistory(conversation).catchError((Object error, StackTrace stack) {
      _logger?.logError('Could not persist a message annotation', error, stack);
    }));
    if (!_messageUpdates.isClosed) _messageUpdates.add(update);
  }

  /// Consumes a manager-authenticated annotation event for this instance.
  bool ingestMessageAnnotationEvent(String event) {
    const prefix = 'annotation:';
    if (!event.startsWith(prefix)) return false;
    final headerEnd = event.indexOf(':', prefix.length);
    if (headerEnd < 0) return false;
    final fields = event.substring(prefix.length, headerEnd).split('|');
    if (fields.length != 3 || !_toxPublicKeyPattern.hasMatch(fields[1])) {
      return false;
    }
    final data = event.substring(headerEnd + 1);
    if (!_validAnnotation(data)) return false;
    final (groupId, sender, id) = (fields[0], fields[1], fields[2]);
    if (groupId.isEmpty) {
      if (!isNativeCallbackMessageId(id) || isBlocked(sender)) return false;
      _trackAnnotation(sender, id, data: data);
    } else {
      final groupMessageId = int.tryParse(id);
      if (groupMessageId == null || groupMessageId < 0 ||
          groupMessageId > 0xffffffff || _quitGroups.contains(groupId)) {
        return false;
      }
      _trackAnnotation(groupId, groupMessageAlias(
          groupId: groupId, senderPk: sender, pseudoMsgId: groupMessageId), data: data);
    }
    return true;
  }

  /// A magic-prefix control signal (`__revoke__:` / `__face__:` / …) rather
  /// than a displayable message.
  ///
  /// These are COMMANDS. The emit suppression below exists to stop the same
  /// *delivery* being displayed twice in hybrid mode; applying it to a command
  /// does not de-duplicate anything, it just drops the command on the floor —
  /// `Tim2ToxSdkPlatform._maybeInterceptControlSignal` (the only receive-side
  /// `__revoke__` handler that deletes the recalled row) runs from
  /// `messages.listen` and therefore never saw one in the product.
  /// NOT "is any magic-prefix envelope": `__face__:` / `__location__:` /
  /// `__custom__:` are the WIRE ENCODING of real user content (stickers,
  /// locations, custom messages — see the send paths in
  /// `Tim2ToxSdkPlatform.sendMessage`). They must stay on the ordinary
  /// persist-and-display path. Only an envelope that the interceptor actually
  /// SWALLOWS is a command, and today that is `__revoke__:` alone.
  static bool _isControlSignalText(String text) =>
      parseTextControlEnvelope(text).shouldSwallow;

  /// Returns whether the message was actually pushed onto [messages].
  ///
  /// Callers that hand ownership of a side effect (e.g. group unread) to a
  /// `messages.listen` subscriber MUST check this: a suppressed emit means that
  /// subscriber never runs, so the side effect has no owner at all.
  bool _emitInboundMessage(ChatMessage message, {bool force = false}) {
    // In hybrid mode the native advanced listener and the polled simple event
    // describe the same inbound delivery. Persist the polled copy, but do not
    // notify listeners a second time when the native listener surface is live.
    if (!force &&
        (BinaryReplacementHistoryHook.ownsInboundMessageHistory ||
            TIMMessageManager
                .instance.v2TimAdvancedMsgListenerList.isNotEmpty)) {
      return false;
    }
    _messages.add(message);
    return true;
  }

  Stream<bool> get connectionStatusStream => _connectionStatus.stream;
  bool _isConnected = false;
  bool get isConnected => _isConnected;

  /// TEST-ONLY stand-in for the native "can a send to this group reach anyone"
  /// query ([_groupWireReady]); same contract as [debugSetConnected].
  bool Function(String groupId)? debugGroupWireReadyOverride;

  /// TEST-ONLY: inject the exact `isConnected` transition that a real toxcore
  /// link-loss / restore produces (see the poller at the `conn:failed` /
  /// `conn:ok` paths). Every offline-UI widget subscribes to
  /// [connectionStatusStream], so pushing `false` here drives the genuine
  /// production offline handlers (the Add-Friend/Add-Group offline banner, the
  /// self online-dot, the connection gate) with byte-identical input — without
  /// touching the OS network link. Callers must gate this behind kDebugMode + a
  /// test-account seam. No-op-safe: only flips + re-broadcasts state.
  void debugSetConnected(bool connected) {
    _isConnected = connected;
    _connectionStatus.add(connected);
  }

  /// TEST-ONLY presence override for seeded peers: friend ids (normalized to
  /// the 64-hex public key) that [getFriendList] must report as online even
  /// though toxcore has no link to them. A seeded friend
  /// (`tox_friend_add_norequest` of a key that is not on the DHT) can never
  /// come online for real, so without this every product screenshot shows the
  /// active peer as "Offline". Only the REPORTED presence is overridden: the
  /// came-online side effects (avatar push, offline-queue drain) key off the
  /// native flag, so nothing is ever sent to a peer toxcore cannot reach.
  /// Callers must gate this behind kDebugMode + a test-account seam.
  final Set<String> _debugOnlineFriends = {};

  void debugSetFriendOnline(String userId, bool online) {
    final key = _normalizeFriendId(userId);
    if (online) {
      _debugOnlineFriends.add(key);
    } else {
      _debugOnlineFriends.remove(key);
    }
  }

  final Map<String, ChatMessage> _lastByPeer = {};
  Map<String, ChatMessage> get lastMessages => _lastByPeer;
  final Map<String, int> _unreadByPeer = {};

  /// True once an external consumer (the installed [Tim2ToxSdkPlatform]'s
  /// `messages.listen` → `onGroupMessageReceivedForUnread` → [incrementGroupUnread])
  /// owns GROUP unread accrual. When set, [ingestInboundGroupText] must NOT also
  /// bump `_unreadByPeer` for the group, or every Dart-path (poll / l3-inject)
  /// group message would be counted TWICE (ingest bumps directly AND its
  /// `_messages.add` re-enters the platform listener which bumps again). Left
  /// false in headless/test contexts that have no platform listener, so ingest
  /// remains the sole bumper there. Set by the integrator right after wiring
  /// `onGroupMessageReceivedForUnread`.
  bool groupUnreadHandledExternally = false;
  String? _activePeerId;
  String? get activePeerId => _activePeerId; // Expose activePeerId for FakeIM
  final Map<String, DateTime> _typingUntil = {}; // peerId -> expiry

  /// tox typing is STATE, not a heartbeat: toxcore transmits it only when the
  /// sender flips it, so a receiver that expired the flag after 3 s dropped a
  /// still-typing peer as soon as the UI got slow (Windows real-UI VM). Keep it
  /// until the peer clears it or goes offline, with a generous safety cap.
  static const Duration _typingSafetyCap = Duration(seconds: 30);
  final Set<String> _knownGroups = {};
  Set<String> get knownGroups => Set.unmodifiable(_knownGroups);
  Set<String> _quitGroups =
      {}; // Cache of quit groups to avoid async calls in timer
  Set<String> get quitGroups => Set.unmodifiable(_quitGroups);

  /// Groups we are no longer in but whose local history must NOT be deleted:
  /// we were removed (kicked) rather than choosing to leave. History exists
  /// only on this device, so someone else's moderation action must never
  /// destroy it. Account-scoped through the injected preferences.
  static const String _kHistoryRetainedGroups = 'groups_history_retained_v1';
  final Set<String> _historyRetainedGroups = <String>{};

  /// What the history loader may delete on sight: groups the USER left.
  Set<String> get historyPurgeGroups =>
      _quitGroups.difference(_historyRetainedGroups);

  /// S29 block/unblock: in-memory cache of blocked peer Tox IDs (normalized to
  /// 64-char) so the SYNCHRONOUS inbound paths can drop a blocked sender's
  /// message without an async Prefs read. Loaded at login from
  /// `_prefs.getBlackList(prefsAccountScopeToxId)` (the same account-scoped key
  /// the platform's addToBlackList writes) and refreshed by
  /// [refreshBlockedUsers] whenever the UI / L3 mutates the blacklist. Mirrors
  /// the `_quitGroups` cache pattern.
  /// NOTE: Tox has no network-layer block — this is a LOCAL receive-side hide.
  final Set<String> _blockedUsers = {};
  Set<String> get blockedUsers => Set.unmodifiable(_blockedUsers);

  /// True if [peerId] is on the local blacklist (normalized compare, so a
  /// 76-char inbound `from` matches a 64-char stored id and vice-versa).
  bool isBlocked(String peerId) {
    if (_blockedUsers.isEmpty || peerId.isEmpty) return false;
    return _blockedUsers.contains(normalizeToxId(peerId));
  }

  /// Reload the blocked-user cache from persistence. Called at the end of
  /// `login()` (the Tox identity is known by then) and by the platform's
  /// add/delete FromBlackList so a UI / L3 block takes effect mid-session.
  ///
  /// Scoped by [prefsAccountScopeToxId], NOT by [selfId]: the blacklist is
  /// per-account state and `selfId` is the integrator's login placeholder.
  /// A null scope means the identity is not resolvable yet — bail rather than
  /// pass null down, because the blacklist key builders on both host impls
  /// turn a null scope into ONE global slot shared by every local account
  /// (`black_list` / `black_list_default`), which is the failure this scoping
  /// exists to prevent.
  Future<void> refreshBlockedUsers() async {
    final scope = prefsAccountScopeToxId;
    if (scope == null) {
      _logger?.log('[FfiChatService] refreshBlockedUsers: no Tox identity yet, '
          'keeping the current cache');
      return;
    }
    final stored = await _prefs?.getBlackList(scope) ?? const <String>{};
    _blockedUsers
      ..clear()
      ..addAll(stored.map(normalizeToxId));
    _logger?.log(
        '[FfiChatService] refreshBlockedUsers: ${_blockedUsers.length} blocked');
  }

  final Set<String> _processingFileDone =
      {}; // Track files being processed to prevent duplicate handling
  final _progressCtrl = StreamController<
      ({
        int instanceId,
        String peerId,
        String? path,
        int received,
        int total,
        bool isSend,
        String? msgID
      })>.broadcast();
  Stream<
      ({
        int instanceId,
        String peerId,
        String? path,
        int received,
        int total,
        bool isSend,
        String? msgID
      })> get progressUpdates => _progressCtrl.stream;
  final Map<String, DateTime> _lastProgressEmitTime =
      {}; // peerId:path -> last emit time (throttle)
  static const _progressThrottleMs =
      200; // Min interval between progress emissions per transfer
  // P0-8: Upper bound for the "images bypass the auto-download size limit"
  // path. Images skip the user-configured threshold (photos are the
  // common case), but we still cap acceptance so a hostile peer can't push
  // an unbounded payload at us by spoofing an image extension.
  static const int _imageAutoAcceptLimitBytes = 50 * 1024 * 1024; // 50 MiB
  static const int avatarAutoAcceptMaxBytes = 10 * 1024 * 1024;
  static const int _avatarFileKind = 1;

  static bool isAvatarAutoAcceptSizeAllowed(int advertisedSize) =>
      advertisedSize >= 0 && advertisedSize <= avatarAutoAcceptMaxBytes;
  // P1-7: How long a receive transfer can sit without a progress update
  // before we treat it as dead and clean it up.
  // P1-7 refined (H-D): 180s + at-least-one-chunk heuristic. Tox onion
  // path rebuilds and legitimate "long pauses" can approach 60s; the old
  // window killed perfectly healthy transfers on flaky networks.
  static const Duration _fileTransferIdleTimeout = Duration(seconds: 180);
  final Map<String, (String, int)> _progressKeyCache =
      {}; // path -> (uid, fileNumber) cache for fast lookup
  DateTime? _lastPollActivity; // Track last activity time for adaptive polling
  // Avatar management
  final Map<String, String> _friendOnlineStatus =
      {}; // friendId -> 'online' | 'offline'
  final Map<(int instanceId, String sender, int fileNumber),
      ({String fileId, int size})> _pendingAvatarTransfers = {};
  final Map<(int instanceId, String sender), String> _receivedAvatarHashes = {};
  // File transfer management
  final _fileRequestCtrl = StreamController<
      ({
        String peerId,
        int fileNumber,
        int fileSize,
        String fileName,
        int? instanceId,
      })>.broadcast();
  Stream<
      ({
        String peerId,
        int fileNumber,
        int fileSize,
        String fileName,
        int? instanceId,
      })> get fileRequests => _fileRequestCtrl.stream;

  /// Incoming files that failed locally — storage full, write / finalize
  /// errors (checklist M5) — for the app to tell the user about.
  final _fileReceiveFailureCtrl =
      StreamController<FileReceiveFailure>.broadcast();
  Stream<FileReceiveFailure> get fileReceiveFailures =>
      _fileReceiveFailureCtrl.stream;

  // IRC callbacks
  final _ircConnectionStatusCtrl = StreamController<
      ({String channel, int status, String? message})>.broadcast();
  Stream<({String channel, int status, String? message})>
      get ircConnectionStatusStream => _ircConnectionStatusCtrl.stream;
  final _ircUserListCtrl =
      StreamController<({String channel, List<String> users})>.broadcast();
  Stream<({String channel, List<String> users})> get ircUserListStream =>
      _ircUserListCtrl.stream;
  final _ircUserJoinPartCtrl = StreamController<
      ({String channel, String nickname, bool joined})>.broadcast();
  Stream<({String channel, String nickname, bool joined})>
      get ircUserJoinPartStream => _ircUserJoinPartCtrl.stream;
  // Reaction events: (msgID, reactionID, action: 'add' or 'remove', sender)
  final _reactionCtrl = StreamController<
      ({
        String msgID,
        String reactionID,
        String action,
        String sender,
        String? groupID
      })>.broadcast();
  Stream<
      ({
        String msgID,
        String reactionID,
        String action,
        String sender,
        String? groupID
      })> get reactionEvents => _reactionCtrl.stream;
  // Read-receipt tally events: emitted when _handleReceipt records a READ
  // from a group peer, so the platform can push onRecvMessageReadReceipts
  // live instead of waiting for the next pull.
  final _receiptEventsCtrl = StreamController<
      ({String msgID, String? groupID, int readCount})>.broadcast();
  Stream<({String msgID, String? groupID, int readCount})> get receiptEvents =>
      _receiptEventsCtrl.stream;
  // Avatar updated events: emits friendId when a friend's avatar is received and saved
  final _avatarUpdatedCtrl = StreamController<String>.broadcast();
  Stream<String> get avatarUpdated => _avatarUpdatedCtrl.stream;
  // Nickname updated events: emits friendId when a friend's nickname changes
  final _nicknameUpdatedCtrl = StreamController<String>.broadcast();
  Stream<String> get nicknameUpdated => _nicknameUpdatedCtrl.stream;
  final Map<(String peerId, int fileNumber), String> _pendingFileTransfers =
      {}; // Track pending file transfers
  // Track file receive progress: (peerId, fileNumber) -> (received, total, msgID, tempPath, actualPath)
  final Map<
      (String peerId, int fileNumber),
      ({
        int received,
        int total,
        String msgID,
        String? fileName,
        String? tempPath,
        String? actualPath
      })> _fileReceiveProgress = {};
  // Track msgID to fileNumber mapping for progress updates
  final Map<String, (String peerId, int fileNumber)> _msgIDToFileTransfer = {};
  final Map<String, int?> _fileTransferInstanceByMsgID = {};
  // Track fileNumber to msgID mapping: (uid, fileNumber) -> msgID
  final Map<(String peerId, int fileNumber), String> _fileNumberToMsgID = {};
  // Track file path to msgID mapping for send progress correlation
  final Map<String, String> _pathToMsgID = {};
  // P1-7: per-transfer last-progress wall-clock so the poll loop can detect
  // stalled receives (no progress for [_fileTransferIdleTimeout]) and clean
  // them up instead of leaving them as zombie pending messages.
  final Map<(String peerId, int fileNumber), int> _lastProgressTs = {};
  // P1-6: set of transfers currently paused by the remote peer. Tracked so
  // the timeout sweeper doesn't mistakenly cancel a paused-but-healthy
  // transfer.
  final Set<(String peerId, int fileNumber)> _pausedTransfers = {};
  // P2-23: msgID -> outgoing file path. Replaces the previous
  // _lastSentPathByPeer (which was keyed by peer only and so could lose
  // track of concurrent sends to the same peer). The progress_send handler
  // can look up the original local path by msgID directly.
  final Map<String, String> _msgIDToSentPath = {};
  // P1-8: previously a file-level top-level variable shared across every
  // FfiChatService instance in the process (auto_tests run several). Moved
  // into the class so disposing one service doesn't blow away another's
  // mapping. Kept alongside [_msgIDToSentPath] which is the more precise
  // replacement; [_lastSentPathByPeer] remains for legacy progress_send
  // correlation that doesn't yet thread a msgID through.
  final Map<String, String> _lastSentPathByPeer = {};
  final _trackedFileSends =
      <(int, int), ({String peerId, String path, String msgId})>{};

  /// Poll timer callback stored so [triggerPollOnce] can run it immediately (e.g. when file message received).
  void Function()? _pollTimerCallback;

  /// P2-19: reentry guard. The poll callback awaits inside its body
  /// (acceptFileTransfer is awaited from file_request), so a second call
  /// arriving via [triggerPollOnce] while the first is still mid-flight
  /// used to interleave event drains and produce duplicate handling. This
  /// flag turns the second invocation into a no-op; the next timer tick
  /// (or the next triggerPollOnce after this one returns) will pick up
  /// any remaining work.
  bool _pollBusy = false;

  /// Reference to local scheduleNextPoll so [ _scheduleNextPoll] can schedule next poll from async callback.
  void Function()? _scheduleNextPollRef;

  /// Set by [dispose] before the native instance goes away. The poll callback
  /// is `async` and an in-flight run survives `_poller.cancel()`: it used to
  /// keep calling `_ffi.pollText` / `avIterate` after `_ffi.uninit()` — or
  /// against the NEXT account's instance under the same global id — and
  /// re-arm the timer through [_scheduleNextPoll]. Under logout/login churn
  /// (three logout→register→quick-login cycles after an account delete +
  /// switch, macOS real-UI `rui-single-app-optimized`) that is the best-fitting
  /// cause of the debug app EXITING with no Dart error and no crash report.
  bool _pollDisposed = false;

  /// True for the whole duration of [dispose] (which awaits several async
  /// drains AFTER setting [_pollDisposed] and BEFORE `_ffi.uninit()`). A
  /// [startPolling] arriving in that window must not flip [_pollDisposed]
  /// back and arm a timer that would poll across uninit — the exact
  /// use-after-free the teardown flags exist to prevent.
  bool _disposing = false;

  /// True from the start of [dispose] until the next [init]. Unlike
  /// [_disposing] (cleared again once a clean teardown finishes, because the
  /// object is re-initable) this stays latched across the inter-session gap.
  /// Native group join/quit notifications are routed through a process-global
  /// handler that can still point at THIS service while the next account's
  /// native instance is already coming up. Honoring one then would persist
  /// that account's group into this account's (account-scoped) known-groups
  /// list and replace the real list, because [_knownGroups] is already empty.
  bool _sessionClosed = false;

  /// Whether the most recent completed [dispose] actually stopped the native
  /// instance, i.e. reached `_ffi.uninit()`.
  ///
  /// Null until a dispose has completed. False means the drain window expired
  /// and the instance was QUARANTINED instead of freed: `dispose()` returned
  /// NORMALLY, but an undrained background task — including the profile-save
  /// path — can still write through it.
  ///
  /// Hosts need this to decide whether post-teardown work that assumes "no
  /// more native writes" is safe. toxee re-encrypts `tox_profile.tox` after
  /// teardown; doing that behind a quarantined instance lets a later autosave
  /// overwrite the ciphertext with plaintext, leaving the profile unencrypted
  /// while the account's stored verifier says it is protected. "dispose did not
  /// throw" is NOT sufficient to rule that out, which is why this is exposed
  /// separately rather than folded into the returned future.
  bool? get nativeInstanceStopped => _nativeInstanceStopped;
  bool? _nativeInstanceStopped;

  /// Background tasks the poll/native event handling used to fire-and-forget
  /// (`_sendAvatarToAllFriendsOnConnect`, `_drainAllPendingGroupMessages`).
  /// dispose() awaits them like [_activePoll] so a suspended task cannot
  /// resume into a freed native instance after `_ffi.uninit()`.
  final Set<Future<void>> _pollDescendants = {};

  void _spawnPollDescendant(Future<void> Function() task) {
    if (_pollDisposed) return;
    final f = task().catchError((Object e, StackTrace st) {
      _logger?.logError(
          '[FfiChatService] background task failed', e.runtimeType, st);
    });
    _pollDescendants.add(f);
    unawaited(f.whenComplete(() => _pollDescendants.remove(f)));
  }

  /// The currently running poll, awaited by [dispose] before `uninit`.
  Future<void>? _activePoll;

  /// True while an AV call is being set up or is active — see
  /// [setAvSessionActive]. Forces the fast poll cadence so toxav_iterate is
  /// never starved by the idle heuristics.
  bool _avSessionActive = false;

  /// AV-session poll boost. toxav_iterate() is piggybacked on this service's
  /// generic poll loop; the adaptive interval can relax to 1000ms when the
  /// text/file side is idle, which starves ToxAV mid-call (RTP receive,
  /// call-state progress, bitrate control all run off iterate) and causes
  /// audible stutter. Callers flip this on for the whole call lifecycle
  /// (ringing -> in-call -> ended), not just while media flows — call SETUP
  /// also progresses via iterate.
  void setAvSessionActive(bool active) {
    if (_avSessionActive == active) return;
    _avSessionActive = active;
    _logger?.log('[FfiChatService] setAvSessionActive($active)');
    if (active) {
      // The currently-armed timer may be up to 1s away; re-arm promptly so
      // the boost takes effect now, not after the stale interval elapses.
      triggerPollOnce();
    }
  }

  /// Poll-interval policy, extracted as a pure function for unit testing.
  /// Priority: AV call active (20ms, matches the 20ms audio frame cadence)
  /// > file transfer / test multi-instance (50ms) > recent activity (200ms)
  /// > idle (1000ms).
  static Duration computePollInterval({
    required bool avSessionActive,
    required bool hasActiveFileTransfer,
    required bool hasKnownInstances,
    required bool isSharedInstance,
    required Duration timeSinceActivity,
  }) {
    if (avSessionActive) {
      return const Duration(milliseconds: 20);
    }
    if (hasActiveFileTransfer) {
      // Very frequent polling during file transfer
      return const Duration(milliseconds: 50);
    }
    if (hasKnownInstances || isSharedInstance) {
      // Test/multi-instance: poll very often so file_request is consumed promptly
      return const Duration(milliseconds: 50);
    }
    return timeSinceActivity < const Duration(seconds: 2)
        ? const Duration(milliseconds: 200)
        : const Duration(milliseconds: 1000);
  }

  // Offline message queue - use persistence service cache
  // Helper methods to access offline message queue through persistence service
  List<OfflineMessageItem> _getOfflineQueue(String peerId) {
    return _offlineQueuePersistence.getMessages(peerId);
  }

  Future<void> _addToOfflineQueue(String peerId, OfflineMessageItem item) {
    return _offlineQueuePersistence.addMessage(peerId, item);
  }

  /// True if history [row] is the optimistic pending row that offline queue
  /// [item] created. Prefers the durable [OfflineMessageItem.msgID] (added
  /// 2026-05-29) — an exact identity that cannot cross two messages. Falls back
  /// to EXACT-ms timestamp equality for queue files written before the msgID
  /// field existed (msgID == null): the row and the item are stamped from one
  /// shared `now` at enqueue time (see the INVARIANT comments at the
  /// `_queueOffline*` sites), so [itemMs] (== item.timestamp in ms) pins the
  /// row. The remaining same-exact-ms ambiguity only affects those legacy
  /// no-msgID items; new items match by msgID and have no ambiguity.
  bool _offlineRowMatchesItem(
      ChatMessage row, OfflineMessageItem item, int itemMs) {
    final id = item.msgID;
    if (id != null && id.isNotEmpty) return row.msgID == id;
    return row.timestamp.millisecondsSinceEpoch == itemMs;
  }

  Future<void> _clearOfflineQueue(String peerId) async {
    print('[FfiChatService] _clearOfflineQueue: ENTRY - peerId=$peerId');
    await _offlineQueuePersistence.removeMessages(peerId);
    print(
        '[FfiChatService] _clearOfflineQueue: EXIT - Removed offline messages for peerId=$peerId');
  }

  Future<void> _clearGroupOfflineQueue(String groupId) {
    return _clearOfflineQueue(_groupOfflineQueueKey(groupId));
  }

  /// A usable local file path from native: non-empty and absolute for THIS
  /// platform (`C:\...` on Windows, `/...` elsewhere). The old
  /// `startsWith('/')` test rejected every Windows path, so a received file was
  /// never attached to its message there (progress_recv/file_done: "actualPath
  /// is invalid" / "Invalid local path") and the image bubble stayed on the
  /// error placeholder (Windows real-UI, 2026-09-04).
  /// A source file we own and may delete after copying it out: anything under
  /// a `file_recv` directory or the POSIX `/tmp` fallback (separator-agnostic).
  static bool _isTransientSourcePath(String path) =>
      p.split(p.dirname(path)).contains('file_recv') || path.startsWith('/tmp/');

  static bool _isAbsoluteLocalPath(String? path) =>
      path != null && path.isNotEmpty && p.isAbsolute(path);

  /// Returns true if [messageFilePath] (e.g. temp path like /tmp/receiving_foo.txt in history)
  /// and [progressPath] (actual path from native progress) refer to the same received file.
  /// Used to match getHistory() messages (filePath: tempPath) with progressUpdates (path: actual path),
  /// for file/audio/video/avatar receive so that progress can be correlated to the correct history record.
  bool _isSameReceiveFile(String? messageFilePath, String? progressPath) {
    if (messageFilePath == null || progressPath == null) return false;
    if (messageFilePath == progressPath) return true;
    final msgBase = p.basename(messageFilePath);
    final progressBase = p.basename(progressPath);
    if (msgBase == progressBase) return true;
    // History uses temp path like <recvDir>/receiving_<msgID>_<filename>;
    // progress uses actual path (may have tox prefix). P1-2: we used to anchor
    // this on /tmp/receiving_; now anchor on basename so the comparison works
    // for any parent directory (per-account file_recv, /tmp fallback, etc.).
    if (msgBase.startsWith('receiving_')) {
      final nameAfterReceiving = msgBase.substring('receiving_'.length);
      if (progressBase == nameAfterReceiving ||
          progressBase.endsWith('_$nameAfterReceiving')) return true;
      // Strip the embedded msgID prefix (receiving_<msgID>_<filename>) if it
      // looks like one (digits_digits_hex...) — fall back to comparing just
      // the original filename portion.
      final underscoreIdx = nameAfterReceiving.indexOf('_');
      if (underscoreIdx > 0) {
        final afterMsgID = nameAfterReceiving.substring(underscoreIdx + 1);
        // afterMsgID may itself contain '_<peerUid>_filename' from inbound
        // generation, but the most precise match is filename equality at the
        // tail.
        if (progressBase == afterMsgID || progressBase.endsWith('_$afterMsgID'))
          return true;
      }
    }
    return false;
  }

  // Track group message receivers: msgID -> Set of userIDs who received it
  final Map<String, Set<String>> _messageReceivers = {};
  final Map<String, Set<String>> _messageReaders = {};
  void setActivePeer(String? conversationId) {
    if (conversationId == null || conversationId.isEmpty) {
      _activePeerId = null;
      _openChatMentions = null;
      return;
    }
    final normalizedId = ConversationIdUtils.normalize(conversationId);
    if (normalizedId.isEmpty) {
      _activePeerId = null;
      _openChatMentions = null;
      return;
    }
    // Snapshot the unread mentions BEFORE this open reads them (below): the
    // chat page asks for its "@me" jump targets only after the tap made the
    // group active. Re-activating the same group keeps the snapshot.
    final mentions = unreadMentionRows(normalizedId);
    if (mentions.isNotEmpty) {
      _openChatMentions = (groupKey: normalizedId, rows: mentions);
    } else if (_openChatMentions?.groupKey != normalizedId) {
      _openChatMentions = null;
    }
    _activePeerId = normalizedId;
    // CR-07: anchor the read barrier to the conversation's highest message
    // timestamp rather than the local wall clock, so clock drift/rollback
    // between this device and the remote peer can't inflate or zero the
    // unread count on restart.
    // Tracked, not bare-`unawaited`: dispose() must be able to drain this or a
    // logout right after opening a conversation loses the read barrier. See
    // [_readBarrierWrites].
    // Wire READ receipts BEFORE the barrier flags the rows (this — the
    // setActivePeer path — is what a real chat OPEN drives; the row-menu
    // mark-read runs through markConversationRead below).
    _sendReadReceiptsOnView(normalizedId);
    _trackReadBarrierWrite(
        _messageHistoryPersistence.markConversationViewed(conversationId));
    _unreadByPeer[normalizedId] = 0;
  }

  /// Mark a conversation read WITHOUT making it the active conversation.
  ///
  /// This is the "mark as read" action that does not open the conversation
  /// (e.g. the conversation-list context-menu item). It advances the
  /// persisted read barrier and flags the conversation's current non-self
  /// messages `isRead` — exactly like [setActivePeer] does on open, so the
  /// read state survives a restart — and zeroes the in-memory GROUP counter,
  /// but unlike [setActivePeer] it does NOT change [_activePeerId] (the user
  /// did not navigate into the conversation).
  ///
  /// C2C unread is derived from persistence ([getC2CUnreadCount] →
  /// [MessageHistoryPersistence.getUnreadCount]), so advancing the barrier +
  /// flagging messages read is sufficient to zero it. GROUP unread reads the
  /// in-memory `_unreadByPeer` counter, which is zeroed here.
  ///
  /// Awaitable so callers (the Platform `cleanConversationUnreadMessageCount`)
  /// can fire the conversation-list refresh only after the barrier is saved.
  Future<void> markConversationRead(String conversationId) async {
    conversationId = _canonicalSelfAware(conversationId);
    final normalizedId = ConversationIdUtils.normalize(conversationId);
    if (normalizedId.isEmpty) return;
    // Zero the in-memory GROUP counter BEFORE the awaited barrier write below.
    // `markConversationViewed` can await disk I/O; if a group message arrived
    // DURING that await and we zeroed afterwards, we would clobber the
    // freshly-incremented unread (the group inbound path bumps `_unreadByPeer`
    // synchronously). Zeroing first means an inbound during the await leaves
    // the counter at the new (correct) value, not 0.
    if (_unreadByPeer.containsKey(normalizedId)) {
      _unreadByPeer[normalizedId] = 0;
    }
    // Wire receipts FIRST: markConversationViewed itself flags the non-self
    // rows isRead, so a post-barrier scan would find nothing unread.
    _sendReadReceiptsOnView(normalizedId);
    await _messageHistoryPersistence.markConversationViewed(conversationId);
  }

  /// Wire READ receipts for the conversation the user just viewed, for BOTH
  /// conversation kinds — the product half of the read tick.
  ///
  /// Groups used to be excluded here, and UIKit's own reader trigger only ever
  /// fires for rows whose `needReadReceipt` is true. That flag is set on
  /// OUTGOING rows and never travels on the wire, so an inbound group row is
  /// always false and the group read tick could never flip no matter how
  /// complete the transport underneath was. Viewing the conversation is the
  /// trigger that does exist on every platform, so it drives both kinds.
  ///
  /// Deliberately NOT done: carrying `needReadReceipt` on the wire. It is
  /// author-local metadata (it gates the author's receipt menu and receipt
  /// query); product group read reporting runs through the conversation/read
  /// APIs, subject to their own eligibility and bounds. A carrier would need
  /// capability negotiation with older builds, a new control kind and a
  /// per-(group, author, message) correlation store, and a reader that gated
  /// on it would stop receipting authors that never announce.
  void _sendReadReceiptsOnView(String normalizedId) {
    if (_knownGroups.contains(normalizedId)) {
      _sendGroupReadReceiptsOnView(normalizedId);
      return;
    }
    _sendC2cReadReceiptsOnView(normalizedId);
  }

  /// Wire READ receipts for a C2C conversation the user just viewed — the
  /// product half of the double-tick (previously chat-open was LOCAL-only:
  /// no wire receipt ever left the reader). Bounded to the most recent 50
  /// unread inbound rows; group ids never match the 64-hex gate.
  void _sendC2cReadReceiptsOnView(String normalizedId) {
    if (isSelfPeer(normalizedId)) return; // self conversation: local-only
    if (normalizedId.length != 64 ||
        !RegExp(r'^[0-9A-Fa-f]{64}$').hasMatch(normalizedId) ||
        _knownGroups.contains(normalizedId)) {
      return;
    }
    final history = _historyById[normalizedId];
    if (history == null || history.isEmpty) return;
    // OFFLINE gate (codex P1): the native control send retries a friend that
    // is offline with a SYNCHRONOUS 2s sleep per call — 50 rows would block
    // the UI isolate for minutes. The peer cannot receive receipts while
    // offline anyway; the rows still flip isRead locally (product read
    // state). The wire receipts are QUEUED per peer (persisted via _prefs)
    // and flushed by [_flushPendingReadReceipts] on the peer's came-online
    // transition — the queue exists because the local isRead flip below also
    // removes the row from every future on-view scan, so a dropped receipt
    // here was dropped FOREVER (recorded limit of the receipt round-trip,
    // now closed).
    final peerOnline = _friendOnlineStatus[normalizedId] != 'offline';
    // Explicit newest-first by TIMESTAMP (codex P1): startup reverses the
    // shared cache, so index order is not a recency order.
    final candidates = <int>[];
    for (var i = 0; i < history.length; i++) {
      final msg = history[i];
      if (!msg.isSelf && !msg.isRead) candidates.add(i);
    }
    candidates.sort((a, b) {
      final byTime = history[b].timestamp.compareTo(history[a].timestamp);
      return byTime != 0 ? byTime : b.compareTo(a); // GH-6 stable tiebreak
    });
    var sent = 0;
    final deferred = <String>[];
    for (final i in candidates.take(50)) {
      final msg = history[i];
      history[i] = msg.copyWith(isRead: true);
      final rowMsgID = msg.msgID;
      if (rowMsgID != null && rowMsgID.isNotEmpty) {
        if (peerOnline) {
          unawaited(_sendReceipt(normalizedId, rowMsgID, 'read'));
        } else {
          deferred.add(rowMsgID);
        }
      }
      sent++;
    }
    if (deferred.isNotEmpty) {
      unawaited(_queuePendingReadReceipts(normalizedId, deferred));
    }
    if (sent > 0) unawaited(_saveHistory(normalizedId));
  }

  /// Group aliases this session already wired an on-view READ receipt for.
  /// Insertion-ordered and bounded, exactly like [_receiptedGroupAliases]:
  /// re-opening a conversation must not re-send receipts for rows an earlier
  /// open already receipted (the local `isRead` flip below normally hides them
  /// from the next scan, but history reloads and the row-menu mark-read both
  /// reach the same rows by other routes).
  final Set<String> _readReceiptedGroupRows = <String>{};
  static const int _maxReadReceiptedGroupRows = 4096;
  bool _claimGroupReadReceipt(String key) {
    if (!_readReceiptedGroupRows.add(key)) return false;
    if (_readReceiptedGroupRows.length > _maxReadReceiptedGroupRows) {
      _readReceiptedGroupRows.remove(_readReceiptedGroupRows.first);
    }
    return true;
  }

  /// Claim the group READ-receipt slot for [msg] in [groupID], under the SAME
  /// identity [_sendGroupReadReceiptsOnView] claims (the row's `gmid:` alias
  /// when it carries one, else its local id) so the two reader triggers cannot
  /// each spend a send on the same row. Returns false when this session already
  /// receipted that row.
  ///
  /// Exposed for `Tim2ToxSdkPlatform.markGroupMessageAsRead`, which UIKit calls
  /// on EVERY group chat open and which used to walk the whole loaded window
  /// with no claim and no `isRead` skip — one private packet per inbound row of
  /// the window, per tap, per member. That is the traffic the native
  /// per-sender receipt budget had to be widened for; sharing this claim set
  /// (bounded, FIFO) is what brings the honest ceiling back down.
  bool claimGroupReadReceiptForRow(String groupID, ChatMessage msg) {
    if (groupID.isEmpty) return false;
    final rowId = msg.msgID ?? '';
    final wireMsgID = msg.altMsgIds.firstWhere(
      (id) => id.startsWith('gmid:'),
      orElse: () => rowId,
    );
    if (wireMsgID.isEmpty) return false;
    return _claimGroupReadReceipt('$groupID|$wireMsgID');
  }

  /// Wire READ receipts for a GROUP the user just viewed — the product trigger
  /// the group read tick was missing (see [_sendReadReceiptsOnView]).
  ///
  /// One receipt per unread inbound row, addressed to that row's AUTHOR (their
  /// per-group key) and echoing the cross-peer `gmid:` alias, i.e. exactly the
  /// payload [markMessageAsRead] builds — no new wire field, no native change.
  /// Bounded to the 50 most recent unread rows like the C2C walk: a group that
  /// accumulated a thousand unread lines must not fan out a thousand private
  /// packets on one tap, and the tick means "at least one member read", so the
  /// newest rows are the ones worth paying for.
  ///
  /// No online gate here (the C2C walk has one because its native send sleeps
  /// synchronously for an offline friend): the NGC send is non-blocking and
  /// every outcome that did not reach the wire is parked by [_sendReceipt] in
  /// the pending group queue.
  ///
  /// The whole walk parks under ONE prefs write — see
  /// [_beginGroupReadReceiptParkBatch] for why that is safe.
  void _sendGroupReadReceiptsOnView(String gid) {
    final history = _historyById[gid];
    if (history == null || history.isEmpty) return;
    // Newest-first BY TIMESTAMP (index order is not a recency order — startup
    // reverses the shared cache), same rule as the C2C walk.
    final candidates = <int>[];
    for (var i = 0; i < history.length; i++) {
      final msg = history[i];
      if (!msg.isSelf && !msg.isRead) candidates.add(i);
    }
    candidates.sort((a, b) {
      final byTime = history[b].timestamp.compareTo(history[a].timestamp);
      return byTime != 0 ? byTime : b.compareTo(a);
    });
    var flipped = 0;
    // Captured before the loop: the parks below resolve their own scope from
    // the same (still current) instance, and the batch's single write must use
    // that account's key even though it runs after the walk returns.
    final scope = _groupReadReceiptScope();
    final ownsParkBatch = _beginGroupReadReceiptParkBatch(scope);
    try {
      for (final i in candidates.take(50)) {
        final msg = history[i];
        history[i] = msg.copyWith(isRead: true);
        flipped++;
        final author = msg.fromUserId;
        // The author must be a per-group key we can address; a self row cannot
        // be here (non-self filter above) and reactions are never receipted.
        if (author.isEmpty ||
            author == _selfId ||
            _isReactionMessage(msg.text)) {
          continue;
        }
        // The author has never seen OUR row id, so echo the cross-peer alias
        // when the row carries one — same rule as [markMessageAsRead] and as
        // the automatic 'received' receipt in ingestInboundGroupText.
        final wireMsgID = msg.altMsgIds.firstWhere(
          (id) => id.startsWith('gmid:'),
          orElse: () => msg.msgID ?? '',
        );
        if (wireMsgID.isEmpty) continue;
        if (!_claimGroupReadReceipt('$gid|$wireMsgID')) continue;
        unawaited(_sendReceipt(author, wireMsgID, 'read', groupID: gid));
      }
    } finally {
      _endGroupReadReceiptParkBatch(ownsParkBatch, scope);
    }
    if (flipped > 0) unawaited(_saveHistory(gid));
  }

  /// Preferences key for the per-peer queue of READ receipts that could not
  /// be sent because the peer was offline at chat-open time.
  ///
  /// ACCOUNT-SCOPED (codex): a raw per-peer key would be shared across every
  /// account on the device and never collected on account deletion. When no
  /// account scope is available the caller must skip persistence entirely
  /// (the in-memory half still works) rather than fall back to a shared
  /// global slot — same discipline as the blacklist key family.
  static String _pendingReadReceiptsKey(String accountScope, String peerId) =>
      'pending_read_receipts_${accountScope}_$peerId';

  /// In-memory half of the pending READ-receipt queue (peer -> row msgIDs).
  /// Always maintained so the offline->online flush works even when no
  /// preferences service is injected; [_prefs] (when present) mirrors it so
  /// the queue survives a restart.
  final Map<String, Set<String>> _pendingReadReceiptsMem = {};

  /// Record [msgIDs] into the peer's pending READ-receipt queue.
  ///
  /// The queue holds row msgIDs only — the hash-echo correlator is derived
  /// from the row TEXT at send time ([_sendReceipt] resolves the row via
  /// _findC2cRow), and the row survives in persisted history, so the queue
  /// stays valid across a restart. Bounded to the newest 200 entries per
  /// peer; a backlog beyond that is more identical-text ambiguity than the
  /// sender's oldest-unflagged-first hash matching can pair meaningfully.
  Future<void> _queuePendingReadReceipts(
      String peerId, List<String> msgIDs) async {
    final mem = _pendingReadReceiptsMem.putIfAbsent(peerId, () => <String>{});
    mem.addAll(msgIDs);
    while (mem.length > 200) {
      mem.remove(mem.first);
    }
    _bumpDiag('receiptsReadQueuedOffline');
    final prefs = _prefs;
    final scope = prefsAccountScopeToxId;
    if (prefs == null || scope == null) return;
    try {
      await prefs.setStringList(
        _pendingReadReceiptsKey(scope, peerId),
        mem.toList(),
      );
    } catch (_) {
      // Receipt bookkeeping must never break the read path.
    }
  }

  /// Send (and clear) the queued READ receipts for [peerId], called on its
  /// offline -> online transition. Both queue halves are cleared BEFORE
  /// sending: a re-sent 'read' hash-receipt would flip the sender's NEXT
  /// unflagged row with identical text (oldest-unflagged-first matching), so
  /// losing a receipt on a crash mid-flush is strictly safer than
  /// double-sending.
  ///
  /// [instanceId] pins the native sends to the instance the came-online
  /// transition was observed on. The caller launches this unawaited from
  /// inside a `runWithInstance*` scope, so by the time the post-prefs-await
  /// continuation sends, that scope has already restored the previous
  /// instance — in multi-instance test harnesses the receipt would otherwise
  /// leave on the wrong instance. Production runs the default instance (0)
  /// and never switches. The switch wraps only the synchronous body of
  /// [_sendReceipt] (its native call precedes any await), mirroring the
  /// never-hold-across-await discipline.
  Future<void> _flushPendingReadReceipts(String peerId,
      {int instanceId = 0}) async {
    final pending = <String>[];
    final mem = _pendingReadReceiptsMem.remove(peerId);
    if (mem != null) pending.addAll(mem);
    final prefs = _prefs;
    final scope = prefsAccountScopeToxId;
    if (prefs != null && scope != null) {
      try {
        final key = _pendingReadReceiptsKey(scope, peerId);
        final stored = await prefs.getStringList(key);
        if (stored != null && stored.isNotEmpty) {
          for (final msgID in stored) {
            if (!pending.contains(msgID)) pending.add(msgID);
          }
          await prefs.setStringList(key, const <String>[]);
        }
      } catch (_) {
        // Prefs unusable mid-flush (codex): sending anyway would leave the
        // DURABLE half uncleared, and a later flush would re-send it — a
        // duplicated 'read' hash-receipt can flip the sender's NEXT
        // unflagged row with identical text. Put the in-memory half back
        // and retry the whole flush on a later came-online transition.
        if (mem != null && mem.isNotEmpty) {
          _pendingReadReceiptsMem
              .putIfAbsent(peerId, () => <String>{})
              .addAll(mem);
        }
        return;
      }
    }
    if (pending.isEmpty) return;
    for (final msgID in pending) {
      final prev = instanceId != 0 ? _ffi.getCurrentInstanceId() : 0;
      if (instanceId != 0) _ffi.setCurrentInstance(instanceId);
      try {
        await _sendReceipt(peerId, msgID, 'read');
      } finally {
        if (instanceId != 0) _ffi.setCurrentInstance(prev);
      }
    }
    _bumpDiag('receiptsReadFlushedOnline');
  }

  // ---------------------------------------------------------------------------
  // GROUP sibling of the pending-READ-receipt queue above.
  //
  // `SendGroupReceipt` fails closed with -3 when the row's author is not a live
  // NGC peer (offline, not yet re-synced), and nothing retried: the on-view walk
  // flags the row read in the same breath, so the row never reappears in a
  // later scan and that reader was lost to the author forever. This parks the
  // receipt per (group, author) and re-sends it the moment that author is a
  // resolvable group peer again.
  //
  // ONE account-scoped preferences key holds the whole group queue (the C2C
  // queue can afford a key per peer; a key per (group, author) pair could not
  // be enumerated back at startup). Entries are JSON triples so a `|` inside a
  // `gmid:` alias cannot be mistaken for a field separator.
  // ---------------------------------------------------------------------------

  /// ACCOUNT-SCOPED, exactly like [_pendingReadReceiptsKey]: no account scope
  /// means no persistence at all, never a shared global slot.
  static String _pendingGroupReadReceiptsKey(String accountScope) =>
      'pending_group_read_receipts_$accountScope';

  /// ACCOUNT SCOPE -> (`<groupID>|<authorKey>` -> the row ids, usually `gmid:`
  /// aliases, whose READ receipt still has to reach that author).
  ///
  /// THE OUTER KEY IS NOT DECORATION (codex P2). The durable half was already
  /// one prefs key per account, but the memory half was keyed by (group,
  /// author) alone — and the multi-instance harness routes SEVERAL accounts
  /// through ONE service. Account A parking a receipt for author C in a shared
  /// group could then be flushed by a line from C observed on account B, from
  /// B's native instance: C would credit the read to the wrong reader. Keying
  /// memory by the same scope the prefs key uses makes "flush what THIS account
  /// parked" expressible at all.
  final Map<String, Map<String, Set<String>>> _pendingGroupReadReceiptsMem = {};

  /// Memoized one-shot recovery of the durable half, PER ACCOUNT SCOPE (same
  /// reason as the queue itself: one memo for the whole service let the first
  /// account's read stand in for every other account's, so their durable
  /// queues were never recovered — and were erased by the next whole-blob
  /// write). A prefs read per inbound group line would be far too hot, so each
  /// scope is read back once per session (and only once it exists).
  final Map<String, Future<void>> _groupReadReceiptQueueHydration = {};

  /// Number of whole-blob prefs writes the group queue has made. Test-visible
  /// evidence for the park-burst coalescing (see
  /// [_beginGroupReadReceiptParkBatch]); nothing in production reads it.
  int debugGroupReadReceiptQueueWrites = 0;

  /// The scope both queue halves are keyed by, resolved from the CURRENT
  /// instance. Callers must capture it SYNCHRONOUSLY, before any await, for
  /// exactly the reason [_flushPendingReadReceipts] captures the instance id:
  /// after an await the harness has already restored another instance, and
  /// this would resolve that other account's identity.
  ///
  /// Never null: the memory half has to work before an identity exists, so a
  /// scope-less session falls back to an instance-local key that cannot
  /// collide with a Tox id. Persistence stays gated on a REAL scope
  /// ([_persistPendingGroupReadReceipts] / [_hydratePendingGroupReadReceipts]
  /// both refuse the fallback), so the fallback can never write the shared
  /// global slot the account scoping exists to prevent.
  String _groupReadReceiptScope() =>
      prefsAccountScopeToxId ?? '#${_ffi.getCurrentInstanceId()}';

  Map<String, Set<String>> _groupReadReceiptQueueFor(String scope) =>
      _pendingGroupReadReceiptsMem.putIfAbsent(
          scope, () => <String, Set<String>>{});

  /// Single-writer chain for every section that READS or WRITES the durable
  /// half of the group queue.
  ///
  /// WHY (codex P1): hydrate-then-write (a park) and clear-then-write (a flush)
  /// are both read-modify-write cycles on ONE whole-blob key, and they used to
  /// interleave. The losing order is: a hydrate's prefs read completes, a flush
  /// then clears the blob and SENDS those ids, and the stale hydrate result is
  /// merged back and written — so a later flush re-sends receipts the author
  /// already has. Serializing the sections makes that ordering impossible.
  ///
  /// SENDS STAY OUTSIDE the section on purpose: a send that fails re-parks
  /// through [_sendReceipt], and taking this gate from inside a section that
  /// already holds it would deadlock the chain.
  Future<void> _groupReadReceiptQueueGate = Future<void>.value();

  Future<T> _withGroupReadReceiptQueue<T>(Future<T> Function() body) {
    final previous = _groupReadReceiptQueueGate;
    final release = Completer<void>();
    _groupReadReceiptQueueGate = release.future;
    return previous
        .then((_) => body())
        .whenComplete(() => release.complete());
  }

  /// Same per-key bound as the C2C queue, plus a bound on the number of keys:
  /// an unbounded set of (group, author) pairs must not be able to grow the
  /// persisted blob without limit.
  static const int _maxPendingGroupReadReceiptsPerAuthor = 200;
  static const int _maxPendingGroupReadReceiptAuthors = 64;

  static String _groupReadReceiptQueueKey(String groupID, String authorKey) =>
      '$groupID|$authorKey';

  Future<void> _hydratePendingGroupReadReceipts(String scope) {
    final prefs = _prefs;
    // Nothing durable to recover (yet): leave the memo unset so a later call,
    // once a real account scope exists, still gets its one read. The `#<id>`
    // fallback scope has no durable half by construction.
    if (prefs == null || accountScopeFromToxId(scope) == null) {
      return Future<void>.value();
    }
    return _groupReadReceiptQueueHydration[scope] ??= () async {
      try {
        final stored =
            await prefs.getStringList(_pendingGroupReadReceiptsKey(scope));
        if (stored == null || stored.isEmpty) return;
        // Created only once there is something to put in it, so merely
        // OBSERVING an account (the flush hook hydrates on the first line it
        // sees) cannot leave an empty per-scope map behind.
        final queue = _groupReadReceiptQueueFor(scope);
        for (final entry in stored) {
          final decoded = jsonDecode(entry);
          if (decoded is! List || decoded.length != 3) continue;
          final gid = decoded[0];
          final author = decoded[1];
          final msgID = decoded[2];
          if (gid is! String || author is! String || msgID is! String) continue;
          if (gid.isEmpty || author.isEmpty || msgID.isEmpty) continue;
          final key = _groupReadReceiptQueueKey(gid, author);
          // RECOVERY IS BOUNDED TOO (codex): we only ever WRITE a capped blob,
          // but a blob from an older build, a hand-edited one, or one merged
          // across an upgrade must not be able to grow the in-memory queue past
          // the same caps an enqueue applies.
          if (!queue.containsKey(key) &&
              queue.length >= _maxPendingGroupReadReceiptAuthors) {
            continue;
          }
          final mem = queue.putIfAbsent(key, () => <String>{});
          if (mem.length >= _maxPendingGroupReadReceiptsPerAuthor &&
              !mem.contains(msgID)) {
            continue;
          }
          mem.add(msgID);
        }
      } catch (_) {
        // Receipt bookkeeping must never break the read path.
      }
    }();
  }

  /// Write ONE account's whole in-memory queue back. Called with the queue
  /// ALREADY in the state we want persisted, so a crash right after leaves the
  /// durable half at most one operation behind the memory half.
  ///
  /// [scope] is passed in rather than re-read here: every caller captured it
  /// before its awaits, and re-reading `prefsAccountScopeToxId` after an await
  /// would resolve whichever instance the harness has made current by then —
  /// i.e. write one account's queue under another account's key.
  Future<void> _persistPendingGroupReadReceipts(String scope) async {
    final prefs = _prefs;
    if (prefs == null || accountScopeFromToxId(scope) == null) return;
    final flat = <String>[];
    for (final entry in (_pendingGroupReadReceiptsMem[scope] ??
            const <String, Set<String>>{})
        .entries) {
      final sep = entry.key.lastIndexOf('|');
      if (sep <= 0) continue;
      final gid = entry.key.substring(0, sep);
      final author = entry.key.substring(sep + 1);
      for (final msgID in entry.value) {
        flat.add(jsonEncode(<String>[gid, author, msgID]));
      }
    }
    debugGroupReadReceiptQueueWrites++;
    await prefs.setStringList(_pendingGroupReadReceiptsKey(scope), flat);
  }

  /// The account scope and memory-queue keys of the on-view walk currently
  /// collecting parks, or null when no walk is collecting. See
  /// [_beginGroupReadReceiptParkBatch].
  ({String scope, Set<String> keys})? _groupReadReceiptParkBatch;

  /// Open a coalescing window around ONE on-view walk: each park inside it
  /// mutates the memory queue immediately but writes prefs zero times, and the
  /// single whole-blob write happens in [_endGroupReadReceiptParkBatch].
  ///
  /// WHY (codex P2): a park was a full-blob prefs write, and one group open
  /// walks up to 50 rows — near the 64-pair x 200-entry bound that serialized
  /// and pushed a large blob across the iOS/Android prefs bridge 50 times for
  /// a single tap.
  ///
  /// WHY THE CLEAR-BEFORE-SEND ORDERING SURVIVES IT: the rule the flush path
  /// depends on is "never SEND a receipt that is still in the PERSISTED queue"
  /// (a re-sent receipt costs the author a Dart event and burns its per-sender
  /// budget). Deferring a write can only leave the durable half BEHIND the
  /// memory half — missing ids — never ahead of it. A flush that interleaves
  /// with a walk removes the ids from memory and writes a blob that never
  /// contained them, so it still cannot send anything the durable half holds;
  /// and [_flushPendingGroupReadReceipts] keeps persisting BEFORE it sends,
  /// which is unaffected by the batch (a flush never runs inside one: the walk
  /// loop is synchronous, so no inbound event can be delivered between rows).
  /// The one thing coalescing costs is a crash INSIDE a walk, which loses that
  /// walk's parks — strictly less than the pre-fix defect it replaces, where a
  /// retryable send failure lost them unconditionally.
  ///
  /// Returns whether THIS call owns the window. A walk that finds a window
  /// already open does not open a second one; parks whose scope does not match
  /// the open window's take the immediate-write path instead of joining it
  /// (codex P2: one service-wide window whose owner persists only ITS scope
  /// would leave another account's parks memory-only).
  bool _beginGroupReadReceiptParkBatch(String scope) {
    if (_groupReadReceiptParkBatch != null) return false;
    _groupReadReceiptParkBatch = (scope: scope, keys: <String>{});
    return true;
  }

  /// Close the window [_beginGroupReadReceiptParkBatch] opened and write the
  /// whole queue once. [scope] was captured by the walk before it started.
  void _endGroupReadReceiptParkBatch(bool owns, String scope) {
    if (!owns) return;
    final batch = _groupReadReceiptParkBatch;
    _groupReadReceiptParkBatch = null;
    if (batch == null || batch.keys.isEmpty) return;
    unawaited(_persistGroupReadReceiptParkBatch(scope, batch.keys)
        .catchError((Object e, StackTrace st) {
      // Receipt bookkeeping must never break the read path; the in-memory half
      // still flushes in this session.
      _logger?.logError(
          '[FfiChatService] persisting parked group read receipts failed',
          e,
          st);
    }));
  }

  Future<void> _persistGroupReadReceiptParkBatch(
          String scope, Set<String> touchedKeys) =>
      // One critical section: nothing may clear the blob between this hydrate
      // and this write (see [_withGroupReadReceiptQueue]).
      _withGroupReadReceiptQueue(() async {
        // Recover the durable half BEFORE the single write, for the same reason
        // an un-batched park does it: the write replaces the WHOLE blob.
        await _hydratePendingGroupReadReceipts(scope);
        // Hydration merges older ids back into the keys this walk touched, so
        // re-apply the per-author bound before the blob goes out.
        final queue = _pendingGroupReadReceiptsMem[scope];
        if (queue != null) {
          for (final key in touchedKeys) {
            final mem = queue[key];
            if (mem == null) continue;
            while (mem.length > _maxPendingGroupReadReceiptsPerAuthor) {
              mem.remove(mem.first);
            }
          }
        }
        await _persistPendingGroupReadReceipts(scope);
      });

  /// Park [msgIDs] (row ids / `gmid:` aliases) for [authorKey] in [groupID],
  /// under the account [scope] the caller captured synchronously.
  Future<void> _queuePendingGroupReadReceipts(String scope, String groupID,
      String authorKey, List<String> msgIDs) async {
    if (groupID.isEmpty || authorKey.isEmpty || msgIDs.isEmpty) return;
    final batch = _groupReadReceiptParkBatch;
    if (batch != null && batch.scope == scope) {
      // Coalesced: memory now, ONE prefs write when the walk ends.
      batch.keys
          .add(_applyGroupReadReceiptPark(scope, groupID, authorKey, msgIDs));
      return;
    }
    // Memory first and synchronously, so a flush racing this park still sees
    // it; the durable half follows inside the gate.
    _applyGroupReadReceiptPark(scope, groupID, authorKey, msgIDs);
    try {
      await _withGroupReadReceiptQueue(() async {
        // Recover the durable half FIRST: persisting writes the whole blob, so
        // an un-hydrated queue would otherwise be erased by the first enqueue
        // after a restart.
        await _hydratePendingGroupReadReceipts(scope);
        await _persistPendingGroupReadReceipts(scope);
      });
    } catch (_) {
      // Receipt bookkeeping must never break the read path; the in-memory half
      // still flushes in this session.
    }
  }

  /// The memory half of one park — synchronous on purpose, so a walk's parks
  /// are visible to a flush the moment the walk records them, whether or not
  /// their prefs write has happened yet. Returns the queue key it touched.
  String _applyGroupReadReceiptPark(
      String scope, String groupID, String authorKey, List<String> msgIDs) {
    final queue = _groupReadReceiptQueueFor(scope);
    final key = _groupReadReceiptQueueKey(groupID, authorKey);
    if (!queue.containsKey(key) &&
        queue.length >= _maxPendingGroupReadReceiptAuthors) {
      // Insertion-ordered: evict the pair whose receipts have waited longest.
      queue.remove(queue.keys.first);
    }
    final mem = queue.putIfAbsent(key, () => <String>{});
    mem.addAll(msgIDs);
    while (mem.length > _maxPendingGroupReadReceiptsPerAuthor) {
      mem.remove(mem.first);
    }
    _bumpDiag('groupReceiptsQueuedOffline');
    return key;
  }

  /// Send (and clear) the READ receipts parked for [authorKey] in [groupID].
  ///
  /// Both halves are cleared BEFORE any send, exactly like
  /// [_flushPendingReadReceipts]: a re-sent group receipt costs the author a
  /// Dart event and two history scans (and burns its per-sender budget), so
  /// losing one on a crash mid-flush is strictly safer than double-sending.
  /// [instanceId] pins the native sends to the instance the "author is live"
  /// signal was observed on, and [scope] pins the queue to the ACCOUNT that
  /// observed it — see [_flushPendingReadReceipts] for why the caller has to
  /// capture both synchronously. Another account's parks for the same (group,
  /// author) pair live under their own scope and are deliberately untouched:
  /// sending them from this instance would credit the read to the wrong reader.
  Future<void> _flushPendingGroupReadReceipts(
      String scope, String groupID, String authorKey,
      {int instanceId = 0}) async {
    final key = _groupReadReceiptQueueKey(groupID, authorKey);
    // CLEAR BOTH HALVES INSIDE THE GATE, then send outside it: the removal and
    // the write must not be separated by another section's write (see
    // [_withGroupReadReceiptQueue]), and the sends must not hold the gate
    // because a failed send re-parks through [_sendReceipt].
    final pending = await _withGroupReadReceiptQueue<Set<String>?>(() async {
      final taken = _pendingGroupReadReceiptsMem[scope]?.remove(key);
      if (taken == null || taken.isEmpty) return null;
      try {
        await _persistPendingGroupReadReceipts(scope);
      } catch (_) {
        // Prefs unusable mid-flush: sending now would leave the DURABLE half
        // holding these ids, and a later flush would re-send them. Put them
        // back and retry on the author's next sign of life (same rule as C2C).
        _groupReadReceiptQueueFor(scope)
            .putIfAbsent(key, () => <String>{})
            .addAll(taken);
        return null;
      }
      return taken;
    });
    if (pending == null || pending.isEmpty) return;
    for (final msgID in pending) {
      final prev = instanceId != 0 ? _ffi.getCurrentInstanceId() : 0;
      if (instanceId != 0) _ffi.setCurrentInstance(instanceId);
      try {
        // A still-absent author lands back in the queue through the -3 branch
        // of [_sendReceipt]; nothing here has to know about the retry.
        await _sendReceipt(authorKey, msgID, 'read', groupID: groupID);
      } finally {
        if (instanceId != 0) _ffi.setCurrentInstance(prev);
      }
    }
    _bumpDiag('groupReceiptsFlushedOnline');
  }

  /// The came-online hook for the group queue: an inbound group line PROVES its
  /// author is a resolvable NGC peer right now (the line arrived through it),
  /// which is exactly the condition `SendGroupReceipt` needs. Synchronous and
  /// cheap (one map lookup) when nothing is parked for that author.
  void _flushPendingGroupReadReceiptsForLivePeer(
      String groupID, String authorKey) {
    if (groupID.isEmpty || authorKey.isEmpty) return;
    final instanceId = _ffi.getCurrentInstanceId();
    // Captured synchronously, like the instance id, and for the same reason:
    // this is the account that OBSERVED the author, and it is the only account
    // whose parks may be sent from this instance.
    final scope = _groupReadReceiptScope();
    final key = _groupReadReceiptQueueKey(groupID, authorKey);
    final parked = _pendingGroupReadReceiptsMem[scope]?[key];
    if (parked == null || parked.isEmpty) {
      // Nothing in memory — but a queue persisted by a previous run has not
      // been read back yet. Recover it once, then flush if this author is in
      // it. Later lines take the cheap path above.
      if (!_groupReadReceiptQueueHydration.containsKey(scope)) {
        // Gated like every other prefs-touching section: this read must not
        // land in the middle of a park's or a flush's read-modify-write.
        unawaited(_withGroupReadReceiptQueue(
                () => _hydratePendingGroupReadReceipts(scope))
            .then((_) {
          if (_pendingGroupReadReceiptsMem[scope]?[key]?.isNotEmpty ?? false) {
            return _flushPendingGroupReadReceipts(scope, groupID, authorKey,
                instanceId: instanceId);
          }
          return null;
        }).catchError((Object e, StackTrace st) {
          _logger?.logError(
              '[FfiChatService] recovering parked group read receipts failed',
              e,
              st);
        }));
      }
      return;
    }
    unawaited(_flushPendingGroupReadReceipts(scope, groupID, authorKey,
            instanceId: instanceId)
        .catchError((Object e, StackTrace st) {
      _logger?.logError(
          '[FfiChatService] flushing parked group read receipts failed', e, st);
    }));
  }

  /// Unread count for the product sidebar / conversation list.
  ///
  /// #27 fix: C2C conversations route to the PATH-INDEPENDENT
  /// [getC2CUnreadCount] (persistence + lastView barrier) so the hybrid
  /// under-count is fixed for the product too — the in-memory `_unreadByPeer`
  /// counter is only bumped by FfiChatService's own inbound path, so when the
  /// binary-replacement hook persists an inbound C2C message first (and the
  /// poll path dedups it out before the bump) the counter under-counts.
  ///
  /// GROUPS stay on the in-memory counter (`incrementGroupUnread`): native
  /// group inbound increments `_unreadByPeer[gid]` directly and there is no
  /// equivalent persisted read-barrier reconciliation for groups, so deriving
  /// group unread from persistence would regress group badges (codex). Group
  /// ids are detected via the authoritative in-memory `_knownGroups` /
  /// `_quitGroups` sets (a quit group still isn't a C2C peer).
  int getUnreadOf(String peerId) {
    peerId = _canonicalSelfAware(peerId);
    final norm = _unreadKey(peerId);
    if (_knownGroups.contains(norm) || _quitGroups.contains(norm)) {
      // Reader and writer now share [_unreadKey], so the normalized lookup is
      // authoritative. The raw fallback is kept only as belt-and-braces for a
      // key that predates the canonical contract; it must never be the path a
      // correct writer depends on.
      return _unreadByPeer[norm] ?? _unreadByPeer[peerId] ?? 0;
    }
    return getC2CUnreadCount(peerId);
  }

  /// Path-independent C2C unread count, read from persisted history + the
  /// lastView barrier ([MessageHistoryPersistence.getUnreadCount]) — the single
  /// store BOTH hybrid paths feed — rather than the in-memory `_unreadByPeer`
  /// counter, which only FfiChatService's own inbound path bumps. When the
  /// binary-replacement hook persists an inbound message first (and the poll
  /// path then dedups it out before the increment runs), the in-memory counter
  /// UNDER-counts; this reads the deduped ground truth instead.
  ///
  /// C2C-SCOPED ON PURPOSE: [getUnreadOf] (the product sidebar/conversation-list
  /// path) is intentionally left on the in-memory counter so native GROUP
  /// unread (`incrementGroupUnread`) is not regressed — codex flagged that
  /// switching the product path wholesale would drop group badges. Fixing the
  /// product C2C under-count without regressing groups is a separate tracked
  /// follow-up. This helper is used by the L3 debug/test surface (`l3_dump_state`
  /// / `l3_mark_read`), which is C2C-only.
  ///
  /// The active conversation reads 0 (mirrors [setActivePeer]'s synchronous
  /// zero) so an open/`l3_mark_read` reflects read immediately without waiting
  /// on the unawaited barrier-save round-trip.
  int getC2CUnreadCount(String peerId) {
    final normalizedId = ConversationIdUtils.normalize(peerId);
    if (_activePeerId == normalizedId) return 0;
    return _messageHistoryPersistence.getUnreadCount(normalizedId);
  }

  /// Refresh the in-memory last-message cache for a conversation from persisted history.
  /// This is used when a message is written through a native/UI path that bypasses
  /// [_appendHistory] but should still update conversation preview state immediately.
  void refreshConversationCacheFromHistory(String conversationId) {
    final normalizedId = ConversationIdUtils.normalize(conversationId);
    final history = getHistory(normalizedId);
    if (history.isEmpty) return;

    final sortedHistory = List<ChatMessage>.from(history);
    sortChatMessagesChronologically(sortedHistory, newestFirst: true);
    _lastByPeer[normalizedId] = sortedHistory.first;
  }

  /// Canonical key for every [_unreadByPeer] access that can be handed a
  /// FOREIGN-shaped conversation id.
  ///
  /// The two hybrid paths reach this map with differently-shaped ids: the
  /// native/binary-replacement path forwards the raw `gid` carried by the
  /// message, the Platform path and the conversation list speak `group_<gid>` /
  /// `c2c_<uid>`, and persistence hands back whatever shape it stored. Writing
  /// under one shape and reading under another silently loses the bucket — that
  /// is the `C2C=2 / group=0 / total=2` symptom. Normalizing once at the map
  /// boundary (not in the UI, and not per-caller) is what makes the
  /// writer/reader contract hold for those paths.
  ///
  /// The remaining C2C inbound writers (`_onNativeEvent` file/text,
  /// `ingestC2cText`) are NOT routed through here only because they already
  /// hold a canonical id: each one truncates or normalizes its peer id before
  /// it touches any map. Route any NEW caller through this helper.
  static String _unreadKey(String conversationId) =>
      ConversationIdUtils.normalize(conversationId);

  /// Increment unread count for a group. Used when a group message is received via
  /// the native path (OnRecvNewMessage) so sidebar and conversation list show unread.
  void incrementGroupUnread(String groupId) {
    if (groupId.isEmpty) return;
    // Normalize BEFORE every identity comparison: `_quitGroups` / `_knownGroups`
    // and `_activePeerId` all hold normalized ids, so comparing a raw or
    // `group_`-prefixed argument against them would both fail to suppress a
    // quit group and fail to zero the conversation the user is currently
    // looking at.
    final key = _unreadKey(groupId);
    if (key.isEmpty) return;
    if (_quitGroups.contains(key)) return;
    if (_activePeerId == key) {
      _unreadByPeer[key] = 0;
    } else {
      _unreadByPeer.update(key, (v) => v + 1, ifAbsent: () => 1);
    }
  }

  bool isTyping(String peerId) {
    final t = _typingUntil[peerId];
    if (t == null) return false;
    if (DateTime.now().isAfter(t)) return false;
    return true;
  }

  Future<void> _persistKnownGroups() async {
    await _prefs?.setGroups(_knownGroups);
    // Synchronize to C++ layer for CreateGroup to use when generating new group IDs
    _syncKnownGroupsToNative(_serviceInstanceId);
  }

  // Synchronize knownGroups to C++ layer
  void _syncKnownGroupsToNative([int? instanceId]) {
    try {
      final targetInstanceId = instanceId ?? _serviceInstanceId;
      // Convert Set to newline-separated string
      final groupsList = _knownGroups.toList()..sort(); // Sort for consistency
      final groupsStr = groupsList.join('\n');
      if (groupsStr.isNotEmpty) {
        final groupsStrNative = groupsStr.toNativeUtf8();
        _ffi.updateKnownGroupsNative(targetInstanceId, groupsStrNative);
        pkgffi.malloc.free(groupsStrNative);
      } else {
        // Empty string for empty list
        final emptyStr = ''.toNativeUtf8();
        _ffi.updateKnownGroupsNative(targetInstanceId, emptyStr);
        pkgffi.malloc.free(emptyStr);
      }
    } catch (e) {
      // Ignore errors in synchronization
    }
  }

  /// Discover conferences restored from Tox savedata (e.g. after profile import) and assign group_ids.
  /// Adds each to _knownGroups with type "conference" in C++ so RejoinKnownGroups can match them.
  ///
  /// IMPORTANT: This method only creates new group IDs for conferences that are NOT already tracked
  /// in _knownGroups. On a normal restart, conferences in the Tox savedata are the same ones from
  /// the previous session — they already have IDs in _knownGroups (loaded from prefs).
  /// Without this deduplication, each restart would add N phantom group IDs for the same N conferences.
  Future<void> _discoverRestoredConferences() async {
    try {
      final instanceId = _ffi.getCurrentInstanceId();
      final count = _ffi.getRestoredConferenceCountNative(instanceId);
      if (count <= 0) return;

      final confPattern = RegExp(r'^tox_conf_(\d+)$');
      // A known group is a conference when its persisted kind says so — for
      // every id shape: tox_<n> (created here), tox_conf_<friend>_<ms>
      // (invited), tox_conf_<n> (discovered). Only profiles from before kinds
      // were persisted fall back to the discovered-id shape. Counting the
      // shape alone missed the first two and minted a phantom tox_conf_<k>
      // for each of them on every start.
      bool isTrackedConference(String id) {
        final kind = _nativeGroupType(instanceId, id);
        if (kind != null) {
          return kind == 'conference' || kind == 'av_conference';
        }
        return confPattern.hasMatch(id);
      }

      Future<void> markConferenceIfUntyped(String id) async {
        if (_nativeGroupType(instanceId, id) != null) return;
        final groupIdPtr = id.toNativeUtf8();
        final typePtr = 'conference'.toNativeUtf8();
        try {
          _ffi.setGroupTypeNative(instanceId, groupIdPtr, typePtr);
        } finally {
          pkgffi.malloc.free(groupIdPtr);
          pkgffi.malloc.free(typePtr);
        }
        // Native treats this as a value FROM Dart and does not echo it back,
        // so persist the discovery here — awaited, so a failed write is seen
        // (and retried once) instead of escaping as an unhandled async error.
        // Still failing: the next start finds the id untyped and marks it
        // again (and the discovered-id shape keeps it a conference meanwhile).
        final identityPrefs = _groupIdentityPrefs;
        if (identityPrefs == null) return;
        for (var attempt = 1;; attempt++) {
          try {
            await identityPrefs.setGroupType(id, 'conference');
            return;
          } catch (e, st) {
            if (attempt >= 2) {
              _logger?.logError(
                  '[FfiChatService] persisting conference kind of $id failed',
                  e,
                  st);
              return;
            }
          }
        }
      }

      final existingConfIds = _knownGroups.where(isTrackedConference).toList();
      final existingCount = existingConfIds.length;

      // Cleanup: more tracked conferences than restored ones means phantom
      // entries from older builds; drop the highest-numbered discovered ids.
      if (existingCount > count) {
        final phantoms = existingConfIds.where(confPattern.hasMatch).toList()
          ..sort((a, b) {
            final numA = int.tryParse(confPattern.firstMatch(a)?.group(1) ?? '') ??
                1 << 30;
            final numB = int.tryParse(confPattern.firstMatch(b)?.group(1) ?? '') ??
                1 << 30;
            return numA.compareTo(numB);
          });
        final excess = (existingCount - count).clamp(0, phantoms.length);
        final toRemove = phantoms.sublist(phantoms.length - excess);
        _knownGroups.removeAll(toRemove);
        if (_prefs != null && toRemove.isNotEmpty) {
          await _prefs!.setGroups(_knownGroups);
        }
        print(
            '[FfiChatService] _discoverRestoredConferences: Cleaned up ${toRemove.length} phantom conference entries: $toRemove');
      }

      final trackedCount = _knownGroups.where(isTrackedConference).length;
      final needed = count - trackedCount;
      if (needed <= 0) {
        for (final id in _knownGroups.where(confPattern.hasMatch).toList()) {
          await markConferenceIfUntyped(id);
        }
        return;
      }

      final ptr = pkgffi.calloc<ffi.Uint32>(count);
      try {
        final written =
            _ffi.getRestoredConferenceListNative(instanceId, ptr, count);
        if (written <= 0) return;
        // Generate unique group_ids only for the NEW (untracked) conferences,
        // above every discovered id ever used (left ones included).
        int startIndex = 0;
        for (final id in {..._knownGroups, ..._quitGroups}) {
          final m = confPattern.firstMatch(id);
          if (m != null) {
            final k = int.tryParse(m.group(1) ?? '') ?? -1;
            if (k >= 0 && k >= startIndex) startIndex = k + 1;
          }
        }
        final actualNeeded = needed.clamp(0, written);
        for (int i = 0; i < actualNeeded; i++) {
          final groupId = 'tox_conf_${startIndex + i}';
          _knownGroups.add(groupId);
          await markConferenceIfUntyped(groupId);
        }
        for (final id in _knownGroups.where(confPattern.hasMatch).toList()) {
          await markConferenceIfUntyped(id);
        }
        if (actualNeeded > 0 && _prefs != null) {
          await _prefs!.setGroups(_knownGroups);
        }
      } finally {
        pkgffi.calloc.free(ptr);
      }
    } catch (e) {
      // Non-fatal: skip discovery on error (e.g. FFI not ready)
    }
  }

  /// The stored Tox group kind, or null before the native SDK knows it.
  String? storedGroupKind(String groupId) {
    if (groupId.isEmpty) return null;
    return _nativeGroupType(_ffi.getCurrentInstanceId(), groupId);
  }

  /// The kind native holds for [groupId] (replayed from preferences at
  /// start, or learned this session), or null when it has none.
  String? _nativeGroupType(int instanceId, String groupId) {
    final idPtr = groupId.toNativeUtf8();
    final buf = pkgffi.calloc<ffi.Int8>(32);
    try {
      if (_ffi.getGroupTypeFromStorageNative(instanceId, idPtr, buf, 32) != 1) {
        return null;
      }
      final kind = buf.cast<pkgffi.Utf8>().toDartString();
      return kind.isEmpty ? null : kind;
    } catch (_) {
      return null;
    } finally {
      pkgffi.malloc.free(idPtr);
      pkgffi.calloc.free(buf);
    }
  }

  /// [key] in the current account's namespace (see
  /// [AccountScopedPreferencesService]); verbatim for preference services
  /// that do their own scoping or have only one account.
  String _scopedKey(String key) {
    final prefs = _prefs;
    return prefs is AccountScopedPreferencesService
        ? (prefs as AccountScopedPreferencesService).accountScopedKey(key)
        : key;
  }

  GroupIdentityPreferencesService? get _groupIdentityPrefs {
    final prefs = _prefs;
    // Not a subtype of ExtendedPreferencesService, so no type promotion.
    return prefs is GroupIdentityPreferencesService
        ? prefs as GroupIdentityPreferencesService
        : null;
  }

  static final RegExp _mintedGroupIdPattern = RegExp(r'^tox_(\d+)$');

  /// Tell native the highest `tox_<n>` this account has ever used — known,
  /// left, kicked-from (history kept) and dismissed groups alike — so a new
  /// group never gets a retired id. A reused id inherited the old group's
  /// persisted chat id (silently rejoining the group the user left on the
  /// next start), its settings and its retained history.
  void _syncRetiredGroupIdMaxToNative([int? instanceId]) {
    var maxId = 0;
    for (final id in {
      ..._knownGroups,
      ..._quitGroups,
      ..._historyRetainedGroups,
    }) {
      final n =
          int.tryParse(_mintedGroupIdPattern.firstMatch(id)?.group(1) ?? '');
      if (n != null && n > maxId) maxId = n;
    }
    try {
      _ffi.setRetiredGroupIdMaxNative(instanceId ?? _serviceInstanceId, maxId);
    } catch (_) {
      // Older native library / test double without the export: ids fall back
      // to the known-groups floor.
    }
  }

  /// Sync group conference IDs from persistence to C++ layer
  /// This is called on startup to rebuild the mapping after restart
  Future<void> _syncGroupChatIdsToNative() async {
    final prefs = _prefs;
    if (prefs == null) return;
    // The instance this session's identities belong to, captured BEFORE the
    // first await: re-reading the process-wide "current" instance after a
    // preference read could hand account A's identities to account B's
    // instance if a switch ran in between.
    final instanceId = _ffi.getCurrentInstanceId();

    try {
      final identityPrefs = _groupIdentityPrefs;
      for (final groupId in _knownGroups.toList()) {
        if (_sessionClosed) return; // the session these ids belong to ended
        try {
          // Kind first: native restore decides NGC vs conference by it.
          final groupType = await identityPrefs?.getGroupType(groupId);
          if (_sessionClosed) return;
          if (groupType != null && groupType.isNotEmpty) {
            final groupIdNative = groupId.toNativeUtf8();
            final typeNative = groupType.toNativeUtf8();
            try {
              _ffi.setGroupTypeNative(instanceId, groupIdNative, typeNative);
            } finally {
              pkgffi.malloc.free(groupIdNative);
              pkgffi.malloc.free(typeNative);
            }
          }
          final chatId = await prefs.getGroupChatId(groupId);
          if (_sessionClosed) return;
          if (chatId != null && chatId.isNotEmpty) {
            // Sync to C++ layer
            final groupIdNative = groupId.toNativeUtf8();
            final chatIdNative = chatId.toNativeUtf8();
            try {
              _ffi.setGroupChatIdNative(
                  instanceId, groupIdNative, chatIdNative);
            } finally {
              pkgffi.malloc.free(groupIdNative);
              pkgffi.malloc.free(chatIdNative);
            }
          }
        } catch (e) {
          // Ignore errors for individual groups
        }
      }
    } catch (e) {
      // Ignore sync errors
    }
  }

  /// Persist every group identity (chat / conference id) and kind the native
  /// layer knows right now — the pull counterpart of the groupChatIdStored /
  /// groupTypeStored pushes. Native learns most of them while restoring and
  /// rejoining during login, before this client has a SendPort or a handler
  /// for those callbacks (Tim2ToxSdkPlatform installs it later), so the pushes
  /// were dropped and the next start could not rebind those groups.
  /// Idempotent: writes only values that differ from what is persisted. Call
  /// whenever persisting becomes possible (polling start, platform install).
  Future<void> syncGroupIdentitiesFromNative() async {
    final prefs = _prefs;
    if (prefs == null) return;
    final identityPrefs = _groupIdentityPrefs;
    String? snapshot;
    try {
      final instanceId = _ffi.getCurrentInstanceId();
      var capacity = 4096;
      for (var attempt = 0; attempt < 3 && snapshot == null; attempt++) {
        final buffer = pkgffi.malloc.allocate<ffi.Int8>(capacity);
        try {
          final n =
              _ffi.getGroupIdentitySnapshotNative(instanceId, buffer, capacity);
          if (n < 0) {
            capacity = -n; // grew since the last call: retry with its size
            continue;
          }
          snapshot = n == 0
              ? ''
              : buffer.cast<pkgffi.Utf8>().toDartString(length: n);
        } finally {
          pkgffi.malloc.free(buffer);
        }
      }
    } catch (e) {
      // Older native library without the export (lookup ArgumentError).
      _logger?.log(
          '[FfiChatService] syncGroupIdentitiesFromNative: snapshot unavailable: $e');
      return;
    }
    if (snapshot == null || snapshot.isEmpty) return;
    var written = 0;
    for (final line in snapshot.split('\n')) {
      final fields = line.split('\t');
      if (fields.length != 3 || fields[0].isEmpty) continue;
      final groupId = fields[0];
      final chatId = fields[1];
      final groupType = fields[2];
      // Left groups keep their cleared identity (see quitGroup).
      if (_quitGroups.contains(groupId)) continue;
      try {
        if (chatId.isNotEmpty &&
            (await prefs.getGroupChatId(groupId))?.toLowerCase() != chatId) {
          await prefs.setGroupChatId(groupId, chatId);
          written++;
        }
        if (groupType.isNotEmpty &&
            identityPrefs != null &&
            await identityPrefs.getGroupType(groupId) != groupType) {
          await identityPrefs.setGroupType(groupId, groupType);
          written++;
        }
      } catch (e, st) {
        _logger?.logError(
            '[FfiChatService] syncGroupIdentitiesFromNative failed for groupId=$groupId',
            e,
            st);
      }
    }
    if (written > 0) {
      _logger?.log(
          '[FfiChatService] syncGroupIdentitiesFromNative: persisted $written value(s) native announced before they could be stored');
    }
  }

  // Save message history for a conversation (delegate to persistence service)
  Future<void> _saveHistory(String id) async {
    final list = _messageHistoryPersistence.getCachedList(id);
    if (list != null && list.isNotEmpty) {
      try {
        await _messageHistoryPersistence.saveHistory(id, list);
      } catch (_) {
        // saveHistory now propagates write failures (GH-7) after logging them
        // and arming a retry of the cached list. Most of this helper's callers
        // fire and forget, and none can do better than that retry, so the
        // error stops here instead of reaching the zone.
      }
    }
  }

  /// [_saveHistory] for callers whose next step depends on the write being
  /// durable (send control): the persistence error reaches them.
  Future<void> _saveHistoryStrict(String id) async {
    final list = _messageHistoryPersistence.getCachedList(id);
    if (list == null || list.isEmpty) return;
    await _messageHistoryPersistence.saveHistory(id, list);
  }

  // Load message history for a conversation (delegate to persistence service)
  Future<void> _loadHistory(String id) async {
    if (_draftDisposing) return;
    final quitGroups = historyPurgeGroups;
    final messages = await _messageHistoryPersistence.loadHistory(id,
        quitGroups: quitGroups);
    if (_draftDisposing) return;
    final pendingAgain = _restoreQueuedPending(id);
    if (messages.isNotEmpty) {
      // Persistence already owns the in-memory list; we only need to refresh
      // conversation-preview state here. `messages` is a copy (sorting the
      // cache in place used to reverse its arrival order); stable (GH-6).
      sortChatMessagesChronologically(messages, newestFirst: true);
      final lastMsg = messages.first;
      _lastByPeer[id] = pendingAgain[lastMsg.msgID] ?? lastMsg;
    }
  }

  /// Loading clears isPending (a row of an earlier session is not in
  /// flight), but our row whose send is still queued is: it shows pending
  /// again instead of sent. Memory only; the queue item is the record.
  /// Returns the rows it changed, by msgID.
  Map<String, ChatMessage> _restoreQueuedPending(String id) {
    final history = _historyById[id];
    if (history == null || history.isEmpty) return const {};
    // A send that went out this session is not pending, whatever its
    // lingering queue item (a failed post-send removal) says.
    final queued = _offlineQueuePersistence.queuedMsgIDs(dispatchableOnly: true)
      ..removeAll(_dispatchedSends);
    if (queued.isEmpty) return const {};
    final changed = <String, ChatMessage>{};
    for (var i = 0; i < history.length; i++) {
      final m = history[i];
      final msgID = m.msgID;
      if (!m.isSelf || m.isPending || m.isCancelled || msgID == null) continue;
      if (!queued.contains(msgID)) continue;
      history[i] = changed[msgID] = m.copyWith(isPending: true, isFailed: false);
    }
    return changed;
  }

  // Load all message histories (called on init) - delegate to persistence service
  Future<void> _loadAllHistories() async {
    // Start this session on the persistence store: undoes a previous
    // dispose() (a re-init of this service object after logout).
    //
    // The owner key binds the DEFAULT directory to a Tox identity. init()
    // has already opened the Tox profile by the time this runs, so
    // `getSelfToxId()` answers here, including encrypted
    // profiles before login or a network connection. The default directory is
    // owner-bound from the first load. Older native libraries may still return
    // null until login. Awaited: an owner change hands the
    // outgoing session's writes over to the directory that session was bound
    // to before dropping them.
    String? ownerKey;
    try {
      ownerKey = getSelfToxId();
    } catch (_) {}
    if (_profileStorageCodec != null &&
        (ownerKey == null || ownerKey.length < 64)) {
      throw const ProfileStorageException('profile storage requires a Tox identity');
    }
    await _messageHistoryPersistence.openSession(ownerKey: ownerKey);
    await _messageHistoryPersistence.installStorageCodec(_profileStorageCodec);
    try {
      final quitGroups = historyPurgeGroups;
      final allHistories = await _messageHistoryPersistence.loadAllHistories(
          quitGroups: quitGroups);

      // Persistence already owns the in-memory map (each `loadHistory` call
      // inside `loadAllHistories` populates `_historyById` directly); we only
      // need to refresh conversation-preview state here.

      // Update lastMessages with the most recent message from each history
      for (final entry in allHistories.entries) {
        final conversationId = entry.key;
        final messages = entry.value;
        if (messages.isNotEmpty) {
          // Sort messages by timestamp to get the latest one (a copy of the
          // cache list, see _loadHistory; stable for equal timestamps).
          sortChatMessagesChronologically(messages, newestFirst: true);
          final lastMsg = messages.first;
          _lastByPeer[conversationId] = lastMsg;
        }
      }
    } on HistorySchemaNewerThanAppException {
      rethrow;
    } on ProfileStorageException {
      rethrow;
    } catch (e) {
      // Silently handle errors
    }
  }

  // Restore unread counts from message history on startup
  Future<void> _restoreUnreadCounts() async {
    try {
      // Clear existing unread counts
      _unreadByPeer.clear();

      // Get all conversation IDs from history
      final conversationIds = _messageHistoryPersistence.getConversationIds();

      // Calculate unread count for each conversation
      for (final conversationId in conversationIds) {
        final unreadCount =
            _messageHistoryPersistence.getUnreadCount(conversationId);
        if (unreadCount > 0) {
          // Persistence hands back whatever conversation-id shape it stored;
          // restore under the canonical key so a group badge survives restart
          // instead of landing in a bucket no reader looks at.
          _unreadByPeer[_unreadKey(conversationId)] = unreadCount;
        }
      }
    } catch (e) {
      // Silently handle errors to avoid breaking startup
    }
  }

  /// Whether THIS service object has run [init] before (guards the stale-
  /// instance detach below to genuinely fresh services).
  bool _didInit = false;

  /// The native default-instance session epoch captured at [init]; a later
  /// quarantine is authorized ONLY for this epoch.
  int _sessionEpoch = 0;
  /// The native session epoch (`tim2tox_ffi_get_session_epoch(0)`) of the
  /// init THIS service performed. [rekeyLiveProfilePassphrase] hands it back so
  /// the native side refuses to re-key any other session's profile.
  int _profileSessionEpoch = 0;
  int _profileStorageInstanceId = 0;
  bool _storagePasswordStaged = false;
  ProfileStorageCodec? _profileStorageCodec;
  Future<void> _profileStorageMigration = Future<void>.value();

  /// The Dart-side session state [init] opens before any native work.
  void _beginSession() {
    _sessionClosed = false;
    // A re-init may be another account: its legacy self state is unswept.
    _selfLegacySwept = false;
    // A re-init after dispose: the session-scoped streams closed with the
    // previous session; a native callback of this one must find them open.
    _reopenSessionStreams();
    // Accepted-invite bookkeeping belongs to the session that accepted them
    // (a restart restores them as pending invites, see
    // [_restorePendingGroupInvites]).
    _joiningInvites.clear();
    _groupInvitePersistClosed = false;
  }

  /// Test seam: what [init] does to the Dart session state before any native
  /// work (a re-login on a disposed service object). Tests only.
  void debugBeginSessionForTest() => _beginSession();

  /// Resolve the file-receive directory and hand it to native.
  ///
  /// Per-account when [_fileRecvPath] is set, else the injected resolver (X6),
  /// else the app-support fallback. Runs from [init] and again from
  /// [installAccountStorage] when the account path arrives late.
  Future<void> _applyFileRecvDirectory() async {
    try {
      final String recvPath;
      if (_fileRecvPath != null && _fileRecvPath!.isNotEmpty) {
        recvPath = _fileRecvPath!;
      } else if (_pathResolver != null) {
        recvPath = _assertResolverPath(
          await _pathResolver!.resolveFileRecvDirectory(),
          'resolveFileRecvDirectory',
        );
      } else {
        final appDir = await getApplicationSupportDirectory();
        recvPath = '${appDir.path}/file_recv';
      }
      final recvDir = Directory(recvPath);
      if (!await recvDir.exists()) {
        await recvDir.create(recursive: true);
      }
      // P1-2: remember the resolved dir so the pending "receiving_*" temp
      // path lives in the same per-account location as the actual file_recv
      // output, instead of being hard-coded to `/tmp`.
      _fileRecvDir = recvDir.path;
      final dirPath = recvDir.path.toNativeUtf8();
      final result = _ffi.setFileRecvDir(dirPath);
      pkgffi.malloc.free(dirPath);
      if (result == 1) {
      } else {}
    } catch (e) {}
  }

  Future<void> init({String? profileDirectory}) async {
    _beginSession();
    _inboundAnnotations.clear();
    await _offlineQueuePersistence.openSession();
    // A different profile may be about to be opened on this object; anything
    // latched from a previous one is now wrong. See [_selfToxIdCacheByInstance].
    _selfToxIdCacheByInstance.clear();
    // A FRESH service finding instance 0 still inited means a prior dispose
    // QUARANTINED it (a background task outlived the drain window and
    // freeing then would have been a UAF). Detach it NOW — the inter-session
    // gap has let those tasks die — so this init mints a clean session
    // instead of early-returning onto the old account's instance.
    if (!_didInit) {
      try {
        if (_ffi.isInstanceInitialized(0) == 1) {
          _logger?.logWarning(
            '[FfiChatService] init: default instance already inited on a '
            'fresh service — requesting detach (native refuses unless the '
            'prior dispose actually quarantined it)',
          );
          final rc = _ffi.detachDefaultInstance();
          if (rc != 1) {
            _logger?.logWarning(
              '[FfiChatService] init: detach refused (rc=$rc) — instance '
              'not quarantined; proceeding onto the existing instance',
            );
            // Adopting invalidates any quarantine a predecessor might yet
            // record for its dead epoch (codex: unversioned-flag ABC race).
            _ffi.claimDefaultEpoch();
          }
        }
      } on Object catch (_) {
        // Older native lib without the export: keep the legacy behavior.
      }
    }
    _didInit = true;
    if (profileDirectory != null && profileDirectory.isNotEmpty) {
      final pathPtr = profileDirectory.toNativeUtf8();
      try {
        final result = _ffi.initWithPath(pathPtr);
        if (result != 1) {
          throw Exception('initWithPath failed');
        }
      } finally {
        pkgffi.malloc.free(pathPtr);
      }
    } else {
      _ffi.init();
    }
    // Capture the session epoch AFTER the native init (a fresh init bumps
    // it); quarantine authorization is bound to this value.
    try {
      _sessionEpoch = _ffi.defaultEpoch();
    } on Object catch (_) {
      _sessionEpoch = 0; // older native lib
    }
    try {
      _profileStorageInstanceId = _instanceId ?? 0;
      _profileSessionEpoch = _ffi.getSessionEpoch(_profileStorageInstanceId);
    } on Object catch (_) {
      _profileSessionEpoch = 0; // older native lib
    }
    try {
      _profileStorageCodec = _openProfileStorageCodec(
          passwordExpected: _storagePasswordStaged);
      _profileStorageMigration = Future<void>.value();
    } catch (_) {
      _ffi.uninit();
      rethrow;
    } finally {
      _storagePasswordStaged = false;
    }
    await _applyFileRecvDirectory();
    // register callback mode (preferred)
    _globalService = this;
    _ffi.setCallback(_nativeCbPtr, ffi.Pointer.fromAddress(0));

    // Register IRC callbacks if library is loaded
    if (_ffi.ircIsLibraryLoaded() == 1) {
      _registerIrcCallbacks();
    }
    final savedGroups = await _prefs?.getGroups() ?? <String>{};
    final quitGroups = await _prefs?.getQuitGroups() ?? <String>{};
    _historyRetainedGroups
      ..clear()
      ..addAll(await _prefs?.getStringSet(_scopedKey(_kHistoryRetainedGroups)) ??
          const <String>{});
    // Only load groups that are not in quit list
    _knownGroups
      ..clear()
      ..addAll(savedGroups.where((g) => !quitGroups.contains(g)));

    // Load and sync group identities (chat / conference ids) and kinds from
    // persistence to the C++ layer. This rebuilds the mapping after restart,
    // and conference discovery below relies on the replayed kinds.
    await _syncGroupChatIdsToNative();

    // Always discover conferences restored from Tox savedata (e.g. after load/restart).
    // This ensures conference-only accounts see their groups in the session list even when
    // Prefs had 0 groups (e.g. first load or conferences were never persisted).
    await _discoverRestoredConferences();

    // Synchronize to C++ layer after loading from persistence
    _syncKnownGroupsToNative();
    _syncRetiredGroupIdMaxToNative();

    // Hand back the group invites the user had not answered when the previous
    // session ended (native holds them in memory only).
    await _restorePendingGroupInvites();

    // CRITICAL: Rejoin all known groups using stored chat_id (c-toxcore recommended approach)
    // This ensures groups are properly restored after client restart, even if they're not in savedata
    // The onGroupSelfJoin callback will be triggered for each successfully joined group to rebuild mappings
    // NOTE: We should wait for Tox connection to be established before rejoining groups
    // to avoid tox_group_join failures. The C++ layer will trigger RejoinKnownGroups()
    // automatically when connection is established in HandleSelfConnectionStatus().
    // However, if connection is already established, we can trigger it immediately.
    try {
      final connectionStatus = _ffi.getSelfConnectionStatus();
      print(
          '[FfiChatService] init: Current connection status: $connectionStatus (0=NONE, 1=TCP, 2=UDP)');
      if (connectionStatus == 1 || connectionStatus == 2) {
        // Connection already established, trigger rejoin immediately
        print(
            '[FfiChatService] init: Connection already established, triggering RejoinKnownGroups immediately');
        final rejoinResult = _ffi.rejoinKnownGroupsNative();
        print(
            '[FfiChatService] init: RejoinKnownGroups returned: $rejoinResult');
      } else {
        // Connection not established yet, wait for HandleSelfConnectionStatus to trigger rejoin
        print(
            '[FfiChatService] init: Connection not established yet, will rejoin groups when connection is established');
      }
    } catch (e) {
      print(
          '[FfiChatService] init: Error checking connection status or calling rejoinKnownGroupsNative: $e');
    }

    // Load message histories - wait for completion to ensure history is available for queries
    // This is important for Platform interface mode where history queries happen immediately
    // In binary replacement mode, C++ layer returns empty list, so Platform interface is used for history
    await _loadAllHistories();

    // Restore unread counts from message history
    await _restoreUnreadCounts();

    // Cancel any pending file transfers from previous session
    // This prevents chat window from showing "receiving" status for incomplete transfers
    await _cancelPendingFileTransfers();
    // Load offline message queue
    await _loadOfflineQueue();
    // Load and apply saved bootstrap node if exists
    await _loadAndApplySavedBootstrapNode();
  }

  Future<void> _loadAndApplySavedBootstrapNode() async {
    final mode = await _prefs?.getBootstrapNodeMode();

    if (mode == 'manual') {
      // Manual mode: use saved node if exists
      final node = await _prefs?.getCurrentBootstrapNode();
      if (node != null) {
        // Add the saved bootstrap node
        await addBootstrapNode(node.host, node.port, node.pubkey);
      }
    } else {
      // Auto mode: use bootstrap service to get nodes
      try {
        // Try to get a node from BootstrapService if available
        final host = await _bootstrap?.getBootstrapHost();
        final port = await _bootstrap?.getBootstrapPort();
        final pubkey = await _bootstrap?.getBootstrapPublicKey();
        if (host != null && port != null && pubkey != null) {
          await addBootstrapNode(host, port, pubkey);
        } else {
          // If no node from service, try to use saved node as fallback
          final node = await _prefs?.getCurrentBootstrapNode();
          if (node != null) {
            await addBootstrapNode(node.host, node.port, node.pubkey);
          }
          // Note: If no node is available, client should fetch and set nodes before calling init()
          // This ensures first-time startup has bootstrap nodes configured
        }
      } catch (e) {
        // If fetch fails, try to use saved node as fallback
        final node = await _prefs?.getCurrentBootstrapNode();
        if (node != null) {
          await addBootstrapNode(node.host, node.port, node.pubkey);
        }
        _logger?.log('[FfiChatService] Failed to load bootstrap node: $e');
      }
    }
  }

  Future<void> _trackHistoryLoad(String id, {bool logErrors = false}) {
    if (_draftDisposing) return Future<void>.value();

    final normalizedId = ConversationIdUtils.normalize(id);
    final existing = _historyLoadsByConversationId[normalizedId];
    if (existing != null) {
      if (logErrors) {
        _attachHistoryLoadLogger(normalizedId, existing);
      }
      return existing;
    }

    late final Future<void> load;
    load = _loadHistory(id).whenComplete(() {
      _historyLoads.remove(load);
      final current = _historyLoadsByConversationId[normalizedId];
      if (identical(current, load)) {
        _historyLoadsByConversationId.remove(normalizedId);
      }
      _historyLoadLoggedKeys.remove(normalizedId);
    });
    _historyLoads.add(load);
    _historyLoadsByConversationId[normalizedId] = load;
    if (logErrors) {
      _attachHistoryLoadLogger(normalizedId, load);
    }
    return load;
  }

  void _attachHistoryLoadLogger(String normalizedId, Future<void> load) {
    if (!_historyLoadLoggedKeys.add(normalizedId)) {
      return;
    }

    unawaited(load.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {
        _logger?.logError('history load failed', error, stackTrace);
      },
    ));
  }

  /// Register a fire-and-forget read-barrier write so [dispose] can wait it out.
  ///
  /// The tracked future absorbs its own errors (logging them once), so the
  /// drain below never has to handle a failure and no unhandled async error can
  /// escape to the zone.
  void _trackReadBarrierWrite(Future<void> write) {
    late final Future<void> tracked;
    tracked = write.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {
        _logger?.logError(
          '[FfiChatService] read-barrier write failed',
          error,
          stackTrace,
        );
      },
    ).whenComplete(() => _readBarrierWrites.remove(tracked));
    _readBarrierWrites.add(tracked);
  }

  Future<void> _drainReadBarrierWritesForDispose() async {
    if (_readBarrierWrites.isEmpty) return;
    await Future.wait(_readBarrierWrites.toList(growable: false));
  }

  Future<void> _drainTrackedHistoryLoadsForDispose() async {
    if (_historyLoadsByConversationId.isEmpty) return;

    final loggedLoads = Set<String>.of(_historyLoadLoggedKeys);
    final pendingLoads = _historyLoadsByConversationId.entries.toList(
      growable: false,
    );
    await Future.wait(
      pendingLoads.map((entry) async {
        try {
          await entry.value;
        } catch (error, stackTrace) {
          if (!loggedLoads.contains(entry.key)) {
            _logger?.logError(
              '[FfiChatService] dispose: history load failed during drain',
              error,
              stackTrace,
            );
          }
        }
      }),
    );
  }

  void _scheduleHistoryLoad(String id) {
    if (_draftDisposing) return;
    unawaited(_trackHistoryLoad(id, logErrors: true));
  }

  Future<void> login({required String userId, required String userSig}) async {
    // The C++ side only publishes `GetSelfToxAddress()` from login, so this is
    // both the point where "no identity" becomes an identity AND the point
    // where a previously latched identity could be superseded. Clear before
    // the call so nothing observes a stale value mid-login.
    _selfToxIdCacheByInstance.clear();
    _pendingLoginCompleter =
        Completer<({int success, int code, String message})>();
    _loginNativeCallable ??=
        ffi.NativeCallable<_login_callback_native>.listener(_onLoginCallback);
    final instanceId = _ffi.getCurrentInstanceId();
    final puid = userId.toNativeUtf8();
    final psig = userSig.toNativeUtf8();
    final r = _ffi.loginAsync(instanceId, puid, psig,
        _loginNativeCallable!.nativeFunction, ffi.Pointer.fromAddress(0));
    pkgffi.malloc.free(puid);
    pkgffi.malloc.free(psig);
    if (r != 1) {
      _pendingLoginCompleter!.complete(
          (success: 0, code: -1, message: 'login_async did not start'));
    }
    final result = await _pendingLoginCompleter!.future;
    if (result.success != 1) {
      throw Exception('Login failed: ${result.message} (code ${result.code})');
    }
    // fetch self id
    final buf = pkgffi.malloc.allocate<ffi.Int8>(256);
    final n = _ffi.getLoginUser(buf, 256);
    if (n > 0) {
      _selfId = buf.cast<pkgffi.Utf8>().toDartString();
    }
    pkgffi.malloc.free(buf);
    // S29: hydrate the blocked-user cache now that the Tox identity is
    // published (C++ `Login` sets `logged_in_user_` BEFORE it invokes the
    // success callback we just awaited, so `prefsAccountScopeToxId` resolves
    // here). The blacklist key is account-scoped by full Tox ID — NOT by
    // `_selfId`, which is only the login alias. Best-effort.
    await refreshBlockedUsers();
    // Connection status will be updated via OnConnectSuccess/OnConnectFailed events
    final currentStatus = _ffi.getSelfConnectionStatus();
    if (currentStatus != 0) {
      _isConnected = true;
      _connectionStatus.add(true);
    } else {
      _isConnected = false;
      _connectionStatus.add(false);
    }
  }

  void _onLoginCallback(int success, int errorCode,
      ffi.Pointer<pkgffi.Utf8> errorMessage, ffi.Pointer<ffi.Void> userData) {
    final comp = _pendingLoginCompleter;
    _pendingLoginCompleter = null;
    if (comp != null && !comp.isCompleted) {
      String msg = '';
      if (errorMessage.address != 0) msg = errorMessage.toDartString();
      comp.complete((success: success, code: errorCode, message: msg));
    }
  }

  // Pending addFriend completers, keyed by the user_id the caller passed in
  // (C++ echoes it back via the `friendAddResult` callback's `user_id` field).
  // Using a List per key so concurrent retries with the same ID don't lose
  // the older Completer. A 30s safety timeout cleans up stale entries if the
  // native callback is ever dropped — the Future then resolves with
  // dispatched=true + resultCode=-2 + "timed out".
  final Map<String, List<Completer<AddFriendResult>>> _pendingAddFriend = {};

  /// Sends a friend request and returns when the V2TIM async result is in.
  ///
  /// Resolves with [AddFriendResult]; the Future never throws (failures are
  /// represented by [AddFriendResult.isSuccess] == false). Callers should
  /// check [AddFriendResult.isSuccess] before treating the request as sent.
  Future<AddFriendResult> addFriend(String serverId,
      {String? requestMessage}) async {
    final message = (requestMessage != null && requestMessage.trim().isNotEmpty)
        ? requestMessage.trim()
        : 'Hello from Flutter UIKit client';
    final psv = serverId.toNativeUtf8();
    final pword = message.toNativeUtf8();
    final completer = Completer<AddFriendResult>();
    _pendingAddFriend.putIfAbsent(serverId, () => []).add(completer);
    int result;
    try {
      result = _ffi.addFriend(psv, pword);
    } catch (e) {
      _pendingAddFriend[serverId]?.remove(completer);
      if (_pendingAddFriend[serverId]?.isEmpty ?? false) {
        _pendingAddFriend.remove(serverId);
      }
      // The `finally` below frees both buffers; freeing them here too was a
      // double free on this path.
      return AddFriendResult(
        resultCode: -1,
        userId: serverId,
        resultInfo: 'addFriend dispatch threw: $e',
        dispatched: false,
      );
    } finally {
      pkgffi.malloc.free(psv);
      pkgffi.malloc.free(pword);
    }
    if (result == 0) {
      // Sync-dispatch failure (SDK not initialized, etc.). C++ also emits a
      // friendAddResult callback in this case, but don't rely on it — return
      // immediately. Clean up our completer registration so the (eventual)
      // callback doesn't double-complete.
      _pendingAddFriend[serverId]?.remove(completer);
      if (_pendingAddFriend[serverId]?.isEmpty ?? false) {
        _pendingAddFriend.remove(serverId);
      }
      return AddFriendResult(
        resultCode: -1,
        userId: serverId,
        resultInfo: 'addFriend dispatch returned 0',
        dispatched: false,
      );
    }
    return completer.future.timeout(const Duration(seconds: 30), onTimeout: () {
      _pendingAddFriend[serverId]?.remove(completer);
      if (_pendingAddFriend[serverId]?.isEmpty ?? false) {
        _pendingAddFriend.remove(serverId);
      }
      return AddFriendResult(
        resultCode: -2,
        userId: serverId,
        resultInfo: 'addFriend timed out waiting for native result',
        dispatched: true,
      );
    });
  }

  /// Called by [Tim2ToxSdkPlatform] when a `friendAddResult` native callback
  /// arrives. Completes the oldest pending [Completer] for [userId].
  void handleFriendAddResultCallback({
    required String userId,
    required int resultCode,
    required String resultInfo,
  }) {
    final pending = _pendingAddFriend[userId];
    if (pending == null || pending.isEmpty) {
      _logger?.log(
          '[FfiChatService] friendAddResult callback for user_id=$userId with no pending completer (code=$resultCode)');
      return;
    }
    final completer = pending.removeAt(0);
    if (pending.isEmpty) {
      _pendingAddFriend.remove(userId);
    }
    if (!completer.isCompleted) {
      completer.complete(AddFriendResult(
        resultCode: resultCode,
        userId: userId,
        resultInfo: resultInfo,
        dispatched: true,
      ));
    }
  }

  /// Sets the passphrase the native layer uses to encrypt the tox savedata
  /// EVERY time it is persisted, so `tox_profile.tox` is never plaintext at
  /// rest -- not even while this session is live.
  ///
  /// Must be called BEFORE [init]. It only STAGES the value: it never touches
  /// an already-running session, because that session may still belong to a
  /// previous, QUARANTINED account, and re-keying it would make its final save
  /// write that account's profile under this account's password (or in
  /// plaintext). Use [rekeyLiveProfilePassphrase] for a mid-session change.
  ///
  /// The staged value is SINGLE USE -- [init] consumes and zeroes it -- so it
  /// must be set again before every [init]. A value that survived would key
  /// whichever account happened to be opened next.
  ///
  /// A null or empty [passphrase] clears it, restoring plaintext savedata.
  ///
  /// The on-disk container is toxcore's own encrypted save ("toxEsave" magic),
  /// which is exactly what the host's at-rest encryption already writes, so the
  /// file format does not change and an older host build can still open it.
  ///
  /// Returns true when the native layer accepted the value. Returns false (and
  /// logs) when the native library predates this export -- callers MUST treat
  /// that as "the profile will be plaintext" and not assume protection.
  ///
  /// [passphrase] is the raw UTF-8 bytes. The host owns them: they are copied
  /// into native memory for the duration of the call, that copy is zeroed, and
  /// the host's buffer is left untouched so the host can keep (and later zero)
  /// its own copy. This is the primary API; a host that only has a String
  /// should still convert it ONCE at the UI edge and keep bytes from then on,
  /// because a Dart String can never be zeroed.
  bool setProfilePassphraseBytes(Uint8List? passphrase) =>
      _withPassphraseBuffer(passphrase, (buf, len) {
        try {
          final staged = _ffi.setProfilePassphrase(buf, len) == 1;
          if (staged) _storagePasswordStaged = len != 0;
          return staged;
        } catch (e) {
          _logger?.logWarning(
              '[FfiChatService] setProfilePassphrase unavailable in this '
              'native library: $e');
          return false;
        }
      });

  /// String convenience over [setProfilePassphraseBytes]. The encoded copy is
  /// zeroed after the call; the String itself stays in the Dart heap until GC
  /// and cannot be, so prefer the bytes API for anything the host retains.
  bool setProfilePassphrase(String? passphrase) =>
      _withEncodedPassphrase(passphrase, setProfilePassphraseBytes);

  /// Copies [passphrase] into native memory, runs [body] on it, and zeroes the
  /// native buffer before freeing it. The caller's bytes are NOT zeroed: they
  /// belong to the caller, which decides when its copy dies. Null or empty
  /// means "no passphrase" (a null pointer, length 0).
  bool _withPassphraseBuffer(
      Uint8List? passphrase, bool Function(ffi.Pointer<ffi.Uint8>, int) body) {
    final bytes = (passphrase == null || passphrase.isEmpty) ? null : passphrase;
    ffi.Pointer<ffi.Uint8> buf = ffi.nullptr;
    try {
      if (bytes != null) {
        buf = pkgffi.malloc<ffi.Uint8>(bytes.length);
        buf.asTypedList(bytes.length).setAll(0, bytes);
      }
      return body(buf, bytes?.length ?? 0);
    } finally {
      if (buf != ffi.nullptr) {
        buf.asTypedList(bytes!.length).fillRange(0, bytes.length, 0);
        pkgffi.malloc.free(buf);
      }
    }
  }

  /// Encodes [passphrase] for a bytes API and zeroes the encoding afterwards.
  /// `utf8.encode` returns a fresh Uint8List, so no second copy is made.
  static bool _withEncodedPassphrase(
      String? passphrase, bool Function(Uint8List?) body) {
    final Uint8List? bytes = (passphrase == null || passphrase.isEmpty)
        ? null
        : utf8.encode(passphrase);
    try {
      return body(bytes);
    } finally {
      bytes?.fillRange(0, bytes.length, 0);
    }
  }

  /// Applies [passphrase] to the RUNNING session and forces a save, so the file
  /// on disk stops carrying the old one. Use this for a mid-session password
  /// change; a null/empty value re-keys back to plaintext.
  ///
  /// Returns true ONLY when the re-keyed profile reached disk. False means
  /// there is no live session, the write failed, or the native library predates
  /// the export -- in every one of those cases the file on disk still carries
  /// the PREVIOUS passphrase, the live session keeps it too (a failed re-key is
  /// rolled back before any other save can run), and the caller must not
  /// report success to the user or drop the old password.
  ///
  /// Bound to the native session this service's [init] opened: a re-key that
  /// would land on a different session (an account switch in flight) is
  /// refused natively and reports false.
  ///
  /// Same byte-ownership contract as [setProfilePassphraseBytes]: the host's
  /// buffer is copied, the copy is zeroed, the host's bytes are untouched.
  bool rekeyLiveProfilePassphraseBytes(Uint8List? passphrase) =>
      _withPassphraseBuffer(passphrase, (buf, len) {
        try {
          final enableStorage = len != 0 && _profileSessionEpoch > 0 &&
              _profileStorageCodec == null;
          if (enableStorage && _ffi.prepareProfileStorage(
                _profileStorageInstanceId, _profileSessionEpoch) < 0) {
            return false;
          }
          final rekeyed = _ffi.rekeyLiveProfilePassphrase(
                  buf, len, _profileSessionEpoch) == 1;
          if (rekeyed && enableStorage) {
            _startProfileStorageMigration();
          }
          return rekeyed;
        } catch (e) {
          _logger?.logWarning(
              '[FfiChatService] rekeyLiveProfilePassphrase unavailable: $e');
          return false;
        }
      });

  /// String convenience over [rekeyLiveProfilePassphraseBytes]; see
  /// [setProfilePassphrase] for why the bytes API is preferred.
  bool rekeyLiveProfilePassphrase(String? passphrase) =>
      _withEncodedPassphrase(passphrase, rekeyLiveProfilePassphraseBytes);

  /// Completion of the local data migration triggered by enabling a password
  /// for the first time on a live profile. The synchronous re-key API reports
  /// the native profile commit; a host can await this separately before saying
  /// legacy chat data has been encrypted.
  Future<void> waitForProfileStorageMigration() => _profileStorageMigration;

  void _startProfileStorageMigration() {
    final migration = Future<void>.sync(() async {
      final codec = _openProfileStorageCodec(passwordExpected: true)!;
      _profileStorageCodec = codec;
      await Future.wait<void>([
        _messageHistoryPersistence.installStorageCodec(codec),
        _installQueueStorageCodec(),
      ]);
    });
    _profileStorageMigration = migration;
    unawaited(migration.then<void>((_) {}, onError: (Object error, StackTrace stack) {
      _logger?.logError('Could not encrypt legacy profile storage', error, stack);
    }));
  }

  ProfileStorageCodec? _openProfileStorageCodec({required bool passwordExpected}) {
    final epoch = _profileSessionEpoch;
    final instanceId = _profileStorageInstanceId;
    if (epoch <= 0 && !passwordExpected) return null;
    final int state;
    try {
      state = _ffi.prepareProfileStorage(instanceId, epoch);
    } catch (_) {
      if (!passwordExpected) return null; // native library predates encryption
      throw const ProfileStorageException('the native library cannot protect chat storage');
    }
    if (state == 0 && !passwordExpected) return null;
    if (state != 1) {
      throw const ProfileStorageException('could not initialize the profile storage key');
    }
    return ProfileStorageCodec((kind, seal, bytes) {
      const overhead = 40;
      final outputLength = seal ? bytes.length + overhead : bytes.length - overhead;
      if (outputLength < 0) {
        throw const ProfileStorageException('invalid encrypted payload length');
      }
      final input = pkgffi.malloc<ffi.Uint8>(bytes.isEmpty ? 1 : bytes.length);
      try {
        input.asTypedList(bytes.length).setAll(0, bytes);
        final output = pkgffi.malloc<ffi.Uint8>(outputLength == 0 ? 1 : outputLength);
        try {
          final written = _ffi.cryptProfileStorage(instanceId, epoch, kind, seal ? 1 : 0,
              input, bytes.length, output, outputLength);
          if (written != outputLength) {
            throw const ProfileStorageException('profile storage authentication failed');
          }
          return Uint8List.fromList(output.asTypedList(written));
        } finally {
          output.asTypedList(outputLength).fillRange(0, outputLength, 0);
          pkgffi.malloc.free(output);
        }
      } finally {
        input.asTypedList(bytes.length).fillRange(0, bytes.length, 0);
        pkgffi.malloc.free(input);
      }
    });
  }

  Future<void> _installQueueStorageCodec() async {
    final codec = _profileStorageCodec;
    if (codec == null) {
      await _offlineQueuePersistence.installStorageCodec(null);
      return;
    }
    final toxId = getSelfToxId();
    if (toxId == null || toxId.length < 64) {
      throw const ProfileStorageException('profile storage requires a Tox identity');
    }
    await _offlineQueuePersistence.installStorageCodec(codec,
        defaultAccountKey: toxId.substring(0, 64).toUpperCase());
  }

  /// Whether the native layer currently holds a savedata passphrase.
  /// Returns null when the native library predates the export.
  bool? profilePassphraseIsSet() {
    try {
      final rc = _ffi.getProfilePassphraseState();
      if (rc < 0) return null;
      return rc == 1;
    } catch (_) {
      return null;
    }
  }

  /// Save tox profile to disk now. Call on app pause/lifecycle or use periodic save.
  void saveToxProfileNow() {
    try {
      _ffi.saveToxProfile();
    } catch (e) {
      _logger?.log('[FfiChatService] saveToxProfileNow error: $e');
    }
  }

  /// Everything that must reach disk before the app may be suspended: the
  /// tox profile and any debounced history. One entry point so a host's
  /// lifecycle observer cannot persist one and forget the other.
  void persistForBackground() {
    saveToxProfileNow();
    unawaited(flushPendingHistory());
  }

  /// Write any debounced history saves now. For app pause/hide: a mobile OS
  /// may suspend or kill the process before a pending debounce timer fires,
  /// and `detached` (where [dispose] flushes) is not guaranteed to be
  /// delivered. History exists only on this device.
  Future<void> flushPendingHistory() async {
    if (_sessionClosed) return;
    try {
      await _messageHistoryPersistence.flushPendingSaves();
    } catch (e, st) {
      _logger?.logError('[FfiChatService] flushPendingHistory failed', e, st);
    }
  }

  Future<void> startPolling() async {
    if (_pollingStarted) {
      _logger?.log(
          '[FfiChatService] startPolling: already started, ignoring duplicate call');
      return;
    }
    if (_disposing) {
      _logger?.log(
          '[FfiChatService] startPolling: refused — dispose() in progress');
      return;
    }
    _pollingStarted = true;
    // A service object is legitimately re-used after dispose()
    // (Tim2ToxSdkPlatform: init -> login -> startPolling -> dispose -> init
    // ...). Every other poll field is rebuilt below; this flag must come back
    // too, or the re-used service is permanently deaf — the first tick hits
    // the disposed guard and the loop never re-arms, with no error anywhere.
    _pollDisposed = false;
    // Identities native learned during login restore/rejoin were announced
    // before anything could persist them; store them now.
    unawaited(syncGroupIdentitiesFromNative());
    _logger?.log('[FfiChatService] ========== startPolling called ==========');
    _logger?.log(
        '[FfiChatService] startPolling: Service instance type: ${runtimeType}');
    _logger?.log(
        '[FfiChatService] startPolling: _ffi instance: ${_ffi.runtimeType}');
    _poller?.cancel();
    _profileSaveTimer?.cancel();
    // Periodic save of tox profile to reduce data loss on unexpected exit (e.g. crash, force quit)
    _profileSaveTimer =
        Timer.periodic(const Duration(seconds: 60), (_) => saveToxProfileNow());
    // Send initial connection status
    _connectionStatus.add(_isConnected);
    _lastPollActivity = DateTime.now();
    void scheduleNextPoll() {
      _poller?.cancel();
      // Adaptive interval: shorten during active file transfers, when shared (no _instanceId), or when test instances are registered
      final hasActiveFileTransfer = _fileReceiveProgress.isNotEmpty ||
          _pendingFileTransfers.isNotEmpty ||
          _pendingAvatarTransfers.isNotEmpty;
      final hasKnownInstances = synchronized(
          _instanceServicesLock, () => _knownInstanceIds.isNotEmpty);
      final timeSinceActivity = _lastPollActivity != null
          ? DateTime.now().difference(_lastPollActivity!)
          : const Duration(seconds: 10);
      final pollInterval = computePollInterval(
        avSessionActive: _avSessionActive,
        hasActiveFileTransfer: hasActiveFileTransfer,
        hasKnownInstances: hasKnownInstances,
        isSharedInstance: _instanceId == null,
        timeSinceActivity: timeSinceActivity,
      );
      _pollTimerCallback = () async {
        // P2-19: drop overlapping invocations. See _pollBusy doc.
        if (_pollBusy || _pollDisposed) {
          return;
        }
        _pollBusy = true;
        final pollDone = Completer<void>();
        _activePoll = pollDone.future;
        try {
          // Call toxav_iterate if AV is initialized
          try {
            _ffi.avIterate(_ffi.getCurrentInstanceId());
          } catch (e) {
            // AV not initialized yet, ignore
          }

          var bufCap = 4096;
          var buf = pkgffi.malloc.allocate<ffi.Int8>(bufCap);
          // Poll broadcast (0), registered service instances, and known instance IDs (e.g. test nodes)
          // so that file_request:2:... is consumed when only instance 1 has a service registered.
          final idsToPoll = [
            0,
            ...synchronized(_instanceServicesLock, () {
              final keys = List<int>.from(
                  {..._instanceServices.keys, ..._knownInstanceIds});
              keys.sort();
              return keys;
            }),
          ];
          // Prefer receiver instance first (e.g. 2 before 1) so file_request:2 is consumed promptly in file transfer tests.
          final nonZero = idsToPoll.where((id) => id != 0).toList();
          final pollOrder = idsToPoll.length > 1
              ? (hasKnownInstances && nonZero.length > 1
                  ? [
                      ...nonZero..sort((a, b) => b.compareTo(a)),
                      0
                    ] // [2, 1, 0] so Bob (receiver) gets file_request first
                  : [...nonZero, 0])
              : idsToPoll;
          for (final instance in pollOrder) {
            final service = instance == _serviceInstanceId
                ? this
                : synchronized(_instanceServicesLock, () => _instanceServices[instance]);
            service?._liveLocation?.drain();
          }
          // Batch drain: process up to 200 events per poll cycle to avoid queue buildup.
          // Without this, each poll cycle processes ONE event at 50ms intervals, so ~1779 progress
          // chunks for a 2.4MB file would take 1779×50ms = 89 seconds to drain.
          for (int _batchIdx = 0; _batchIdx < 200; _batchIdx++) {
            // An `await` inside this loop may have outlived the service.
            if (_pollDisposed) break;
            int n = 0;
            int? sourceInstanceId;
            for (final id in pollOrder) {
              n = _ffi.pollText(id, buf, bufCap);
              // Negative => the front event is larger than the buffer. The
              // event was left queued (not dropped/truncated), so grow to the
              // required size and retry the same id. Terminates after one
              // retry since the new capacity is the exact size requested.
              while (n < 0) {
                pkgffi.malloc.free(buf);
                bufCap = -n;
                buf = pkgffi.malloc.allocate<ffi.Int8>(bufCap);
                n = _ffi.pollText(id, buf, bufCap);
              }
              if (n > 0) {
                sourceInstanceId = id;
                break;
              }
            }
            if (n <= 0) break; // No more events in queue
            if (n > 0) {
              _lastPollActivity = DateTime.now(); // Mark activity
              String s;
              try {
                s = buf.cast<pkgffi.Utf8>().toDartString();
                // Debug: log important events (skip frequent progress_recv to reduce log spam)
                if (s.startsWith('file_done:')) {
                  _logger?.log(
                      '[FfiChatService] Polled event type=file_done bytes=$n');
                } else if (s.startsWith('avatar_request:')) {
                  _logger?.log(
                      '[FfiChatService] Polled event type=avatar_request bytes=$n');
                } else if (s.startsWith('file_request:')) {
                  // Log file_request events for debugging - CRITICAL for file receiving
                  _logger?.log(
                      '[FfiChatService] Polled event type=file_request bytes=$n');
                } else if (s.startsWith('progress_recv:') ||
                    s.startsWith('file_send_progress:')) {
                  // Skip logging progress_recv events - too frequent during file transfer
                } else if (s.startsWith('c2c:') ||
                    s.startsWith('gtext:') ||
                    s.startsWith('c2caction:') ||
                    s.startsWith('gaction:') ||
                    s.startsWith('gcustombin:')) {
                  // Log text messages to verify polling is working
                  _logger?.log(
                      '[FfiChatService] Polled event type=message bytes=$n');
                } else if (s.startsWith('conn:')) {
                  // Log connection events
                  _logger?.log(
                      '[FfiChatService] Polled event type=connection bytes=$n');
                } else {
                  // Log other events to see what's in the queue
                  _logger?.log(
                      '[FfiChatService] Polled event type=other bytes=$n');
                }
              } catch (_) {
                // Handle UTF-8 decoding errors gracefully
                // This can happen if file paths contain non-UTF-8 characters or if binary data is accidentally in the text queue
                // Try to read as bytes and convert with error handling
                try {
                  final bytes = buf.asTypedList(n);
                  // Check if this looks like a text event (starts with known prefixes)
                  final firstBytes = bytes.take(20).toList();
                  final firstChars = String.fromCharCodes(firstBytes.where(
                      (b) =>
                          b >= 32 && b <= 126 || b == 9 || b == 10 || b == 13));

                  // If it starts with a known event prefix, try to recover.
                  // The allowlist must cover EVERY prefix the dispatcher below handles,
                  // otherwise a genuine event carrying a non-UTF-8 byte (e.g. a TEXT
                  // message with an invalid/mid-codepoint-truncated byte) is silently
                  // dropped instead of recovered with replacement chars. Handled
                  // prefixes: conn:, typing:, c2c:, c2cbin:, c2caction:,
                  // gtext:, gaction:, gcustom:,
                  // progress_recv:, progress_send:, file_request:, file_done: — plus
                  // msg:/nickname_/status_ kept from historic events.
                  // 'c2c:' also matches 'c2cbin:'; 'file_' matches file_request/file_done;
                  // 'progress_' matches progress_recv/progress_send.
                  if (firstChars.startsWith('conn:') ||
                      firstChars.startsWith('typing:') ||
                      firstChars.startsWith('c2c:') ||
                      firstChars.startsWith('c2caction:') ||
                      firstChars.startsWith('gtext:') ||
                      firstChars.startsWith('gaction:') ||
                      firstChars.startsWith('gcustombin:') ||
                      firstChars.startsWith('avatar_request:') ||
                      firstChars.startsWith('file_') ||
                      firstChars.startsWith('msg:') ||
                      firstChars.startsWith('nickname_') ||
                      firstChars.startsWith('status_') ||
                      firstChars.startsWith('progress_') ||
                      firstChars.startsWith('gcustom:')) {
                    // Try to decode with replacement characters for invalid bytes
                    s = utf8.decode(bytes, allowMalformed: true);
                    // Debug: log file_done events even if they had decoding issues
                    if (s.startsWith('file_done:')) {
                      _logger?.log(
                          '[FfiChatService] Polled event type=file_done bytes=$n recovered=true');
                    }
                  } else {
                    // P0-C2: log unrecognized payloads instead of silently
                    // dropping them. Used to be a silent return which masked
                    // FFI boundary corruption / new event types added on the
                    // C++ side that Dart didn't yet recognise.
                    _logger?.log(
                        '[FfiChatService] Polled non-text payload, dropping bytes=$n');
                    pkgffi.malloc.free(buf);
                    _scheduleNextPoll();
                    return;
                  }
                } catch (_) {
                  // P0-C2: log decode-recovery failures rather than swallowing.
                  _logger?.log(
                      '[FfiChatService] Polled event UTF-8 recovery failed bytes=$n');
                  pkgffi.malloc.free(buf);
                  _scheduleNextPoll();
                  return;
                }
              }
              // Expected events via polling queue
              if (rendezvous.handleLine(s,
                   instanceId: sourceInstanceId ?? 0)) {
                // Rendezvous event: consumed by the transport, never a message,
                // never history, never a conversation.
              } else if (s.startsWith('conn:')) {
                // conn:success or conn:failed
                if (s == 'conn:success') {
                  final wasOffline = !_isConnected;
                  _isConnected = true;
                  _connectionStatus.add(true);
                  // When connected, send avatar to all online friends
                  _spawnPollDescendant(_sendAvatarToAllFriendsOnConnect);
                  // P0-C1: drain any group messages queued while offline.
                  if (wasOffline) {
                    _spawnPollDescendant(_drainAllPendingGroupMessages);
                  }
                } else if (s == 'conn:failed') {
                  _isConnected = false;
                  _connectionStatus.add(false);
                }
              } else if (s.startsWith('typing:')) {
                final parts = s.split(':');
                if (parts.length >= 3) {
                  final from = parts[1];
                  final on = parts[2] == '1';
                  if (on) {
                    _typingUntil[from] = DateTime.now().add(_typingSafetyCap);
                  } else {
                    _typingUntil.remove(from);
                  }
                  // Don't add empty message for typing indicator - UI will show it separately
                }
              } else if (s.startsWith('c2caction:') ||
                  s.startsWith('gaction:')) {
                ingestActionEvent(s, sourceInstanceId: sourceInstanceId);
              } else if (s.startsWith('annotation:')) {
                ingestMessageAnnotationEvent(s);
              } else if (s.startsWith('c2c:')) {
                ingestC2cTextEvent(s, sourceInstanceId: sourceInstanceId);
              } else if (s.startsWith('gtext:')) {
                // gtext:<groupID>|<sender>[|m<pseudoId>]:<text>
                final headerEnd = s.indexOf(':', 6);
                if (headerEnd > 6) {
                  final header = s.substring(6, headerEnd);
                  final text = s.substring(headerEnd + 1);
                  final parsed = parseGroupHeader(header);
                  if (parsed != null) {
                    final gid = parsed.groupId;
                    final from = parsed.sender;
                    // Check if this group was quit - if so, don't add it back
                    if (!_quitGroups.contains(gid)) {
                      final ingested = ingestInboundGroupText(
                        gid: gid,
                        from: from,
                        text: text,
                        pseudoMsgId: parsed.pseudoMsgId,
                        sourceInstanceId: sourceInstanceId,
                      );
                      if (ingested && !_quitGroups.contains(gid)) {
                        _syncKnownGroupsToNative(); // Sync to C++ layer
                      }
                    }
                    // If group was quit, ignore this message
                  }
                }
              } else if (s.startsWith('gcustombin:')) {
                final event = FfiChatService.parseGroupCustomBinaryEvent(s);
                if (event != null && !_quitGroups.contains(event.groupId)) {
                  final ingested = ingestInboundGroupText(
                    gid: event.groupId,
                    from: event.sender,
                    text: event.payload,
                    contentKind: ChatMessageContentKind.custom,
                    sourceInstanceId: sourceInstanceId,
                  );
                  if (ingested && !_quitGroups.contains(event.groupId)) {
                    _syncKnownGroupsToNative();
                  }
                }
              } else if (s.startsWith('avatar_request:')) {
                final request = FfiChatService.parseAvatarRequestEvent(s);
                if (request != null) {
                  await _handleAvatarRequest(request);
                  if (_pollDisposed) {
                    pkgffi.malloc.free(buf);
                    return; // service disposed while we were away — never touch native again
                  }
                }
              } else if (s.startsWith('progress_recv:')) {
                // progress_recv:[<instance_id>:]<uid>:<received>:<total>:<path>  (new: instance_id first; legacy: no instance_id)
                final progressEvent = FfiChatService.parseProgressRecvEvent(s);
                if (progressEvent != null) {
                  final instanceId = progressEvent.instanceId;
                  final uid = progressEvent.uid;
                  final rec = progressEvent.received;
                  final tot = progressEvent.total;
                  final path = progressEvent.path;
                  if (!_ownsEventInstance(instanceId)) {
                    continue;
                  }
                  if (_isPendingAvatarProgress(instanceId, uid, path)) {
                    continue;
                  }
                  // Update last poll activity to keep polling interval short during file transfer
                  _lastPollActivity = DateTime.now();
                  // Skip logging progress_recv details - too frequent during file transfer

                  // Try to find the file transfer by path or by checking all pending transfers
                  String? foundMsgID;
                  int? foundFileNumber;
                  final normalizedUid =
                      uid.length > 64 ? _normalizeFriendId(uid) : uid;

                  // Fast path: check cache from previous chunk (same transfer)
                  final cachedKey = _progressKeyCache[path];
                  if (cachedKey != null) {
                    final progress = _fileReceiveProgress[cachedKey];
                    if (progress != null) {
                      _fileReceiveProgress[cachedKey] = (
                        received: rec,
                        total: tot,
                        msgID: progress.msgID,
                        fileName: progress.fileName,
                        tempPath: progress.tempPath,
                        actualPath: path,
                      );
                      // P1-7: stamp the last-progress epoch so the timeout
                      // sweeper can tell a stalled transfer from a healthy
                      // one that's mid-chunk.
                      _lastProgressTs[cachedKey] =
                          DateTime.now().millisecondsSinceEpoch;
                      foundMsgID = progress.msgID;
                      foundFileNumber = cachedKey.$2;
                    }
                  }

                  // Full scan only if cache miss
                  if (foundMsgID == null) {
                    for (final entry in _fileReceiveProgress.entries) {
                      final key = entry.key;
                      final progress = entry.value;
                      if ((key.$1 == normalizedUid || key.$1 == uid) &&
                          (progress.actualPath == path ||
                              progress.tempPath == path ||
                              _isSameReceiveFile(progress.tempPath, path))) {
                        _fileReceiveProgress[key] = (
                          received: rec,
                          total: tot,
                          msgID: progress.msgID,
                          fileName: progress.fileName,
                          tempPath: progress.tempPath,
                          actualPath: path,
                        );
                        // P1-7: see cache-hit branch above.
                        _lastProgressTs[key] =
                            DateTime.now().millisecondsSinceEpoch;
                        foundMsgID = progress.msgID;
                        foundFileNumber = key.$2;
                        _progressKeyCache[path] =
                            key; // Cache for subsequent chunks
                        break;
                      }
                    }
                  }

                  // If not found by path, try to find by matching path basename (for cases where path format differs)
                  if (foundMsgID == null) {
                    final pathBasename = p.basename(path);
                    // Extract original filename from path if it has ID prefix
                    // Format: <sender_hex>_<friend_number>_<file_number>_<originalFileName>
                    String? extractedFileName;
                    if (pathBasename.contains('_') &&
                        pathBasename.length > 64) {
                      final parts = pathBasename.split('_');
                      if (parts.length >= 4) {
                        // Extract original filename (everything after the first 3 parts)
                        extractedFileName = parts.sublist(3).join('_');
                      }
                    } else {
                      extractedFileName = pathBasename;
                    }

                    for (final entry in _fileReceiveProgress.entries) {
                      final key = entry.key;
                      final progress = entry.value;
                      if ((key.$1 == normalizedUid || key.$1 == uid)) {
                        // Try to match by basename, by extracted filename, or tempPath vs actual path
                        final actualBasename = progress.actualPath != null
                            ? p.basename(progress.actualPath!)
                            : null;
                        final tempBasename = progress.tempPath != null
                            ? p.basename(progress.tempPath!)
                            : null;
                        final basenameMatch = actualBasename == pathBasename ||
                            tempBasename == pathBasename ||
                            _isSameReceiveFile(progress.tempPath, path);
                        final fileNameMatch = extractedFileName != null &&
                            progress.fileName == extractedFileName;

                        if (basenameMatch || fileNameMatch) {
                          _fileReceiveProgress[key] = (
                            received: rec,
                            total: tot,
                            msgID: progress.msgID,
                            fileName: progress.fileName,
                            tempPath: progress.tempPath,
                            actualPath:
                                path, // Update actual path when we receive it
                          );
                          // P1-7: see other progress-update sites.
                          _lastProgressTs[key] =
                              DateTime.now().millisecondsSinceEpoch;
                          foundMsgID = progress.msgID;
                          foundFileNumber = key.$2;
                          // Do not log every progress match - would spam logs during file transfer
                          break;
                        }
                      }
                    }
                  }

                  // If still not found, log warning but don't update any record
                  // This prevents incorrect matching when fileNumber is reused
                  if (foundMsgID == null) {
                    _logger?.logWarning(
                        '[FfiChatService] progress_recv: no matching transfer total=$tot; fileNumber may have been reused or the transfer was not tracked');
                  }

                  // Throttle progress emissions: only emit when >=200ms elapsed, or at 0%/100%
                  final isComplete = tot > 0 && rec >= tot;
                  final isFirstChunk = rec <= 1371; // tox chunk size
                  final throttleKey = '$uid:${foundFileNumber ?? path}';
                  final now = DateTime.now();
                  final lastEmit = _lastProgressEmitTime[throttleKey];
                  final elapsed = lastEmit == null
                      ? _progressThrottleMs
                      : now.difference(lastEmit).inMilliseconds;
                  if (isFirstChunk ||
                      isComplete ||
                      elapsed >= _progressThrottleMs) {
                    _lastProgressEmitTime[throttleKey] = now;
                    _progressCtrl.add((
                      instanceId: instanceId,
                      peerId: uid,
                      path: path,
                      received: rec,
                      total: tot,
                      isSend: false,
                      msgID: foundMsgID
                    ));
                  }
                  if (isComplete) {
                    _lastProgressEmitTime.remove(throttleKey);
                  }

                  // CRITICAL: If file transfer is 100% complete, trigger file_done handling immediately
                  // This avoids waiting for the file_done event which may be blocked in the queue
                  // IMPORTANT: Only trigger if we found a matching file transfer (foundMsgID != null)
                  // This prevents fileNumber reuse from causing incorrect file completion handling
                  if (tot > 0 && rec >= tot && foundMsgID != null) {
                    _logger?.log(
                        '[FfiChatService] progress_recv: File transfer 100% complete, triggering file_done handling immediately');
                    // Get the actual path from progress tracking if path is truncated or empty
                    String? actualPath = path;
                    if (!_isAbsoluteLocalPath(actualPath)) {
                      // Path may be truncated, try to get it from progress tracking
                      if (foundFileNumber != null) {
                        final normalizedUid =
                            uid.length > 64 ? _normalizeFriendId(uid) : uid;
                        final progress = _fileReceiveProgress[(
                          normalizedUid,
                          foundFileNumber
                        )];
                        if (progress == null && uid != normalizedUid) {
                          // Try original uid if normalized not found
                          final progress2 =
                              _fileReceiveProgress[(uid, foundFileNumber)];
                          if (progress2 != null &&
                              progress2.actualPath != null &&
                              progress2.actualPath!.isNotEmpty) {
                            actualPath = progress2.actualPath;
                          }
                        } else if (progress != null &&
                            progress.actualPath != null &&
                            progress.actualPath!.isNotEmpty) {
                          actualPath = progress.actualPath;
                        }
                      }
                    }
                    if (_isAbsoluteLocalPath(actualPath)) {
                      // Call _handleFileDone with the same parameters as file_done event
                      _logger?.log(
                          '[FfiChatService] progress_recv: completing fileNumber=$foundFileNumber');
                      // P1-3: an exception inside _handleFileDone used to be
                      // dropped on the floor by unawaited() and the message would
                      // sit forever in pending state. Capture & log here, and
                      // mark the in-flight transfer as failed so the UI can
                      // recover instead of waiting.
                      unawaited(_handleFileDone(
                              uid, 0, actualPath!, foundFileNumber, foundMsgID,
                              instanceId: instanceId)
                          .catchError((e, StackTrace st) {
                        _logger?.logError(
                            '[FfiChatService] progress_recv: _handleFileDone failed',
                            e,
                            st);
                        _markFileTransferFailed(
                            uid, foundFileNumber, foundMsgID);
                      }));
                    } else {
                      _logger?.log(
                          '[FfiChatService] progress_recv: WARNING - actualPath is invalid, cannot trigger file_done handling');
                    }
                  } else if (tot > 0 && rec >= tot && foundMsgID == null) {
                    // File is complete but we couldn't find a matching file transfer by path
                    // Try to extract fileNumber from path and use _fileNumberToMsgID mapping
                    int? extractedFileNumber;
                    String? extractedFileName;
                    if (_isAbsoluteLocalPath(path)) {
                      final pathBasename = p.basename(path);
                      // Check path format: <uid>_<fileKind>_<fileNumber>_<originalFileName>
                      if (pathBasename.contains('_') &&
                          pathBasename.length > 64) {
                        final parts = pathBasename.split('_');
                        if (parts.length >= 3) {
                          // Extract fileNumber (third part, index 2)
                          extractedFileNumber = int.tryParse(parts[2]);
                          // Extract original filename (everything after the first 3 parts)
                          if (parts.length >= 4) {
                            extractedFileName = parts.sublist(3).join('_');
                          }
                        }
                      } else {
                        extractedFileName = pathBasename;
                      }
                    }

                    // Try to find msgID using _fileNumberToMsgID mapping
                    // CRITICAL: When fileNumber is reused, we must also verify filename/path to avoid false matches
                    if (extractedFileNumber != null) {
                      final foundMsgIDByMapping = _fileNumberToMsgID[(
                            normalizedUid,
                            extractedFileNumber
                          )] ??
                          _fileNumberToMsgID[(uid, extractedFileNumber)];

                      // Verify that the found msgID is still valid AND matches the current file
                      if (foundMsgIDByMapping != null) {
                        MapEntry<
                            (String, int),
                            ({
                              String? actualPath,
                              String? fileName,
                              String msgID,
                              int received,
                              String? tempPath,
                              int total
                            })>? matchingProgressEntry;
                        for (final entry in _fileReceiveProgress.entries) {
                          if (entry.value.msgID == foundMsgIDByMapping &&
                              (entry.key.$1 == normalizedUid ||
                                  entry.key.$1 == uid) &&
                              entry.key.$2 == extractedFileNumber) {
                            matchingProgressEntry = entry;
                            break;
                          }
                        }

                        // CRITICAL: Also verify filename/path matches to prevent false matches when fileNumber is reused
                        // This ensures we match the correct file even when multiple files use the same fileNumber
                        bool filenameMatches = false;
                        if (matchingProgressEntry != null &&
                            extractedFileName != null &&
                            extractedFileName.isNotEmpty) {
                          final progress = matchingProgressEntry.value;
                          final progressFileName = progress.fileName;
                          filenameMatches = progressFileName ==
                                  extractedFileName ||
                              (progress.actualPath != null &&
                                  progress.actualPath!
                                      .contains(extractedFileName)) ||
                              (progress.tempPath != null &&
                                  progress.tempPath!
                                      .contains(extractedFileName));
                        }

                        final isValid = matchingProgressEntry != null &&
                            (extractedFileName == null ||
                                extractedFileName.isEmpty ||
                                filenameMatches);

                        if (isValid) {
                          foundMsgID = foundMsgIDByMapping;
                          foundFileNumber = extractedFileNumber;
                          _logger?.log(
                              '[FfiChatService] progress_recv: Found valid msgID by fileNumber mapping: fileNumber=$extractedFileNumber, msgID=$foundMsgID, filenameMatches=$filenameMatches');
                          // Trigger file_done handling with found msgID
                          if (_isAbsoluteLocalPath(path)) {
                            _logger?.log(
                                '[FfiChatService] progress_recv: Calling _handleFileDone with extracted fileNumber=$extractedFileNumber, msgID=$foundMsgID');
                            // P1-3: catch async failures so they don't vanish
                            // into the void; same rationale as the sibling call
                            // above.
                            unawaited(_handleFileDone(uid, 0, path,
                                    extractedFileNumber, foundMsgID,
                                    instanceId: instanceId)
                                .catchError((e, StackTrace st) {
                              _logger?.logError(
                                  '[FfiChatService] progress_recv: _handleFileDone failed',
                                  e,
                                  st);
                              _markFileTransferFailed(
                                  uid, extractedFileNumber, foundMsgID);
                            }));
                          }
                        } else {
                          _logger?.logWarning(
                              '[FfiChatService] progress_recv: WARNING - Found stale or mismatched msgID in mapping: fileNumber=$extractedFileNumber, msgID=$foundMsgIDByMapping, extractedFileName=$extractedFileName, progressFileName=${matchingProgressEntry?.value.fileName}, cleaning up');
                          // Clean up stale mapping
                          _fileNumberToMsgID
                              .remove((normalizedUid, extractedFileNumber));
                          _fileNumberToMsgID.remove((uid, extractedFileNumber));
                          _logger?.logWarning(
                              '[FfiChatService] progress_recv: completed transfer has no valid match total=$tot; waiting for file_done');
                        }
                      } else {
                        _logger?.logWarning(
                            '[FfiChatService] progress_recv: completed transfer has no match total=$tot, fileNumber=$extractedFileNumber; waiting for file_done');
                      }
                    } else {
                      // File is complete but we couldn't find a matching file transfer
                      // This may happen if fileNumber was reused or file transfer wasn't tracked
                      // Wait for file_done event instead of trying to match by total size (which can cause false matches)
                      _logger?.logWarning(
                          '[FfiChatService] progress_recv: completed transfer has no match total=$tot; waiting for file_done to avoid false matches');
                    }
                  }

                  // Progress update will be handled by FakeChatMessageProvider via progressUpdates stream
                }
              } else if (s.startsWith('file_send_progress:') ||
                  s.startsWith('file_send_failed:')) {
                _handleTrackedFileSendEvent(s);
              } else if (s.startsWith('progress_send:')) {
                // progress_send:<uid>:<sent>:<total>
                final parts = s.split(':');
                if (parts.length >= 4) {
                  final uid = parts[1];
                  final sent = int.tryParse(parts[2]) ?? 0;
                  final tot = int.tryParse(parts[3]) ?? 0;
                  final path = _lastSentPathByPeer[uid];
                  // Find msgID for this send path.
                  // R-1: prefer the precise per-msgID reverse map first — it
                  // is populated on every send and is immune to the
                  // "concurrent send to same peer overwrites _lastSentPathByPeer"
                  // race that the legacy path-based lookup has.
                  String? sendMsgID;
                  if (path != null) {
                    for (final e in _msgIDToSentPath.entries) {
                      if (e.value == path) {
                        sendMsgID = e.key;
                        break;
                      }
                    }
                    sendMsgID ??= _pathToMsgID[path];
                  }
                  // If still not found, try to find from last message for this peer.
                  if (sendMsgID == null && path != null) {
                    final normalizedUid =
                        uid.length > 64 ? _normalizeFriendId(uid) : uid;
                    final lastMsg = _lastByPeer[normalizedUid];
                    if (lastMsg != null && lastMsg.filePath == path) {
                      sendMsgID = lastMsg.msgID;
                    }
                  }
                  // Explicit avatar sends have no service-managed file row.
                  if (path == null && sendMsgID == null) {
                    continue;
                  }
                  _progressCtrl.add((
                    instanceId: 0,
                    peerId: uid,
                    path: path,
                    received: sent,
                    total: tot,
                    isSend: true,
                    msgID: sendMsgID
                  ));
                }
              } else if (s.startsWith('file_request:')) {
                // file_request:[<instance_id>:]<uid>:<file_number>:<size>:<kind>:<filename>  (new: instance_id first)
                // kind: 0=DATA, 1=AVATAR
                // PROTOCOL LIMITATION (tracked for the framing redesign): the event is ':'-delimited
                // and split() below treats every ':' as a field separator. The trailing filename is
                // rejoined with ':' (sublist(...).join(':')) so a ':' inside the FILENAME survives,
                // but a ':' appearing in an EARLIER field would still mis-parse. A correct fix needs
                // delimiter escaping or a length-prefixed/JSON reframe on the C++ encoder side — a
                // breaking ABI change, out of scope here. Do not change parsing to "fix" this.
                _logger?.log(
                    '[FfiChatService] Processing file_request event bytes=$n');
                _logger?.log(
                    '[FfiChatService] file_request event received - this is critical for file receiving');
                final parts = s.split(':');
                int uidIdx = 1;
                int? fileRequestInstanceId;
                if (parts.length >= 7 && int.tryParse(parts[1]) != null) {
                  fileRequestInstanceId = int.tryParse(parts[1]);
                  uidIdx = 2; // new format with instance_id first
                }
                if (parts.length >= uidIdx + 5) {
                  final uid = parts[uidIdx];
                  final fileNumber = int.tryParse(parts[uidIdx + 1]) ?? 0;
                  final fileSize = int.tryParse(parts[uidIdx + 2]) ?? 0;
                  final fileKind = int.tryParse(parts[uidIdx + 3]) ?? 0;
                  final fileName = parts.sublist(uidIdx + 4).join(':');
                  final eventInstanceId =
                      fileRequestInstanceId ?? sourceInstanceId ?? 0;
                  if (!_ownsEventInstance(eventInstanceId)) {
                    continue;
                  }

                  final isAvatarTransfer = fileKind == _avatarFileKind;

                  final senderBlocked = uid != _selfId && isBlocked(uid);
                  if (senderBlocked) {
                    _logger?.log(
                        '[FfiChatService] file_request: canceling blocked sender fileNumber=$fileNumber, instanceId=$fileRequestInstanceId');
                    await _cancelFileTransferBestEffort(
                      uid,
                      fileNumber,
                      instanceId: eventInstanceId,
                      reason: 'blocked sender',
                    );
                    if (_pollDisposed) {
                      pkgffi.malloc.free(buf);
                      return; // service disposed while we were away — never touch native again
                    }
                    continue;
                  }
                  if (isAvatarTransfer) {
                    await _cancelAvatarTransfer(
                      uid,
                      fileNumber,
                      eventInstanceId,
                    );
                    if (_pollDisposed) {
                      pkgffi.malloc.free(buf);
                      return; // service disposed while we were away — never touch native again
                    }
                    continue;
                  }
                  // An auto-download limit of 0 means the host takes no files
                  // at all (a text-only client): refuse the transfer before a
                  // history row, an unread count or a download exists — images
                  // included, which otherwise bypass the limit below.
                  if (await _incomingFilesDisabled()) {
                    if (_pollDisposed) {
                      pkgffi.malloc.free(buf);
                      return;
                    }
                    await _cancelFileTransferBestEffort(
                      uid,
                      fileNumber,
                      instanceId: eventInstanceId,
                      reason: 'incoming files disabled',
                    );
                    if (_pollDisposed) {
                      pkgffi.malloc.free(buf);
                      return; // service disposed while we were away — never touch native again
                    }
                    continue;
                  }
                  // For non-avatar files, create a pending message immediately to show "receiving" status.
                  // Avatar sync files must never appear in chat history.
                  if (!isAvatarTransfer) {
                    // Normalize friend ID to ensure consistent storage and retrieval
                    final normalizedUid =
                        uid.length > 64 ? _normalizeFriendId(uid) : uid;
                    // Use unified message ID format: timestamp_sequence_userID (same as other messages)
                    // Add sequence number to ensure uniqueness even in high concurrency scenarios
                    final timestamp = DateTime.now().millisecondsSinceEpoch;
                    final sequence = _msgIDSequence++;
                    final msgID = '${timestamp}_${sequence}_$normalizedUid';
                    // Create a pending file message with temporary path (will be updated when file_done)
                    // P1-2: anchor the temp path in the per-account file_recv dir
                    // when known. Includes msgID so concurrent transfers of the
                    // same filename from the same peer don't collide.
                    final tempPath =
                        '${_fileRecvDir ?? '/tmp'}/receiving_${msgID}_$fileName';
                    final kind = _detectKind(fileName);
                    final msg = ChatMessage(
                      text: '',
                      fromUserId: uid,
                      isSelf: false,
                      timestamp: DateTime.now(),
                      groupId: null,
                      filePath:
                          tempPath, // Temporary path, will be updated in file_done
                      fileName:
                          fileName, // Save original file name to avoid showing id-prefixed names
                      mediaKind: kind,
                      fileSize: fileSize,
                      msgID: msgID,
                      isPending:
                          true, // Mark as pending to show receiving status
                    );
                    // Track this file transfer for progress updates (use normalized ID for consistency)
                    _fileReceiveProgress[(normalizedUid, fileNumber)] = (
                      received: 0,
                      total: fileSize,
                      msgID: msgID,
                      fileName: fileName,
                      tempPath: tempPath,
                      actualPath: null,
                    );
                    // P1-7: seed the idle clock at request-time so the
                    // timeout sweeper measures from "we saw the request"
                    // rather than from a never-set baseline.
                    _lastProgressTs[(normalizedUid, fileNumber)] =
                        DateTime.now().millisecondsSinceEpoch;
                    // Store pending file transfer mapping
                    _pendingFileTransfers[(normalizedUid, fileNumber)] = msgID;
                    // Store msgID to file transfer mapping for progress updates
                    _msgIDToFileTransfer[msgID] = (normalizedUid, fileNumber);
                    _fileTransferInstanceByMsgID[msgID] = eventInstanceId;
                    // Store fileNumber to msgID mapping for fast lookup in file_done event
                    _fileNumberToMsgID[(normalizedUid, fileNumber)] = msgID;
                    // Add message to history and stream immediately (use normalized ID)
                    _logger?.log(
                        '[FfiChatService] file_request: Created pending message: msgID=$msgID, fileName=$fileName, isPending=${msg.isPending}');
                    _lastByPeer[normalizedUid] = msg;
                    _appendHistory(normalizedUid, msg);
                    _messages.add(msg);
                    _logger?.log(
                        '[FfiChatService] file_request: Message added to history and stream, will be picked up by FakeIM');
                  }

                  // Check if this is an image file
                  final kind = _detectKind(fileName);
                  final isImage = kind == 'image';

                  {
                    // For regular files (kind == 0), auto-accept small files and all images
                    // AWAIT so the file is opened before we process more events (progress_recv requires fp to be set).
                    final sizeLimitMB =
                        await (_prefs?.getAutoDownloadSizeLimit() ??
                            Future.value(30));
                    if (_pollDisposed) {
                      pkgffi.malloc.free(buf);
                      return; // service disposed while we were away — never touch native again
                    }
                    final autoAcceptThreshold =
                        sizeLimitMB * 1024 * 1024; // Convert MB to bytes
                    // P0-8: Images bypass the user-configured size limit but are
                    // still capped — an unbounded OR was a denial-of-service risk
                    // because a malicious peer could push an arbitrarily large
                    // "image" (or anything spoofed with an image extension) and
                    // we'd auto-accept it. 50 MiB is a sane upper bound for
                    // ordinary chat imagery (photos, screenshots).
                    if ((isImage && fileSize < _imageAutoAcceptLimitBytes) ||
                        fileSize < autoAcceptThreshold) {
                      if (isImage) {
                        _logger?.log(
                            '[FfiChatService] Auto-accepting image file ($fileSize bytes)');
                      } else {
                        _logger?.log(
                            '[FfiChatService] Auto-accepting small file ($fileSize bytes, limit: ${sizeLimitMB}MB)');
                      }
                      _logger?.log(
                          '[FfiChatService] file_request: Calling acceptFileTransfer(fileNumber=$fileNumber, instanceId=$fileRequestInstanceId)');
                      try {
                        await acceptFileTransfer(uid, fileNumber,
                            instanceId: eventInstanceId);
                        if (_pollDisposed) {
                          pkgffi.malloc.free(buf);
                          return; // service disposed while we were away — never touch native again
                        }
                        _logger?.log(
                            '[FfiChatService] file_request: acceptFileTransfer completed successfully');
                      } catch (e, st) {
                        await _handleFileAcceptFailure(
                          uid: uid,
                          fileNumber: fileNumber,
                          instanceId: eventInstanceId,
                          hasPendingRow: true,
                          transferKind: 'regular',
                          error: e,
                          stackTrace: st,
                        );
                        if (_pollDisposed) {
                          pkgffi.malloc.free(buf);
                          return; // service disposed while we were away — never touch native again
                        }
                      }
                    } else {
                      // Large file: don't auto-accept, let UIKit's download button handle it
                      _logger?.log(
                          '[FfiChatService] Large file requires manual download ($fileSize bytes, limit: ${sizeLimitMB}MB)');
                      _fileRequestCtrl.add((
                        peerId: uid,
                        fileNumber: fileNumber,
                        fileSize: fileSize,
                        fileName: fileName,
                        instanceId: eventInstanceId,
                      ));
                    }
                  }
                }
              } else if (s.startsWith('file_done:')) {
                // file_done:[<instance_id>:]<uid>:<kind>:<path>  (new: instance_id first; legacy: no instance_id)
                _logger
                    ?.log('[FfiChatService] ===== file_done event START =====');
                final parts = s.split(':');
                _logger?.log(
                    '[FfiChatService] file_done event split into ${parts.length} parts');
                final fileDoneEvent = FfiChatService.parseFileDoneEvent(s);
                if (fileDoneEvent != null) {
                  if (!_ownsEventInstance(fileDoneEvent.instanceId)) {
                    continue;
                  }
                  final avatarDone = await _handleAvatarFileDone(fileDoneEvent);
                  if (_pollDisposed) {
                    pkgffi.malloc.free(buf);
                    return; // service disposed while we were away — never touch native again
                  }
                  if (avatarDone) {
                    continue;
                  }
                  final uid = fileDoneEvent.uid;
                  final fileKindStr = fileDoneEvent.fileKind.toString();
                  final fileKind = fileDoneEvent.fileKind;
                  final path = fileDoneEvent.path;
                  // Optimization 11: Enhanced logging for file_done event
                  _logger?.log(
                      '[FfiChatService] file_done event parsed: uid=$uid, kindStr=$fileKindStr, kind=$fileKind, pathLength=${path.length}');
                  // CRITICAL: Check if path is valid (not truncated)
                  String? actualPath = path;
                  int? fileNumber;
                  String? msgID;
                  final normalizedUid =
                      uid.length > 64 ? _normalizeFriendId(uid) : uid;

                  // Extract fileNumber from path if path format contains it
                  // Format: <uid>_<fileKind>_<fileNumber>_<originalFileName>
                  if (_isAbsoluteLocalPath(path)) {
                    final pathBasename = p.basename(path);
                    // Check path format: <uid>_<fileKind>_<fileNumber>_<originalFileName>
                    if (pathBasename.contains('_') &&
                        pathBasename.length > 64) {
                      final parts = pathBasename.split('_');
                      if (parts.length >= 3) {
                        // Extract fileNumber (third part, index 2)
                        fileNumber = int.tryParse(parts[2]);
                        if (fileNumber != null) {
                          _logger?.log(
                              '[FfiChatService] file_done: Extracted fileNumber=$fileNumber from path basename');
                        }
                      }
                    }
                  }

                  // Priority 1: Find msgID by fileNumber using _fileNumberToMsgID mapping
                  if (fileNumber != null && msgID == null) {
                    final foundMsgID =
                        _fileNumberToMsgID[(normalizedUid, fileNumber)] ??
                            _fileNumberToMsgID[(uid, fileNumber)];

                    // CRITICAL: Verify that the found msgID is still valid (file transfer still in progress)
                    // This prevents using stale mappings when fileNumber is reused
                    if (foundMsgID != null) {
                      final isValid = _fileReceiveProgress.entries.any((e) =>
                          e.value.msgID == foundMsgID &&
                          (e.key.$1 == normalizedUid || e.key.$1 == uid) &&
                          e.key.$2 == fileNumber);

                      if (isValid) {
                        msgID = foundMsgID;
                        _logger?.log(
                            '[FfiChatService] file_done: Found valid msgID by fileNumber mapping: fileNumber=$fileNumber, msgID=$msgID');
                      } else {
                        _logger?.logWarning(
                            '[FfiChatService] file_done: WARNING - Found stale msgID in mapping: fileNumber=$fileNumber, msgID=$foundMsgID, cleaning up');
                        // Clean up stale mapping
                        _fileNumberToMsgID.remove((normalizedUid, fileNumber));
                        _fileNumberToMsgID.remove((uid, fileNumber));
                        // CRITICAL: If _fileReceiveProgress is empty, this file was already processed
                        // Skip processing to avoid false matches
                        if (_fileReceiveProgress.isEmpty) {
                          _logger?.logWarning(
                              '[FfiChatService] file_done: receive tracking is empty; skipping a possibly completed fileNumber=$fileNumber');
                          return;
                        }
                      }
                    } else {
                      // No mapping found, but check if _fileReceiveProgress is empty
                      // If empty, file may have already been processed OR file_request event was missed
                      // In case of missed file_request, we should still create a message for the file
                      if (_fileReceiveProgress.isEmpty) {
                        _logger?.logWarning(
                            '[FfiChatService] file_done: no message mapping or receive tracking for fileNumber=$fileNumber');
                        // Continue processing - _handleFileDone will check if message already exists in history
                        // If not, it will create a new message (fallback for missed file_request events)
                      }
                    }
                  }

                  // Priority 2: If msgID still null, try basename matching
                  if (msgID == null &&
                      _isAbsoluteLocalPath(actualPath)) {
                    final pathBasename = p.basename(actualPath);
                    for (final entry in _fileReceiveProgress.entries) {
                      if (entry.key.$1 == normalizedUid ||
                          entry.key.$1 == uid) {
                        final progress = entry.value;
                        final actualBasename = progress.actualPath != null
                            ? p.basename(progress.actualPath!)
                            : null;
                        final tempBasename = progress.tempPath != null
                            ? p.basename(progress.tempPath!)
                            : null;
                        if (actualBasename == pathBasename ||
                            tempBasename == pathBasename) {
                          actualPath = progress.actualPath ?? progress.tempPath;
                          fileNumber = entry.key.$2;
                          msgID = progress.msgID;
                          _logger?.log(
                              '[FfiChatService] file_done: Found matching transfer fileNumber=$fileNumber, msgID=$msgID');
                          break;
                        }
                      }
                    }
                  } else if (!_isAbsoluteLocalPath(path)) {
                    // Path is invalid, try to find from progress tracking by basename
                    _logger?.log(
                        '[FfiChatService] file_done: Path is empty or invalid, searching progress tracking');
                    final pathBasename =
                        path.isNotEmpty ? p.basename(path) : null;
                    if (pathBasename != null && pathBasename.isNotEmpty) {
                      for (final entry in _fileReceiveProgress.entries) {
                        if (entry.key.$1 == normalizedUid ||
                            entry.key.$1 == uid) {
                          final progress = entry.value;
                          final actualBasename = progress.actualPath != null
                              ? p.basename(progress.actualPath!)
                              : null;
                          final tempBasename = progress.tempPath != null
                              ? p.basename(progress.tempPath!)
                              : null;
                          if (actualBasename == pathBasename ||
                              tempBasename == pathBasename) {
                            actualPath =
                                progress.actualPath ?? progress.tempPath;
                            fileNumber = entry.key.$2;
                            msgID = progress.msgID;
                            _logger?.log(
                                '[FfiChatService] file_done: Found transfer in progress tracking fileNumber=$fileNumber, msgID=$msgID');
                            break;
                          }
                        }
                      }
                    }
                  }
                  if (_isAbsoluteLocalPath(actualPath)) {
                    if (fileKind == 0) {
                      _logger?.log(
                          '[FfiChatService] file_done: Detected as REGULAR file (kind=0), calling _handleFileDone');
                      _logger?.log(
                          '[FfiChatService] file_done: Parameters fileKind=$fileKind, fileNumber=$fileNumber, hasExistingMessage=${msgID != null}');
                      // Emit 100% progress so progress listener gets transferComplete (e.g. file_seek test)
                      final progressEntry = fileNumber != null
                          ? (_fileReceiveProgress[(
                                normalizedUid,
                                fileNumber
                              )] ??
                              _fileReceiveProgress[(uid, fileNumber)])
                          : null;
                      final totalSize = progressEntry?.total ?? 0;
                      if (totalSize > 0 && fileDoneEvent.instanceId != 0) {
                        _progressCtrl.add((
                          instanceId: fileDoneEvent.instanceId,
                          peerId: uid,
                          path: actualPath ?? path,
                          received: totalSize,
                          total: totalSize,
                          isSend: false,
                          msgID: msgID
                        ));
                      }
                      // Regular file: call unified handler
                      // P1-3: the bare try/catch here only caught synchronous
                      // failures (e.g. invalid argument) — async failures inside
                      // _handleFileDone disappeared because unawaited() doesn't
                      // forward them. Capture both paths explicitly and surface
                      // the failure to the transfer record so it doesn't get
                      // stuck pending.
                      try {
                        unawaited(_handleFileDone(
                                uid, fileKind, actualPath!, fileNumber, msgID,
                                instanceId: fileDoneEvent.instanceId)
                            .catchError((e, StackTrace st) {
                          _logger?.logError(
                              '[FfiChatService] file_done: _handleFileDone failed (async)',
                              e,
                              st);
                          _markFileTransferFailed(uid, fileNumber, msgID);
                        }));
                        _logger?.log(
                            '[FfiChatService] file_done: _handleFileDone called (async)');
                      } catch (e, stackTrace) {
                        _logger?.logError(
                            '[FfiChatService] file_done: ERROR calling _handleFileDone',
                            e,
                            stackTrace);
                        _markFileTransferFailed(uid, fileNumber, msgID);
                      }
                    } else {
                      _logger?.log(
                          '[FfiChatService] file_done: WARNING - Unknown fileKind=$fileKind, uid=$uid, not handling');
                    }
                  } else {
                    _logger?.log(
                        '[FfiChatService] file_done: ERROR - Invalid local path length=${actualPath?.length ?? 0}');
                  }
                  _logger
                      ?.log('[FfiChatService] ===== file_done event END =====');
                } else {
                  _logger?.log(
                      '[FfiChatService] file_done: ERROR - Invalid format, expected at least 4 parts, got ${parts.length}');
                  _logger?.log(
                      '[FfiChatService] file_done: rejected malformed event without logging fields');
                }
              } else if (s.startsWith('file_recv_failed:')) {
                // Native cancelled the receive and deleted its partial file
                // after disconnect or a local storage failure.
                final failed = parseFileRecvFailedEvent(s);
                if (failed != null && _ownsEventInstance(failed.instanceId)) {
                  _handleNativeReceiveFailure(failed.uid, failed.fileNumber,
                      failed.instanceId, failed.reason);
                }
              } else if (s.startsWith('file_canceled:') ||
                  s.startsWith('file_cancel:') ||
                  s.startsWith('file_paused:') ||
                  s.startsWith('file_resumed:')) {
                // Live peer-initiated file control events from the poll queue.
                // Format: <event>:<uid>:<file_number>
                final colonIdx = s.indexOf(':');
                final prefix = s.substring(0, colonIdx);
                final rest = s.substring(colonIdx + 1);
                final parts = rest.split(':');
                if (parts.length >= 2) {
                  final uid = parts[0];
                  final fileNumber = int.tryParse(parts[1]);
                  if (fileNumber != null) {
                    final control =
                        (prefix == 'file_canceled' || prefix == 'file_cancel')
                            ? 'cancel'
                            : (prefix == 'file_paused' ? 'pause' : 'resume');
                    _handleFileControl(
                        uid: uid, fileNumber: fileNumber, control: control);
                  }
                }
              } else if (s.startsWith('nickname_changed:')) {
                // nickname_changed:<friend_id>:<nickname>
                final parts = s.split(':');
                if (parts.length >= 3) {
                  final friendId = parts[1];
                  final nickname =
                      parts.sublist(2).join(':'); // Allow ':' in nickname
                  if (friendId.isNotEmpty && nickname.isNotEmpty) {
                    unawaited(_prefs?.setFriendNickname(friendId, nickname));
                    _nicknameUpdatedCtrl.add(friendId);
                  }
                }
              } else if (s.startsWith('status_changed:')) {
                // status_changed:<friend_id>:<status_message>
                final parts = s.split(':');
                if (parts.length >= 3) {
                  final friendId = parts[1];
                  final statusMessage =
                      parts.sublist(2).join(':'); // Allow ':' in status message
                  if (friendId.isNotEmpty && statusMessage.isNotEmpty) {
                    unawaited(_prefs?.setFriendStatusMessage(
                        friendId, statusMessage));
                  }
                }
              } else if (s.startsWith('c2cbin:')) {
                ingestC2cBinaryEvent(
                  s,
                  sourceInstanceId: sourceInstanceId,
                );
              }
            }
          } // end batch drain loop
          pkgffi.malloc.free(buf);
          // P1-7: opportunistic stale-transfer sweep. Cheap when there are no
          // in-flight transfers; only does real work if one has gone quiet.
          try {
            _checkFileTransferTimeouts();
          } catch (e, st) {
            _logger?.logError(
                '[FfiChatService] _checkFileTransferTimeouts failed', e, st);
          }
          // Schedule next poll with adaptive interval
          _scheduleNextPoll();
        } finally {
          // P2-19: release the reentry guard regardless of how we exit.
          _pollBusy = false;
          _activePoll = null;
          pollDone.complete();
        }
      };
      _poller = Timer(pollInterval, _pollTimerCallback!);
    }

    _scheduleNextPollRef = scheduleNextPoll;
    // Start first poll
    scheduleNextPoll();
  }

  /// Schedules the next poll. Call from async callback so next poll runs after current one completes.
  void _scheduleNextPoll() {
    if (_pollDisposed) return;
    _scheduleNextPollRef?.call();
  }

  /// Trigger one poll cycle immediately. Call when a file message is received via global callback
  /// so file_request (enqueued in same native OnFileRecv) is consumed promptly and accept runs.
  /// Runs the poll callback immediately (async, not awaited) so the next event loop tick can process it.
  void triggerPollOnce() {
    if (_pollDisposed) return;
    if (_pollTimerCallback != null) {
      _poller?.cancel();
      _pollTimerCallback!();
      // Next poll is scheduled by the callback when it completes (scheduleNextPoll is local to startPolling)
    }
  }

  static int? _avatarFileNumberFromPath(String sender, String path) {
    final basename = p.basename(path);
    final prefix = '${sender}_';
    if (!basename.startsWith(prefix)) return null;
    final fields = basename.substring(prefix.length).split('_');
    if (fields.length < 3) return null;
    return int.tryParse(fields[1]);
  }

  Future<void> _cancelAvatarTransfer(
    String sender,
    int fileNumber,
    int instanceId,
  ) async {
    try {
      await rejectFileTransfer(
        sender,
        fileNumber,
        instanceId: instanceId,
      );
    } catch (error, stackTrace) {
      _logger?.logError(
        '[FfiChatService] avatar transfer cancellation failed',
        error.runtimeType,
        stackTrace,
      );
    }
  }

  Future<String?> _storedAvatarHash(int instanceId, String sender) async {
    final cacheKey = (instanceId, sender);
    final cached = _receivedAvatarHashes[cacheKey];
    if (cached != null) return cached;

    final storedPath = await _prefs?.getFriendAvatarPath(sender);
    if (storedPath == null || storedPath.isEmpty) return null;
    try {
      final file = File(storedPath);
      if (!await file.exists()) return null;
      final length = await file.length();
      if (length <= 0 || length > avatarAutoAcceptMaxBytes) return null;
      final hash = sha256.convert(await file.readAsBytes()).toString();
      _receivedAvatarHashes[cacheKey] = hash;
      return hash;
    } catch (_) {
      return null;
    }
  }

  Future<void> _removeStoredAvatar(int instanceId, String sender) async {
    final storedPath = await _prefs?.getFriendAvatarPath(sender);
    if (storedPath != null && storedPath.isNotEmpty) {
      try {
        final file = File(storedPath);
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
    await _prefs?.setFriendAvatarPath(sender, null);
    _receivedAvatarHashes.remove((instanceId, sender));
    _avatarUpdatedCtrl.add(sender);
  }

  Future<void> _handleAvatarRequest(
      ({
        int instanceId,
        String sender,
        int fileNumber,
        int size,
        String fileId,
      }) request) async {
    if (!_ownsEventInstance(request.instanceId)) return;

    final key = (
      request.instanceId,
      request.sender,
      request.fileNumber,
    );
    if (isBlocked(request.sender)) {
      await _cancelAvatarTransfer(
        request.sender,
        request.fileNumber,
        request.instanceId,
      );
      return;
    }
    if (!isAvatarAutoAcceptSizeAllowed(request.size)) {
      await _cancelAvatarTransfer(
        request.sender,
        request.fileNumber,
        request.instanceId,
      );
      return;
    }
    if (request.size == 0) {
      _pendingAvatarTransfers.remove(key);
      await _cancelAvatarTransfer(
        request.sender,
        request.fileNumber,
        request.instanceId,
      );
      await _removeStoredAvatar(request.instanceId, request.sender);
      return;
    }

    final storedHash = await _storedAvatarHash(
      request.instanceId,
      request.sender,
    );
    // Re-check after the suspension: dispose() may have torn the native
    // instance down while we were reading the stored hash, and every path
    // below ends in fileControlNative on the freed instance.
    if (_pollDisposed) return;
    if (storedHash == request.fileId) {
      await _cancelAvatarTransfer(
        request.sender,
        request.fileNumber,
        request.instanceId,
      );
      return;
    }

    _pendingAvatarTransfers[key] = (
      fileId: request.fileId,
      size: request.size,
    );
    try {
      await acceptFileTransfer(
        request.sender,
        request.fileNumber,
        instanceId: request.instanceId,
      );
    } catch (error, stackTrace) {
      _pendingAvatarTransfers.remove(key);
      _logger?.logError(
        '[FfiChatService] avatar transfer acceptance failed',
        error.runtimeType,
        stackTrace,
      );
      // The accept above is itself a suspension point; don't cancel into a
      // native instance that dispose() freed while it was in flight.
      if (_pollDisposed) return;
      await _cancelAvatarTransfer(
        request.sender,
        request.fileNumber,
        request.instanceId,
      );
    }
  }

  bool _isPendingAvatarProgress(
    int instanceId,
    String sender,
    String path,
  ) {
    if (!_ownsEventInstance(instanceId)) return false;
    final fileNumber = _avatarFileNumberFromPath(sender, path);
    if (fileNumber == null) return false;
    return _pendingAvatarTransfers.containsKey(
      (instanceId, sender, fileNumber),
    );
  }

  Future<bool> _handleAvatarFileDone(
      ({
        int instanceId,
        String uid,
        int fileKind,
        String path,
      }) event) async {
    if (event.fileKind != _avatarFileKind) return false;
    if (!_ownsEventInstance(event.instanceId)) return true;

    final fileNumber = _avatarFileNumberFromPath(event.uid, event.path);
    if (fileNumber == null) return true;
    final key = (event.instanceId, event.uid, fileNumber);
    final pending = _pendingAvatarTransfers[key];
    if (pending == null) return true;

    try {
      final source = File(event.path);
      if (!await source.exists()) return true;
      final length = await source.length();
      if (length != pending.size ||
          length <= 0 ||
          length > avatarAutoAcceptMaxBytes) {
        await source.delete();
        return true;
      }
      final receivedHash =
          sha256.convert(await source.readAsBytes()).toString();
      if (receivedHash != pending.fileId) {
        await source.delete();
        return true;
      }

      final oldPath = await _prefs?.getFriendAvatarPath(event.uid);
      final finalPath = await _moveAvatarToAvatarsDir(event.path, event.uid);
      if (finalPath == null) return true;
      await _prefs?.setFriendAvatarPath(event.uid, finalPath);
      if (oldPath != null && oldPath.isNotEmpty && oldPath != finalPath) {
        try {
          final oldFile = File(oldPath);
          if (await oldFile.exists()) await oldFile.delete();
        } catch (_) {}
      }
      _receivedAvatarHashes[(event.instanceId, event.uid)] = receivedHash;
      // A zombie run resuming after dispose() must not emit into the closed
      // controller (uncaught StateError on the async path).
      if (!_pollDisposed) _avatarUpdatedCtrl.add(event.uid);
      return true;
    } catch (_) {
      return true;
    } finally {
      _pendingAvatarTransfers.remove(key);
    }
  }

  /// Handle file_done event - extracted to be callable from both file_done event and progress_recv when 100% complete
  Future<void> _handleFileDone(String uid, int fileKind, String path,
      int? fileNumber, String? existingMsgID,
      {int instanceId = 0}) async {
    _logger
        ?.log('[FfiChatService] ========== _handleFileDone START ==========');
    _logger?.log(
        '[FfiChatService] _handleFileDone: fileKind=$fileKind, fileNumber=$fileNumber, hasExistingMessage=${existingMsgID != null}, pathLength=${path.length}');
    final processingKey = '$uid:$path';
    try {
      // Optimization 11: Enhanced logging
      _logger?.log('[FfiChatService] _handleFileDone: Starting processing...');

      // CRITICAL: Check if path is valid (not truncated)
      if (!_isAbsoluteLocalPath(path)) {
        _logger?.log(
            '[FfiChatService] _handleFileDone: ERROR - Invalid path (empty or not absolute)');
        return;
      }
      // CRITICAL: Prevent duplicate processing - use a set to track files being processed
      if (_processingFileDone.contains(processingKey)) {
        _logger?.log(
            '[FfiChatService] _handleFileDone: Already processing this file, skipping duplicate');
        return; // Already processing this file
      }
      _processingFileDone.add(processingKey);
      _logger?.log(
          '[FfiChatService] _handleFileDone: Added to processing set, active=${_processingFileDone.length}');

      if (fileKind == _avatarFileKind) return;

      if (fileKind == 0) {
        // Regular file: use original path (no longer moving to Downloads or avatars directory)
        // Normalize friend ID to ensure consistent storage and retrieval
        final normalizedUid = uid.length > 64 ? _normalizeFriendId(uid) : uid;
        _logger?.log(
            '[FfiChatService] _handleFileDone: normalized peer identifier length=${normalizedUid.length} (original length=${uid.length})');
        // Get original file name from progress tracking
        String? fileName;
        int? actualFileNumber = fileNumber;
        // Use existingMsgID if provided, otherwise try to find by path
        String? foundMsgID = existingMsgID;
        _logger?.log(
            '[FfiChatService] _handleFileDone: Initial lookup - fileNumber=$actualFileNumber, msgID=$foundMsgID');

        // Try to find by path first (check both actualPath and tempPath)
        // Use normalized ID for consistency
        _logger?.log(
            '[FfiChatService] _handleFileDone: Searching _fileReceiveProgress (size=${_fileReceiveProgress.length}) for path match');
        int progressSearchCount = 0;
        for (final entry in _fileReceiveProgress.entries) {
          progressSearchCount++;
          if (entry.key.$1 == normalizedUid || entry.key.$1 == uid) {
            final keyUid = entry.key.$1;
            final keyFileNumber = entry.key.$2;
            final progress = entry.value;
            _logger?.log(
                '[FfiChatService] _handleFileDone: Checking progress entry $progressSearchCount: peerMatches=${keyUid == normalizedUid || keyUid == uid}, fileNumber=$keyFileNumber, hasActualPath=${progress.actualPath != null}, hasTempPath=${progress.tempPath != null}');
            // Match by actualPath, tempPath, or tempPath vs actual path via _isSameReceiveFile
            if (progress.actualPath == path ||
                progress.tempPath == path ||
                _isSameReceiveFile(progress.tempPath, path) ||
                (progress.tempPath != null &&
                    path.contains(progress.tempPath!)) ||
                (progress.actualPath != null &&
                    path.contains(progress.actualPath!))) {
              _logger?.log(
                  '[FfiChatService] _handleFileDone: Path match found! fileName=${progress.fileName}, fileNumber=$keyFileNumber, msgID=${progress.msgID}');
              fileName = progress.fileName;
              actualFileNumber = entry.key.$2;
              if (foundMsgID == null) {
                foundMsgID = progress.msgID;
              }
              break;
            }
          }
        }
        _logger?.log(
            '[FfiChatService] _handleFileDone: Progress search completed, checked $progressSearchCount entries, found: fileName=$fileName, actualFileNumber=$actualFileNumber, msgID=$foundMsgID');

        // If not found by path, try to find by matching the path basename or any entry for this uid
        if (fileName == null || actualFileNumber == null) {
          final pathBasename = p.basename(path);
          // Extract filename from path (remove the ID prefix if present)
          String? extractedFileName;
          if (pathBasename.contains('_') && pathBasename.length > 64) {
            // Likely has ID prefix, try to extract original filename
            final parts = pathBasename.split('_');
            if (parts.length >= 4) {
              // Format: <ID>_<fileNumber>_<chunkSize>_<originalFileName>
              extractedFileName = parts.sublist(3).join('_');
            }
          } else {
            extractedFileName = pathBasename;
          }
          for (final entry in _fileReceiveProgress.entries) {
            if (entry.key.$1 == uid) {
              // Try to match by filename or use the first entry for this uid
              if (entry.value.fileName == extractedFileName ||
                  entry.value.fileName == pathBasename ||
                  fileName == null) {
                fileName = entry.value.fileName;
                actualFileNumber = entry.key.$2;
                if (foundMsgID == null) {
                  foundMsgID = entry.value.msgID;
                }
                // If we found a match by filename, break; otherwise continue to find the best match
                if (entry.value.fileName == extractedFileName ||
                    entry.value.fileName == pathBasename) {
                  break;
                }
              }
            }
          }
        }

        if (fileName == null || fileName.isEmpty) {
          _logger?.log(
              '[FfiChatService] _handleFileDone: fileName is null/empty, extracting from path');
          // Extract original filename from path if it has ID prefix
          final pathBasename = p.basename(path);
          if (pathBasename.contains('_') && pathBasename.length > 64) {
            final parts = pathBasename.split('_');
            if (parts.length >= 4) {
              fileName = parts.sublist(3).join('_');
            } else {
              fileName = pathBasename;
            }
          } else {
            fileName = pathBasename;
          }
          _logger?.log(
              '[FfiChatService] _handleFileDone: Extracted fileName: $fileName');
        }

        _logger?.log(
            '[FfiChatService] _handleFileDone: After lookup - fileNumber=$actualFileNumber, fileName=$fileName, msgID=$foundMsgID');

        // Detect file kind for mediaKind field
        final kind = _detectKind(fileName);
        _logger?.log(
            '[FfiChatService] _handleFileDone: Detected file kind: $kind');

        // Move file to appropriate directory based on type
        // Images: move to avatars directory
        // Other files: move to Downloads directory (respects settings page configuration)
        Future<String> finalPathFuture;
        if (kind == 'image') {
          _logger?.log(
              '[FfiChatService] _handleFileDone: Moving image to avatars directory');
          final imageFileNumber = actualFileNumber;
          final imageMsgID = foundMsgID;
          finalPathFuture = _getAvatarsDir().then((avatarsDirPath) async {
            final actualFileName = fileName ?? p.basename(path);
            final ext = p.extension(actualFileName);
            final baseName = p.basenameWithoutExtension(actualFileName);
            final stamp = DateTime.now().millisecondsSinceEpoch;
            final destName = '${baseName}_$stamp$ext';
            // Verify source file exists before moving
            final sourceFile = File(path);
            if (!await sourceFile.exists()) {
              // Source file already moved/deleted, check if destPath exists
              final destFile = File(p.join(avatarsDirPath, destName));
              if (await destFile.exists()) {
                return destFile.path; // File already moved
              }
              // File doesn't exist, return original path
              return path;
            }
            try {
              // Checklist M5: rename when possible (no second copy on a
              // nearly full disk), staged copy otherwise, collision-safe.
              return await finalizeReceivedFile(
                source: path,
                destDir: avatarsDirPath,
                fileName: destName,
                uniqueTag: '${imageMsgID ?? stamp}',
                moveSource: _isTransientSourcePath(path),
              );
            } catch (e, st) {
              _logger?.logError(
                  '[FfiChatService] _handleFileDone: finalizing received image failed',
                  e.runtimeType,
                  st);
              _onFinalizeFailed(uid, imageFileNumber, imageMsgID, path, e);
              return '';
            }
          });
        } else {
          // Non-image files: move to Downloads directory (respects settings page configuration)
          _logger?.log(
              '[FfiChatService] _handleFileDone: Moving file to Downloads directory');
          // Capture variables needed for progress update
          final capturedFileNumber = actualFileNumber;
          final capturedUid = uid;
          final capturedFoundMsgID = foundMsgID;
          finalPathFuture =
              _moveFileToDownloads(path, fileName ?? p.basename(path))
                  .then((movedPath) async {
            // P1-4: a null return from _moveFileToDownloads now means the
            // copy failed. Surface that as a failed transfer and stop the
            // history-write chain by returning an empty string sentinel.
            if (movedPath == null) {
              _logger?.log(
                  '[FfiChatService] _handleFileDone: file move to Downloads failed — marking transfer failed');
              _markFileTransferFailed(uid, actualFileNumber, foundMsgID);
              return '';
            }
            if (movedPath != path) {
              // File was successfully moved - update progress tracking with new path
              // This ensures subsequent progress updates use the correct path
              if (capturedFileNumber != null) {
                final normalizedUid = capturedUid.length > 64
                    ? _normalizeFriendId(capturedUid)
                    : capturedUid;
                int? totalSize;
                if (_fileReceiveProgress
                    .containsKey((normalizedUid, capturedFileNumber))) {
                  final progress = _fileReceiveProgress[(
                    normalizedUid,
                    capturedFileNumber
                  )]!;
                  totalSize = progress.total;
                  _fileReceiveProgress[(normalizedUid, capturedFileNumber)] = (
                    received: progress.received,
                    total: progress.total,
                    msgID: progress.msgID,
                    fileName: progress.fileName,
                    tempPath: progress.tempPath,
                    actualPath: movedPath, // Update to final moved path
                  );
                  _logger?.log(
                      '[FfiChatService] _handleFileDone: Updated progress tracking after move');
                } else if (_fileReceiveProgress
                    .containsKey((capturedUid, capturedFileNumber))) {
                  final progress =
                      _fileReceiveProgress[(capturedUid, capturedFileNumber)]!;
                  totalSize = progress.total;
                  _fileReceiveProgress[(capturedUid, capturedFileNumber)] = (
                    received: progress.received,
                    total: progress.total,
                    msgID: progress.msgID,
                    fileName: progress.fileName,
                    tempPath: progress.tempPath,
                    actualPath: movedPath, // Update to final moved path
                  );
                  _logger?.log(
                      '[FfiChatService] _handleFileDone: Updated progress tracking after move');
                }
                // Send a progress update with the new path to notify UI
                // This ensures UI knows the file has been moved and can update localUrl
                if (totalSize != null) {
                  _progressCtrl.add((
                    instanceId: instanceId,
                    peerId: capturedUid,
                    path: movedPath,
                    received: totalSize,
                    total: totalSize,
                    isSend: false,
                    msgID: capturedFoundMsgID
                  ));
                  _logger?.log(
                      '[FfiChatService] _handleFileDone: Sent progress update with moved path to notify UI');
                }
              }
              return movedPath;
            } else {
              return path;
            }
          }).catchError((Object e) {
            // P1-4: same rationale as the null branch above — bail out and
            // mark the transfer failed instead of pretending the source
            // path is a final destination.
            _logger?.logError(
                '[FfiChatService] _handleFileDone: Error moving file to Downloads',
                e.runtimeType,
                StackTrace.current);
            _onFinalizeFailed(uid, actualFileNumber, foundMsgID, path, e);
            return '';
          });
        }

        // Update message with final path
        final markerFileNumber = actualFileNumber;
        final markerMsgID = foundMsgID;
        unawaited(finalPathFuture.then((finalPath) async {
          _logger?.log(
              '[FfiChatService] _handleFileDone: Processing final file pathLength=${finalPath.length}');
          if (finalPath.isNotEmpty) {
            // Checklist M5: the completed file has been finalized (moved out
            // of file_recv, or deliberately kept there): it is no longer an
            // unfinished receive, so the native marker goes now — a leftover
            // marker would make the next session delete a file history may
            // reference.
            await _releaseReceiveMarker(
                path, uid, markerFileNumber, markerMsgID);
          }
          // P1-4: empty string is the sentinel _moveFileToDownloads uses to
          // signal that we already marked the transfer failed. Don't go on
          // to write history with an empty path.
          if (finalPath.isEmpty) {
            _logger?.log(
                '[FfiChatService] _handleFileDone: finalPath is empty (transfer failed earlier), aborting history update');
            // R-4: release the dedupe slot on this failure path — without
            // this, the same processingKey is stuck in the set forever and
            // a legitimate retry of the same (uid,path) gets dropped as a
            // duplicate.
            _processingFileDone.remove(processingKey);
            return;
          }
          // Verify file exists before updating message
          final file = File(finalPath);
          final exists = await file.exists();
          _logger
              ?.log('[FfiChatService] _handleFileDone: File exists: $exists');

          // Find existing message (use normalized ID for consistency)
          // CRITICAL: Try to find message even if file doesn't exist, to handle cases where
          // file was already processed by progress_recv but file_done event arrives later
          String? existingMsgID = foundMsgID;
          if (existingMsgID == null && actualFileNumber != null) {
            // Try normalized ID first
            if (_fileReceiveProgress
                .containsKey((normalizedUid, actualFileNumber))) {
              existingMsgID =
                  _fileReceiveProgress[(normalizedUid, actualFileNumber)]!
                      .msgID;
            } else if (_fileReceiveProgress
                .containsKey((uid, actualFileNumber))) {
              existingMsgID =
                  _fileReceiveProgress[(uid, actualFileNumber)]!.msgID;
            }
          }

          if (existingMsgID == null) {
            // Try to find by matching any entry for this uid
            for (final entry in _fileReceiveProgress.entries) {
              if (entry.key.$1 == normalizedUid || entry.key.$1 == uid) {
                existingMsgID = entry.value.msgID;
                actualFileNumber = entry.key.$2;
                break;
              }
            }
          }

          // CRITICAL: If existingMsgID is still null, try to find pending message in history
          // This handles cases where file_request event was missed but file_done event arrived
          // CRITICAL: Only try to find pending messages if _fileReceiveProgress is empty
          // If _fileReceiveProgress is not empty, we should have found the msgID already
          // If _fileReceiveProgress is empty, we should NOT match completed messages by fileNumber
          // because fileNumber may have been reused by a new file transfer
          if (existingMsgID == null) {
            var history = _historyById[normalizedUid];
            if (history == null && uid != normalizedUid) {
              history = _historyById[uid];
            }
            if (history != null) {
              // Extract original filename and fileNumber from path
              // Path format: .../file_recv/{uid}_{fileKind}_{fileNumber}_{fileName}
              final pathBasename = p.basename(path);
              String? extractedFileName;
              String? extractedFileNumber;
              if (pathBasename.contains('_') && pathBasename.length > 64) {
                final pathParts = pathBasename.split('_');
                if (pathParts.length >= 4) {
                  extractedFileNumber =
                      pathParts[2]; // fileNumber is the 3rd part (index 2)
                  extractedFileName = pathParts.sublist(3).join('_');
                }
              } else {
                extractedFileName = pathBasename;
              }

              // Search for message with matching filename
              // CRITICAL: When _fileReceiveProgress is empty, only match PENDING messages
              // Do NOT match completed messages by fileNumber because fileNumber may have been reused
              // This prevents false matches when fileNumber is reused (e.g., build.sh and toxid_qrcode.png both use fileNumber=65536)
              String? pendingMsgID;
              String? pendingMsgIDByFileNumber;
              String? completedMsgID;
              // Do NOT use completedMsgIDByFileNumber when _fileReceiveProgress is empty
              // because fileNumber may have been reused
              DateTime? mostRecentCompletedTimestamp;
              final now = DateTime.now();
              // Only match completed messages within the last 5 minutes to avoid matching old files
              final timeWindow = Duration(minutes: 5);
              // Track which messages we've already seen to avoid duplicate matching
              final Set<String> seenMsgIDs = {};
              final bool shouldMatchCompletedByFileNumber =
                  _fileReceiveProgress.isNotEmpty;
              for (final msg in history) {
                // Skip if message has no msgID or we've already processed this message
                final msgID = msg.msgID;
                if (msgID == null || seenMsgIDs.contains(msgID)) continue;
                seenMsgIDs.add(msgID);

                final extractedFileNameNonNull = extractedFileName ?? '';
                bool fileNameMatches = msg.fileName == extractedFileName ||
                    msg.fileName == fileName ||
                    (msg.filePath != null &&
                        extractedFileNameNonNull.isNotEmpty &&
                        msg.filePath!.contains(extractedFileNameNonNull));

                // Check if fileNumber matches (more precise matching)
                // CRITICAL: When fileNumber is reused, we must also check filename to avoid false matches
                bool fileNumberMatches = false;
                if (extractedFileNumber != null &&
                    actualFileNumber != null &&
                    msg.filePath != null) {
                  // Check if filePath contains the fileNumber
                  final fileNumberStr = actualFileNumber.toString();
                  final pathContainsFileNumber =
                      msg.filePath!.contains('_${fileNumberStr}_') ||
                          msg.filePath!
                              .endsWith('_${fileNumberStr}_$extractedFileName');
                  // CRITICAL: Also verify filename matches to prevent false matches when fileNumber is reused
                  // This ensures we match the correct file even when multiple files use the same fileNumber
                  final fileNameAlsoMatches = extractedFileName != null &&
                      extractedFileName.isNotEmpty &&
                      (msg.fileName == extractedFileName ||
                          (msg.filePath != null &&
                              msg.filePath!.contains(extractedFileName)));
                  fileNumberMatches =
                      pathContainsFileNumber && fileNameAlsoMatches;
                }

                if (fileNameMatches || fileNumberMatches) {
                  // CRITICAL: fileNumber match is most precise - prioritize it regardless of pending/completed status
                  // BUT: Only match completed messages by fileNumber if _fileReceiveProgress is not empty
                  // This prevents false matches when fileNumber is reused
                  if (fileNumberMatches) {
                    if (msg.isPending == true &&
                        pendingMsgIDByFileNumber == null) {
                      pendingMsgIDByFileNumber = msgID;
                      _logger?.log(
                          '[FfiChatService] _handleFileDone: Found pending message by fileNumber match: msgID=$pendingMsgIDByFileNumber, fileNumber=$actualFileNumber');
                    } else if (msg.isPending == false &&
                        shouldMatchCompletedByFileNumber) {
                      // Only match completed messages by fileNumber if _fileReceiveProgress is not empty
                      // This ensures fileNumber hasn't been reused
                      final timeDiff = now.difference(msg.timestamp);
                      if (timeDiff <= timeWindow) {
                        // FileNumber match for completed message - most precise, use it immediately
                        // But only if _fileReceiveProgress is not empty (fileNumber hasn't been reused)
                        _logger?.log(
                            '[FfiChatService] _handleFileDone: Skipping completed message by fileNumber match because _fileReceiveProgress is empty (fileNumber may have been reused): msgID=$msgID, fileNumber=$actualFileNumber');
                      }
                    }
                  } else if (fileNameMatches) {
                    // Only process filename matches if fileNumber didn't match (to avoid duplicate processing)
                    if (msg.isPending == true && pendingMsgID == null) {
                      pendingMsgID = msgID;
                      _logger?.log(
                          '[FfiChatService] _handleFileDone: Found pending message by filename match: msgID=$pendingMsgID, fileName=$extractedFileName');
                    } else if (msg.isPending == false) {
                      final timeDiff = now.difference(msg.timestamp);
                      if (timeDiff <= timeWindow) {
                        if (mostRecentCompletedTimestamp == null ||
                            msg.timestamp
                                .isAfter(mostRecentCompletedTimestamp)) {
                          completedMsgID = msgID;
                          mostRecentCompletedTimestamp = msg.timestamp;
                          _logger?.log(
                              '[FfiChatService] _handleFileDone: Found completed message by filename match: msgID=$completedMsgID, fileName=$extractedFileName');
                        }
                      }
                    }
                  }
                }
              }
              // Use fileNumber match first (most precise), then pending by filename, then completed
              // CRITICAL: Only use fileNumber match for pending messages when _fileReceiveProgress is empty
              // This prevents matching wrong messages when the same fileNumber is reused
              if (pendingMsgIDByFileNumber != null) {
                existingMsgID = pendingMsgIDByFileNumber;
                _logger?.log(
                    '[FfiChatService] _handleFileDone: Using pending message (fileNumber match, most precise): msgID=$existingMsgID');
              } else if (pendingMsgID != null) {
                existingMsgID = pendingMsgID;
                _logger?.log(
                    '[FfiChatService] _handleFileDone: Using pending message (filename match): msgID=$existingMsgID');
              } else if (completedMsgID != null) {
                // KNOWN-ACCEPTED last-resort heuristic (codex #24, assessed
                // 2026-05-30 — intentionally NOT tightened). Reached ONLY after
                // the precise resolutions above miss: exact fileNumber-handle
                // and filename+pending matches. Unlike the offline-drain
                // matchers, `file_done` carries no original-send timestamp, so
                // the #23 exact-ms/msgID discriminator can't apply here — the
                // time window is the only available tiebreak. Narrow failure
                // mode (two same-name files completing in-window with BOTH
                // precise matches missing); the log line below is the agreed
                // instrumentation. Do NOT swap in exact-ms: no exact id exists
                // in this receive path.
                existingMsgID = completedMsgID;
                _logger?.log(
                    '[FfiChatService] _handleFileDone: No pending message found, using most recent completed message within time window: msgID=$existingMsgID, timestamp=$mostRecentCompletedTimestamp');
              } else {
                _logger?.log(
                    '[FfiChatService] _handleFileDone: No matching message found (pending or recent completed) for fileName=$extractedFileName, fileNumber=$actualFileNumber');
              }
            }
          }

          if (exists) {
            // Verify source file still exists before processing
            final sourceFile = File(path);
            final sourceExists = await sourceFile.exists();
            if (!sourceExists) {
              // Source file already moved/deleted, but finalPath exists - continue processing
              // This happens when progress_recv triggers _handleFileDone and file is moved,
              // then file_done event arrives later with the original path
              _logger?.log(
                  '[FfiChatService] _handleFileDone: Source file already moved/deleted, but final file exists');
              // Continue processing with finalPath - don't return early
            } else {
              await file.length();
            }

            if (existingMsgID != null) {
              _logger?.log(
                  '[FfiChatService] _handleFileDone: Found existing message, msgID=$existingMsgID');
              // Use normalized ID for consistency. Persistence normalizes
              // internally; the legacy-uid fallback is preserved for callers
              // that may still query by raw id during the same tick.
              var history =
                  _messageHistoryPersistence.getCachedList(normalizedUid);
              if (history == null && uid != normalizedUid) {
                history = _messageHistoryPersistence.getCachedList(uid);
                // Migrate to normalized ID if found with original ID
                if (history != null && history.isNotEmpty) {
                  _messageHistoryPersistence.setCachedHistory(
                      normalizedUid, history);
                  _messageHistoryPersistence.removeCachedHistory(uid);
                  // Re-fetch the now-canonical list so mutations land in the
                  // persistence-owned instance (setCachedHistory copies).
                  history =
                      _messageHistoryPersistence.getCachedList(normalizedUid);
                }
              }
              _logger?.log(
                  '[FfiChatService] _handleFileDone: Checking history for msgID=$existingMsgID, history size=${history?.length ?? 0}, normalizedUid=$normalizedUid, uid=$uid');
              if (history != null) {
                final index =
                    history.indexWhere((m) => m.msgID == existingMsgID);
                _logger?.log(
                    '[FfiChatService] _handleFileDone: Message search result: index=$index (>=0 means found)');
                if (index >= 0) {
                  _logger?.log(
                      '[FfiChatService] _handleFileDone: Found message at index $index in history');
                  final oldMsg = history[index];
                  String? originalFileName = oldMsg.fileName;
                  // Try both normalized and original ID for file progress
                  if (actualFileNumber != null) {
                    if (_fileReceiveProgress
                        .containsKey((normalizedUid, actualFileNumber))) {
                      originalFileName = _fileReceiveProgress[(
                        normalizedUid,
                        actualFileNumber
                      )]!
                          .fileName;
                    } else if (_fileReceiveProgress
                        .containsKey((uid, actualFileNumber))) {
                      originalFileName =
                          _fileReceiveProgress[(uid, actualFileNumber)]!
                              .fileName;
                    }
                  }
                  final updatedMsg = oldMsg.copyWith(
                    filePath:
                        finalPath, // Use final path (Downloads or avatars)
                    fileName: originalFileName,
                    isPending: false,
                  );
                  // CRITICAL: Check if message was already updated to avoid duplicate messages in UI
                  // If message is already completed (isPending=false) and has a non-temp filePath,
                  // it means it was already processed by progress_recv, so we should skip emitting to stream
                  final wasAlreadyCompleted = !oldMsg.isPending &&
                      oldMsg.filePath != null &&
                      !oldMsg.filePath!.contains('/receiving_');

                  history[index] = updatedMsg;
                  _lastByPeer[normalizedUid] = updatedMsg;
                  _logger?.log(
                      '[FfiChatService] _handleFileDone: Updated message in history, wasAlreadyCompleted=$wasAlreadyCompleted');
                  if (actualFileNumber != null && existingMsgID != null) {
                    // CRITICAL: Check if other files are using the same fileNumber before cleaning up
                    // This prevents fileNumber reuse from causing state confusion
                    final otherFiles = _fileReceiveProgress.entries
                        .where((e) =>
                            e.key.$2 == actualFileNumber &&
                            (e.key.$1 == normalizedUid || e.key.$1 == uid))
                        .where((e) => e.value.msgID != existingMsgID)
                        .toList();

                    if (otherFiles.isNotEmpty) {
                      _logger?.logWarning(
                          '[FfiChatService] _handleFileDone: WARNING - Other files using same fileNumber=$actualFileNumber: ${otherFiles.map((e) => e.value.msgID).join(", ")}');
                      // Only remove entries for this specific msgID, not all entries with this fileNumber
                      _fileReceiveProgress.removeWhere((key, value) =>
                          key.$2 == actualFileNumber &&
                          (key.$1 == normalizedUid || key.$1 == uid) &&
                          value.msgID == existingMsgID);
                      _pendingFileTransfers.removeWhere((key, value) =>
                          key.$2 == actualFileNumber &&
                          (key.$1 == normalizedUid || key.$1 == uid) &&
                          value == existingMsgID);
                      // Only remove _fileNumberToMsgID mapping for this specific msgID
                      _fileNumberToMsgID.removeWhere((key, value) =>
                          key.$2 == actualFileNumber &&
                          (key.$1 == normalizedUid || key.$1 == uid) &&
                          value == existingMsgID);
                    } else {
                      // No other files using this fileNumber, safe to remove all entries
                      _fileReceiveProgress
                          .remove((normalizedUid, actualFileNumber));
                      _fileReceiveProgress.remove((uid, actualFileNumber));
                      _pendingFileTransfers
                          .remove((normalizedUid, actualFileNumber));
                      _pendingFileTransfers.remove((uid, actualFileNumber));
                      _fileNumberToMsgID
                          .remove((normalizedUid, actualFileNumber));
                      _fileNumberToMsgID.remove((uid, actualFileNumber));
                    }
                    _removeFileTransferByMsgID(existingMsgID);
                    _progressKeyCache.removeWhere((_, v) =>
                        v.$2 == actualFileNumber &&
                        (v.$1 == normalizedUid || v.$1 == uid));
                    _logger?.log(
                        '[FfiChatService] _handleFileDone: Cleaned up file transfer tracking for fileNumber=$actualFileNumber, msgID=$existingMsgID');
                  }
                  // CRITICAL: Always emit updated message to stream when isPending changes from true to false
                  // This ensures UI is notified when file transfer completes, even if file was already moved
                  // Check if isPending status changed (from true to false) - this is the key indicator
                  final isPendingStatusChanged =
                      oldMsg.isPending && !updatedMsg.isPending;
                  if (!wasAlreadyCompleted || isPendingStatusChanged) {
                    _messages.add(updatedMsg);
                    _logger?.log(
                        '[FfiChatService] _handleFileDone: Emitted updated message to stream (wasAlreadyCompleted=$wasAlreadyCompleted, isPendingStatusChanged=$isPendingStatusChanged)');
                  } else {
                    _logger?.log(
                        '[FfiChatService] _handleFileDone: Message was already completed, skipping stream emission to avoid duplicate');
                  }
                  unawaited(
                      _sendReceipt(normalizedUid, existingMsgID, 'received'));
                  // Save updated history
                  unawaited(_saveHistory(normalizedUid));
                  // Remove from processing set after successful completion
                  _processingFileDone.remove(processingKey);
                  _logger?.log(
                      '[FfiChatService] _handleFileDone: ✅ Message updated successfully, msgID=$existingMsgID');
                } else {
                  _logger?.log(
                      '[FfiChatService] _handleFileDone: ⚠️ Message not found in history, msgID=$existingMsgID, history size=${history.length}, history msgIDs=${history.map((m) => m.msgID).take(5).join(", ")}...');
                  // Message not found, remove from processing set
                  _processingFileDone.remove(processingKey);
                }
              }
            } else {
              // Try to find any pending file message for this uid and update it
              // Use normalized ID for consistency
              var history = _historyById[normalizedUid];
              if (history == null && uid != normalizedUid) {
                history = _historyById[uid];
              }
              if (history != null) {
                // Find the most recent pending file message
                for (int i = history.length - 1; i >= 0; i--) {
                  final msg = history[i];
                  // CRITICAL: Only update messages that are still pending to avoid duplicates
                  // If message is already completed, it means it was processed by progress_recv,
                  // so we should skip it to avoid creating duplicate messages
                  if (msg.isPending == true &&
                      msg.filePath != null &&
                      msg.filePath!.contains('/receiving_')) {
                    // Update this message
                    final updatedMsg = msg.copyWith(
                      filePath: finalPath,
                      fileName: fileName ?? msg.fileName,
                      isPending: false,
                    );
                    history[i] = updatedMsg;
                    // Use normalized ID for consistency
                    _lastByPeer[normalizedUid] = updatedMsg;
                    _messages.add(updatedMsg);
                    _logger?.log(
                        '[FfiChatService] _handleFileDone: Updated pending message, msgID=${msg.msgID}');
                    if (msg.msgID != null) {
                      unawaited(
                          _sendReceipt(normalizedUid, msg.msgID!, 'received'));
                    }
                    // Save updated history
                    unawaited(_saveHistory(normalizedUid));
                    // Remove from processing set after successful completion
                    _processingFileDone.remove(processingKey);
                    break;
                  }
                }
              }
              // If no pending message found, remove from processing set
              if (_processingFileDone.contains(processingKey)) {
                _processingFileDone.remove(processingKey);
              }
            }
          } else {
            // File doesn't exist, but we should still try to find and update the message
            // This handles cases where file was already processed by progress_recv but file_done event arrives later
            _logger?.log(
                '[FfiChatService] _handleFileDone: Final file does not exist, but attempting to find and update message');
            if (existingMsgID != null) {
              _logger?.log(
                  '[FfiChatService] _handleFileDone: Found existing message (file doesn\'t exist), msgID=$existingMsgID');
              // Use normalized ID for consistency (see migration comment above).
              var history =
                  _messageHistoryPersistence.getCachedList(normalizedUid);
              if (history == null && uid != normalizedUid) {
                history = _messageHistoryPersistence.getCachedList(uid);
                if (history != null && history.isNotEmpty) {
                  _messageHistoryPersistence.setCachedHistory(
                      normalizedUid, history);
                  _messageHistoryPersistence.removeCachedHistory(uid);
                  history =
                      _messageHistoryPersistence.getCachedList(normalizedUid);
                }
              }
              _logger?.log(
                  '[FfiChatService] _handleFileDone: Checking history for msgID=$existingMsgID, history size=${history?.length ?? 0}, normalizedUid=$normalizedUid, uid=$uid');
              if (history != null) {
                final index =
                    history.indexWhere((m) => m.msgID == existingMsgID);
                _logger?.log(
                    '[FfiChatService] _handleFileDone: Message search result: index=$index (>=0 means found)');
                if (index >= 0) {
                  _logger?.log(
                      '[FfiChatService] _handleFileDone: Found message at index $index in history (file doesn\'t exist)');
                  final oldMsg = history[index];
                  // If message is already completed (isPending=false), just ensure it's marked as complete
                  // Use the existing filePath if available, otherwise use finalPath even though file doesn't exist
                  String? messageFilePath = oldMsg.filePath;
                  if (messageFilePath == null ||
                      messageFilePath.contains('/receiving_')) {
                    // Message still has temp path, try to use finalPath even though file doesn't exist
                    // This ensures the message is marked as complete
                    messageFilePath = finalPath;
                  }
                  String? originalFileName = oldMsg.fileName;
                  // Try both normalized and original ID for file progress
                  if (actualFileNumber != null) {
                    if (_fileReceiveProgress
                        .containsKey((normalizedUid, actualFileNumber))) {
                      originalFileName = _fileReceiveProgress[(
                        normalizedUid,
                        actualFileNumber
                      )]!
                          .fileName;
                    } else if (_fileReceiveProgress
                        .containsKey((uid, actualFileNumber))) {
                      originalFileName =
                          _fileReceiveProgress[(uid, actualFileNumber)]!
                              .fileName;
                    }
                  }
                  // CRITICAL: Check if message was already updated to avoid duplicate messages in UI
                  // If message is already completed (isPending=false) and has a non-temp filePath,
                  // it means it was already processed by progress_recv, so we should skip emitting to stream
                  final wasAlreadyCompleted = !oldMsg.isPending &&
                      oldMsg.filePath != null &&
                      !oldMsg.filePath!.contains('/receiving_');

                  final updatedMsg = oldMsg.copyWith(
                    filePath:
                        messageFilePath, // Use existing filePath or finalPath
                    fileName: originalFileName ?? oldMsg.fileName,
                    isPending:
                        false, // Mark as complete even if file doesn't exist
                  );
                  history[index] = updatedMsg;
                  _lastByPeer[normalizedUid] = updatedMsg;
                  _logger?.log(
                      '[FfiChatService] _handleFileDone: Updated message in history (file does not exist), isPending=false, wasAlreadyCompleted=$wasAlreadyCompleted');
                  if (actualFileNumber != null && existingMsgID != null) {
                    // Clean up file transfer tracking
                    final otherFiles = _fileReceiveProgress.entries
                        .where((e) =>
                            e.key.$2 == actualFileNumber &&
                            (e.key.$1 == normalizedUid || e.key.$1 == uid))
                        .where((e) => e.value.msgID != existingMsgID)
                        .toList();

                    if (otherFiles.isNotEmpty) {
                      _logger?.logWarning(
                          '[FfiChatService] _handleFileDone: WARNING - Other files using same fileNumber=$actualFileNumber: ${otherFiles.map((e) => e.value.msgID).join(", ")}');
                      // Only remove entries for this specific msgID
                      _fileReceiveProgress.removeWhere((key, value) =>
                          key.$2 == actualFileNumber &&
                          (key.$1 == normalizedUid || key.$1 == uid) &&
                          value.msgID == existingMsgID);
                      _pendingFileTransfers.removeWhere((key, value) =>
                          key.$2 == actualFileNumber &&
                          (key.$1 == normalizedUid || key.$1 == uid) &&
                          value == existingMsgID);
                      _fileNumberToMsgID.removeWhere((key, value) =>
                          key.$2 == actualFileNumber &&
                          (key.$1 == normalizedUid || key.$1 == uid) &&
                          value == existingMsgID);
                    } else {
                      // No other files using this fileNumber, safe to remove all entries
                      _fileReceiveProgress
                          .remove((normalizedUid, actualFileNumber));
                      _fileReceiveProgress.remove((uid, actualFileNumber));
                      _pendingFileTransfers
                          .remove((normalizedUid, actualFileNumber));
                      _pendingFileTransfers.remove((uid, actualFileNumber));
                      _fileNumberToMsgID
                          .remove((normalizedUid, actualFileNumber));
                      _fileNumberToMsgID.remove((uid, actualFileNumber));
                    }
                    _removeFileTransferByMsgID(existingMsgID);
                    _progressKeyCache.removeWhere((_, v) =>
                        v.$2 == actualFileNumber &&
                        (v.$1 == normalizedUid || v.$1 == uid));
                    _logger?.log(
                        '[FfiChatService] _handleFileDone: Cleaned up file transfer tracking for fileNumber=$actualFileNumber, msgID=$existingMsgID');
                  }
                  // CRITICAL: Only emit updated message to stream if it wasn't already completed
                  // This prevents duplicate messages in UI when progress_recv and file_done both trigger _handleFileDone
                  if (!wasAlreadyCompleted) {
                    _messages.add(updatedMsg);
                    _logger?.log(
                        '[FfiChatService] _handleFileDone: Emitted updated message to stream (file doesn\'t exist)');
                  } else {
                    _logger?.log(
                        '[FfiChatService] _handleFileDone: Message was already completed (file doesn\'t exist), skipping stream emission to avoid duplicate');
                  }
                  unawaited(
                      _sendReceipt(normalizedUid, existingMsgID, 'received'));
                  // Save updated history
                  unawaited(_saveHistory(normalizedUid));
                  // Remove from processing set after successful completion
                  _processingFileDone.remove(processingKey);
                  _logger?.log(
                      '[FfiChatService] _handleFileDone: ✅ Message updated successfully (file doesn\'t exist), msgID=$existingMsgID');
                } else {
                  _logger?.log(
                      '[FfiChatService] _handleFileDone: ⚠️ Message not found in history (file doesn\'t exist), msgID=$existingMsgID, history size=${history.length}');
                  // Message not found, remove from processing set
                  _processingFileDone.remove(processingKey);
                }
              } else {
                _logger?.log(
                    '[FfiChatService] _handleFileDone: ⚠️ History not found (file doesn\'t exist), normalizedUid=$normalizedUid, uid=$uid');
                // History not found, remove from processing set
                _processingFileDone.remove(processingKey);
              }
            } else {
              _logger?.log(
                  '[FfiChatService] _handleFileDone: ⚠️ No message found and file doesn\'t exist, fileNumber=$actualFileNumber, fileName=$fileName');
              // No message found and file doesn't exist, remove from processing set
              _processingFileDone.remove(processingKey);
            }
          }
        }).catchError((e, stackTrace) {
          // Remove from processing set on error
          _logger?.logError(
              '[FfiChatService] _handleFileDone: ERROR in finalPathFuture.then',
              e,
              stackTrace);
          _processingFileDone.remove(processingKey);
        }));
      } else {
        _logger?.log(
            '[FfiChatService] _handleFileDone: Unknown file kind ($fileKind), verifying file exists');
        // Unknown file kind: just verify and update message
        final file = File(path);
        file.exists().then((exists) {
          _logger?.log(
              '[FfiChatService] _handleFileDone: File exists check: $exists');
          if (exists) {
            file.length().then((fileSize) {
              _logger?.log(
                  '[FfiChatService] _handleFileDone: File size: $fileSize bytes');
              String? existingMsgID;
              int? fileNumber;
              for (final entry in _fileReceiveProgress.entries) {
                if (entry.key.$1 == uid && entry.value.total == fileSize) {
                  existingMsgID = entry.value.msgID;
                  fileNumber = entry.key.$2;
                  break;
                }
              }
              if (existingMsgID != null) {
                final history = _historyById[uid];
                if (history != null) {
                  final index =
                      history.indexWhere((m) => m.msgID == existingMsgID);
                  if (index >= 0) {
                    final oldMsg = history[index];
                    String? originalFileName = oldMsg.fileName;
                    if (fileNumber != null &&
                        _fileReceiveProgress.containsKey((uid, fileNumber))) {
                      originalFileName =
                          _fileReceiveProgress[(uid, fileNumber)]!.fileName;
                    }
                    final updatedMsg = oldMsg.copyWith(
                      filePath: path,
                      fileName: originalFileName,
                      isPending: false,
                    );
                    history[index] = updatedMsg;
                    _lastByPeer[uid] = updatedMsg;
                    if (fileNumber != null) {
                      _fileReceiveProgress.remove((uid, fileNumber));
                      _pendingFileTransfers.remove((uid, fileNumber));
                      _removeFileTransferByMsgID(existingMsgID);
                    }
                    _messages.add(updatedMsg);
                    unawaited(_sendReceipt(uid, existingMsgID, 'received'));
                    // Remove from processing set after successful completion
                    _processingFileDone.remove(processingKey);
                  } else {
                    // Message not found, remove from processing set
                    _processingFileDone.remove(processingKey);
                  }
                } else {
                  // History not found, remove from processing set
                  _processingFileDone.remove(processingKey);
                }
              } else {
                // File size doesn't match, remove from processing set
                _processingFileDone.remove(processingKey);
              }
            }).catchError((e, stackTrace) {
              _logger?.logError(
                  '[FfiChatService] _handleFileDone: ERROR in file.exists().then',
                  e,
                  stackTrace);
              // Remove from processing set on error
              _processingFileDone.remove(processingKey);
            });
          } else {
            _logger
                ?.log('[FfiChatService] _handleFileDone: File does not exist');
            // File doesn't exist, remove from processing set
            _processingFileDone.remove(processingKey);
          }
        }).catchError((e) {
          // Remove from processing set on error
          _processingFileDone.remove(processingKey);
        });
      }
    } catch (e, stackTrace) {
      _logger?.log(
          '[FfiChatService] ========== _handleFileDone EXCEPTION ==========');
      _logger?.logError(
          '[FfiChatService] ERROR: Exception in _handleFileDone type=${e.runtimeType}',
          e.runtimeType,
          stackTrace);
      _logger?.log(
          '[FfiChatService] Exception details - fileKind=$fileKind, fileNumber=$fileNumber, pathLength=${path.length}');
      _processingFileDone.remove(processingKey);
      _logger?.log(
          '[FfiChatService] ========== _handleFileDone EXCEPTION END ==========');
    } finally {
      _logger
          ?.log('[FfiChatService] ========== _handleFileDone END ==========');
    }
  }

  /// Sends C2C text with optional JSON metadata. If the peer is offline, the
  /// text and metadata share one durable queue entry and are replayed together.
  Future<void> sendText(String peerId, String text,
      {String? cloudCustomData}) async {
    await sendTextWithResult(
      peerId,
      text,
      cloudCustomData: cloudCustomData,
    );
  }

  /// A clientMessageID usable as the PERSISTENT msgID. The mobile UIKit
  /// composer creates optimistic messages with placeholder ids
  /// (`created_temp_id-N`); persisting one as row identity leaves history /
  /// search / list-row keys permanently on the placeholder while every
  /// real-id consumer misses it (live on Android: search-history rows are
  /// keyed by real ids, so the seeded row was unfindable). The UIKit layer
  /// already matches its optimistic bubble to the real-id row by content, so
  /// nothing needs the temp id persisted.
  static bool _usableClientMessageID(String? id) =>
      id != null && id.isNotEmpty && !id.startsWith('created_temp_id-');

  Future<ChatMessage> sendTextWithResult(String peerId, String text,
      {String? cloudCustomData, String? clientMessageID}) async {
    final outgoing = parseOutgoingChatText(text);
    _validateOutgoingText(outgoing);
    text = outgoing.text;
    // Consume any armed reply-quote/forward cloudCustomData (the composer reply
    // flow routes through the provider interface, which can't pass it directly).
    cloudCustomData = _consumeArmedCloudCustomData(cloudCustomData);
    _validateOutgoingAnnotation(cloudCustomData);
    // Normalize friend ID to 64 characters (public key length)
    final normalizedPeerId = _normalizeFriendId(peerId);
    if (isSelfPeer(peerId)) {
      // Self conversation: a local row, delivered by definition. The armed
      // read-receipt intent is consumed (and dropped) so it cannot leak onto
      // the next real send.
      _consumeArmedNeedReadReceipt();
      return _appendSelfRow(ChatMessage(
        text: text,
        fromUserId: _selfId,
        isSelf: true,
        timestamp: DateTime.now(),
        groupId: null,
        isPending: false,
        msgID: _usableClientMessageID(clientMessageID)
            ? clientMessageID!
            : '${DateTime.now().millisecondsSinceEpoch}_${_msgIDSequence++}_$_selfId',
        cloudCustomData: cloudCustomData,
        contentKind: outgoing.contentKind,
      ));
    }
    // Check if friend is online
    final friends = await getFriendList();
    final friend = friends.firstWhere((f) => f.userId == normalizedPeerId,
        orElse: () => (
              userId: normalizedPeerId,
              nickName: '',
              status: '',
              online: false
            ));
    final isOnline = friend.online;

    if (!isOnline) {
      // Offline: consume (drop) the armed read-receipt intent so it cannot
      // leak onto an unrelated NEXT send; queued items do not carry it yet.
      _consumeArmedNeedReadReceipt();
      return _queueOfflineText(
        normalizedPeerId,
        text,
        cloudCustomData: cloudCustomData,
        clientMessageID: clientMessageID,
        contentKind: outgoing.contentKind,
      );
    }

    // Friend is online - send immediately (via the _ex export so the NATIVE
    // send id — which the toxcore delivery-ACK path reports — can be
    // aliased onto this row).
    final annotated = _sendAnnotatedTextChecked(
      normalizedPeerId, text, outgoing.contentKind, cloudCustomData, group: false,
    );
    final nativeMsgID = annotated != null ? annotated.nativeId : _sendC2cTextByKindCheckedEx(
      normalizedPeerId,
      text,
      outgoing.contentKind,
    );
    // P1-1 (text-send): include the monotonic `_msgIDSequence` like the inbound
    // and file-send paths, so two C2C texts sent in the same millisecond don't
    // produce an identical `${ms}_$_selfId` msgID — the history-dedup path
    // treats msgID as primary identity and would silently drop the second send.
    // Mirrors the file-send fix below and the inbound format `${ms}_${seq}_x`.
    final msgID = _usableClientMessageID(clientMessageID)
        ? clientMessageID!
        : '${DateTime.now().millisecondsSinceEpoch}_${_msgIDSequence++}_$_selfId';
    final msg = ChatMessage(
      text: text,
      fromUserId: _selfId,
      isSelf: true,
      timestamp: DateTime.now(),
      groupId: null,
      isPending: false,
      msgID: msgID,
      altMsgIds: [if (nativeMsgID != null) nativeMsgID],
      cloudCustomData: cloudCustomData,
      annotationDelivered: annotated?.queued ?? false,
      needReadReceipt: _consumeArmedNeedReadReceipt(),
      contentKind: outgoing.contentKind,
    );
    _lastByPeer[normalizedPeerId] = msg;
    _appendHistory(normalizedPeerId, msg);
    _messages.add(msg);
    _drainUnmatchedDeliveryAcks(normalizedPeerId);
    return msg;
  }

  /// Sends a raw control-signal text (e.g. the `__revoke__:` recall envelope)
  /// over the wire WITHOUT touching local history, the conversation-preview
  /// cache (`_lastByPeer`), or the message stream. Control signals are protocol
  /// plumbing — they must never surface as a chat bubble OR as a conversation's
  /// last-message preview on the sender side. (The receive side already swallows
  /// them in `Tim2ToxSdkPlatform._setupMessageListener`.)
  ///
  /// Using the normal [sendText]/[sendGroupText] here was the root cause of the
  /// recall conv-preview leak: those persist the outbound text and set
  /// `_lastByPeer`, so `__revoke__:{json}` briefly (or, when the peer was
  /// offline, durably as a pending row) became the sidebar preview before the
  /// self-echo reap could undo it.
  ///
  /// Sent immediately and NOT queued (a queued control signal would create a
  /// visible pending bubble). Native send rejection is surfaced to the caller.
  ///
  /// KNOWN LIMITATION (deferred, codex P2): unlike the prior `sendText` path,
  /// there is no offline queue, so a control signal to a genuinely-offline peer
  /// is lost (a recall would not reach a peer that is offline at recall time).
  /// A non-rendering `kind:'control'` offline queue (drain on reconnect without
  /// `_appendHistory`/`_lastByPeer`/`_messages`) would restore eventual
  /// delivery while keeping the preview clean; tracked as a follow-up. (We do
  /// NOT gate on the cached online flag — see the always-send rationale below.)
  Future<void> sendControlSignal(String peerId, String payload,
      {bool isGroup = false}) async {
    if (payload.isEmpty) return;
    _validateTextTransportPayload(payload);
    // ALWAYS attempt the raw send — do NOT gate on the cached online/connected
    // flag. That flag can be a transient false-negative (e.g. a marginal
    // same-host DHT where the peer is reachable but the status lags), and a
    // dropped control signal then silently fails the action (a recall would
    // leave the peer's copy undeleted — observed live as bGone=false). Tox's
    // send is itself best-effort: if the peer really is unreachable the FFI
    // call returns a failure code (FRIEND_NOT_CONNECTED), no crash, no queue.
    if (isGroup) {
      _sendGroupTextNativeChecked(peerId, payload);
      return;
    }
    if (isSelfPeer(peerId)) return; // nobody on the wire to signal
    final normalizedPeerId = _normalizeFriendId(peerId);
    _sendC2cTextNativeChecked(normalizedPeerId, payload);
  }

  // Enqueue a text send for a friend that is offline (or that flipped offline
  // between the pre-check and the FFI call). The UI sees a pending bubble
  // immediately; drain on the next online transition resends and clears it.
  Future<ChatMessage> _queueOfflineText(String normalizedPeerId, String text,
      {String? cloudCustomData,
      String? clientMessageID,
      required ChatMessageContentKind contentKind}) async {
    _validateTextTransportPayload(text);
    if (contentKind == ChatMessageContentKind.action && text.isEmpty) {
      throw _InvalidTextTransportPayload('ACTION payload must not be empty.');
    }
    // INVARIANT (drain depends on this): the queue item's `timestamp` and the
    // pending ChatMessage's `timestamp` MUST be the same instant. `_drainTextItem`
    // identifies this item's pending row by EXACT-ms timestamp equality
    // (item.timestamp == row.timestamp), so both are built from one `now` below.
    // If you ever split these into separate DateTime.now() calls, the drain
    // matcher will silently stop finding the row — keep them identical.
    final now = DateTime.now();
    // Compute the pending row's msgID BEFORE enqueuing so the queue item can
    // carry it (durable identity — the drain matchers prefer it over the
    // exact-ms timestamp fallback).
    final msgID = _usableClientMessageID(clientMessageID)
        ? clientMessageID!
        : '${now.millisecondsSinceEpoch}_${_msgIDSequence++}_$_selfId';
    await _addToOfflineQueue(normalizedPeerId, (
      kind: 'text',
      text: text,
      filePath: null,
      fileName: null,
      timestamp: now,
      msgID: msgID,
      cloudCustomData: cloudCustomData,
      contentKind: contentKind,
      control: null,
    ));
    final msg = ChatMessage(
      text: text,
      fromUserId: _selfId,
      isSelf: true,
      timestamp: now,
      groupId: null,
      isPending: true,
      msgID: msgID,
      // Reply/forward quote (sender-side persistence). Carried even while the
      // peer is offline so the local quote bubble survives reload; copyWith on
      // drain (`_drainTextItem`) preserves it. The offline queue item also
      // carries it now, so the sender-side quote survives a restart before
      // reconnect. The quote is still not sent over Tox; documented S18
      // limitation.
      cloudCustomData: cloudCustomData,
      contentKind: contentKind,
    );
    _lastByPeer[normalizedPeerId] = msg;
    _appendHistory(normalizedPeerId, msg);
    _messages.add(msg);
    return msg;
  }

  // Enqueue a file send for a friend that is offline (or that flipped offline
  // mid-send). Surfaces a pending file bubble; drain replays via sendFile().
  /// Queue an offline file send and surface its pending row; returns that row
  /// so [sendFile] can hand its identity back to the caller.
  Future<ChatMessage> _queueOfflineFile(
      String normalizedPeerId, String filePath, int fileSize) async {
    // INVARIANT (drain depends on this): the queue item and the pending row
    // MUST share this one `now` — `_drainFileItem` / `_failedRowIndex`
    // identify this item's row by EXACT-ms timestamp equality. Don't split.
    final now = DateTime.now();
    final fileName = p.basename(filePath);
    // Compute msgID before enqueuing so the queue item carries the durable id.
    final timestamp = now.millisecondsSinceEpoch;
    final sequence = _msgIDSequence++;
    final msgID = '${timestamp}_${sequence}_$_selfId';
    await _addToOfflineQueue(normalizedPeerId, (
      kind: 'file',
      text: '',
      filePath: filePath,
      fileName: fileName,
      timestamp: now,
      msgID: msgID,
      cloudCustomData: null,
      contentKind: ChatMessageContentKind.normal,
      control: null,
    ));
    final kind = _detectKind(filePath);
    final msg = ChatMessage(
      text: '',
      fromUserId: _selfId,
      isSelf: true,
      timestamp: now,
      groupId: null,
      filePath: filePath,
      fileName: fileName,
      mediaKind: kind,
      isPending: true,
      msgID: msgID,
      fileSize: fileSize,
    );
    _lastByPeer[normalizedPeerId] = msg;
    _appendHistory(normalizedPeerId, msg);
    _messages.add(msg);
    return msg;
  }

  /// The name this account shows in groups (and is mentioned by).
  String _selfNickname = '';

  /// Groups with an unread message that mentions us. Read through
  /// [hasUnreadMention], which also drops a group once its unread is gone.
  final Set<String> _unreadMentionGroups = <String>{};

  /// True while [groupId] has unread messages and one of them mentions us.
  /// Mentions travel as the "@name " text UIKit's picker inserts (the wire
  /// has no mention list, and this is what every Tox client shows and
  /// highlights by), so they are recognised on the receiving side.
  bool hasUnreadMention(String groupId) {
    final key = _unreadKey(groupId);
    if (!_unreadMentionGroups.contains(key)) return false;
    if (getUnreadOf(groupId) <= 0) {
      _unreadMentionGroups.remove(key);
      return false;
    }
    return true;
  }

  /// The unread rows of [groupId] that mention us, newest first: the newest
  /// `getUnreadOf(groupId)` inbound rows filtered by [textMentionsSelf] (the
  /// matcher that raised the flag at ingest). Empty without an unread mention.
  List<ChatMessage> unreadMentionRows(String groupId) {
    if (!hasUnreadMention(groupId)) return <ChatMessage>[];
    final unread = getUnreadOf(groupId);
    final rows = List<ChatMessage>.from(getHistory(groupId));
    sortChatMessagesChronologically(rows, newestFirst: true);
    final hits = <ChatMessage>[];
    var inbound = 0;
    for (final row in rows) {
      if (row.isSelf) continue;
      if (inbound++ >= unread) break;
      if (textMentionsSelf(row.text)) hits.add(row);
    }
    return hits;
  }

  /// The unread mentions [setActivePeer] captured when the open chat's group
  /// became active — opening reads them, yet the chat page asks for its
  /// "@me" jump targets only afterwards. Dropped when another conversation
  /// (or none) becomes active.
  ({String groupKey, List<ChatMessage> rows})? _openChatMentions;

  /// The "@me" jump targets of the OPEN chat of [groupId] (newest first), or
  /// empty when [groupId] is not the active conversation. Only the open
  /// chat's getConversation reads this: the conversation-LIST marker follows
  /// [hasUnreadMention] and clears once the group is read.
  List<ChatMessage> openChatMentionRows(String groupId) {
    final snapshot = _openChatMentions;
    final key = _unreadKey(groupId);
    if (snapshot == null ||
        snapshot.groupKey != key ||
        _activePeerId != key) {
      return <ChatMessage>[];
    }
    return List<ChatMessage>.unmodifiable(snapshot.rows);
  }

  /// Whether [text] mentions this account ("@<our name>" followed by a word
  /// boundary).
  bool textMentionsSelf(String text) {
    final name = _selfNickname.trim();
    if (name.isEmpty) return false;
    final needle = '@$name';
    for (var i = text.indexOf(needle); i >= 0; i = text.indexOf(needle, i + 1)) {
      final end = i + needle.length;
      // "@Ann" must not match "@Anna".
      if (end == text.length || _mentionBoundary.hasMatch(text[end])) {
        return true;
      }
    }
    return false;
  }

  static final RegExp _mentionBoundary =
      RegExp(r'[\s,.;:!?)\]}，。；：！？、）」』]');

  Future<void> updateSelfProfile(
      {required String nickname, required String statusMessage}) async {
    _selfNickname = nickname;
    final pnick = nickname.toNativeUtf8();
    final pstat = statusMessage.toNativeUtf8();
    _ffi.setSelfInfo(pnick, pstat);
    pkgffi.malloc.free(pnick);
    pkgffi.malloc.free(pstat);
  }

  Future<List<({String userId, String nickName, String status, bool online})>>
      getFriendList() async {
    final buf = pkgffi.malloc.allocate<ffi.Int8>(64 * 1024);
    final n = _ffi.getFriendList(buf, 64 * 1024);
    final List<({String userId, String nickName, String status, bool online})>
        out = [];
    if (n > 0) {
      final s = buf.cast<pkgffi.Utf8>().toDartString();
      for (final line in s.split('\n')) {
        if (line.isEmpty) continue;
        final parts = line.split('\t');
        final uid = parts.isNotEmpty ? parts[0] : '';
        var nick = parts.length > 1 ? parts[1] : '';
        final nativeOnline = (parts.length > 2 ? parts[2] : '0') == '1';
        // Reported presence may be a test override (see debugSetFriendOnline);
        // the came-online side effects below stay keyed to the native flag.
        final online = nativeOnline ||
            _debugOnlineFriends.contains(_normalizeFriendId(uid));
        if (uid.isNotEmpty) {
          // If nickname is empty from Tox, try to load from local cache
          if (nick.isEmpty) {
            final cachedNick = await _prefs?.getFriendNickname(uid);
            if (cachedNick != null && cachedNick.isNotEmpty) {
              nick = cachedNick;
            }
          } else {
            // Save nickname to local cache when we get it from Tox
            await _prefs?.setFriendNickname(uid, nick);
          }

          // Load status from cache (FFI doesn't return status, it comes via status_changed events)
          // On startup, use cached status; when friend comes online, status will be updated via status_changed event
          var status = '';
          final cachedStatus = await _prefs?.getFriendStatusMessage(uid);
          if (cachedStatus != null && cachedStatus.isNotEmpty) {
            status = cachedStatus;
          }

          out.add(
              (userId: uid, nickName: nick, status: status, online: online));
          // Track friend online status and send avatar when friend comes online
          final normalizedUid = _normalizeFriendId(uid);
          final previousStatus =
              _friendOnlineStatus[normalizedUid] ?? _friendOnlineStatus[uid];
          _friendOnlineStatus[normalizedUid] = online ? 'online' : 'offline';
          if (!online) {
            // An offline peer cannot be typing; drop a flag it never cleared.
            _typingUntil.remove(normalizedUid);
            _typingUntil.remove(uid);
          }
          // If friend just came online, send avatar if needed and send pending messages
          if (nativeOnline && previousStatus != 'online') {
            unawaited(_sendAvatarToFriendIfNeeded(uid));
            // Send pending offline messages - use normalized ID
            unawaited(retryPendingC2cMessages(normalizedUid));
            // Group invites that waited for this friend to come online.
            // Fire-and-forget, but never as an unhandled zone error: the
            // queue lock only swallows failures on its tail.
            unawaited(_flushPendingGroupInvites(uid).catchError((Object e,
                StackTrace st) {
              _logger?.logError(
                  '[FfiChatService] flushing queued group invites failed', e,
                  st);
            }));
            // Flush READ receipts that were queued while this peer was
            // offline (chat opened -> rows flipped isRead locally -> the wire
            // receipt had nowhere to go and would otherwise be lost forever).
            // Instance captured HERE, synchronously: the flush's post-await
            // continuations outlive this runWithInstance* scope.
            unawaited(_flushPendingReadReceipts(
              normalizedUid,
              instanceId: _ffi.getCurrentInstanceId(),
            ));
            // Update nickname from Tox when friend comes online
            if (nick.isNotEmpty) {
              await _prefs?.setFriendNickname(uid, nick);
            }
            // Note: Contact refresh should be handled by the client layer
            // The framework no longer directly triggers UI updates
          }
        }
      }
    }
    pkgffi.malloc.free(buf);
    return out;
  }

  /// Preferences key for the set of dismissed friend-application fingerprints.
  /// The C++ layer has no native "drop application" call, so we filter
  /// dismissed entries out of [getFriendApplications] here. Stored via
  /// `getStringList`/`setStringList` on the injected
  /// [ExtendedPreferencesService]; the host's adapter is responsible for any
  /// per-account scoping it needs.
  ///
  /// Each entry is a fingerprint of `<userId>|<wording>` (see [_fingerprint]).
  /// Pinning to wording — not userId alone — is what makes a *new* application
  /// from the same peer surface again after the previous one was dismissed.
  /// The C++ queue re-emits the original entry on every poll with identical
  /// wording, so it still matches and stays filtered; a fresh request from
  /// the peer will typically carry different wording and bypass the filter.
  ///
  /// Visible-for-testing: exposed via [dismissedFriendApplicationsKey].
  static const String _kDismissedFriendApplicationsKey =
      'dismissed_friend_applications';

  /// Visible-for-testing accessor for [_kDismissedFriendApplicationsKey].
  static String get dismissedFriendApplicationsKey =>
      _kDismissedFriendApplicationsKey;

  /// Build the fingerprint stored in the dismissed set. The `|` separator
  /// cannot collide with the userId (64-char hex) and is distinct from the
  /// `\t` used by the FFI list encoding.
  static String _fingerprint(String userId, String wording) =>
      '$userId|$wording';

  /// Visible-for-testing: applies the dismissed-application filter to a raw
  /// list (the FFI-derived list, in the production path). Static and pure so
  /// it can be unit-tested without an FFI library or a running service.
  static List<({String userId, String wording})> filterDismissedApplications(
    List<({String userId, String wording})> raw,
    Set<String> dismissed,
  ) {
    if (dismissed.isEmpty) return raw;
    return raw.where((app) {
      final fp = _fingerprint(
        _normalizeApplicationUserIdValue(app.userId),
        app.wording,
      );
      return !dismissed.contains(fp);
    }).toList();
  }

  /// Visible-for-testing: remove every dismissed fingerprint belonging to an
  /// accepted peer while preserving unrelated peer entries.
  static Set<String> clearDismissedApplicationsForAcceptedUser(
    Set<String> dismissed,
    String userID,
  ) {
    if (dismissed.isEmpty) return dismissed;
    final normalized = _normalizeApplicationUserIdValue(userID);
    final prefix = '$normalized|';
    return dismissed.where((fp) => !fp.startsWith(prefix)).toSet();
  }

  /// Load the persisted set of dismissed friend-application fingerprints.
  /// Returns an empty set when no preferences service is attached or no
  /// entries exist. Legacy entries (pre-fingerprint format: bare userIds with
  /// no `|wording` suffix) are dropped on read — they were created with
  /// userId-only semantics that permanently filtered every future application
  /// from the same peer; treating them as stale once is the migration. The
  /// dropped entries are re-persisted so the migration only happens once.
  Future<Set<String>> _getDismissedFriendApplications() async {
    final prefs = _prefs;
    if (prefs == null) return <String>{};
    final list = await prefs.getStringList(_kDismissedFriendApplicationsKey);
    if (list == null || list.isEmpty) return <String>{};
    final fingerprints = list.where((s) => s.contains('|')).toList();
    if (fingerprints.length != list.length) {
      // Drop legacy bare-userId entries by re-saving the filtered list.
      await prefs.setStringList(
        _kDismissedFriendApplicationsKey,
        fingerprints,
      );
    }
    return fingerprints.toSet();
  }

  Future<void> _saveDismissedFriendApplications(
      Set<String> fingerprints) async {
    final prefs = _prefs;
    if (prefs == null) return;
    await prefs.setStringList(
      _kDismissedFriendApplicationsKey,
      fingerprints.toList(),
    );
  }

  /// Normalize a friend-application user ID to its 64-char public key for
  /// stable comparison with native data (which always emits a 64-char key).
  static String _normalizeApplicationUserIdValue(String userID) =>
      userID.length > 64 ? userID.substring(0, 64) : userID;

  String _normalizeApplicationUserId(String userID) =>
      _normalizeApplicationUserIdValue(userID);

  /// Read the unfiltered friend-application list from the FFI layer.
  ///
  /// Production callers go through [getFriendApplications], which applies the
  /// dismissed-filter on top of this. Refuse/delete paths need the raw view
  /// so they can capture the current wording for each entry matching the
  /// target userId.
  ({
    List<({String userId, String wording})> applications,
    int unreadCount,
  }) _getFriendApplicationsUnfiltered() {
    const initialCapacity = 32 * 1024;
    const maxCapacity = 16 * 1024 * 1024;
    const maxAttempts = 4;

    // Resolve once so every retry remains routed to the same exact instance.
    final instanceId = _ffi.getCurrentInstanceId();
    var capacity = initialCapacity;
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      final buffer = pkgffi.malloc.allocate<ffi.Int8>(capacity);
      final unreadCount = pkgffi.malloc<ffi.Int32>();
      try {
        final bytesWritten = _ffi.getFriendApplicationsWithUnreadForInstance(
          instanceId,
          buffer,
          capacity,
          unreadCount,
        );
        if (bytesWritten < 0) {
          final requiredCapacity = -bytesWritten;
          if (requiredCapacity <= capacity || requiredCapacity > maxCapacity) {
            break;
          }
          capacity = requiredCapacity;
          continue;
        }
        if (bytesWritten == 0 || bytesWritten >= capacity) break;

        final payload =
            buffer.cast<pkgffi.Utf8>().toDartString(length: bytesWritten);
        final applications = <({String userId, String wording})>[];
        for (final line in payload.split('\n')) {
          if (line.isEmpty) continue;
          final separator = line.indexOf('\t');
          final userId = separator < 0 ? line : line.substring(0, separator);
          final wording = separator < 0 ? '' : line.substring(separator + 1);
          if (userId.isNotEmpty) {
            applications.add((userId: userId, wording: wording));
          }
        }
        return (
          applications: applications,
          unreadCount: unreadCount.value < 0
              ? applications.length
              : unreadCount.value.clamp(0, applications.length),
        );
      } finally {
        pkgffi.malloc.free(unreadCount);
        pkgffi.malloc.free(buffer);
      }
    }
    return (applications: [], unreadCount: 0);
  }

  /// Wordings surfaced by [getFriendApplications] per userId since startup.
  ///
  /// Acts as a fallback source for [refuseFriendApplication]: if the C++
  /// queue has already been consumed between the most recent poll and the
  /// user's refuse tap, we can still record the right
  /// `(userId, wording)` fingerprint from what the UI was last shown.
  /// Without this, a refuse click after the C++ queue drains is a silent
  /// no-op and the refused application reappears on the next poll.
  ///
  /// Cleared per-userId on [acceptFriendRequest] (the user explicitly chose
  /// to accept, so old wordings are no longer interesting) and on dispose.
  final Map<String, Set<String>> _observedApplicationWordings = {};

  /// L3 SEED HARNESS ONLY: locally-seeded inbound friend applications that have
  /// no backing C++ queue entry (the screenshot/demo pipeline materializes a
  /// pending "new friend" request without a real peer). Merged into
  /// [getFriendApplications] so the New-Contacts list renders them, and the
  /// applicant display name is carried in [_seededApplicationNicknames] (the
  /// raw `(userId, wording)` list the C++ queue uses has no nickname slot).
  /// Pure Dart state — never persisted, cleared on logout like the observed
  /// wordings. Populated only via [seedFriendApplication] (debug L3 surface).
  final List<({String userId, String wording})> _seededApplications = [];
  final Map<String, String> _seededApplicationNicknames = {};

  /// Read-only view of seeded applicant nicknames (userId → display name), so
  /// the SDK/platform conversion can fill `V2TimFriendApplication.nickname`
  /// for a seeded request. Empty in production (nothing seeds it).
  Map<String, String> get seededApplicationNicknames =>
      Map.unmodifiable(_seededApplicationNicknames);

  /// L3 SEED HARNESS ONLY: materialize a pending INBOUND friend application
  /// from [userId] with the given [wording], optionally carrying a display
  /// [nickName]. Idempotent on (userId, wording). Surfaces on the next
  /// [getFriendApplications] poll without any C++/native round-trip.
  void seedFriendApplication({
    required String userId,
    required String wording,
    String? nickName,
  }) {
    final norm = _normalizeApplicationUserId(userId);
    final already = _seededApplications.any((a) =>
        _normalizeApplicationUserId(a.userId) == norm && a.wording == wording);
    if (!already) {
      _seededApplications.add((userId: norm, wording: wording));
    }
    if (nickName != null && nickName.trim().isNotEmpty) {
      _seededApplicationNicknames[norm] = nickName.trim();
    }
  }

  /// L3 SEED HARNESS ONLY: drop all seeded applications (used by --reset).
  void clearSeededApplications() {
    _seededApplications.clear();
    _seededApplicationNicknames.clear();
  }

  /// L3 SEED HARNESS ONLY: cache a friend's display name locally so a seeded
  /// (offline / norequest-added) friend renders with a real name instead of
  /// the raw public key. Writes the SAME friend-nickname cache
  /// [getFriendList] falls back to when Tox reports an empty nickname.
  Future<void> seedLocalFriendNickname(String userId, String nickname) async {
    final uid = userId.length > 64 ? _normalizeFriendId(userId) : userId;
    await _prefs?.setFriendNickname(uid, nickname);
  }

  Future<List<({String userId, String wording})>>
      getFriendApplications() async =>
          (await getFriendApplicationSnapshot()).applications;

  Future<({
    List<({String userId, String wording})> applications,
    int unreadCount,
  })> getFriendApplicationSnapshot() async {
    final snapshot = _getFriendApplicationsUnfiltered();
    final raw = snapshot.applications;

    // Remember the wordings the UI is being shown so refuseFriendApplication
    // can fall back to them if the C++ queue clears the entry before the user
    // taps refuse. We snapshot from the unfiltered list because the dismissed
    // filter below removes entries the user has already refused — those are
    // already in the persisted dismissed set and don't need re-snapshotting.
    for (final app in raw) {
      final norm = _normalizeApplicationUserId(app.userId);
      _observedApplicationWordings
          .putIfAbsent(norm, () => <String>{})
          .add(app.wording);
    }

    // Filter out applications the user has explicitly refused/deleted. Without
    // this, the C++ application queue keeps returning the same entries every
    // 5s poll because there is no native "dismiss" call.
    final dismissed = await _getDismissedFriendApplications();
    final filtered = filterDismissedApplications(raw, dismissed);
    final unreadStart = raw.length - snapshot.unreadCount;
    final unreadCount = filterDismissedApplications(
      raw.sublist(unreadStart),
      dismissed,
    ).length;
    if (raw.isNotEmpty || dismissed.isNotEmpty) {
      _logger?.log(
        '[FfiChatService] getFriendApplications '
        'rawCount=${raw.length} dismissedCount=${dismissed.length} '
        'filteredCount=${filtered.length}',
      );
    }
    if (_seededApplications.isEmpty) {
      return (applications: filtered, unreadCount: unreadCount);
    }
    // Merge locally-seeded applications (L3 demo seam; no C++ backing), skipping
    // any whose (userId, wording) fingerprint already came from the live queue.
    final seen = filtered
        .map((a) =>
            _fingerprint(_normalizeApplicationUserId(a.userId), a.wording))
        .toSet();
    final merged = [...filtered];
    for (final s in _seededApplications) {
      final fp = _fingerprint(_normalizeApplicationUserId(s.userId), s.wording);
      if (seen.add(fp)) merged.add(s);
    }
    return (
      applications: merged,
      unreadCount: unreadCount + merged.length - filtered.length,
    );
  }

  /// Mark all currently-pending friend applications from [userID] as dismissed
  /// (refused). Persists the `(userId, wording)` fingerprint of every matching
  /// entry the C++ queue is currently surfacing, so they no longer reappear in
  /// [getFriendApplications] across polls or restarts.
  ///
  /// A subsequent fresh application from the same peer with different wording
  /// surfaces again — that is the whole point of the wording-aware
  /// fingerprint. If the peer happens to re-send with identical wording the
  /// user can simply dismiss again.
  ///
  /// Idempotent. If the C++ queue no longer surfaces an entry for [userID] at
  /// call time, falls back to the wordings observed via [getFriendApplications]
  /// since startup ([_observedApplicationWordings]) — this covers the case
  /// where the poll has already consumed the C++ entry between the UI render
  /// and the user's refuse tap. Only a refuse click for a userId we've truly
  /// never seen is a no-op.
  Future<void> refuseFriendApplication(String userID) async {
    final normalized = _normalizeApplicationUserId(userID);
    // Drop any locally-seeded application for this user first — it has no C++
    // backing entry, so the dismissed-fingerprint path below cannot filter it.
    _seededApplications.removeWhere(
        (a) => _normalizeApplicationUserId(a.userId) == normalized);
    _seededApplicationNicknames.remove(normalized);
    final apps = _getFriendApplicationsUnfiltered().applications;
    final liveWordings = apps
        .where((a) => _normalizeApplicationUserId(a.userId) == normalized)
        .map((a) => a.wording)
        .toSet();

    final wordings = liveWordings.isNotEmpty
        ? liveWordings
        : (_observedApplicationWordings[normalized] ?? const <String>{});
    if (wordings.isEmpty) return;

    final dismissed = await _getDismissedFriendApplications();
    bool changed = false;
    for (final w in wordings) {
      if (dismissed.add(_fingerprint(normalized, w))) {
        changed = true;
      }
    }
    if (changed) {
      await _saveDismissedFriendApplications(dismissed);
    }
  }

  /// Mark a friend application as dismissed (deleted). Same semantics as
  /// [refuseFriendApplication] from Tim2Tox's perspective: both simply drop
  /// the entry from the local application queue.
  Future<void> deleteFriendApplication(String userID) async {
    await refuseFriendApplication(userID);
  }

  Future<void> acceptFriendRequest(String userId) async {
    final p = userId.toNativeUtf8();
    final int rc;
    try {
      // P0-A3: previously the return value was discarded, so a failed
      // tox_friend_add_norequest (own_key, malloc fail, etc.) was silently
      // dropped and the UI still treated the application as accepted. Now
      // we surface the failure so callers can show an error and the
      // application stays in the pending list for retry.
      rc = _ffi.acceptFriend(p);
    } finally {
      pkgffi.malloc.free(p);
    }
    if (rc != 1) {
      _logger?.log(
          '[FfiChatService] acceptFriendRequest: FFI returned rc=$rc for userId=$userId');
      throw StateError('acceptFriend failed (rc=$rc) for $userId');
    }
    // If this user was previously dismissed and is now being accepted, clear
    // every fingerprint for that userId so a future re-request from the same
    // peer surfaces regardless of wording.
    await clearDismissedApplicationsAfterAccept(userId);
  }

  /// Post-accept cleanup, factored out of [acceptFriendRequest] so the persist
  /// step can run — and be verified — independently of the FFI accept it
  /// follows (the FFI accept can't succeed in a unit test). Clears every
  /// dismissed fingerprint for [userId] so a future re-request from the same
  /// peer surfaces regardless of wording, drops the observed-wording snapshot,
  /// and persists the trimmed set only when it actually changed.
  Future<void> clearDismissedApplicationsAfterAccept(String userId) async {
    final normalized = _normalizeApplicationUserId(userId);
    final dismissed = await _getDismissedFriendApplications();
    final updated = clearDismissedApplicationsForAcceptedUser(
      dismissed,
      normalized,
    );
    if (updated.length != dismissed.length) {
      await _saveDismissedFriendApplications(updated);
    }
    // Once accepted, future requests from this peer are interesting again
    // regardless of past wording.
    _observedApplicationWordings.remove(normalized);
  }

  Future<void> removeFriend(String userId) async {
    _refuseSelf(userId, 'userId');
    // P0-A4: centralize on deleteFriend. Previously this method called the
    // FFI deleteFriend directly without writing the prefs side — the result
    // was a friend that disappeared from Tox but lingered in
    // Prefs.localFriends, surfacing as a ghost contact after restart. Now
    // we do the in-flight cleanup (formerly tracked under P2-21) and then
    // delegate to deleteFriend so both Tox state and local persistence are
    // updated atomically by the same code path.
    final normalizedUid =
        userId.length > 64 ? _normalizeFriendId(userId) : userId;
    bool matchesUid((String, int) key) =>
        key.$1 == normalizedUid || key.$1 == userId;

    final affectedTempPaths = <String>{};
    final affectedActualPaths = <String>{};
    for (final entry in _fileReceiveProgress.entries) {
      if (matchesUid(entry.key)) {
        final tp = entry.value.tempPath;
        final ap = entry.value.actualPath;
        if (tp != null && tp.isNotEmpty) affectedTempPaths.add(tp);
        if (ap != null && ap.isNotEmpty) affectedActualPaths.add(ap);
      }
    }
    _fileReceiveProgress.removeWhere((k, _) => matchesUid(k));
    _pendingFileTransfers.removeWhere((k, _) => matchesUid(k));
    _fileNumberToMsgID.removeWhere((k, _) => matchesUid(k));
    _lastProgressTs.removeWhere((k, _) => matchesUid(k));
    _pausedTransfers.removeWhere((k) => matchesUid(k));
    _msgIDToFileTransfer
        .removeWhere((_, v) => v.$1 == normalizedUid || v.$1 == userId);
    _fileTransferInstanceByMsgID
        .removeWhere((msgID, _) => !_msgIDToFileTransfer.containsKey(msgID));
    _pendingAvatarTransfers.removeWhere(
      (key, _) => key.$2 == normalizedUid || key.$2 == userId,
    );
    _receivedAvatarHashes.removeWhere(
      (key, _) => key.$2 == normalizedUid || key.$2 == userId,
    );
    _friendOnlineStatus.remove(userId);
    _friendOnlineStatus.remove(normalizedUid);
    _lastSentPathByPeer.remove(userId);
    _lastSentPathByPeer.remove(normalizedUid);
    _trackedFileSends.removeWhere((_, send) => send.peerId == normalizedUid);

    // Best-effort delete of half-received files belonging to this friend.
    for (final path in {...affectedTempPaths, ...affectedActualPaths}) {
      try {
        final f = File(path);
        if (await f.exists() && p.basename(path).startsWith('receiving_')) {
          try {
            await f.delete();
          } catch (_) {}
        }
      } catch (_) {}
    }

    // Delegate the actual Tox + Prefs delete to the canonical writer.
    await deleteFriend(userId);
  }

  void _onNativeEvent(int type, String sender, String data) {
    // 0=c2c text, 1=custom, 2=typing, 10=group text, 11=group custom
    // 100=connect_success, 101=connect_failed
    if (type == 100) {
      // Connection success
      final wasOffline = !_isConnected;
      _isConnected = true;
      _connectionStatus.add(true);
      // When connected, send avatar to all online friends
      _spawnPollDescendant(_sendAvatarToAllFriendsOnConnect);
      // P0-C1: drain group offline queue on reconnect (parallel to the
      // C2C drain done per-friend in getFriendList).
      if (wasOffline) {
        _spawnPollDescendant(_drainAllPendingGroupMessages);
      }
      return;
    } else if (type == 101) {
      // Connection failed
      _isConnected = false;
      _connectionStatus.add(false);
      return;
    } else if (type == 0) {
      _ingestInboundC2cText(from: sender, text: data);
    } else if (type == 20) {
      // S29: drop an inbound file from a BLOCKED sender entirely (incl. avatar
      // sync) before any processing / auto-accept / disk-write.
      if (sender != _selfId && isBlocked(sender)) {
        _logger?.log(
            '[FfiChatService] _onNativeEvent(20): dropping blocked file sender');
        return;
      }
      // file received; sender=userID, data=local path
      // NOTE: This event may be redundant if file_done already handled the message
      // Check if we already have a message for this file path to avoid duplicates
      final kind = _detectKind(data);
      // Check if this file was already handled by file_done event
      bool alreadyHandled = false;
      final history = _historyById[sender];
      if (history != null) {
        // Check if we already have a message with this file path
        for (final msg in history) {
          if (msg.filePath == data && msg.fromUserId == sender) {
            alreadyHandled = true;
            break;
          }
        }
      }
      // Only create new message if not already handled
      if (!alreadyHandled) {
        final timestamp = DateTime.now().millisecondsSinceEpoch;
        final sequence = _msgIDSequence++;
        final msgID = '${timestamp}_${sequence}_$sender';
        final msg = ChatMessage(
          text: '',
          fromUserId: sender,
          isSelf: false,
          timestamp: DateTime.now(),
          groupId: null,
          filePath: data,
          mediaKind: kind,
          msgID: msgID,
        );
        _lastByPeer[sender] = msg;
        if (_activePeerId != sender) {
          _unreadByPeer.update(sender, (v) => v + 1, ifAbsent: () => 1);
        }
        _appendHistory(sender, msg);
        _messages.add(msg);
        // Auto-send received receipt for received file messages
        // Note: file messages are not reaction messages, so always send receipt
        unawaited(_sendReceipt(sender, msgID, 'received'));
      }
    } else if (type == 2) {
      // typing
      _typingUntil[sender] = DateTime.now().add(_typingSafetyCap);
      // Don't add empty message for typing indicator - UI will show it separately
    } else if (type == 21) {
      // recv progress: payload "received\t total\t path"
      final parts = data.split('\t');
      final rec = parts.isNotEmpty ? int.tryParse(parts[0]) ?? 0 : 0;
      final tot = parts.length > 1 ? int.tryParse(parts[1]) ?? 0 : 0;
      final path = parts.length > 2 ? parts[2] : null;
      // For custom event progress, try to find msgID from path or history
      String? customMsgID;
      if (path != null) {
        // Try to find from path mapping first
        customMsgID = _pathToMsgID[path];
        // If not found, try to find from file receive progress (use _isSameReceiveFile for tempPath vs actual path)
        if (customMsgID == null) {
          final normalizedSender =
              sender.length > 64 ? _normalizeFriendId(sender) : sender;
          for (final entry in _fileReceiveProgress.entries) {
            if ((entry.key.$1 == normalizedSender || entry.key.$1 == sender) &&
                (entry.value.actualPath == path ||
                    entry.value.tempPath == path ||
                    _isSameReceiveFile(entry.value.tempPath, path))) {
              customMsgID = entry.value.msgID;
              break;
            }
          }
        }
      }
      _progressCtrl.add((
        instanceId: 0,
        peerId: sender,
        path: path,
        received: rec,
        total: tot,
        isSend: false,
        msgID: customMsgID
      ));
    } else if (type == 22) {
      // send progress: payload "sent\t total"
      final parts = data.split('\t');
      final sent = parts.isNotEmpty ? int.tryParse(parts[0]) ?? 0 : 0;
      final tot = parts.length > 1 ? int.tryParse(parts[1]) ?? 0 : 0;
      final path = _lastSentPathByPeer[sender];
      // Find msgID for this send path.
      // R-1: prefer the precise per-msgID reverse map first (see
      // progress_send polling branch above for the rationale).
      String? sendMsgID;
      if (path != null) {
        for (final e in _msgIDToSentPath.entries) {
          if (e.value == path) {
            sendMsgID = e.key;
            break;
          }
        }
        sendMsgID ??= _pathToMsgID[path];
      }
      // If still not found, try to find from last message for this peer.
      if (sendMsgID == null && path != null) {
        final normalizedSender =
            sender.length > 64 ? _normalizeFriendId(sender) : sender;
        final lastMsg = _lastByPeer[normalizedSender];
        if (lastMsg != null && lastMsg.filePath == path) {
          sendMsgID = lastMsg.msgID;
        }
      }
      _progressCtrl.add((
        instanceId: 0,
        peerId: sender,
        path: path,
        received: sent,
        total: tot,
        isSend: true,
        msgID: sendMsgID
      ));
    } else if (type == 10) {
      // sender format: "g|<groupID>|<senderID>"
      final parts = sender.split('|');
      if (parts.length >= 3) {
        ingestInboundGroupText(gid: parts[1], from: parts[2], text: data);
      }
    } else if (type == 11) {
      final parts = sender.split('|');
      if (parts.length >= 3) {
        ingestInboundGroupText(
          gid: parts[1],
          from: parts[2],
          text: data,
          contentKind: ChatMessageContentKind.custom,
        );
      }
    }
  }

  /// Materialize one inbound group text message — the SINGLE ingestion seam
  /// shared by the native type==10 event (real NGC delivery) and the L3
  /// test harness (`l3_inject_group_text`), which uses it to seed
  /// deterministic multi-sender group views: same-host NGC peer links are
  /// not reliably establishable (NAT-hairpin announces), while this seam
  /// drives the exact dedup → history → unread → stream pipeline real
  /// traffic drives, so persistence and rendering are indistinguishable.
  /// Returns true when the message was ingested (false: quit group / dup).
  ///
  /// [epochMs] overrides the row's timestamp (and the timestamp component of
  /// its minted msgID). Real delivery never passes it; the seed harness uses
  /// it to back-fill a group thread with realistic spacing instead of every
  /// line landing in the same minute. A row from [from] == self (our own line
  /// echoed back by NGC, or a seeded self line) is delivered history — it is
  /// never counted as unread and never receipted.
  bool ingestInboundGroupText({
    required String gid,
    required String from,
    required String text,
    ChatMessageContentKind contentKind = ChatMessageContentKind.normal,
    int? sourceInstanceId,
    bool forceEmit = false,
    int? epochMs,
    int? pseudoMsgId,
  }) {
    // Check if this group was quit - if so, don't add it back
    if (_quitGroups.contains(gid)) return false;
    // This line arrived THROUGH its author, so the author is a resolvable NGC
    // peer at this instant: flush any READ receipts parked for it while it was
    // absent (see [_flushPendingGroupReadReceiptsForLivePeer]).
    if (from != _selfId) {
      _flushPendingGroupReadReceiptsForLivePeer(gid, from);
    }
    if (from != _selfId &&
        _activePeerId != _unreadKey(gid) &&
        textMentionsSelf(text)) {
      _unreadMentionGroups.add(_unreadKey(gid));
    }
    final timestamp = epochMs ?? DateTime.now().millisecondsSinceEpoch;
    final sequence = _msgIDSequence++;
    final msgID = '${timestamp}_${sequence}_${from}_$gid';
    // The primary id is receiver-local (every peer mints its own), so the
    // cross-peer alias is what lets a receipt from another member resolve to
    // THIS row. Absent for routes with no Tox_Group_Message_Id.
    final alias = pseudoMsgId == null
        ? null
        : groupMessageAlias(
            groupId: gid,
            senderPk: from,
            pseudoMsgId: pseudoMsgId,
          );
    final msg = ChatMessage(
      text: text,
      fromUserId: from,
      isSelf: from == _selfId,
      timestamp: DateTime.fromMillisecondsSinceEpoch(timestamp),
      groupId: gid,
      msgID: msgID,
      contentKind: contentKind,
      sourceInstanceId: sourceInstanceId,
      altMsgIds: [if (alias != null) alias],
    );

    final duplicate = _findRecentGroupHistoryMessage(gid, msg);
    if (duplicate != null) {
      // The shared wire identity already resolves exact re-deliveries. Only
      // content-matched callbacks need to remember their other source id.
      if (alias == null || toxGroupMessageAliasOf(duplicate) != alias) {
        _absorbInboundCopy(gid, duplicate, msg);
      }
      final receiptAlias = alias;
      if (receiptAlias != null &&
          !duplicate.isSelf &&
          !_isReactionMessage(text) &&
          _claimGroupReceipt(receiptAlias)) {
        unawaited(_sendReceipt(from, receiptAlias, 'received', groupID: gid));
      }
      final last = _lastByPeer[gid];
      // By identity when both rows have ids: two genuine identical messages
      // ("ok", "ok") are two rows, and the second must still be reflected and
      // counted. Content equality only for id-less legacy rows.
      final lastId = last?.msgID;
      final duplicateId = duplicate.msgID;
      final alreadyReflected = last != null &&
          last.groupId == gid &&
          (lastId != null && duplicateId != null
              ? (lastId == duplicateId ||
                  last.altMsgIds.contains(duplicateId) ||
                  duplicate.altMsgIds.contains(lastId))
              : (last.fromUserId == duplicate.fromUserId &&
                  last.text == duplicate.text &&
                  last.contentKind == duplicate.contentKind));
      if (!alreadyReflected) {
        final emittedDuplicate = sourceInstanceId == null
            ? duplicate
            : duplicate.copyWith(sourceInstanceId: sourceInstanceId);
        _knownGroups.add(gid);
        _lastByPeer[gid] = emittedDuplicate;
        // Bump only for a row THIS service did not already account for.
        //
        // The original reasoning ("this branch is the guaranteed single source,
        // guarding it would UNDER-count") held while the fresh branch below
        // always deferred. It no longer does — it now bumps whenever the emit
        // is suppressed, which is the product case — so an unconditional bump
        // here double-counts a message delivered twice through the Dart ingest
        // (the conference + group callback duplication this branch exists for).
        // `alreadyReflected` catches the back-to-back repeat, but not a repeat
        // separated by another message, which leaves `_lastByPeer` stale.
        //
        // Discriminator: a row minted by our own ingest ends with
        // `_<from>_<gid>` (see the msgID built below); rows persisted by the
        // native/binary-replacement path carry a C++-minted id. Only the latter
        // still needs an owner here.
        final selfMinted = duplicate.msgID?.endsWith('_${from}_$gid') ?? false;
        final unreadKey = _unreadKey(gid);
        if (_activePeerId == unreadKey) {
          _unreadByPeer[unreadKey] = 0;
        } else if (!selfMinted) {
          _unreadByPeer.update(unreadKey, (v) => v + 1, ifAbsent: () => 1);
        }
        _emitInboundMessage(emittedDuplicate, force: forceEmit);
      }
      _logger?.log(
          '[FfiChatService] ingestInboundGroupText: Skipping duplicate group message: gid=$gid, from=$from');
      if (alias != null && !duplicate.isSelf && !_isControlSignalText(text)) {
        _trackAnnotation(gid, alias);
      }
      return !alreadyReflected;
    }
    final added = _knownGroups.add(gid);
    if (added) {
      unawaited(
          _persistKnownGroups()); // This will call _syncKnownGroupsToNative()
    }
    _lastByPeer[gid] = msg; // reuse for group last message
    _appendHistory(gid, msg);
    final emitted = _emitInboundMessage(
      msg,
      force: forceEmit || _isControlSignalText(text),
    );
    // Defer the unread bump to the platform ONLY when the message actually
    // reached the stream. [groupUnreadHandledExternally] means "Tim2ToxSdkPlatform's
    // messages.listen will call onGroupMessageReceivedForUnread -> incrementGroupUnread
    // instead of us", and that is its single call site — so the hand-off is real
    // only if `_messages.add` happened.
    //
    // It usually does NOT. [_emitInboundMessage] suppresses the add whenever the
    // native advanced-listener surface is live, which is ALWAYS true in the
    // product (UIKit registers advanced listeners at startup). Deferring
    // unconditionally therefore left BOTH owners declining: this method skipped
    // the bump waiting for a listener that never ran, and group unread stayed 0
    // forever — the `C2C=2 / group=0 / total=2` sidebar symptom. Only the
    // `gaction:` paths (forceEmit: true) genuinely emit, and those still defer.
    //
    // A self-authored row (NGC echoing our own line, or a seeded self line)
    // is something the user already read by writing it — it must not bump
    // unread any more than sendGroupText's own append does.
    if (!groupUnreadHandledExternally || !emitted) {
      final unreadKey = _unreadKey(gid);
      if (_activePeerId == unreadKey) {
        _unreadByPeer[unreadKey] = 0;
      } else if (!msg.isSelf) {
        _unreadByPeer.update(unreadKey, (v) => v + 1, ifAbsent: () => 1);
      }
    }
    // Auto-send received receipt for received group messages (not self-sent)
    // Note: reaction messages are sent via custom messages and should not trigger receipts
    if (!msg.isSelf &&
        !_isReactionMessage(text) &&
        (alias == null || _claimGroupReceipt(alias))) {
      // Echo the alias, not our local id: the author has never seen the id we
      // just minted, so a local-id receipt can neither tally nor even be
      // recognised as a control on the author's side.
      unawaited(_sendReceipt(from, alias ?? msgID, 'received', groupID: gid));
    }
    if (alias != null && !msg.isSelf && !_isControlSignalText(text)) {
      _trackAnnotation(gid, alias);
    }
    return true;
  }

  /// Consumes one atomic `c2cbin:<sender>:<route byte + hex payload>` event.
  ///
  /// Route 0 is the legacy ACTION path: exact legacy controls are consumed,
  /// while ordinary ACTION content is already owned by the advanced listener.
  /// Routes 1 and 2 accept only exact, sender-bound receipt/reaction schemas.
  /// Route 3 materializes generic custom content only when the Platform path
  /// exclusively owns history. Returns false for malformed envelopes or typed
  /// controls; accepted ownership no-ops return true.
  bool ingestC2cBinaryEvent(String event, {int? sourceInstanceId}) {
    final parsed = parseC2cBinaryEvent(event);
    if (parsed == null) {
      _logger?.logWarning(
        '[FfiChatService] Rejected malformed c2cbin event',
      );
      return false;
    }

    Map<String, dynamic>? decoded;
    try {
      final value = jsonDecode(parsed.payload);
      if (value is Map<String, dynamic>) decoded = value;
    } on FormatException {
      // Typed routes fail closed below. Legacy ACTION and generic payloads do
      // not need to be JSON.
    }

    switch (parsed.route) {
      case 4:
        // Reserved (a briefly-shipped msgid-bind experiment): tolerated and
        // dropped so a dev build that sent them never renders garbage.
        return true;
      case 0:
        if (_isExactReceiptControl(decoded, parsed.sender)) {
          _applyC2cReceipt(decoded!, parsed.sender);
        } else if (_isExactReactionControl(decoded, parsed.sender)) {
          _emitC2cReaction(decoded!, parsed.sender);
        }
        return true;
      case 1:
        if (!_isExactReceiptControl(decoded, parsed.sender)) {
          _logger?.logWarning(
            '[FfiChatService] Rejected malformed typed c2cbin receipt',
          );
          return false;
        }
        _applyC2cReceipt(decoded!, parsed.sender);
        return true;
      case 2:
        if (!_isExactReactionControl(decoded, parsed.sender)) {
          _logger?.logWarning(
            '[FfiChatService] Rejected malformed typed c2cbin reaction',
          );
          return false;
        }
        _emitC2cReaction(decoded!, parsed.sender);
        return true;
      case 3:
        if (BinaryReplacementHistoryHook.ownsInboundMessageHistory) {
          return true;
        }
        return ingestInboundC2cCustom(
          from: parsed.sender,
          data: parsed.payload,
          sourceInstanceId: sourceInstanceId,
        );
      default:
        return false;
    }
  }

  /// Consume one qTox ACTION polling event.
  ///
  /// Accepted forms are `c2caction:<64hex>:<body>` and
  /// `gaction:<group>|<sender>:<body>`. Exact legacy receipt/reaction JSON is
  /// APPLIED only when it is sender-bound and references an existing row, and
  /// is DROPPED (never rendered) otherwise; all other bodies remain visible
  /// ACTION text.
  bool ingestActionEvent(String event, {int? sourceInstanceId}) {
    const c2cPrefix = 'c2caction:';
    if (event.startsWith(c2cPrefix)) {
      return ingestC2cTextEvent(event, sourceInstanceId: sourceInstanceId);
    }

    const groupPrefix = 'gaction:';
    if (event.startsWith(groupPrefix)) {
      final headerEnd = event.indexOf(':', groupPrefix.length);
      if (headerEnd <= groupPrefix.length) return false;
      final header = event.substring(groupPrefix.length, headerEnd);
      final parsedHeader = parseGroupHeader(header);
      if (parsedHeader == null) return false;
      final groupId = parsedHeader.groupId;
      final sender = parsedHeader.sender;
      final body = event.substring(headerEnd + 1);
      if (body.isEmpty) return false;
      if (_tryConsumeLegacyActionControl(
        body,
        sender: sender,
        eventGroupId: groupId,
      )) {
        return true;
      }
      return ingestInboundGroupText(
        gid: groupId,
        from: sender,
        text: body,
        contentKind: ChatMessageContentKind.action,
        pseudoMsgId: parsedHeader.pseudoMsgId,
        sourceInstanceId: sourceInstanceId,
        forceEmit: true,
      );
    }
    return false;
  }

  /// Consumes a plain or ACTION C2C line. The optional native id accompanies
  /// the first text fragment of an annotation bracket.
  bool ingestC2cTextEvent(String event, {int? sourceInstanceId}) {
    final action = event.startsWith('c2caction:');
    if (!action && !event.startsWith('c2c:')) return false;
    final prefixLength = action ? 'c2caction:'.length : 'c2c:'.length;
    final headerEnd = event.indexOf(':', prefixLength);
    if (headerEnd <= prefixLength || headerEnd + 1 >= event.length) return false;
    final header = event.substring(prefixLength, headerEnd).split('|');
    final sender = header.first;
    if (!_toxPublicKeyPattern.hasMatch(sender) || header.length > 2) return false;
    final annotationId = header.length == 2 ? header.last : null;
    if (annotationId != null && !isNativeCallbackMessageId(annotationId)) return false;
    final body = event.substring(headerEnd + 1);
    if (action && _tryConsumeLegacyActionControl(body, sender: sender)) return true;
    return _ingestInboundC2cText(
      from: sender,
      text: body,
      contentKind: action ? ChatMessageContentKind.action : ChatMessageContentKind.normal,
      sourceInstanceId: sourceInstanceId,
      forceEmit: action,
      annotationTargetId: annotationId,
    );
  }

  bool _tryConsumeLegacyActionControl(
    String body, {
    required String sender,
    String? eventGroupId,
  }) {
    Map<String, dynamic>? decoded;
    try {
      final value = jsonDecode(body);
      if (value is Map<String, dynamic>) decoded = value;
    } on FormatException {
      return false;
    }
    if (decoded == null) return false;
    // Every group receipt that reached Dart, applied or not: evidence for the
    // native replay filter (a replayed receipt must arrive once).
    if (eventGroupId != null && decoded['type'] == 'receipt') {
      _bumpDiag('groupReceiptsIn');
    }

    // A body that carries tim2tox's OWN control signature is never content,
    // even when we end up refusing to apply it. Every "not authorized" exit
    // below must therefore SWALLOW it: the alternative — falling through to
    // ingestInbound*Text — appends the raw JSON to history and renders it as
    // an ACTION row. That is not hypothetical: a group receipt echoes the
    // RECEIVER's locally-minted msgID, which no other member has in history,
    // so the authorization gate fails on every peer and each receipt used to
    // materialize as a garbage row (auto_tests
    // scenario_group_receipt_control_row_test pins this).
    final isControlPayload =
        BinaryReplacementHistoryHook.isInternalProtocolCustomData(body);

    final payloadGroupId = decoded['groupID'];
    if (payloadGroupId != null &&
        (payloadGroupId is! String || payloadGroupId.isEmpty)) {
      return isControlPayload;
    }
    if (eventGroupId != null &&
        payloadGroupId != null &&
        payloadGroupId != eventGroupId) {
      return isControlPayload;
    }
    final effectiveGroupId =
        payloadGroupId is String ? payloadGroupId : eventGroupId;
    final conversationId = effectiveGroupId ?? _normalizeFriendId(sender);
    // Group receipts are authorized by the NGC ENVELOPE identity (the
    // per-group public key toxcore authenticated), not by the advisory
    // payload sender — a member cannot know its own per-group key cheaply,
    // and receipts from ANY member are legitimate. C2C and reactions keep
    // the strict payload==envelope binding. Keyed on the EVENT group (the
    // transport the packet actually arrived on), never on a payload-supplied
    // groupID: a crafted C2C ACTION carrying a groupID field must not be
    // able to shed the sender binding.
    final senderBound = eventGroupId == null || decoded['type'] != 'receipt';
    final history = _messageHistoryPersistence.getHistory(conversationId);
    if (!BinaryReplacementHistoryHook.shouldConsumeInternalProtocolCustomData(
      data: body,
      callbackSender: sender,
      conversationId: conversationId,
      history: history,
      senderBound: senderBound,
      // The reader stamped the alias with ITS local id for this group; read
      // it in ours (see rebaseToxGroupMessageAlias). Envelope group only.
      groupAliasScope: eventGroupId,
    )) {
      if (isControlPayload) {
        // Refused, not content: drop it. Applying it would let a peer flip
        // rows it never saw; rendering it would put raw protocol JSON in the
        // chat. Dropping is the only safe third option.
        _bumpDiag('controlsDroppedUnresolved');
        _logger?.log(
          '[FfiChatService] dropped unresolved control: type=${decoded['type']} '
          'conv=$conversationId msgID=${decoded['msgID']}',
        );
        return true;
      }
      return false;
    }

    if (decoded['type'] == 'receipt') {
      unawaited(
        _handleReceipt(
          // The id the authorization above matched, so both name one row.
          BinaryReplacementHistoryHook.resolveInternalProtocolTarget(
                data: body,
                history: history,
                groupAliasScope: eventGroupId,
              ) ??
              decoded['msgID'] as String,
          decoded['receiptType'] as String,
          sender,
          // STRICTLY the envelope group: a C2C-delivered body carrying a
          // groupID field must not be able to tally into group counters.
          eventGroupId,
        ),
      );
    } else {
      _reactionCtrl.add((
        msgID: decoded['msgID'] as String,
        reactionID: decoded['reactionID'] as String,
        action: decoded['action'] as String,
        sender: sender,
        groupID: effectiveGroupId,
      ));
    }
    return true;
  }

  bool _ingestInboundC2cText({
    required String from,
    required String text,
    ChatMessageContentKind contentKind = ChatMessageContentKind.normal,
    int? sourceInstanceId,
    bool forceEmit = false,
    String? annotationTargetId,
  }) {
    final normalizedFrom = from.length > 64 ? _normalizeFriendId(from) : from;
    if (normalizedFrom != _selfId && isBlocked(normalizedFrom)) {
      _logger?.log(
        '[FfiChatService] inbound C2C text: dropping blocked sender',
      );
      return false;
    }

    final now = DateTime.now();
    final msgID =
        '${now.millisecondsSinceEpoch}_${_msgIDSequence++}_$normalizedFrom';
    final msg = ChatMessage(
      text: text,
      fromUserId: normalizedFrom,
      isSelf: normalizedFrom == _selfId,
      timestamp: now,
      msgID: annotationTargetId ?? msgID,
      altMsgIds: [if (annotationTargetId != null) msgID],
      contentKind: contentKind,
      sourceInstanceId: sourceInstanceId,
    );
    const dedupWindow = Duration(seconds: 2);
    for (final row in _messageHistoryPersistence.getHistory(normalizedFrom)) {
      if (!row.isSelf && annotationTargetId != null &&
          (row.msgID == annotationTargetId || row.altMsgIds.contains(annotationTargetId))) {
        _absorbInboundCopy(normalizedFrom, row, msg);
        if (!_isControlSignalText(text)) _trackAnnotation(normalizedFrom, annotationTargetId);
        if (!_isReactionMessage(text)) {
          unawaited(_sendReceipt(normalizedFrom, msgID, 'received', inboundText: text));
        }
        return true;
      }
      if (row.isSelf ||
          annotationTargetId != null ||
          row.fromUserId != normalizedFrom ||
          row.text != text ||
          row.contentKind != contentKind ||
          row.timestamp.difference(now).abs() > dedupWindow ||
          !canMergeInboundContentCopies(row, msg)) {
        continue;
      }
      // The advanced callback already persisted this copy. Claim the polling
      // identity and let this path send the receipt for it.
      _absorbInboundCopy(normalizedFrom, row, msg);
      if (!msg.isSelf && !_isReactionMessage(text)) {
        unawaited(_sendReceipt(normalizedFrom, msgID, 'received',
            inboundText: text));
      }
      return true;
    }

    _lastByPeer[normalizedFrom] = msg;
    if (_activePeerId != normalizedFrom && !msg.isSelf) {
      _unreadByPeer.update(
        normalizedFrom,
        (value) => value + 1,
        ifAbsent: () => 1,
      );
    }
    _appendHistory(normalizedFrom, msg);
    _emitInboundMessage(msg, force: forceEmit || _isControlSignalText(text));
    if (annotationTargetId != null && !msg.isSelf && !_isControlSignalText(text)) {
      _trackAnnotation(normalizedFrom, annotationTargetId);
    }
    if (!msg.isSelf && !_isReactionMessage(text)) {
      unawaited(
        _sendReceipt(normalizedFrom, msgID, 'received', inboundText: text),
      );
    }
    return true;
  }

  static bool _isExactReceiptControl(
    Map<String, dynamic>? data,
    String envelopeSender,
  ) {
    if (data == null ||
        !_hasExactKeys(
          data,
          const {'type', 'msgID', 'receiptType', 'sender'},
        )) {
      return false;
    }
    final receiptType = data['receiptType'];
    return data['type'] == 'receipt' &&
        _hasNonEmptyString(data, 'msgID') &&
        _hasNonEmptyString(data, 'sender') &&
        data['sender'] == envelopeSender &&
        (receiptType == 'received' || receiptType == 'read');
  }

  static bool _isExactReactionControl(
    Map<String, dynamic>? data,
    String envelopeSender,
  ) {
    if (data == null ||
        !_hasExactKeys(
          data,
          const {'type', 'msgID', 'reactionID', 'action', 'sender'},
        )) {
      return false;
    }
    final action = data['action'];
    return data['type'] == 'reaction' &&
        _hasNonEmptyString(data, 'msgID') &&
        _hasNonEmptyString(data, 'reactionID') &&
        _hasNonEmptyString(data, 'sender') &&
        data['sender'] == envelopeSender &&
        (action == 'add' || action == 'remove');
  }

  static bool _hasExactKeys(
    Map<String, dynamic> data,
    Set<String> expected,
  ) {
    return data.length == expected.length && data.keys.every(expected.contains);
  }

  static bool _hasNonEmptyString(Map<String, dynamic> data, String key) {
    final value = data[key];
    return value is String && value.isNotEmpty;
  }

  void _applyC2cReceipt(Map<String, dynamic> data, String sender) {
    _bumpDiag('receiptsIn');
    unawaited(
      _handleReceipt(
        data['msgID'] as String,
        data['receiptType'] as String,
        sender,
        null,
      ).catchError((_) {
        _logger?.logWarning(
          '[FfiChatService] Failed to apply c2cbin receipt',
        );
      }),
    );
  }

  void _emitC2cReaction(Map<String, dynamic> data, String sender) {
    _reactionCtrl.add((
      msgID: data['msgID'] as String,
      reactionID: data['reactionID'] as String,
      action: data['action'] as String,
      sender: sender,
      groupID: null,
    ));
  }

  /// Materialize one inbound C2C custom message through the same local
  /// history, unread, preview, and UI-stream pipeline as native C2C delivery.
  /// This is intentionally radio-free and test-harness friendly: the sender's
  /// customElem.data is stored as [ChatMessage.text] with mediaKind=custom so
  /// SDK conversion produces a real V2TIM custom elem for UIKit menus.
  /// Returns true when the message was ingested (false: blocked sender).
  ///
  /// [forceEmit] mirrors [ingestInboundGroupText]: the wire caller (`c2cbin:`
  /// route 3) leaves it false so [_emitInboundMessage] suppresses the stream
  /// add whenever the native advanced-listener surface is live — in hybrid
  /// mode C++ already notified those listeners for the same delivery, and a
  /// direct `_messages.add` here presented ONE inbound custom message TWICE
  /// (nightly scenario_qtox_action_and_splitting: `received.single` → "Too
  /// many elements"). Injection seams with no native counterpart
  /// (l3_inject_c2c_custom) pass true so the injected row still renders live.
  bool ingestInboundC2cCustom({
    required String from,
    required String data,
    int? sourceInstanceId,
    bool forceEmit = false,
  }) {
    final normalizedFrom = from.length > 64 ? _normalizeFriendId(from) : from;
    // Compare the NORMALIZED sender against _selfId for the self-skip guards: a
    // caller that hands us a 76-char self Tox id must still be recognized as
    // self (otherwise a self-echo could be counted as unread / blocked). (codex.)
    if (normalizedFrom != _selfId && isBlocked(normalizedFrom)) {
      _logger?.log(
          '[FfiChatService] ingestInboundC2cCustom: dropping blocked sender');
      return false;
    }

    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final sequence = _msgIDSequence++;
    // Use the NORMALIZED (64-char public key) sender for fromUserId + msgID, the
    // same form a REAL inbound C2C message carries (the native callback passes
    // the bare friend pubkey). A caller that hands us a 76-char Tox ID (the
    // l3_inject_c2c_custom seam passes the peer's full Tox id) would otherwise
    // tag the message with a 76-char userID, so it lands in the UIKit
    // messageData under the 76-char key while the OPEN chat reads the 64-char
    // key — the bubble never renders in the live list (only after a cold reload
    // reconciles the key). Normalizing here makes the injected message route +
    // store identically to a real inbound one, so it renders immediately.
    final msgID = '${timestamp}_${sequence}_$normalizedFrom';
    final msg = ChatMessage(
      text: data,
      fromUserId: normalizedFrom,
      isSelf: normalizedFrom == _selfId,
      timestamp: DateTime.now(),
      msgID: msgID,
      mediaKind: 'custom',
      sourceInstanceId: sourceInstanceId,
    );
    _lastByPeer[normalizedFrom] = msg;
    if (_activePeerId != normalizedFrom && normalizedFrom != _selfId) {
      _unreadByPeer.update(normalizedFrom, (v) => v + 1, ifAbsent: () => 1);
    }
    _appendHistory(normalizedFrom, msg);
    _emitInboundMessage(msg, force: forceEmit);
    return true;
  }

  /// L3 SEED HARNESS ONLY: materialize one DELIVERED plain-text C2C message in
  /// a conversation through the same local history / unread / preview / UI
  /// pipeline as native delivery — WITHOUT a real peer. Unlike
  /// [ingestInboundC2cCustom] this stores plain text (`mediaKind` null) so the
  /// chat renders a normal text bubble, and it supports BOTH directions:
  ///   - `isSelf: false` → an inbound bubble from [peer] (bumps unread when the
  ///     chat is not active), exactly like a received message;
  ///   - `isSelf: true`  → a sender-side DELIVERED bubble (no unread, no
  ///     offline-queue "sending" state — the screenshot pipeline needs clean
  ///     two-sided history without a live DHT round-trip).
  /// [peer] is the conversation key (the friend's id, bare or full Tox id);
  /// pass [epochMs] to control ordering across a scripted back-and-forth.
  /// Returns false only when the (inbound) sender is blocked.
  bool ingestC2cText({
    required String peer,
    required String text,
    required bool isSelf,
    int? epochMs,
  }) {
    final convKey = peer.length > 64 ? _normalizeFriendId(peer) : peer;
    if (!isSelf && convKey != _selfId && isBlocked(convKey)) {
      _logger?.log('[FfiChatService] ingestC2cText: dropping blocked sender');
      return false;
    }
    final ms = epochMs ?? DateTime.now().millisecondsSinceEpoch;
    final sequence = _msgIDSequence++;
    final fromUserId =
        isSelf ? (_selfId.isNotEmpty ? _selfId : convKey) : convKey;
    final msgID = '${ms}_${sequence}_$convKey';
    final msg = ChatMessage(
      text: text,
      fromUserId: fromUserId,
      isSelf: isSelf,
      timestamp: DateTime.fromMillisecondsSinceEpoch(ms),
      msgID: msgID,
    );
    _lastByPeer[convKey] = msg;
    if (!isSelf && _activePeerId != convKey && convKey != _selfId) {
      _unreadByPeer.update(convKey, (v) => v + 1, ifAbsent: () => 1);
    }
    _appendHistory(convKey, msg);
    _messages.add(msg);
    return true;
  }

  ChatMessage? _findRecentGroupHistoryMessage(String gid, ChatMessage input) {
    const window = Duration(seconds: 5);
    final list = _messageHistoryPersistence.getCachedList(gid);
    if (list == null || list.isEmpty) return null;

    final alias = toxGroupMessageAliasOf(input);
    if (alias != null) {
      for (final row in list.reversed) {
        if (!row.isSelf && (row.msgID == alias || row.altMsgIds.contains(alias))) {
          return row;
        }
      }
    }
    final firstCandidate = list.length > 20 ? list.length - 20 : 0;
    for (var i = firstCandidate; i < list.length; i++) {
      final row = list[i];
      if (row.isSelf == input.isSelf &&
          row.fromUserId == input.fromUserId &&
          row.text == input.text &&
          row.contentKind == input.contentKind &&
          row.timestamp.difference(input.timestamp).abs() < window &&
          canMergeInboundContentCopies(row, input)) {
        return row;
      }
    }
    return null;
  }

  /// Returns true if we already have a recent group message with the same (gid, from, text).
  /// Used to deduplicate when both conference and group callbacks fire for the same message (tox_conf_*).
  bool _isDuplicateGroupTextMessage(String gid, String from, String text) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    const windowMs = 5000; // 5 seconds

    // Primary: scan the in-memory history tail. After a process restart this
    // is empty until `loadHistory(gid)` runs, so the conference vs group
    // duplicate could slip through the very first delivery — see the
    // _lastByPeer fallback below.
    final list = _messageHistoryPersistence.getCachedList(gid);
    if (list != null && list.isNotEmpty) {
      for (var i = list.length - 1; i >= 0 && i >= list.length - 20; i--) {
        final m = list[i];
        if (m.fromUserId == from &&
            m.text == text &&
            (m.timestamp.millisecondsSinceEpoch - nowMs).abs() < windowMs) {
          return true;
        }
      }
    }

    // Do NOT use _lastByPeer alone as a duplicate signal for groups. In the
    // real NGC path the native advanced-listener and the polled `gtext:` path
    // can race each other: one path may update `_lastByPeer` before the other
    // path materializes history, which would make the very first real inbound
    // group message of the session look like a duplicate and get dropped. The
    // authoritative duplicate check is the cached history tail above.
    return false;
  }

  void _appendHistory(String id, ChatMessage msg) {
    // S29 block enforcement: drop an inbound C2C message from a blocked sender
    // BEFORE it reaches persistence/lastByPeer — a local receive-side hide.
    // This is the single FfiChatService chokepoint for every inbound text/file
    // path (poll `c2c:` + `_onNativeEvent` type 0/20), so one guard covers them
    // all. Self-sends (isSelf) and groups (groupId != null) are never blocked;
    // the binary-replacement hook is guarded separately (it persists directly).
    if (!msg.isSelf && msg.groupId == null && isBlocked(msg.fromUserId)) {
      _logger?.log('[FfiChatService] _appendHistory: dropping blocked sender '
          '${msg.fromUserId.substring(0, msg.fromUserId.length.clamp(0, 8))}..');
      return;
    }
    // Persistence is the single owner of the in-memory list; it also applies
    // the 1000-message memory cap and dedup-by-msgID inside `appendHistory`.
    // Fire-and-forget by design: callers of _appendHistory expect a
    // synchronous void; on-disk save races continue in the background.
    unawaited(_messageHistoryPersistence.appendHistory(id, msg));
    // Also update lastByPeer for immediate access
    _lastByPeer[id] = msg;
  }

  /// Add a locally generated message (e.g. call record) that should appear
  /// in history but is not stored in Tox.
  void addLocalMessage(String userId, ChatMessage msg) {
    final key = normalizeToxId(userId);
    // Persist local synthetic messages (like call records) through the same
    // history pipeline so they survive app restart.
    _appendHistory(key, msg);
  }

  /// All conversation ids (bare, normalized) that currently have persisted
  /// history. Public so the SDK platform's local message search
  /// (`searchLocalMessages`) can enumerate every conversation when no specific
  /// `conversationID` is given — the C++ `SearchLocalMessages` is an empty stub
  /// (history lives here, not in C++), so the search must run Dart-side.
  Set<String> getConversationIds() =>
      _messageHistoryPersistence.getConversationIds();

  /// Rows older than the in-memory history window (see
  /// [MessageHistoryPersistence.loadArchivedHistory]), oldest first. Same id
  /// normalization as [getHistory].
  Future<List<ChatMessage>> getArchivedHistory(String id) async {
    return _messageHistoryPersistence.loadArchivedHistory(
        ConversationIdUtils.normalize(_canonicalSelfAware(id)));
  }

  Future<bool> hasArchivedHistory(String id) async {
    return _messageHistoryPersistence.hasArchivedHistory(
        ConversationIdUtils.normalize(_canonicalSelfAware(id)));
  }

  List<ChatMessage> getHistory(String id) {
    id = _canonicalSelfAware(id);
    // The persistence layer keys every conversation by
    // ConversationIdUtils.normalize (prefix stripped, then cut to 64), so
    // there is exactly one key per conversation and nothing to migrate here.
    // Cutting the raw id to 64 first mangled a prefixed one: `c2c_<pk>`
    // became `c2c_` + 60 hex chars, which normalizes to a different key, so the
    // old migration branch moved the real history to that key and cleared the
    // conversation.
    final normalizedId = ConversationIdUtils.normalize(id);
    final list = _messageHistoryPersistence.getHistory(normalizedId);
    if (list.isEmpty) {
      // Not in memory yet: load it in the background; the next read sees it.
      // The load normalizes (and dedupes) by the same key itself.
      _scheduleHistoryLoad(id);
    }

    return list;
  }

  /// Find userID and groupID from msgID by searching all conversation histories
  /// Returns (userID, groupID) tuple, where one will be null
  (String?, String?) findUserIDAndGroupIDFromMsgID(String msgID) {
    // Search through all conversation histories
    for (final entry in _historyById.entries) {
      final conversationID = entry.key;
      final messages = entry.value;
      // Find message with matching msgID
      try {
        final foundMsg = messages.firstWhere((m) => m.msgID == msgID);
        // Extract userID/groupID from conversationID
        // For C2C: conversationID is the userID
        // For group: conversationID is the groupID
        // Check if it's a group by checking if the message has groupId
        if (foundMsg.groupId != null) {
          return (null, foundMsg.groupId);
        } else {
          // C2C conversation: conversationID is the userID
          return (conversationID, null);
        }
      } catch (_) {
        // Message not found in this conversation, continue searching
        continue;
      }
    }
    return (null, null);
  }

  /// Set auto-accept group invites setting
  /// This updates the FFI global variable that C++ reads before accepting group invites
  void setAutoAcceptGroupInvites(bool enabled) {
    _ffi.setAutoAcceptGroupInvitesNative(
        _ffi.getCurrentInstanceId(), enabled ? 1 : 0);
  }

  /// Get full tox conference ID from groupID
  /// Returns the 64-character hex string conference ID, or null on error
  String? getGroupChatId(String groupID) {
    try {
      final groupIDNative = groupID.toNativeUtf8();
      final buffer = pkgffi.malloc<ffi.Int8>(65); // 64 chars + null terminator
      try {
        final result = _ffi.getGroupChatIdNative(
            _ffi.getCurrentInstanceId(), groupIDNative, buffer, 65);
        if (result == 1) {
          final chatId = buffer.cast<pkgffi.Utf8>().toDartString();

          // Store to persistence for future use (async, don't await)
          if (chatId.isNotEmpty && _prefs != null) {
            unawaited(_prefs!.setGroupChatId(groupID, chatId));
          }

          return chatId;
        }
        return null;
      } finally {
        pkgffi.malloc.free(groupIDNative);
        pkgffi.malloc.free(buffer);
      }
    } catch (e) {
      return null;
    }
  }

  /// Get file transfer info (peerId, fileNumber, instanceId) from msgID.
  /// Returns null fields when no pending transfer can be resolved.
  (String?, int?, int?) getFileTransferInfoFromMsgID(String msgID) {
    // Check if msgID is in the mapping
    if (_msgIDToFileTransfer.containsKey(msgID)) {
      final transfer = _msgIDToFileTransfer[msgID]!;
      return (
        transfer.$1,
        transfer.$2,
        _fileTransferInstanceByMsgID[msgID],
      );
    }
    // If not found in mapping, try to find from history
    // This handles cases where the message was created but mapping wasn't set
    for (final entry in _historyById.entries) {
      final conversationID = entry.key;
      final messages = entry.value;
      try {
        final foundMsg = messages.firstWhere((m) => m.msgID == msgID);
        // Check if this is a file message that's still pending
        if (foundMsg.filePath != null &&
            foundMsg.filePath!.contains('/receiving_')) {
          // This is a pending file message - try to find the file transfer from progress tracking
          for (final progressEntry in _fileReceiveProgress.entries) {
            if (progressEntry.value.msgID == msgID) {
              return (
                progressEntry.key.$1,
                progressEntry.key.$2,
                _fileTransferInstanceByMsgID[msgID],
              );
            }
          }
        }
      } catch (_) {
        continue;
      }
    }
    return (null, null, null);
  }

  /// Accept file transfer by msgID
  /// This is called when UIKit's download button is clicked
  Future<void> acceptFileTransferByMsgID(String msgID) async {
    final transferInfo = getFileTransferInfoFromMsgID(msgID);
    final peerId = transferInfo.$1;
    final fileNumber = transferInfo.$2;

    if (peerId == null || fileNumber == null) {
      throw Exception('File transfer not found for msgID: $msgID');
    }

    try {
      await acceptFileTransfer(
        peerId,
        fileNumber,
        instanceId: transferInfo.$3,
      );
    } on FileControlException catch (e) {
      // Checklist M5: refused because the file cannot fit. Tell the user and
      // keep the offer pending (no native cancel) so they can free space and
      // tap download again.
      final reason = e.receiveFailureReason;
      if (reason != null) {
        _emitReceiveFailure(peerId, fileNumber, reason, msgID: msgID);
      }
      rethrow;
    }
  }

  /// Clear C2C chat history for a user
  /// This is called by UIKit when user clicks "Clear Chat History" in profile page
  /// This deletes the persisted history file (JSON) but does NOT delete actual media files
  /// (images, videos, audio, documents) that may be referenced in the messages
  Future<void> clearC2CHistory(String userID) async {
    final peer = ConversationIdUtils.normalize(_canonicalSelfAware(userID));
    await _clearConversationHistory(peer, unreadKey: peer);
  }

  /// Clear persisted group messages and the matching conversation preview.
  Future<void> clearGroupHistory(String groupID) async {
    await _clearConversationHistory(groupID, unreadKey: _unreadKey(groupID));
  }

  Future<void> _clearConversationHistory(
    String historyKey, {
    required String unreadKey,
  }) async {
    final previousPreview = _lastByPeer[historyKey];
    await _messageHistoryPersistence.clearHistory(historyKey);
    if (identical(_lastByPeer[historyKey], previousPreview)) {
      _lastByPeer.remove(historyKey);
      _unreadByPeer.remove(unreadKey);
      return;
    }
    // The clear's synchronous cut emptied the cache. Its live rows now
    // belong to messages that arrived during the durable delete.
    final isActive = _activePeerId == unreadKey || _activePeerId == historyKey;
    _unreadByPeer[unreadKey] = isActive
        ? 0
        : (_historyById[historyKey]?.where((m) => !m.isSelf && !m.isRead).length ?? 0);
  }

  /// Delete friend
  /// This is called by UIKit when user clicks "Delete" in profile page
  Future<void> deleteFriend(String userID) async {
    // Before any local cleanup: that cleanup runs even when the native delete
    // fails (as it always would for the own key) and would wipe the notes.
    _refuseSelf(userID, 'userID');
    try {
      // Normalize userID to 64 characters (Tox public key length)
      final normalizedUserID = _normalizeFriendId(userID);

      final pu = normalizedUserID.toNativeUtf8();
      final result = _ffi.deleteFriend(pu);
      pkgffi.malloc.free(pu);

      if (result != 1) {
        // Even if FFI returns failure, we should still clean up local state
        // This handles cases where the friend was already deleted or not found in Tox
      }

      // Remove from local friends persistence (always do this, even if FFI failed)
      // First, reload to ensure we have the latest state
      final localFriends = await _prefs?.getLocalFriends() ?? <String>{};
      final beforeCount = localFriends.length;
      // Normalize all IDs in the set for consistent comparison
      final normalizedLocalFriends =
          localFriends.map((uid) => normalizeToxId(uid)).toSet();
      normalizedLocalFriends.remove(normalizedUserID);
      // Also try removing the original userID if different
      if (normalizedUserID != userID) {
        final normalizedOriginalUserID = normalizeToxId(userID);
        normalizedLocalFriends.remove(normalizedOriginalUserID);
      }
      // Convert back to Set<String> for storage (keep normalized IDs)
      final updatedLocalFriends = normalizedLocalFriends.toSet();
      final afterCount = updatedLocalFriends.length;
      await _prefs?.setLocalFriends(updatedLocalFriends);
      // Wait a bit longer to ensure SharedPreferences write and reload have completed
      // Increased delay to ensure disk write is fully persisted
      await Future.delayed(const Duration(milliseconds: 500));
      // Verify the deletion was successful by reloading
      final verifyLocalFriends = await _prefs?.getLocalFriends() ?? <String>{};
      final verifyNormalizedLocalFriends =
          verifyLocalFriends.map((uid) => normalizeToxId(uid)).toSet();
      final normalizedForVerify = normalizeToxId(normalizedUserID);
      if (verifyNormalizedLocalFriends.contains(normalizedForVerify)) {
        // Retry removal with additional delay
        verifyNormalizedLocalFriends.remove(normalizedForVerify);
        await _prefs?.setLocalFriends(verifyNormalizedLocalFriends.toSet());
        await Future.delayed(const Duration(milliseconds: 200));
        // Verify again
        final verifyLocalFriends2 =
            await _prefs?.getLocalFriends() ?? <String>{};
        final verifyNormalizedLocalFriends2 =
            verifyLocalFriends2.map((uid) => normalizeToxId(uid)).toSet();
        if (verifyNormalizedLocalFriends2.contains(normalizedForVerify)) {
        } else {}
      } else {}

      // Clear chat history for this friend
      await clearC2CHistory(normalizedUserID);
      if (normalizedUserID != userID) {
        await clearC2CHistory(userID);
      }
    } catch (e, stackTrace) {
      rethrow;
    }
  }

  /// Delete messages by their IDs.
  ///
  /// Matches by the message's stored [ChatMessage.msgID] (the value written by
  /// `_appendHistory` of the form `'${timestamp}_${sequence}_${from}'`, or by
  /// `MessageIdGenerator` for outbound sends). Falls back to the legacy
  /// two-component reconstruction `'${timestamp}_${fromUserId}'` only for
  /// records persisted before msgID was attached, so old data is still
  /// deletable. Updates `MessageHistoryPersistence`'s in-memory cache for
  /// every modified conversation so reads do not repopulate stale data.
  ///
  /// Also refreshes the conversation-preview state (`_lastByPeer`,
  /// `_unreadByPeer`) for every conversation whose messages changed, because
  /// the conversation-list builder reads `lastMessages[peerId]` and the
  /// per-peer unread counter directly. Without this refresh, deleting the
  /// final message of a conversation leaves the sidebar showing the deleted
  /// message as the preview until a new message arrives or the app reloads
  /// (the same pattern already used by `_cleanIncompleteFileTransfersOnInit`).
  ///
  /// Returns the number of messages deleted.
  Future<int> deleteMessages(List<String> msgIDs) async {
    if (msgIDs.isEmpty) return 0;
    final msgIDSet = msgIDs.toSet();
    int deletedCount = 0;

    // Every identity of every row removed from memory. A crash between an
    // archive append and the main-file rewrite leaves one row in BOTH files,
    // so the archive has to be swept for the rows we just deleted in memory
    // too — not only for the ids that matched nothing (pre-fix: once the
    // tombstone cleared, the archived copy came back as a message the user
    // had deleted). It doubles as the "already counted" set below.
    final removedIdentities = <String>{};
    bool matches(ChatMessage msg) {
      final id = msg.msgID;
      if (id != null && id.isNotEmpty) {
        // Primary id OR an absorbed cross-path alias: in hybrid mode UIKit can
        // hold the native `msg_...` id while the row is stored under the
        // poll-minted one (or vice versa). A primary-only match reported
        // success, removed nothing, and the bubble came back on reopen.
        if (msgIDSet.contains(id)) return true;
        for (final alias in msg.altMsgIds) {
          if (msgIDSet.contains(alias)) return true;
        }
        return false;
      }
      // Legacy fallback: pre-msgID records used (timestamp, fromUserId).
      final legacy =
          '${msg.timestamp.millisecondsSinceEpoch}_${msg.fromUserId}';
      return msgIDSet.contains(legacy);
    }

    final queued = _offlineQueuePersistence.queuedMsgIDs(dispatchableOnly: true);
    if (queued.isNotEmpty &&
        (msgIDSet.any(queued.contains) ||
            _historyById.values.any((rows) => rows.any(
                (row) => matches(row) &&
                    MessageHistoryPersistence.identitiesOf(row)
                        .any(queued.contains))))) {
      throw QueuedMessageDeletionError();
    }

    // Iterate over a key snapshot because a concurrent history load can add
    // another conversation while a deletion waits for storage.
    for (final conversationId in _historyById.keys.toList()) {
      final removedRows = await _messageHistoryPersistence.removeCachedMessages(
        conversationId,
        matches,
      );
      if (removedRows.isEmpty) continue;
      deletedCount += removedRows.length;
      for (final row in removedRows) {
        removedIdentities.addAll(MessageHistoryPersistence.identitiesOf(row));
      }

      final remaining = _historyById[conversationId];
      final groupID = removedRows.first.groupId;
      final unreadKey = groupID == null ? conversationId : _unreadKey(groupID);
      if (remaining == null || remaining.isEmpty) {
        _lastByPeer.remove(conversationId);
        _unreadByPeer.remove(unreadKey);
        continue;
      }

      ChatMessage newest = remaining.first;
      var unread = 0;
      for (final row in remaining) {
        if (row.timestamp.isAfter(newest.timestamp)) newest = row;
        if (!row.isSelf && !row.isRead) unread++;
      }
      _lastByPeer[conversationId] = newest;
      if (_activePeerId == unreadKey || _activePeerId == conversationId) {
        _unreadByPeer[unreadKey] = 0;
      } else if (unread > 0) {
        _unreadByPeer[unreadKey] = unread;
      } else {
        _unreadByPeer.remove(unreadKey);
      }
    }

    // The archive is swept for EVERY requested id — including the ones that
    // matched in memory, whose archived copy would otherwise survive the
    // delete — plus every alias the removed rows carried (the archived copy
    // may predate an absorbed id). Ids that matched nothing in memory may
    // belong to rows that already moved to a conversation's archive (older
    // than the in-memory window), including conversations with NO in-memory
    // rows left, which the in-memory conversation list does not name. A failed
    // archive rewrite propagates: the platform then reports the delete as not
    // performed.
    final archiveTargets = <String>{...msgIDSet, ...removedIdentities};
    if (archiveTargets.isNotEmpty) {
      final archivedRows = await _messageHistoryPersistence
          .removeArchivedRowsEverywhere(archiveTargets);
      for (final row in archivedRows) {
        // Only a row that was NOT already counted from memory is a further
        // deletion; an archived duplicate of one we just removed is the same
        // logical message.
        if (MessageHistoryPersistence.identitiesOf(row)
            .any(removedIdentities.contains)) {
          continue;
        }
        deletedCount++;
      }
    }

    // `_messages` is a broadcast StreamController, not a List — there is no
    // historical buffer to clean. The previous `_messages is List` block was
    // a no-op left from an earlier shape. Intentionally drop it: the new
    // msgID-aware match above is also what would have been needed here.
    return deletedCount;
  }

  /// Normalizes a Tox friend ID to 64 characters (public key length).
  /// Tox friend IDs are 64 characters (public key, 32 bytes in hex).
  /// If the ID is 76 characters (full address), extracts the first 64 characters (public key).
  /// If longer, extracts only the first 64 characters.
  /// If shorter, returns as is (might be a partial ID or different format).
  String _normalizeFriendId(String id) => normalizeToxId(id);

  static void _validateTextTransportPayload(String payload) {
    if (payload.contains('\u0000')) {
      throw _InvalidTextTransportPayload(
        'Text payload must not contain U+0000.',
      );
    }
  }

  static void _validateOutgoingText(
    ({String text, ChatMessageContentKind contentKind}) outgoing,
  ) {
    _validateTextTransportPayload(outgoing.text);
    if (outgoing.contentKind == ChatMessageContentKind.action &&
        outgoing.text.isEmpty) {
      throw _InvalidTextTransportPayload(
        'ACTION payload must not be empty.',
      );
    }
  }

  /// The SELF identity for WIRE control payloads (receipts / reactions):
  /// peers validate `sender == envelope sender` (the Tox pubkey), and
  /// `_selfId` is only the LOGIN ALIAS — on Android it is the literal
  /// 'FlutterUIKitClient', which made every receipt fail the peer's
  /// validator silently (measured 2026-08-31: 'Rejected malformed typed
  /// c2cbin receipt' on every receipt — receipts NEVER applied on Android).
  String _wireSelfSender() => normalizeToxId(getSelfToxId() ?? _selfId);

  /// SHA-256 hex over the FIRST 1024 UTF-8 bytes of the wire text — the
  /// CONTENT correlator C2C hash-echo receipts carry (`bind:<hash>` in the
  /// free-form msgID field). Prefix-bounded so native FRAGMENTATION (texts
  /// split above ~1322 bytes arrive as separate messages) still correlates:
  /// fragment 1 shares the full text's first KiB, so its receipt flips the
  /// sender's row; later fragments' receipts simply miss. The digest itself
  /// stays full-length.
  static String _c2cTextHash(String text) {
    final bytes = utf8.encode(text);
    final bounded = bytes.length > 1024 ? bytes.sublist(0, 1024) : bytes;
    return sha256.convert(bounded).toString();
  }

  /// Receipt-path diagnostics (read through l3_dump_state.receiptDiag):
  /// deterministic cross-instance evidence — device log files rotate away
  /// under campaign retries.
  ///
  /// The `group*` half is the same evidence for the GROUP leg, whose receipts
  /// never travel the C2C control transport: `groupReceiptsIn` counts every
  /// group receipt that reached Dart (kept as-is — the native replay filter is
  /// asserted through it), and the rest are the send side and the resolution
  /// side. Zero-initialised so a scenario can assert a DELTA without having to
  /// tell "absent" from "still zero".
  final Map<String, int> receiptDiag = {
    'receiptsHashOut': 0,
    'receiptsLocalOut': 0,
    'receiptsIn': 0,
    'receiptsRowMatched': 0,
    // Group leg. `Out` counts every group receipt the native side accepted for
    // sending, `ReadOut` the 'read' subset (the product trigger's own
    // evidence), `RowMatched` the receipts that resolved to one of OUR rows,
    // `DroppedNoPeer` the sends the native side refused because the author is
    // not a live NGC peer, and `QueuedOffline` the ones that refusal parked in
    // the pending queue for that author's return.
    'groupReceiptsIn': 0,
    'groupReceiptsOut': 0,
    'groupReceiptsReadOut': 0,
    'groupReceiptsRowMatched': 0,
    'groupReceiptsDroppedNoPeer': 0,
    'groupReceiptsQueuedOffline': 0,
    'groupReceiptsFlushedOnline': 0,
  };
  void _bumpDiag(String k) => receiptDiag[k] = (receiptDiag[k] ?? 0) + 1;

  /// The C2C PEER a SELF row belongs to (the conversation key its list
  /// lives under), or null. Rare-path helper for the platform's read-receipt
  /// synthesis — UIKit keys its message map by the PEER id, and a self row's
  /// fromUserId is SELF.
  String? c2cPeerOfSelfRow(String msgID) {
    if (msgID.isEmpty) return null;
    for (final entry in _historyById.entries) {
      final key = entry.key;
      if (key.length != 64 || _knownGroups.contains(key)) continue;
      for (final msg in entry.value) {
        if (msg.isSelf &&
            (msg.msgID == msgID || msg.altMsgIds.contains(msgID))) {
          return key;
        }
      }
    }
    return null;
  }

  /// C2C history row by primary or alias id (altMsgIds carries the NATIVE
  /// send id and cross-path merge aliases).
  ChatMessage? _findC2cRow(String peerId, String msgID) {
    final history =
        _historyById[_normalizeFriendId(peerId)] ?? _historyById[peerId];
    if (history == null) return null;
    for (var i = history.length - 1; i >= 0; i--) {
      final msg = history[i];
      if (msg.msgID == msgID || msg.altMsgIds.contains(msgID)) return msg;
    }
    return null;
  }

  /// Unmatched toxcore delivery ACKs: an ACK can race the row append right
  /// after a synchronous send — buffer briefly, drained on append.
  final List<({String peer, String nativeMsgID, DateTime expires})>
      _unmatchedDeliveryAcks = [];

  /// Resolve a toxcore delivery ACK (NATIVE msg id) to the sender's own row
  /// via the altMsgIds alias recorded at send time, and flip isReceived —
  /// the genuine DELIVERED signal (the READ leg rides hash-echo receipts).
  void applyNativeDeliveryAck(String peerUserID, String nativeMsgID) {
    if (nativeMsgID.isEmpty) return;
    final peer = _normalizeFriendId(peerUserID);
    final history = _historyById[peer];
    if (history != null) {
      for (var i = history.length - 1; i >= 0; i--) {
        final msg = history[i];
        if (msg.isSelf && msg.altMsgIds.contains(nativeMsgID)) {
          // A cancelled row was never sent: an ACK cannot be about it.
          if (msg.isCancelled) return;
          if (!msg.isReceived || msg.isFailed) {
            // Delivered: whatever an earlier attempt recorded, it did not fail.
            final updated = msg.copyWith(isReceived: true, isFailed: false);
            history[i] = updated;
            if (msg.isFailed) _reportFailureCleared(msg.msgID);
            unawaited(_saveHistory(peer));
            _messages.add(updated);
          }
          return;
        }
      }
    }
    final now = DateTime.now();
    _unmatchedDeliveryAcks.removeWhere((e) => e.expires.isBefore(now));
    if (_unmatchedDeliveryAcks.length >= 16) {
      _unmatchedDeliveryAcks.removeAt(0);
    }
    _unmatchedDeliveryAcks.add((
      peer: peer,
      nativeMsgID: nativeMsgID,
      expires: now.add(const Duration(seconds: 10)),
    ));
  }

  void _drainUnmatchedDeliveryAcks(String peer) {
    if (_unmatchedDeliveryAcks.isEmpty) return;
    final now = DateTime.now();
    _unmatchedDeliveryAcks.removeWhere((e) => e.expires.isBefore(now));
    final pending =
        _unmatchedDeliveryAcks.where((e) => e.peer == peer).toList();
    for (final e in pending) {
      _unmatchedDeliveryAcks.remove(e);
      applyNativeDeliveryAck(e.peer, e.nativeMsgID);
    }
  }

  /// _ex send: like [_sendC2cTextByKindChecked] but returns the NATIVE msg
  /// id (null when the loaded native lib predates the _ex exports — the
  /// send then falls back to the classic path, losing only the delivery
  /// alias).
  String? _sendC2cTextByKindCheckedEx(
    String normalizedPeerId,
    String text,
    ChatMessageContentKind contentKind,
  ) {
    try {
      return _sendC2cNativeCheckedEx(
        normalizedPeerId,
        text,
        action: contentKind == ChatMessageContentKind.action,
      );
    } on _TextTransportSendError {
      rethrow;
    } on _InvalidTextTransportPayload {
      rethrow;
    } on Object {
      _sendC2cTextByKindChecked(normalizedPeerId, text, contentKind);
      return null;
    }
  }

  ({String? nativeId, bool queued})? _sendAnnotatedTextChecked(
    String recipient,
    String text,
    ChatMessageContentKind contentKind,
    String? data, {
    required bool group,
  }) {
    // An old queue file can contain arbitrary sender-local metadata. Preserve
    // its text even if that value is too large or not a valid wire annotation.
    if (data == null || !_validAnnotation(data)) return null;
    final SendAnnotatedText? send;
    try {
      send = _ffi.sendAnnotatedText;
    } on Object {
      // Older native library or a test double with no annotated-send export.
      return null;
    }
    if (send == null) return null;
    _validateTextTransportPayload(text);
    final to = recipient.toNativeUtf8();
    final body = text.toNativeUtf8();
    final annotation = data.toNativeUtf8();
    final out = pkgffi.malloc.allocate<ffi.Int8>(128);
    try {
      final result = send(to, body, annotation, group ? 1 : 0,
          contentKind == ChatMessageContentKind.action ? 1 : 0, out, 128);
      if (result != 1 && result != 2) {
        throw _TextTransportSendError('Annotated text send failed (rc=$result)');
      }
      final id = out.cast<pkgffi.Utf8>().toDartString();
      return (nativeId: id.isEmpty ? null : id, queued: result == 2);
    } finally {
      pkgffi.malloc.free(to);
      pkgffi.malloc.free(body);
      pkgffi.malloc.free(annotation);
      pkgffi.malloc.free(out);
    }
  }

  String? _sendC2cNativeCheckedEx(
    String normalizedPeerId,
    String text, {
    required bool action,
  }) {
    _validateTextTransportPayload(text);
    if (action && text.isEmpty) {
      throw _InvalidTextTransportPayload('ACTION payload must not be empty.');
    }
    final pto = normalizedPeerId.toNativeUtf8();
    final pmsg = text.toNativeUtf8();
    final out = pkgffi.malloc.allocate<ffi.Int8>(128);
    try {
      final result = action
          ? _ffi.sendC2CActionEx(pto, pmsg, out, 128)
          : _ffi.sendTextEx(pto, pmsg, out, 128);
      if (result != 1) {
        throw _TextTransportSendError(
          'send${action ? 'C2CActionEx' : 'TextEx'} failed (rc=$result) '
          'for $normalizedPeerId',
        );
      }
      final id = out.cast<pkgffi.Utf8>().toDartString();
      return id.isEmpty ? null : id;
    } finally {
      pkgffi.malloc.free(pto);
      pkgffi.malloc.free(pmsg);
      pkgffi.malloc.free(out);
    }
  }

  void _sendC2cTextNativeChecked(String normalizedPeerId, String text) {
    _validateTextTransportPayload(text);
    final pto = normalizedPeerId.toNativeUtf8();
    final pmsg = text.toNativeUtf8();
    final int result;
    try {
      result = _ffi.sendText(pto, pmsg);
    } finally {
      pkgffi.malloc.free(pto);
      pkgffi.malloc.free(pmsg);
    }
    if (result != 1) {
      throw _TextTransportSendError(
        'sendText failed (rc=$result) for $normalizedPeerId',
      );
    }
  }

  void _sendC2cActionNativeChecked(
    String normalizedPeerId,
    String action,
  ) {
    _validateTextTransportPayload(action);
    if (action.isEmpty) {
      throw _InvalidTextTransportPayload('ACTION payload must not be empty.');
    }
    final pto = normalizedPeerId.toNativeUtf8();
    final pmsg = action.toNativeUtf8();
    final int result;
    try {
      result = _ffi.sendC2CAction(pto, pmsg);
    } finally {
      pkgffi.malloc.free(pto);
      pkgffi.malloc.free(pmsg);
    }
    if (result != 1) {
      throw _TextTransportSendError(
        'sendC2CAction failed (rc=$result) for $normalizedPeerId',
      );
    }
  }

  void _sendC2cTextByKindChecked(
    String normalizedPeerId,
    String text,
    ChatMessageContentKind contentKind,
  ) {
    if (contentKind == ChatMessageContentKind.action) {
      _sendC2cActionNativeChecked(normalizedPeerId, text);
    } else {
      _sendC2cTextNativeChecked(normalizedPeerId, text);
    }
  }

  void _sendGroupTextNativeChecked(String groupId, String text) {
    _validateTextTransportPayload(text);
    final pg = groupId.toNativeUtf8();
    final pt = text.toNativeUtf8();
    final int result;
    try {
      result = _ffi.sendGroupText(pg, pt);
    } finally {
      pkgffi.malloc.free(pg);
      pkgffi.malloc.free(pt);
    }
    if (result != 1) {
      throw _TextTransportSendError(
        'sendGroupText failed (rc=$result) for $groupId',
      );
    }
  }

  void _sendGroupActionNativeChecked(String groupId, String action) {
    _validateTextTransportPayload(action);
    if (action.isEmpty) {
      throw _InvalidTextTransportPayload('ACTION payload must not be empty.');
    }
    final pg = groupId.toNativeUtf8();
    final pt = action.toNativeUtf8();
    final int result;
    try {
      result = _ffi.sendGroupAction(pg, pt);
    } finally {
      pkgffi.malloc.free(pg);
      pkgffi.malloc.free(pt);
    }
    if (result != 1) {
      throw _TextTransportSendError(
        'sendGroupAction failed (rc=$result) for $groupId',
      );
    }
  }

  /// The cross-peer alias for the group message just sent from this thread,
  /// or null when the route produced no Tox_Group_Message_Id (conference, or
  /// a native library predating the export). Must be called immediately after
  /// the synchronous send — the underlying value is thread-local and describes
  /// only the most recent send.
  String? _groupSendAlias(String groupId) {
    final int pseudoId;
    final String selfGroupKey;
    try {
      pseudoId = _ffi.lastGroupSendMessageId();
      selfGroupKey = _ffi.lastGroupSendSelfKey().toDartString();
    } on ArgumentError {
      // Older native library without the exports: no alias, everything else
      // keeps working exactly as before.
      return null;
    }
    if (pseudoId < 0 || selfGroupKey.isEmpty) return null;
    // Scope by the PER-GROUP key, which is what receivers see as the sender of
    // this message; our long-term Tox ID would produce an alias no peer could
    // reproduce.
    return groupMessageAlias(
      groupId: groupId,
      senderPk: selfGroupKey,
      pseudoMsgId: pseudoId,
    );
  }

  /// Whether a text sent to [groupId] right now can reach anyone (see
  /// `tim2tox_ffi_group_wire_ready`). Unknown groups and anything that cannot
  /// be asked (older native lib, a test double) count as ready, so the send
  /// proceeds and fails — or succeeds — exactly as it did before.
  bool _groupWireReady(String groupId) {
    final override = debugGroupWireReadyOverride;
    if (override != null) return override(groupId);
    final p = groupId.toNativeUtf8();
    try {
      return _ffi.groupWireReady(p) != 0;
    } on Object {
      return true;
    } finally {
      pkgffi.malloc.free(p);
    }
  }

  void _sendGroupTextByKindChecked(
    String groupId,
    String text,
    ChatMessageContentKind contentKind,
  ) {
    if (contentKind == ChatMessageContentKind.action) {
      _sendGroupActionNativeChecked(groupId, text);
    } else {
      _sendGroupTextNativeChecked(groupId, text);
    }
  }

  String _detectKind(String path) {
    final p = path.toLowerCase();
    // .heif is the other extension HEIF stills use (e.g. macOS exports).
    const img = [
      '.png',
      '.jpg',
      '.jpeg',
      '.gif',
      '.webp',
      '.bmp',
      '.heic',
      '.heif',
    ];
    // P2-1: previously missed common Windows/legacy mobile container
    // formats; UIKit was rendering these as generic file attachments.
    const vid = [
      '.mp4',
      '.mov',
      '.m4v',
      '.webm',
      '.mkv',
      '.avi',
      '.wmv',
      '.flv',
      '.mpeg',
      '.mpg',
      '.3gp',
      '.ts',
      '.m2ts',
    ];
    const aud = ['.mp3', '.wav', '.m4a', '.aac', '.ogg', '.flac'];
    for (final e in img) {
      if (p.endsWith(e)) return 'image';
    }
    for (final e in vid) {
      if (p.endsWith(e)) return 'video';
    }
    for (final e in aud) {
      if (p.endsWith(e)) return 'audio';
    }
    return 'file';
  }

  Future<void> sendTyping(String peerId, bool on) async {
    if (isSelfPeer(peerId)) return; // self conversation: local-only
    // Normalize to 64 chars (public key) - FFI set_typing expects exactly 64 hex chars
    final normalizedPeerId = _normalizeFriendId(peerId);
    final p = normalizedPeerId.toNativeUtf8();
    _ffi.setTyping(p, on ? 1 : 0);
    pkgffi.malloc.free(p);
  }

  Future<String?> createGroup(String name, {String groupType = 'group'}) async {
    final trimmed = name.trim();
    // Every native buffer is released in the `finally`, whatever throws (the
    // retired-id sync, the create call, the id decode); the awaited
    // prefs/history work below runs only after they are all freed.
    final String? gid;
    final pname = trimmed.toNativeUtf8();
    final ptype = groupType.toNativeUtf8();
    final buf = pkgffi.malloc.allocate<ffi.Int8>(256);
    try {
      _syncRetiredGroupIdMaxToNative();
      final n = _ffi.createGroup(pname, ptype, buf, 256);
      gid = n > 0 ? buf.cast<pkgffi.Utf8>().toDartString() : null;
    } finally {
      pkgffi.malloc.free(pname);
      pkgffi.malloc.free(ptype);
      pkgffi.malloc.free(buf);
    }
    if (gid != null) {
      _knownGroups.add(gid);
      // Remove from quit groups if it was previously quit (in case of group ID reuse)
      _quitGroups.remove(gid);
      await _prefs?.removeQuitGroup(gid);
      // Clear history for this group ID to prevent loading old messages
      // This is important when group IDs are reused (e.g., IRC channels)
      await clearGroupHistory(gid);
      await _persistKnownGroups(); // This will call _syncKnownGroupsToNative()
      return gid;
    }
    return null;
  }

  // --- Group invites awaiting an answer (auto-accept off) -------------------

  // SESSION-scoped, unlike the service's other (object-lifetime) streams:
  // [dispose] closes them — completing every listener of the ending session —
  // and [init] reopens them via [_reopenSessionStreams], so a service object
  // that is re-inited (init -> login -> startPolling after a dispose) delivers
  // invites and join refusals again instead of dropping them on a closed
  // controller. Listeners subscribe through the getters AFTER init, which
  // hand out the current session's stream.
  StreamController<void> _pendingGroupInvitesChangedCtrl =
      StreamController<void>.broadcast();

  StreamController<GroupJoinFailure> _groupJoinFailuresCtrl =
      StreamController<GroupJoinFailure>.broadcast();

  void _reopenSessionStreams() {
    if (_pendingGroupInvitesChangedCtrl.isClosed) {
      _pendingGroupInvitesChangedCtrl = StreamController<void>.broadcast();
    }
    if (_groupJoinFailuresCtrl.isClosed) {
      _groupJoinFailuresCtrl = StreamController<GroupJoinFailure>.broadcast();
    }
  }

  /// Joins the group refused (wrong/missing password, full, ...). A join
  /// started this session has already been dropped when this fires; an
  /// [GroupJoinFailure.established] group is kept, history and all.
  Stream<GroupJoinFailure> get groupJoinFailures =>
      _groupJoinFailuresCtrl.stream;

  /// Called by the platform's native-callback handler: the group refused our
  /// join. A join started this session never became membership, so it is
  /// dropped like a leave. An [established] group — one we already held,
  /// refused on reconnect (password set since, group full) — is kept with
  /// its history: dropping it on the peer's say-so would destroy the user's
  /// only copy. Either way the UI is told why.
  Future<void> handleGroupJoinFailed(String groupId, String chatId,
      String reason, {bool established = false, String inviteId = ''}) async {
    if (_sessionClosed) return;
    // Only a group we actually recorded is dropped: a refused invite-join is
    // still under its temporary invite alias, which Dart never knew.
    if (!established && _knownGroups.contains(groupId)) {
      await cleanupGroupState(groupId);
    }
    // An invite accepted but never confirmed is the way to retry the join.
    await _returnJoiningInviteAfterRefusal(chatId);
    if (_groupJoinFailuresCtrl.isClosed) return;
    _groupJoinFailuresCtrl.add(GroupJoinFailure(
      groupId: groupId,
      chatId: chatId,
      reason: GroupJoinFailure.reasonFromWire(reason),
      established: established,
      inviteId: inviteId,
    ));
  }

  /// Fires whenever [getPendingGroupInvites] may have changed (a new invite
  /// arrived, or one was accepted / declined here).
  Stream<void> get pendingGroupInvitesChanged =>
      _pendingGroupInvitesChangedCtrl.stream;

  /// Called by the platform's native-callback handler when an invite lands.
  void notifyPendingGroupInvitesChanged() {
    if (_sessionClosed || _pendingGroupInvitesChangedCtrl.isClosed) return;
    unawaited(_persistPendingGroupInvites());
    _pendingGroupInvitesChangedCtrl.add(null);
  }

  /// Account-scoped (the injected preferences are), survives restarts.
  static const String _kPendingGroupInvites = 'pending_group_invites_v1';

  /// Invites the user ACCEPTED whose join toxcore has not confirmed yet
  /// (invite id -> invite). Native drops an accepted invite from its pending
  /// list at accept time, but an NGC join is asynchronous: until the group's
  /// self-join is confirmed the invite is the only way back in (a private
  /// group cannot be entered by chat id). Persisted next to the unanswered
  /// ones with `joining: true`, so a process death before the confirmation —
  /// or before a refusal is reported — does not lose it. Dropped on the
  /// confirmed self-join ([_confirmJoiningInvites]), or when native hands the
  /// invite back as unanswered (refused join).
  final Map<String, PendingGroupInvite> _joiningInvites = {};

  /// Serializes [_persistPendingGroupInvites]: each run snapshots native +
  /// [_joiningInvites] and writes the whole list, so two overlapping runs
  /// could otherwise land an OLDER snapshot last.
  Future<void> _pendingInvitesPersistTail = Future<void>.value();

  /// Latched by [dispose] once the queued invite writes have drained, BEFORE
  /// native goes away: a later run would read native's (then empty) invite
  /// list and erase the persisted copy.
  bool _groupInvitePersistClosed = false;

  /// The chat id (64 hex, lower case) an NGC invite leads to — its cookie is
  /// the invite data, which starts with the chat id (gc_accept_invite). Null
  /// for a conference invite: a conference join completes synchronously in
  /// native (no later confirmation or refusal), so it never waits here.
  static String? _inviteChatId(PendingGroupInvite invite) {
    if (invite.kind != 'group' || invite.cookieHex.length < 64) return null;
    return invite.cookieHex.substring(0, 64).toLowerCase();
  }

  /// A group we hold whose stored chat id is the one [invite] leads to.
  Future<String?> _heldGroupForInvite(PendingGroupInvite invite) async {
    final chatId = _inviteChatId(invite);
    final prefs = _prefs;
    if (chatId == null || prefs == null) return null;
    for (final groupId in _knownGroups.toList()) {
      final stored = await prefs.getGroupChatId(groupId);
      if (stored != null && stored.toLowerCase() == chatId) return groupId;
    }
    return null;
  }

  /// Native keeps unanswered invites in memory only, and a mobile OS kills
  /// the app routinely. An NGC/conference invite cookie does not expire — it
  /// only needs the inviter online at accept time — so keep a copy and hand
  /// it back to native on the next start ([_restorePendingGroupInvites]).
  Future<void> _persistPendingGroupInvites() {
    if (_sessionClosed) return Future<void>.value();
    final run = _pendingInvitesPersistTail
        .then((_) => _persistPendingGroupInvitesNow());
    _pendingInvitesPersistTail = run.catchError((Object _) {});
    return run;
  }

  Future<void> _persistPendingGroupInvitesNow() async {
    final prefs = _prefs;
    if (prefs == null || _groupInvitePersistClosed) return;
    try {
      // Native's own list, not the session-gated getter: see
      // [_readPendingGroupInvitesFromNative]. Null means "could not read" —
      // leave the persisted copy alone rather than erasing it.
      final native = _readPendingGroupInvitesFromNative();
      if (native == null) return;
      final entries = _pendingInviteEntries(native);
      if (entries.isEmpty) {
        await prefs.remove(_scopedKey(_kPendingGroupInvites));
      } else {
        await prefs.setString(
            _scopedKey(_kPendingGroupInvites), jsonEncode(entries));
      }
    } catch (e, st) {
      _logger?.logError(
          '[FfiChatService] persisting pending group invites failed', e, st);
    }
  }

  /// What [_persistPendingGroupInvites] writes: native's unanswered invites
  /// plus the accepted-but-unconfirmed ones. An accepted invite native lists
  /// again was handed back (the join was refused): it is unanswered again.
  List<Map<String, dynamic>> _pendingInviteEntries(
      List<PendingGroupInvite> native) {
    for (final invite in native) {
      _joiningInvites.remove(invite.id);
    }
    return [
      for (final i in native) i.toJson(),
      for (final i in _joiningInvites.values) {...i.toJson(), 'joining': true},
    ];
  }

  /// Test seam for [_pendingInviteEntries].
  List<Map<String, dynamic>> debugPendingInviteEntriesForTest(
          List<PendingGroupInvite> native) =>
      _pendingInviteEntries(native);

  /// Test seam: record [invite] as accepted and awaiting confirmation.
  void debugMarkInviteJoiningForTest(PendingGroupInvite invite) =>
      _joiningInvites[invite.id] = invite;

  /// Test seam: run one persist pass, the way a write queued before dispose
  /// resumes after it.
  Future<void> debugPersistPendingGroupInvitesNowForTest() =>
      _persistPendingGroupInvitesNow();

  /// Test seam: stand in for native's invite list (no Tox session in a unit
  /// test). Returning null means "could not read".
  List<PendingGroupInvite>? Function()? debugNativePendingInvitesOverride;

  /// Test seam: close the session WITHOUT the rest of dispose, reproducing the
  /// window in which `_sessionClosed` is already set while the invite writes
  /// queued before it are still draining.
  void debugCloseSessionForTest() => _sessionClosed = true;

  /// A self-join for [groupId]: once toxcore has CONFIRMED it (the group is
  /// connected — native also posts a provisional self-join right after the
  /// accept, before any peer answered), the accepted invite that led here is
  /// done. [chatId] overrides the native lookup (tests).
  Future<void> _confirmJoiningInvites(String groupId, {String? chatId}) async {
    if (_joiningInvites.isEmpty) return;
    final resolved = (chatId ?? _liveGroupChatId(groupId))?.toLowerCase();
    if (resolved == null || resolved.isEmpty) return;
    if (chatId == null && !_groupJoinConfirmed(groupId)) return;
    final before = _joiningInvites.length;
    _joiningInvites
        .removeWhere((_, invite) => _inviteChatId(invite) == resolved);
    if (_joiningInvites.length != before) {
      await _persistPendingGroupInvites();
    }
  }

  /// Strictly "native reports the group wire-ready": toxcore's sync
  /// handshake is done (its own self-join) and a peer is confirmed. Unlike
  /// [_groupWireReady], an unknown group or an older library is NOT
  /// confirmation.
  bool _groupJoinConfirmed(String groupId) {
    final p = groupId.toNativeUtf8();
    try {
      return _ffi.groupWireReady(p) == 1;
    } on Object {
      return false;
    } finally {
      pkgffi.malloc.free(p);
    }
  }

  /// Test seam for [_confirmJoiningInvites] without a native group.
  Future<void> debugConfirmJoiningInvitesForTest(String chatId) =>
      _confirmJoiningInvites('', chatId: chatId);

  /// Accepted invites still awaiting confirmation (tests / diagnostics).
  List<String> get debugJoiningInviteIds => _joiningInvites.keys.toList();

  /// The live chat id native resolves for [groupId]; unlike [getGroupChatId]
  /// it persists nothing (an invite alias must never be stored as a group).
  String? _liveGroupChatId(String groupId) {
    if (groupId.isEmpty) return null;
    final idPtr = groupId.toNativeUtf8();
    final buf = pkgffi.malloc<ffi.Int8>(65);
    try {
      final rc = _ffi.getGroupChatIdNative(_serviceInstanceId, idPtr, buf, 65);
      return rc == 1 ? buf.cast<pkgffi.Utf8>().toDartString() : null;
    } catch (_) {
      return null;
    } finally {
      pkgffi.malloc.free(idPtr);
      pkgffi.malloc.free(buf);
    }
  }

  /// A refused join whose invite native did NOT hand back — the accept
  /// happened in an earlier session (native's accepted-invite record died
  /// with it), so only [_joiningInvites] still has the invite. Give it back to
  /// native as unanswered so the user can retry (with a password).
  Future<void> _returnJoiningInviteAfterRefusal(String chatId) async {
    final target = chatId.toLowerCase();
    if (target.isEmpty || _joiningInvites.isEmpty) return;
    final nativeIds = {for (final i in getPendingGroupInvites()) i.id};
    final refused = _joiningInvites.values
        .where((i) => _inviteChatId(i) == target)
        .toList();
    var returned = false;
    for (final invite in refused) {
      if (nativeIds.contains(invite.id)) {
        _joiningInvites.remove(invite.id); // native re-announced it
      } else if (_restoreInviteToNative(invite)) {
        _joiningInvites.remove(invite.id);
        returned = true;
      }
      // else: kept (persisted as joining); the next start, no longer holding
      // the group, hands it back as unanswered.
    }
    if (refused.isNotEmpty) {
      await _persistPendingGroupInvites();
      if (returned && !_pendingGroupInvitesChangedCtrl.isClosed) {
        _pendingGroupInvitesChangedCtrl.add(null);
      }
    }
  }

  /// Hands [invite] to native as an unanswered invite. False when native
  /// refused it (inviter no longer a friend) or predates the export.
  bool _restoreInviteToNative(PendingGroupInvite invite) {
    final pId = invite.id.toNativeUtf8();
    final pInviter = invite.inviterUserId.toNativeUtf8();
    final pKind = invite.kind.toNativeUtf8();
    final pName = invite.groupName.toNativeUtf8();
    final pCookie = invite.cookieHex.toNativeUtf8();
    try {
      return _ffi.restoreGroupInvite(pId, pInviter, pKind, pName,
              invite.receivedAt.millisecondsSinceEpoch, pCookie) ==
          1;
    } on ArgumentError {
      return false; // native lib predates the export
    } finally {
      pkgffi.malloc.free(pId);
      pkgffi.malloc.free(pInviter);
      pkgffi.malloc.free(pKind);
      pkgffi.malloc.free(pName);
      pkgffi.malloc.free(pCookie);
    }
  }

  Future<void> _restorePendingGroupInvites() async {
    final prefs = _prefs;
    if (prefs == null) return;
    try {
      final raw = await prefs.getString(_scopedKey(_kPendingGroupInvites));
      if (raw == null || raw.isEmpty) return;
      for (final entry in jsonDecode(raw) as List<dynamic>) {
        final map = entry as Map<String, dynamic>;
        final invite = PendingGroupInvite.fromJson(map);
        if (invite.cookieHex.isEmpty) continue;
        // Accepted last session, never confirmed. If we hold the group (its
        // provisional join persisted; it rejoins now), it waits for that
        // rejoin's confirmation — handing it back as unanswered would invite
        // a second accept of a group we are in. A refusal of the rejoin gives
        // it back ([_returnJoiningInviteAfterRefusal]). Not held: the join
        // never took, so it is an unanswered invite again (below).
        if (map['joining'] == true &&
            await _heldGroupForInvite(invite) != null) {
          _joiningInvites[invite.id] = invite;
          continue;
        }
        final pId = invite.id.toNativeUtf8();
        final pInviter = invite.inviterUserId.toNativeUtf8();
        final pKind = invite.kind.toNativeUtf8();
        final pName = invite.groupName.toNativeUtf8();
        final pCookie = invite.cookieHex.toNativeUtf8();
        try {
          _ffi.restoreGroupInvite(pId, pInviter, pKind, pName,
              invite.receivedAt.millisecondsSinceEpoch, pCookie);
        } on ArgumentError {
          return; // native lib predates the export
        } finally {
          pkgffi.malloc.free(pId);
          pkgffi.malloc.free(pInviter);
          pkgffi.malloc.free(pKind);
          pkgffi.malloc.free(pName);
          pkgffi.malloc.free(pCookie);
        }
      }
      // Native dropped the ones whose inviter is no longer a friend.
      await _persistPendingGroupInvites();
      if (getPendingGroupInvites().isNotEmpty &&
          !_pendingGroupInvitesChangedCtrl.isClosed) {
        _pendingGroupInvitesChangedCtrl.add(null);
      }
    } catch (e, st) {
      _logger?.logError(
          '[FfiChatService] restoring pending group invites failed', e, st);
    }
  }

  /// Invites the user has not answered yet, oldest first.
  List<PendingGroupInvite> getPendingGroupInvites() {
    if (_sessionClosed) return const [];
    return _readPendingGroupInvitesFromNative() ?? const [];
  }

  /// Native's own list, WITHOUT the [_sessionClosed] gate — null when there is
  /// no answer to give (export missing, instance torn down, or two capacity
  /// attempts failed). An empty list means native really holds no invites.
  ///
  /// The persist path must use this, not [getPendingGroupInvites]: dispose
  /// sets [_sessionClosed] first and only then awaits the writes already
  /// queued, so a straggler asking the public getter would see "no invites"
  /// and erase the account's persisted copy — which native holds in memory
  /// only, so the next login would restore nothing. Native is still alive
  /// here; [_groupInvitePersistClosed] is what closes this path, and it is
  /// latched after that await and before `uninit()`.
  List<PendingGroupInvite>? _readPendingGroupInvitesFromNative() {
    final override = debugNativePendingInvitesOverride;
    if (override != null) return override();
    var capacity = 16 * 1024;
    for (var attempt = 0; attempt < 2; attempt++) {
      final buf = pkgffi.malloc.allocate<ffi.Int8>(capacity);
      try {
        final int n;
        try {
          n = _ffi.getPendingGroupInvites(buf, capacity);
        } on ArgumentError {
          return null; // native lib predates the export: unknown, not empty
        }
        // TIM2TOX_FFI_PENDING_INVITES_UNAVAILABLE: no answer to give (the
        // instance is torn down / bad arguments). Checked before the
        // negative-is-a-capacity-hint branch, whose negation would overflow.
        if (n == -2147483648) return null;
        if (n < 0) {
          capacity = -n;
          continue;
        }
        if (n == 0) return const [];
        final out = <PendingGroupInvite>[];
        for (final line in buf.cast<pkgffi.Utf8>().toDartString().split('\n')) {
          if (line.isEmpty) continue;
          final parts = line.split('\t');
          if (parts.length < 5 || parts[0].isEmpty) continue;
          out.add(PendingGroupInvite(
            id: parts[0],
            inviterUserId: parts[1],
            kind: parts[2],
            groupName: parts[3],
            receivedAt: DateTime.fromMillisecondsSinceEpoch(
                int.tryParse(parts[4]) ?? 0),
            cookieHex: parts.length > 5 ? parts[5] : '',
          ));
        }
        return out;
      } finally {
        pkgffi.malloc.free(buf);
      }
    }
    return null; // two capacity attempts and still no answer: unknown
  }

  /// Accept a pending invite. Deliberately NOT [joinGroup]: that records the
  /// id it was given in [_knownGroups], and an invite id (`tox_inv_*` /
  /// `tox_conf_*`) is a throw-away alias. The group's real id reaches
  /// [registerJoinedGroupState] through the native self-join notification.
  /// [password]: for a password-protected group — typically the retry after
  /// the group refused the first accept (see [groupJoinFailures]).
  Future<void> acceptGroupInvite(String inviteId, {String? password}) async {
    // Native forgets the invite the moment the accept is issued; keep our
    // own copy until the join is confirmed (see [_joiningInvites]).
    PendingGroupInvite? accepted;
    for (final invite in getPendingGroupInvites()) {
      if (invite.id == inviteId) {
        accepted = invite;
        break;
      }
    }
    final p = inviteId.toNativeUtf8();
    final withPassword = password != null && password.isNotEmpty;
    final pmsg = (withPassword ? password : '').toNativeUtf8();
    final int rc;
    try {
      rc = withPassword
          ? _ffi.joinGroupWithPassword(p, pmsg)
          : _ffi.joinGroup(p, pmsg);
    } finally {
      pkgffi.malloc.free(p);
      pkgffi.malloc.free(pmsg);
    }
    // Recorded before anything can await, so the confirming self-join (a
    // later native callback) always finds it.
    if (rc == 1 && accepted != null && _inviteChatId(accepted) != null) {
      _joiningInvites[inviteId] = accepted;
    }
    notifyPendingGroupInvitesChanged();
    if (rc != 1) {
      // Typical cause: the inviter went offline, so the cookie cannot be
      // redeemed right now. The invite stays listed for another try.
      throw StateError('acceptGroupInvite failed (rc=$rc) for $inviteId');
    }
  }

  /// Decline a pending invite. Tox has no reject packet; this forgets it.
  void rejectGroupInvite(String inviteId) {
    final p = inviteId.toNativeUtf8();
    try {
      _ffi.rejectGroupInvite(p);
    } on ArgumentError {
      // native lib predates the export
    } finally {
      pkgffi.malloc.free(p);
    }
    notifyPendingGroupInvitesChanged();
  }

  /// [password] is for password-protected groups (join by chat id, or an
  /// invite to one). A wrong or missing password is reported later through
  /// [groupJoinFailures], when the group refuses the join.
  Future<void> joinGroup(String groupId,
      {String? requestMessage, String? password}) async {
    final p = groupId.toNativeUtf8();
    final wording = (requestMessage != null && requestMessage.trim().isNotEmpty)
        ? requestMessage.trim()
        : '';
    final withPassword = password != null && password.isNotEmpty;
    final pmsg = (withPassword ? password : wording).toNativeUtf8();
    final int rc;
    try {
      // P0-B5: previously fire-and-forget. The FFI returns 1 on success,
      // 0 on failure (per the int convention). Surface a failure rather
      // than silently marking the group joined and persisting it to
      // _knownGroups — that left ghost entries on the user's group list.
      rc = withPassword
          ? _ffi.joinGroupWithPassword(p, pmsg)
          : _ffi.joinGroup(p, pmsg);
    } finally {
      pkgffi.malloc.free(p);
      pkgffi.malloc.free(pmsg);
    }
    if (rc == 2) {
      // Already in that group under another id (e.g. joined through an invite
      // as tox_N, now pasting its 64-hex chat id). Native changed nothing;
      // recording [groupId] would create a second conversation for one group.
      throw GroupAlreadyJoinedException(groupId);
    }
    if (rc != 1) {
      _logger?.log(
          '[FfiChatService] joinGroup: FFI returned rc=$rc for groupId=$groupId');
      throw StateError('joinGroup failed (rc=$rc) for $groupId');
    }
    _knownGroups.add(groupId);
    await _persistKnownGroups(); // This will call _syncKnownGroupsToNative()
    // Remove from quit groups if it was previously quit
    _quitGroups.remove(groupId);
    await _prefs?.removeQuitGroup(groupId);
  }

  Future<void> quitGroup(String groupId) async {
    print('[FfiChatService] quitGroup: ENTRY - groupId=$groupId');

    // Validate groupId
    if (groupId.isEmpty) {
      print('[FfiChatService] quitGroup: ERROR - groupId is empty');
      throw ArgumentError('groupId cannot be empty');
    }

    // Ensure NativeLibraryManager is initialized
    print('[FfiChatService] quitGroup: Registering NativeLibraryManager port');
    NativeLibraryManager.registerPort();

    // Generate unique user_data identifier for callback
    String userData = Tools.generateUserData('quitGroup');
    print(
        '[FfiChatService] quitGroup: Generated userData=$userData for callback');
    Completer<V2TimCallback> completer = Completer();
    NativeLibraryManager.addTimCallback2Map(userData, completer);

    // Prepare FFI pointers
    ffi.Pointer<ffi.Char> pGroupID = Tools.string2PointerChar(groupId);
    ffi.Pointer<ffi.Void> pUserData = Tools.string2PointerVoid(userData);
    print(
        '[FfiChatService] quitGroup: Prepared FFI pointers, calling DartQuitGroup');

    // Guard against double-free: the original implementation freed on the
    // success path and again in the catch. If any of the local-cleanup steps
    // (history clear, prefs write, offline queue) threw after the success
    // free, the catch would re-free already-released native memory.
    bool freed = false;
    void freeOnce() {
      if (freed) return;
      freed = true;
      Tools.freePointers([pGroupID, pUserData]);
    }

    try {
      // Call C++ layer DartQuitGroup (async) - this will call tox_group_leave
      int callResult =
          NativeLibraryManager.bindings.DartQuitGroup(pGroupID, pUserData);
      print(
          '[FfiChatService] quitGroup: DartQuitGroup call returned code=$callResult, waiting for callback');

      // Wait for callback result.
      // P0-B1: bound the wait with a timeout. Without it, if the C++ side
      // failed to deliver the SendPort message (e.g. callback bridge race
      // on dispose, instance routing error) the UI would freeze on the
      // unbounded `await completer.future`. 15s is generous for what is
      // ultimately a tox_group_leave / tox_conference_delete syscall.
      V2TimCallback result = await completer.future
          .timeout(const Duration(seconds: 15), onTimeout: () {
        print(
            '[FfiChatService] quitGroup: TIMEOUT waiting for C++ callback for groupId=$groupId');
        // Synthesize a failure result so the catch below cleans up native
        // pointers and surfaces the error to the caller. We deliberately
        // do not clean up local state here — the C++ side may still
        // deliver the callback later and a separate cleanupGroupState()
        // path exists for that case.
        return V2TimCallback(
            code: -1,
            desc: 'quitGroup timed out after 15s waiting for native callback');
      });
      print(
          '[FfiChatService] quitGroup: Received callback result: code=${result.code}, desc=${result.desc}');

      // FFI pointers are no longer referenced by the native side after the
      // callback completes — release them before doing local cleanup so any
      // exception below does not leak the allocations.
      freeOnce();

      // Check if the operation was successful
      if (result.code != 0) {
        print(
            '[FfiChatService] quitGroup: ERROR - C++ layer returned error code=${result.code}, desc=${result.desc}');
        throw Exception('quitGroup failed: ${result.desc}');
      }

      print(
          '[FfiChatService] quitGroup: C++ layer call succeeded (tox_group_leave completed), now cleaning up local state');

      // After successful quit from C++ layer, clean up local state
      // Remove from known groups
      print('[FfiChatService] quitGroup: Removing from _knownGroups');
      _knownGroups.remove(groupId);
      _syncKnownGroupsToNative(); // Sync immediately after removal
      await _persistKnownGroups();
      print(
          '[FfiChatService] quitGroup: Removed from _knownGroups and synced to native');

      // Add to quit groups list to prevent re-adding
      print('[FfiChatService] quitGroup: Adding to _quitGroups');
      _quitGroups.add(groupId);
      await _prefs?.addQuitGroup(groupId);
      print('[FfiChatService] quitGroup: Added to _quitGroups and persisted');
      _syncRetiredGroupIdMaxToNative();
      await _forgetGroupIdentity(groupId);

      // Clear history for this group (memory cache and persistence)
      print(
          '[FfiChatService] quitGroup: Clearing group history (memory and persistence)');
      await clearGroupHistory(groupId);
      print('[FfiChatService] quitGroup: Group history cleared');

      // Clear offline message queue for this group
      print('[FfiChatService] quitGroup: Clearing offline message queue');
      await _clearGroupOfflineQueue(groupId);
      print('[FfiChatService] quitGroup: Offline message queue cleared');

      print(
          '[FfiChatService] quitGroup: COMPLETE - All cleanup operations finished for groupId=$groupId');
    } catch (e, stackTrace) {
      print('[FfiChatService] quitGroup: ERROR - Exception occurred: $e');
      print('[FfiChatService] quitGroup: Stack trace: $stackTrace');
      _logger?.logError('quitGroup failed for group $groupId', e, stackTrace);
      rethrow;
    } finally {
      // Idempotent release; safe even if freeOnce() already ran on the
      // success path.
      freeOnce();
    }
  }

  /// Register a self-join the Dart layer did NOT initiate (called from C++ via
  /// the groupJoinNotification FFI callback — e.g. auto-accepting a group
  /// invite). The Dart-initiated joinGroup path adds to _knownGroups itself; an
  /// invite auto-join happens entirely in C++ (tox_group_invite_accept +
  /// HandleGroupSelfJoin), so without this the group never surfaces in
  /// _knownGroups. Mirrors joinGroup's LOCAL bookkeeping without the C++ call;
  /// idempotent (no-op if already known).
  Future<void> registerJoinedGroupState(String groupId) async {
    if (_sessionClosed) return; // see [_sessionClosed]
    // Native reports EVERY self-join here, including a restored group's
    // reconnect, and again when the group gets its first confirmed peer —
    // the moment queued texts become deliverable.
    unawaited(_sendPendingGroupMessages(groupId).catchError((Object e,
        StackTrace st) {
      _logger?.logError(
          '[FfiChatService] sending queued group messages failed', e, st);
    }));
    // The confirmed self-join ends the wait of the invite that led here.
    await _confirmJoiningInvites(groupId);
    if (_knownGroups.contains(groupId)) return;
    print(
        '[FfiChatService] registerJoinedGroupState: adding $groupId to _knownGroups');
    _knownGroups.add(groupId);
    _syncKnownGroupsToNative();
    await _persistKnownGroups();
    // A (re)join clears any prior quit so it is not filtered back out.
    _quitGroups.remove(groupId);
    await _prefs?.removeQuitGroup(groupId);
    // Back in the group: its history is ordinary live history again.
    if (_historyRetainedGroups.remove(groupId)) {
      await _prefs?.setStringSet(
          _scopedKey(_kHistoryRetainedGroups), _historyRetainedGroups);
    }
  }

  /// Cleanup group state after quit (called from C++ layer via FFI notification)
  /// This method performs the same cleanup as quitGroup but without calling C++ layer
  /// It's used when quitGroup is called directly from C++ layer (bypassing Dart layer)
  ///
  /// [keepHistory]: the removal was NOT the user's decision (we were kicked).
  /// Membership state is cleaned up the same way, but the conversation's
  /// history stays on disk (see [_historyRetainedGroups]) — it used to be
  /// wiped, so any moderator could erase a member's local copy of the group.
  Future<void> cleanupGroupState(String groupId,
      {bool keepHistory = false}) async {
    if (_sessionClosed) return; // see [_sessionClosed]
    print('[FfiChatService] cleanupGroupState: ENTRY - groupId=$groupId');

    try {
      // Remove from known groups
      print('[FfiChatService] cleanupGroupState: Removing from _knownGroups');
      _knownGroups.remove(groupId);
      _syncKnownGroupsToNative(); // Sync immediately after removal
      await _persistKnownGroups();
      print(
          '[FfiChatService] cleanupGroupState: Removed from _knownGroups and synced to native');

      // Add to quit groups list to prevent re-adding
      print('[FfiChatService] cleanupGroupState: Adding to _quitGroups');
      _quitGroups.add(groupId);
      await _prefs?.addQuitGroup(groupId);
      print(
          '[FfiChatService] cleanupGroupState: Added to _quitGroups and persisted');
      _syncRetiredGroupIdMaxToNative();
      // A voluntary leave forgets the group's identity; a kick keeps it with
      // the retained history.
      if (!keepHistory) await _forgetGroupIdentity(groupId);

      // Clear history for this group (memory cache and persistence)
      if (keepHistory) {
        if (_historyRetainedGroups.add(groupId)) {
          await _prefs?.setStringSet(
              _scopedKey(_kHistoryRetainedGroups), _historyRetainedGroups);
        }
      } else {
        print(
            '[FfiChatService] cleanupGroupState: Clearing group history (memory and persistence)');
        await clearGroupHistory(groupId);
        print('[FfiChatService] cleanupGroupState: Group history cleared');
      }

      // Clear offline message queue for this group
      print(
          '[FfiChatService] cleanupGroupState: Clearing offline message queue');
      await _clearGroupOfflineQueue(groupId);
      print(
          '[FfiChatService] cleanupGroupState: Offline message queue cleared');

      print(
          '[FfiChatService] cleanupGroupState: COMPLETE - All cleanup operations finished for groupId=$groupId');
    } catch (e, stackTrace) {
      print(
          '[FfiChatService] cleanupGroupState: ERROR - Exception occurred: $e');
      print('[FfiChatService] cleanupGroupState: Stack trace: $stackTrace');
      _logger?.logError(
          'cleanupGroupState failed for group $groupId', e, stackTrace);
      // Don't rethrow - this is a notification callback, errors should be logged but not propagated
    }
  }

  Future<void> dismissGroup(String groupId) async {
    if (groupId.trim().isEmpty) {
      throw ArgumentError('groupId cannot be empty');
    }

    final nativeResult = _ffi.dismissGroup(_serviceInstanceId, groupId);
    if (nativeResult != 1) {
      throw StateError('dismissGroup failed (rc=$nativeResult)');
    }

    // Remove from known groups locally
    _knownGroups.remove(groupId);
    // Sync immediately after removal on the service's captured instance.
    _syncKnownGroupsToNative(_serviceInstanceId);
    await _persistKnownGroups();
    // Add to quit groups list to prevent re-adding
    _quitGroups.add(groupId);
    await _prefs?.addQuitGroup(groupId);
    _syncRetiredGroupIdMaxToNative(_serviceInstanceId);
    await _forgetGroupIdentity(groupId);
    // Clear history for this group to prevent old messages from appearing if group ID is reused
    await clearGroupHistory(groupId);
    // Same local cleanup as quitGroup: queued offline texts for a dismissed
    // group must not survive to be flushed later.
    await _clearGroupOfflineQueue(groupId);
    // Note: In Tox, we can't actually dismiss a group, but we can remove it from local state
  }

  /// Publish a group edit to the Tox network. [field] is the
  /// GroupChangeInfoType value: 1 = name (a conference's title; an NGC
  /// group's name is fixed, so only the local alias changes), 3 = notification
  /// (the NGC topic; conferences keep it local). Returns 1 ok, -2 when the
  /// group does not let us change it, 0 on failure.
  int publishGroupInfoField(String groupId, int field, String value) {
    final idPtr = groupId.toNativeUtf8();
    final valuePtr = value.toNativeUtf8();
    try {
      return _ffi.setGroupInfoFieldNative(
          _serviceInstanceId, idPtr, field, valuePtr);
    } catch (_) {
      return 0;
    } finally {
      pkgffi.malloc.free(idPtr);
      pkgffi.malloc.free(valuePtr);
    }
  }

  /// Whether toxcore would let us set [groupId]'s NGC topic (its
  /// announcement) right now: true / false, or null when unknown (a legacy
  /// conference, whose announcement is local; an unmapped group; a failed
  /// query). Follows the topic lock and our role, which the V2TIM role alone
  /// cannot express.
  bool? canSetGroupTopic(String groupId) {
    if (groupId.isEmpty) return null;
    final idPtr = groupId.toNativeUtf8();
    try {
      final rc = _ffi.canSetGroupTopicNative(_serviceInstanceId, idPtr);
      return rc == 1 ? true : (rc == 0 ? false : null);
    } catch (_) {
      return null;
    } finally {
      pkgffi.malloc.free(idPtr);
    }
  }

  /// The friend (long-term public key) behind an NGC per-group member key,
  /// when that friend proved it to us over the friend channel; else null.
  String? friendForGroupMemberKey(String memberKey) {
    if (memberKey.length < 64) return null;
    final keyPtr = memberKey.toNativeUtf8();
    final buf = pkgffi.calloc<ffi.Int8>(80);
    try {
      final n = _ffi.getGroupMemberFriendNative(keyPtr, buf, 80);
      if (n <= 0) return null;
      return buf.cast<pkgffi.Utf8>().toDartString(length: n);
    } catch (_) {
      return null;
    } finally {
      pkgffi.malloc.free(keyPtr);
      pkgffi.calloc.free(buf);
    }
  }

  // --- Group invites for friends who are offline (GI-6) ---------------------
  //
  // Tox can only deliver a group invite to a friend who is online right now.
  // An invite to an offline friend used to fail and be lost; it is queued
  // (persisted, so a restart does not lose it either) and sent when the
  // friend comes online.
  static const String _kQueuedOfflineGroupInvites =
      'queued_offline_group_invites_v1';

  bool isFriendKnownOffline(String friendId) =>
      _friendOnlineStatus[_normalizeFriendId(friendId)] == 'offline';

  /// Whether a failed group invite to [friendId] failed because the friend is
  /// not connected right now: the one failure that waiting fixes. Asked of
  /// native (the friend's live transport status), not of
  /// [_friendOnlineStatus]: that cache is filled lazily by friend-list
  /// refreshes and is empty right after login, when an invite to an offline
  /// friend would otherwise be reported failed and lost. False for a user
  /// who is not our friend (an invite to them can never be delivered).
  bool isFriendNotConnected(String friendId) {
    final override = debugFriendConnectionOverride;
    if (override != null) return override(friendId) == 0;
    final userIdPtr = friendId.toNativeUtf8();
    try {
      final instanceId = _serviceInstanceId;
      final friendNumber = instanceId == 0
          ? _ffi.getFriendNumberByUserIdNative(userIdPtr)
          : _ffi.getFriendNumberByUserIdForInstanceNative(
              instanceId, userIdPtr);
      if (friendNumber == 0xFFFFFFFF || friendNumber < 0) return false;
      final status =
          _ffi.getFriendConnectionStatusNative(instanceId, friendNumber);
      if (status >= 0) return status == 0;
    } on ArgumentError {
      // Older native library without one of the exports: use the cache.
    } finally {
      pkgffi.malloc.free(userIdPtr);
    }
    return isFriendKnownOffline(friendId);
  }

  /// Test seam: stands in for native's friend transport status (0 = not
  /// connected, 1/2 = connected); null uses native.
  int Function(String friendId)? debugFriendConnectionOverride;

  /// Test seam: record [groupId] as a group we are in, without native or
  /// preference side effects.
  void debugAddKnownGroupForTest(String groupId) => _knownGroups.add(groupId);

  /// Drop the MEMORY half of the group READ-receipt queue and the per-scope
  /// hydration memo — exactly what a session teardown does — leaving only the
  /// durable half. Lets a test reach the recovery path (hydrate-then-flush)
  /// that is otherwise only entered by restarting the process, which is what
  /// makes the per-ACCOUNT memo observable at all.
  void debugForgetGroupReadReceiptQueueForTest() {
    _pendingGroupReadReceiptsMem.clear();
    _groupReadReceiptQueueHydration.clear();
  }

  /// Serializes every read-modify-write of the queued-invite set. Each
  /// mutation re-reads the persisted set INSIDE the lock, so an enqueue can
  /// no longer be overwritten by a concurrent enqueue or flush, and a flush
  /// can no longer write back a delivered entry another run already removed.
  Future<void> _offlineInviteQueueTail = Future<void>.value();

  Future<T> _withOfflineInviteQueueLock<T>(Future<T> Function() body) {
    final run = _offlineInviteQueueTail.then((_) => body());
    _offlineInviteQueueTail = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  static String _offlineInviteEntry(String groupId, String normalizedFriend) =>
      '$groupId\t$normalizedFriend';

  Future<void> queueGroupInviteForOfflineFriend(
      String groupId, String friendId) {
    // Self is never a friend (toxcore refuses its own key), so an invite to
    // self can never be delivered; queueing it would park it forever.
    if (isSelfPeer(friendId)) return Future<void>.value();
    final entry = _offlineInviteEntry(groupId, _normalizeFriendId(friendId));
    return _withOfflineInviteQueueLock(() async {
      final prefs = _prefs;
      if (prefs == null) return;
      final key = _scopedKey(_kQueuedOfflineGroupInvites);
      final entries = <String>{...await prefs.getStringSet(key)};
      if (entries.add(entry)) await prefs.setStringSet(key, entries);
    });
  }

  /// Removes queued invites addressed to self (an older build could queue
  /// them; they can never be delivered).
  Future<void> _dropQueuedSelfGroupInvites() =>
      _withOfflineInviteQueueLock(() async {
        final prefs = _prefs;
        if (prefs == null || _sessionClosed) return;
        final key = _scopedKey(_kQueuedOfflineGroupInvites);
        final entries = <String>{...await prefs.getStringSet(key)};
        final kept = entries.where((entry) {
          final tab = entry.indexOf('\t');
          return tab <= 0 || !isSelfPeer(entry.substring(tab + 1));
        }).toSet();
        if (kept.length != entries.length) {
          await prefs.setStringSet(key, kept);
        }
      });

  /// The queued invites ("groupId<TAB>normalizedFriendId"), for tests and
  /// diagnostics.
  Future<Set<String>> debugQueuedOfflineGroupInvites() async {
    final prefs = _prefs;
    if (prefs == null) return const <String>{};
    return <String>{
      ...await prefs.getStringSet(_scopedKey(_kQueuedOfflineGroupInvites))
    };
  }

  /// Test seam for [_flushPendingGroupInvites] with a stand-in for the
  /// native invite: [invite] returns true when the invite was delivered.
  Future<void> debugFlushPendingGroupInvitesForTest(String friendId,
          Future<bool> Function(String groupId) invite) =>
      _flushPendingGroupInvites(friendId, inviteOverride: invite);

  /// A queued invite whose native answer never came stays queued; the queue
  /// lock is not held forever.
  static const Duration _kQueuedInviteTimeout = Duration(seconds: 30);

  Future<void> _flushPendingGroupInvites(String friendId,
      {Future<bool> Function(String groupId)? inviteOverride}) {
    if (_sessionClosed) return Future<void>.value();
    if (isSelfPeer(friendId)) return _dropQueuedSelfGroupInvites();
    final normalized = _normalizeFriendId(friendId);
    return _withOfflineInviteQueueLock(() async {
      final prefs = _prefs;
      if (prefs == null || _sessionClosed) return;
      final key = _scopedKey(_kQueuedOfflineGroupInvites);
      final entries = <String>{...await prefs.getStringSet(key)};
      if (entries.isEmpty) return;
      final remaining = <String>{...entries};
      for (final entry in entries) {
        final tab = entry.indexOf('\t');
        if (tab <= 0 || entry.substring(tab + 1) != normalized) continue;
        if (_sessionClosed) break;
        final groupId = entry.substring(0, tab);
        if (!_knownGroups.contains(groupId)) {
          remaining.remove(entry); // left the group meanwhile
          continue;
        }
        try {
          final bool delivered;
          if (inviteOverride != null) {
            delivered = await inviteOverride(groupId);
          } else {
            // The native adapter (Dart* bindings), never the routed facade:
            // the facade dispatches to the platform, which queues here.
            final result = await TIMGroupManager.instance
                .inviteUserToGroup(groupID: groupId, userList: [friendId])
                .timeout(_kQueuedInviteTimeout);
            delivered = result.code == 0 &&
                (result.data ?? const []).any((op) => op.result == 1);
          }
          if (delivered) remaining.remove(entry);
        } catch (e, st) {
          _logger?.logError('queued group invite to $friendId failed', e, st);
        }
      }
      if (remaining.length != entries.length) {
        await prefs.setStringSet(key, remaining);
      }
    });
  }

  /// The name the group carries on the network (NGC name / conference
  /// title), or null. Used when nothing local names the group — an invitee
  /// otherwise saw the internal id forever.
  String? sharedGroupName(String groupId) {
    final idPtr = groupId.toNativeUtf8();
    final buf = pkgffi.calloc<ffi.Int8>(512);
    try {
      final n =
          _ffi.getGroupNameNative(_serviceInstanceId, idPtr, buf, 512);
      if (n <= 0) return null;
      return buf.cast<pkgffi.Utf8>().toDartString(length: n);
    } catch (_) {
      return null;
    } finally {
      pkgffi.malloc.free(idPtr);
      pkgffi.calloc.free(buf);
    }
  }

  /// Drop the persisted chat id / conference id / kind of a group the user
  /// left, so nothing can rebind or rejoin it on a later start.
  Future<void> _forgetGroupIdentity(String groupId) async {
    try {
      await _prefs?.setGroupChatId(groupId, '');
      await _groupIdentityPrefs?.removeGroupIdentity(groupId);
    } catch (e, st) {
      _logger?.logError('forgetGroupIdentity failed for $groupId', e, st);
    }
  }

  /// Connect to an IRC channel
  /// [server] IRC server address (e.g., "irc.libera.chat")
  /// [port] IRC server port (default 6667, 6697 for SSL)
  /// [channel] Channel name (e.g., "#libera")
  /// [password] Optional channel password
  /// [groupId] Corresponding Tox group ID
  /// [saslUsername] Optional SASL authentication username
  /// [saslPassword] Optional SASL authentication password
  /// [useSsl] Whether to use SSL/TLS (default false)
  /// [customNickname] Optional custom IRC nickname
  /// Returns true on success, false on failure
  Future<bool> connectIrcChannel(
    String server,
    int port,
    String channel,
    String? password,
    String groupId, {
    String? saslUsername,
    String? saslPassword,
    bool useSsl = false,
    String? customNickname,
  }) async {
    final pserver = server.toNativeUtf8();
    final pchannel = channel.toNativeUtf8();
    ffi.Pointer<pkgffi.Utf8>? ppassword;
    if (password != null && password.isNotEmpty) {
      ppassword = password.toNativeUtf8();
    }
    final pgroupId = groupId.toNativeUtf8();
    ffi.Pointer<pkgffi.Utf8>? psaslUsername;
    if (saslUsername != null && saslUsername.isNotEmpty) {
      psaslUsername = saslUsername.toNativeUtf8();
    }
    ffi.Pointer<pkgffi.Utf8>? psaslPassword;
    if (saslPassword != null && saslPassword.isNotEmpty) {
      psaslPassword = saslPassword.toNativeUtf8();
    }
    ffi.Pointer<pkgffi.Utf8>? pcustomNickname;
    if (customNickname != null && customNickname.isNotEmpty) {
      pcustomNickname = customNickname.toNativeUtf8();
    }

    try {
      final result = _ffi.ircConnectChannel(
        pserver,
        port,
        pchannel,
        ppassword ?? ffi.Pointer<pkgffi.Utf8>.fromAddress(0),
        pgroupId,
        psaslUsername ?? ffi.Pointer<pkgffi.Utf8>.fromAddress(0),
        psaslPassword ?? ffi.Pointer<pkgffi.Utf8>.fromAddress(0),
        useSsl ? 1 : 0,
        pcustomNickname ?? ffi.Pointer<pkgffi.Utf8>.fromAddress(0),
      );
      return result == 1;
    } finally {
      pkgffi.malloc.free(pserver);
      pkgffi.malloc.free(pchannel);
      if (ppassword != null) {
        pkgffi.malloc.free(ppassword);
      }
      pkgffi.malloc.free(pgroupId);
      if (psaslUsername != null) {
        pkgffi.malloc.free(psaslUsername);
      }
      if (psaslPassword != null) {
        pkgffi.malloc.free(psaslPassword);
      }
      if (pcustomNickname != null) {
        pkgffi.malloc.free(pcustomNickname);
      }
    }
  }

  /// Disconnect from an IRC channel
  /// [channel] Channel name
  /// Returns true on success, false on failure
  Future<bool> disconnectIrcChannel(String channel) async {
    final pchannel = channel.toNativeUtf8();
    try {
      final result = _ffi.ircDisconnectChannel(pchannel);
      return result == 1;
    } finally {
      pkgffi.malloc.free(pchannel);
    }
  }

  /// Check if an IRC channel is connected
  /// [channel] Channel name
  /// Returns true if connected, false otherwise
  Future<bool> isIrcChannelConnected(String channel) async {
    final pchannel = channel.toNativeUtf8();
    try {
      final result = _ffi.ircIsConnected(pchannel);
      return result == 1;
    } finally {
      pkgffi.malloc.free(pchannel);
    }
  }

  /// Load IRC client dynamic library
  /// [libraryPath] Path to the IRC client dynamic library
  /// Returns true on success, false on failure
  Future<bool> loadIrcLibrary(String libraryPath) async {
    final plibPath = libraryPath.toNativeUtf8();
    try {
      final result = _ffi.ircLoadLibrary(plibPath);
      if (result == 1) {
        // Register IRC callbacks after library is loaded
        _registerIrcCallbacks();
      }
      return result == 1;
    } finally {
      pkgffi.malloc.free(plibPath);
    }
  }

  /// Unload IRC client dynamic library
  /// Returns true on success, false on failure
  Future<bool> unloadIrcLibrary() async {
    final result = _ffi.ircUnloadLibrary();
    return result == 1;
  }

  /// Check if IRC library is loaded
  /// Returns true if loaded, false otherwise
  Future<bool> isIrcLibraryLoaded() async {
    final result = _ffi.ircIsLibraryLoaded();
    return result == 1;
  }

  // Check if a message is a reaction message (should not send receipt)
  bool _isReactionMessage(String? text) {
    if (text == null || text.isEmpty) return false;
    try {
      final json = jsonDecode(text);
      return json is Map<String, dynamic> && json['type'] == 'reaction';
    } catch (e) {
      return false;
    }
  }

  // IRC callback handlers
  void _onIrcConnectionStatus(String channel, int status, String? message) {
    _ircConnectionStatusCtrl
        .add((channel: channel, status: status, message: message));
  }

  void _onIrcUserList(String channel, List<String> users) {
    _ircUserListCtrl.add((channel: channel, users: users));
  }

  void _onIrcUserJoinPart(String channel, String nickname, bool joined) {
    _ircUserJoinPartCtrl
        .add((channel: channel, nickname: nickname, joined: joined));
  }

  // Send receipt (received or read) via the typed C2C control transport.
  // receiptType: 'received' or 'read'
  // Note: reaction messages should not trigger receipts
  Future<void> _sendReceipt(String peerId, String msgID, String receiptType,
      {String? groupID, String? inboundText}) async {
    if (msgID.isEmpty ||
        _selfId.isEmpty ||
        (receiptType != 'received' && receiptType != 'read')) {
      return;
    }
    if (groupID != null) {
      // Group receipts go to the message's AUTHOR only ([peerId] is their
      // per-group key), as a tim2tox custom private packet that carries our
      // per-group key. Broadcasting them to the group as ACTION lines sent
      // every member (and every qTox/Toxic user) O(N) JSON lines per message
      // and published each reader's long-term Tox key to strangers.
      final gidPtr = groupID.toNativeUtf8();
      final authorPtr = peerId.toNativeUtf8();
      final msgIdPtr = msgID.toNativeUtf8();
      final typePtr = receiptType.toNativeUtf8();
      int rc = 0;
      try {
        // Instance 0 = the calling instance, like the group text sends.
        rc = _ffi.sendGroupReceiptNative(
            0, gidPtr, authorPtr, msgIdPtr, typePtr);
      } catch (_) {
        rc = 0;
      } finally {
        pkgffi.malloc.free(gidPtr);
        pkgffi.malloc.free(authorPtr);
        pkgffi.malloc.free(msgIdPtr);
        pkgffi.malloc.free(typePtr);
      }
      // Keyed on the native return code (see SendGroupReceipt): 1 = on the
      // wire, -3 = the author is not a live NGC peer, -2 = legacy conference
      // (handled below), 0 = anything else.
      //
      // WHAT PARKS, AND WHY IT IS DECIDED HERE (codex P1): 0 is not one
      // outcome. `SendGroupReceipt` returns it for "this group is not in our
      // map" AND for a toxcore send that failed — i.e. for the ordinary case of
      // opening a group while the connection is down, which is RETRYABLE and
      // used to be dropped forever, because the on-view walk flags the row read
      // in the same breath and never scans it again (a mobile user who opens a
      // group during a connection drop simply lost those ticks). No new native
      // code was added for it: the rule is decided from the codes that exist —
      // park everything that is neither a definite success (1) nor "not
      // applicable" (-2, a legacy conference, which has no private channel at
      // all and is served by the ACTION broadcast fallback below). A park that
      // still cannot send re-parks itself through this very branch, so a
      // permanently unsendable id costs one bounded queue slot, not a leak.
      //
      // COUNTERS: `groupReceiptsDroppedNoPeer` keeps meaning exactly what its
      // name says (the -3 refusal), and every park — whatever caused it — is
      // counted once by `groupReceiptsQueuedOffline` inside the queue helper.
      // Nothing counts a park twice.
      if (rc == 1) {
        _bumpDiag('groupReceiptsOut');
        if (receiptType == 'read') _bumpDiag('groupReceiptsReadOut');
      } else if (rc != -2) {
        if (rc == -3) _bumpDiag('groupReceiptsDroppedNoPeer');
        // Only READ receipts are worth parking. A 'received' receipt is fired
        // from the ingest of a message that JUST arrived from this author, so a
        // failure there means the group view is stale by milliseconds and the
        // next copy re-fires it; a READ receipt has no such retry — the row is
        // flagged read locally in the same breath and never scanned again.
        if (receiptType == 'read') {
          // Scope captured synchronously (no await since the native call), so
          // the park lands under the account that is actually reading.
          unawaited(_queuePendingGroupReadReceipts(
              _groupReadReceiptScope(), groupID, peerId, [msgID]));
        }
      }
      if (rc != -2) return;
      // Legacy conferences have no private channel; their peers are named by
      // long-term keys anyway. Keep the ACTION control line there: the body
      // is the EXACT legacy receipt schema (type/msgID/receiptType/sender), so
      // every peer's ingestActionEvent consumes it via
      // _tryConsumeLegacyActionControl instead of rendering an ACTION row.
      // Wire-only: _sendGroupTextByKindChecked never appends history.
      try {
        final json = jsonEncode({
          'type': 'receipt',
          'msgID': msgID,
          'receiptType': receiptType,
          'sender': _wireSelfSender(),
        });
        _sendGroupTextByKindChecked(
          groupID,
          json,
          ChatMessageContentKind.action,
        );
      } catch (_) {
        // Receipt failures must never break message flow (parity with C2C).
      }
      return;
    }
    // Single C2C receipt sink (on-view, explicit row-read, automatic
    // 'received', restored flush): nothing goes to the self conversation.
    if (isSelfPeer(peerId)) return;
    try {
      // C2C receipts echo a CONTENT-derived correlator instead of any id:
      // `bind:<sha256(text)>` in the (free-form) msgID field. The receiver
      // always HAS the text in hand, so no cross-instance id hand-off is
      // needed at all — receiver-minted ids can never match the sender's
      // rows, and a sender-id bind protocol loses a race on the binary send
      // path, whose real-id callback can lag its own wire send by 30-80s
      // (both measured live). Old receivers never produce the prefix; old
      // senders miss the match exactly as before — 4-key schema unchanged.
      final row = _findC2cRow(peerId, msgID);
      final echoText = row != null && !row.isSelf ? row.text : inboundText;
      final wireMsgID = echoText != null && echoText.isNotEmpty
          ? 'bind:${_c2cTextHash(echoText)}'
          : msgID;
      _bumpDiag(
        wireMsgID.startsWith('bind:') ? 'receiptsHashOut' : 'receiptsLocalOut',
      );
      final json = {
        'type': 'receipt',
        'msgID': wireMsgID,
        'receiptType': receiptType, // 'received' or 'read'
        'sender': _wireSelfSender(),
      };
      final jsonString = jsonEncode(json);
      final jsonBytes = utf8.encode(jsonString);

      final pu = peerId.toNativeUtf8();
      final dataPtr = pkgffi.malloc.allocate<ffi.Uint8>(jsonBytes.length);
      int result;
      try {
        dataPtr.asTypedList(jsonBytes.length).setAll(0, jsonBytes);
        result = _ffi.sendC2CControlNative(pu, dataPtr, jsonBytes.length, 1);
      } finally {
        pkgffi.malloc.free(pu);
        pkgffi.malloc.free(dataPtr);
      }
      if (result != 1) {
        throw Exception('Failed to send receipt');
      }
    } catch (e) {
      // Don't rethrow - receipt failures shouldn't break message flow
    }
  }

  /// Group aliases this session already sent the automatic 'received' receipt
  /// for. Insertion-ordered and bounded: a re-delivery arrives within seconds.
  final Set<String> _receiptedGroupAliases = <String>{};
  static const int _maxReceiptedGroupAliases = 4096;

  /// True exactly once per [alias]: the automatic group receipt must go out
  /// once per message whichever inbound copy (poll or advanced listener, in
  /// either order, possibly twice) reaches ingestion first.
  bool _claimGroupReceipt(String alias) {
    if (!_receiptedGroupAliases.add(alias)) return false;
    if (_receiptedGroupAliases.length > _maxReceiptedGroupAliases) {
      _receiptedGroupAliases.remove(_receiptedGroupAliases.first);
    }
    return true;
  }

  void _absorbInboundCopy(
      String conversation, ChatMessage row, ChatMessage input) {
    unawaited(_messageHistoryPersistence
        .absorbDuplicateIds(conversation, row, input)
        .catchError((Object error, StackTrace stack) {
      _logger?.logError(
          'Failed to persist message callback identity', error, stack);
    }));
  }

  /// Our LOCAL id for the row a group receipt refers to.
  ///
  /// Group message ids are per-device: every peer mints its own for the same
  /// wire message, so a receipt can only reach our row through the cross-peer
  /// alias (`gmid:<gid>|<senderPk>|<pseudoId>`) that both sides stamp into
  /// [ChatMessage.altMsgIds]. Everything downstream — the reader/receiver
  /// tallies AND the live receiptEvents the UI keys by — must use the local
  /// id, or `getMessageReaders(<the id UIKit holds>)` can never match.
  /// Falls back to the wire id when nothing resolves, which reproduces the
  /// pre-alias behaviour instead of dropping the receipt.
  String _localGroupRowId(String wireMsgID, String groupID) {
    final history = _historyById[groupID];
    if (history == null) return wireMsgID;
    for (final msg in history) {
      if (!msg.isSelf) continue;
      if (msg.msgID == wireMsgID || msg.altMsgIds.contains(wireMsgID)) {
        return msg.msgID ?? wireMsgID;
      }
    }
    return wireMsgID;
  }

  // Handle received receipt (async helper)
  /// Receipt tallies are only interesting for recent messages; keep the
  /// newest [_kMaxReceiptTallies] (maps iterate in insertion order).
  static const int _kMaxReceiptTallies = 2000;
  static void _capReceiptTally(Map<String, Set<String>> tally) {
    while (tally.length > _kMaxReceiptTallies) {
      tally.remove(tally.keys.first);
    }
  }

  /// Rows whose live reader tally can no longer be an EXACT count of readers.
  ///
  /// A row reloaded as already `isRead` carries a read fact whose READERS were
  /// never persisted (see [isGroupRowReadByAnyMember]). Once such a row starts
  /// a fresh tally, that tally is missing whoever read it before the restart,
  /// so deriving "unread = members - 1 - readers" from it would state a number
  /// nobody knows.
  ///
  /// A marker lives and dies with its row's [_messageReaders] entry — see
  /// [_capReaderTally], which is the ONLY thing that bounds this set. Capping it
  /// independently would let a marker be evicted while its reader entry
  /// survived, and the partial tally would then be reported as exact (codex).
  final Set<String> _readerTallyPartlyUnknown = <String>{};

  /// The receiver-side mirror of [_readerTallyPartlyUnknown], for the same
  /// reason and with the same lifetime rule: a row reloaded as already
  /// `isReceived` starts a tally that is missing whoever received it before the
  /// restart, so that tally must never be reported as an exact count.
  final Set<String> _receiverTallyPartlyUnknown = <String>{};

  /// Cap the receiver tally, keeping [_receiverTallyPartlyUnknown] aligned with
  /// it — see [_capReaderTally] for why the marker cannot be capped separately.
  void _capReceiverTally() {
    final before = _messageReceivers.length;
    _capReceiptTally(_messageReceivers);
    if (_messageReceivers.length == before ||
        _receiverTallyPartlyUnknown.isEmpty) {
      return;
    }
    _receiverTallyPartlyUnknown
        .removeWhere((key) => !_messageReceivers.containsKey(key));
  }

  /// Cap the reader tally, keeping [_readerTallyPartlyUnknown] aligned with it.
  /// Pruning only runs when an eviction actually happened, so the common receipt
  /// costs nothing extra.
  void _capReaderTally() {
    final before = _messageReaders.length;
    _capReceiptTally(_messageReaders);
    if (_messageReaders.length == before ||
        _readerTallyPartlyUnknown.isEmpty) {
      return;
    }
    _readerTallyPartlyUnknown
        .removeWhere((key) => !_messageReaders.containsKey(key));
  }

  Future<void> _handleReceipt(
      String msgID, String receiptType, String sender, String? groupID) async {
    // For group messages, track receivers and readers. Guard against the
    // sender's own NGC echo: a self-receipt must not inflate either tally.
    if (groupID != null && sender != _wireSelfSender()) {
      // A receipt from this member is another proof that it is a live group
      // peer right now, so it is also a flush point for anything parked for it
      // (an author that came back but has not spoken since).
      _flushPendingGroupReadReceiptsForLivePeer(groupID, sender);
      final tallyKey = _localGroupRowId(msgID, groupID);
      // Only our OWN rows have receivers worth counting: receipts from older
      // toxee members still arrive broadcast for everyone's messages, and
      // tallying those grew these maps without bound on every device. A
      // cancelled row was never sent, so nobody can have received it.
      final ownRow = (_historyById[groupID] ?? const <ChatMessage>[]).any(
          (m) =>
              m.isSelf &&
              !m.isCancelled &&
              (m.msgID == tallyKey ||
                  m.msgID == msgID ||
                  m.altMsgIds.contains(msgID)));
      if (!ownRow) return;
      if (receiptType == 'received' || receiptType == 'read') {
        // Same rule as the reader tally below: a row that is ALREADY received
        // while its tally is empty was received in a previous session by members
        // whose identities were never stored, so the tally starting now can
        // never be complete. Remembered BEFORE the add.
        if (!_messageReceivers.containsKey(tallyKey) &&
            (_ownGroupRowFor(tallyKey, groupID: groupID)?.isReceived ??
                false)) {
          _receiverTallyPartlyUnknown.add(tallyKey);
        }
        _messageReceivers.putIfAbsent(tallyKey, () => <String>{}).add(sender);
        _capReceiverTally();
      }
      if (receiptType == 'read') {
        // A row that is ALREADY read while its tally is still empty was read in
        // a previous session, by members whose identities were never stored.
        // The tally starting now can therefore never be complete — remember
        // that before adding to it, so the exact-count claim dies with the
        // restart rather than being rebuilt from a partial set.
        if (!_messageReaders.containsKey(tallyKey) &&
            (_ownGroupRowFor(tallyKey, groupID: groupID)?.isRead ?? false)) {
          _readerTallyPartlyUnknown.add(tallyKey);
        }
        // Idempotent: a replayed READ from a reader already counted changes
        // nothing, so it must not re-fire the live read-receipt event.
        final newReader = _messageReaders
            .putIfAbsent(tallyKey, () => <String>{})
            .add(sender);
        _capReaderTally();
        if (newReader) {
          _receiptEventsCtrl.add((
            msgID: tallyKey,
            groupID: groupID,
            readCount: _messageReaders[tallyKey]!.length,
          ));
        }
      }
    }

    // Update message status in history. A `bind:<sha256(text)>` correlator
    // (C2C hash-echo receipts) matches by CONTENT, oldest-unflagged-first so
    // identical texts pair 1:1 in send order; a plain id keeps the exact
    // legacy match.
    final id = groupID ?? sender;
    final history = _historyById[id];
    final hashWanted = msgID.startsWith('bind:') ? msgID.substring(5) : null;
    if (history != null) {
      // Oldest-by-TIMESTAMP first for hash matches (codex P1: index order
      // inverts after a restart reverses the cache) so identical texts pair
      // 1:1 in true send order.
      var order = List<int>.generate(history.length, (i) => i);
      if (hashWanted != null) {
        order.sort((a, b) {
          final byTime = history[a].timestamp.compareTo(history[b].timestamp);
          return byTime != 0 ? byTime : a.compareTo(b); // GH-6 stable tiebreak
        });
      }
      // A content match may only take a row that went out: not one that is
      // still queued and has not been handed to transport this session (a
      // restart clears isPending, so the queue is what says it).
      final unsent = hashWanted == null
          ? const <String>{}
          : (_offlineQueuePersistence.queuedMsgIDs()
            ..removeAll(_dispatchedSends));
      for (final i in order) {
        final msg = history[i];
        // A cancelled row was never sent: no receipt is about it.
        final matched = msg.isCancelled
            ? false
            : hashWanted != null
                ? (msg.isSelf &&
                    // A send that threw never put the whole text on the
                    // wire, so a full-text hash cannot be about a failed row
                    // (oldest-first, it would steal a later twin's receipt).
                    !msg.isFailed &&
                    !unsent.contains(msg.msgID) &&
                    !(receiptType == 'received' ? msg.isReceived : msg.isRead) &&
                    _c2cTextHash(msg.text) == hashWanted)
                // Alias-aware: a group receipt carries the cross-peer id,
                // which lives in altMsgIds, never in msgID.
                : ((msg.msgID == msgID || msg.altMsgIds.contains(msgID)) &&
                    msg.isSelf);
        if (matched) {
          _bumpDiag('receiptsRowMatched');
          if (groupID != null) _bumpDiag('groupReceiptsRowMatched');
          // Update self-sent message receipt status
          ChatMessage updatedMsg;
          // Delivered: a failure an earlier attempt recorded is stale.
          if (receiptType == 'received') {
            // Idempotent: a replayed (or second member's) receipt that
            // changes no flag must not rewrite history or re-emit the row.
            if (msg.isReceived && !msg.isFailed) break;
            updatedMsg = msg.copyWith(isReceived: true, isFailed: false);
          } else if (receiptType == 'read') {
            if (msg.isReceived && msg.isRead && !msg.isFailed) break;
            updatedMsg =
                msg.copyWith(isReceived: true, isRead: true, isFailed: false);
          } else {
            return; // Unknown receipt type
          }
          if (msg.isFailed) _reportFailureCleared(msg.msgID);
          history[i] = updatedMsg;
          await _saveHistory(id);
          // Emit updated message to stream for UI update
          _messages.add(updatedMsg);
          break;
        }
      }
    }
  }

  /// Members that sent a READ receipt for a group message (excludes self).
  /// In-memory tally: the reader KEYS reset on restart — they are re-tallied
  /// from live traffic and never persisted (see
  /// [isGroupRowReadByAnyMember] for the part that does survive).
  List<String> getMessageReaders(String msgID) {
    return _messageReaders[msgID]?.toList() ?? [];
  }

  /// Whether the PERSISTED row for [msgID] already records that at least one
  /// group member READ it — the half of the tally that survives a restart.
  ///
  /// [getMessageReaders] is a live tally keyed by reader identity and starts
  /// empty on every launch, so it cannot answer for a message that was read in
  /// a previous session. The FACT that somebody read it does survive: a group
  /// READ receipt flips `isRead` (and a `received` one `isReceived`) on the
  /// AUTHOR's own row in [_handleReceipt] and saves it, exactly as the C2C path
  /// does, and "at least one member read this" is precisely what the group tick
  /// renders. So a reloaded row can report read again without the tally.
  ///
  /// The reader IDENTITIES are deliberately NOT persisted, and must not be: a
  /// member's per-group public key rotates per group, so a stored reader set
  /// would de-anonymize who read what across restarts. It would also be a
  /// second, unbounded copy of a tally [_capReceiptTally] exists to bound.
  /// There is therefore no exact read COUNT to restore — only the boolean.
  ///
  /// Alias-aware and self-only, like [_localGroupRowId]: a group row is
  /// reachable through its local id or the cross-peer `gmid:` alias, and only
  /// our OWN rows ever carry a reader tally.
  bool isGroupRowReadByAnyMember(String msgID, {String? groupID}) {
    final row = _ownGroupRowFor(msgID, groupID: groupID);
    return row != null && row.isRead;
  }

  /// The group read tally for [msgID] as the platform reports it: the number of
  /// readers we can honestly claim, and whether that number is an EXACT count
  /// of the members who read (as opposed to a floor).
  ///
  /// Exact when the whole tally was built in this session — that is the only
  /// case where "unread = members - 1 - readCount" is a fact rather than a
  /// guess. A row whose read state came back from disk contributes readers
  /// whose identities were never stored ([isGroupRowReadByAnyMember]), so it
  /// reports the floor of 1 and stays inexact even once live receipts start
  /// arriving again ([_readerTallyPartlyUnknown]).
  ({int readCount, bool exactCount}) groupRowReadTally(String msgID,
      {String? groupID}) {
    final live = _messageReaders[msgID]?.length ?? 0;
    if (live == 0) {
      // Either nobody has read it — an exact zero — or the fact was restored
      // and only the boolean survived, which makes 1 a lower bound.
      final restored = isGroupRowReadByAnyMember(msgID, groupID: groupID);
      return (readCount: restored ? 1 : 0, exactCount: !restored);
    }
    return (
      readCount: live,
      exactCount: !_readerTallyPartlyUnknown.contains(msgID),
    );
  }

  /// The receiver-side mirror of [isGroupRowReadByAnyMember]. Same reasoning,
  /// same limits: `isReceived` on the author's own row survives a restart,
  /// the receiver IDENTITIES never do.
  bool isGroupRowReceivedByAnyMember(String msgID, {String? groupID}) {
    final row = _ownGroupRowFor(msgID, groupID: groupID);
    return row != null && row.isReceived;
  }

  /// The receiver-side mirror of [groupRowReadTally].
  ///
  /// Why it exists: a row that was RECEIVED but never READ before a restart
  /// restored neither a floor nor an inexactness marker, so a receiver badge
  /// showed nothing for a message members really had got — and could later show
  /// an exact-looking 1 once one live receipt arrived. Hosts must be able to ask
  /// the receiver question the same way they ask the read one.
  ({int receiverCount, bool exactCount}) groupRowReceiveTally(String msgID,
      {String? groupID}) {
    final live = _messageReceivers[msgID]?.length ?? 0;
    if (live == 0) {
      final restored = isGroupRowReceivedByAnyMember(msgID, groupID: groupID);
      return (receiverCount: restored ? 1 : 0, exactCount: !restored);
    }
    return (
      receiverCount: live,
      exactCount: !_receiverTallyPartlyUnknown.contains(msgID),
    );
  }

  /// The author's own group row [msgID] resolves to (primary id or `gmid:`
  /// alias), or null. Scoped to [groupID]'s history when it is known; the
  /// fallback scan is restricted to GROUP rows so a C2C row can never answer a
  /// group question.
  ChatMessage? _ownGroupRowFor(String msgID, {String? groupID}) {
    if (msgID.isEmpty) return null;
    Iterable<List<ChatMessage>> buckets;
    if (groupID != null && groupID.isNotEmpty) {
      final list = _historyById[ConversationIdUtils.normalize(groupID)] ??
          _historyById[groupID];
      if (list == null) return null;
      buckets = [list];
    } else {
      buckets = _historyById.values;
    }
    for (final bucket in buckets) {
      for (final msg in bucket) {
        if (!msg.isSelf) continue;
        if (msg.groupId == null) continue;
        if (msg.msgID == msgID || msg.altMsgIds.contains(msgID)) return msg;
      }
    }
    return null;
  }

  /// TEST-ONLY: apply a peer receipt as if it had arrived on the wire (a
  /// `bind:<sha256(text)>` msgID is a C2C content receipt).
  Future<void> debugHandleReceiptForTest(
          String msgID, String receiptType, String sender,
          {String? groupID}) =>
      _handleReceipt(msgID, receiptType, sender, groupID);

  /// TEST-ONLY: drop the in-memory receipt tallies, leaving the persisted row
  /// flags alone — i.e. put this service in exactly the state a restart
  /// produces (the maps are rebuilt from live traffic only). Lets a scenario
  /// assert the reload behaviour without tearing the shared service down.
  void debugClearReceiptTalliesForTest() {
    _messageReceivers.clear();
    _messageReaders.clear();
    _readerTallyPartlyUnknown.clear();
    _receiverTallyPartlyUnknown.clear();
  }

  // Get list of users who received a group message
  List<String> getMessageReceivers(String msgID) {
    return _messageReceivers[msgID]?.toList() ?? [];
  }

  // Get count of users who received a group message
  int getMessageReceiverCount(String msgID) {
    return _messageReceivers[msgID]?.length ?? 0;
  }

  // Mark message as read and send read receipt
  Future<void> markMessageAsRead(String peerId, String msgID,
      {String? groupID}) async {
    // Update message status in history
    final id = groupID ?? peerId;
    final history = _historyById[id];
    if (history != null) {
      for (int i = 0; i < history.length; i++) {
        final msg = history[i];
        // Alias-aware (GH-9): UIKit may hold the id of the cross-path copy
        // that was absorbed into this row (the native advanced-listener id
        // when the poll copy was persisted first).
        if ((msg.msgID == msgID || msg.altMsgIds.contains(msgID)) &&
            !msg.isSelf) {
          // Update received message to read status
          final updatedMsg = msg.copyWith(isRead: true);
          history[i] = updatedMsg;
          // Send read receipt. In a group the author has never seen OUR msgID,
          // so echo the cross-peer alias when the row carries one — same rule
          // as the automatic 'received' receipt in ingestInboundGroupText.
          final wireMsgID = groupID == null
              ? msgID
              : msg.altMsgIds.firstWhere(
                  (id) => id.startsWith('gmid:'),
                  orElse: () => msgID,
                );
          // STARTED BEFORE THE HISTORY WRITE, deliberately (codex P1): the
          // native send and the park's account-scope lookup both sit in
          // [_sendReceipt]'s SYNCHRONOUS prefix, so starting it here keeps them
          // in the caller's instance context. Awaiting `_saveHistory` first put
          // them after an await, where the multi-instance harness may already
          // have made another account current — the receipt would then leave on
          // the wrong instance and park under the wrong account's scope. The two
          // are independent (the author does not care about our persistence),
          // so both are awaited below.
          //
          // A group receipt goes to the row's AUTHOR (their per-group key),
          // not to the conversation id.
          //
          // ERROR HANDLING IS ATTACHED IMMEDIATELY (codex), because the two
          // futures are now in flight together: a receipt rejection between the
          // call and its await would otherwise reach the zone as an unhandled
          // error, and a rejection of the history write would leave the receipt
          // future un-awaited. The ORDER the old code produced is preserved —
          // the history error propagates first, the receipt's only after it — so
          // callers see exactly what they saw before.
          Object? receiptError;
          StackTrace? receiptStack;
          final receiptSettled = _sendReceipt(
                  groupID == null ? peerId : msg.fromUserId, wireMsgID, 'read',
                  groupID: groupID)
              .catchError((Object e, StackTrace st) {
            receiptError = e;
            receiptStack = st;
          });
          await _saveHistory(id);
          await receiptSettled;
          final failure = receiptError;
          if (failure != null) {
            Error.throwWithStackTrace(
                failure, receiptStack ?? StackTrace.current);
          }
          break;
        }
      }
    }
  }

  // Send reaction via the typed C2C control transport.
  Future<void> sendReaction(
      String peerId, String msgID, String reactionID, String action,
      {String? groupID}) async {
    if (groupID != null) return;
    if (isSelfPeer(peerId)) return; // self conversation: local-only
    if (msgID.isEmpty || reactionID.isEmpty || _selfId.isEmpty) {
      throw ArgumentError('Reaction fields cannot be empty');
    }
    if (action != 'add' && action != 'remove') {
      throw ArgumentError.value(action, 'action', 'Must be add or remove');
    }
    try {
      final json = {
        'type': 'reaction',
        'msgID': msgID,
        'reactionID': reactionID,
        'action': action, // 'add' or 'remove'
        'sender': _wireSelfSender(),
      };
      final jsonString = jsonEncode(json);
      final jsonBytes = utf8.encode(jsonString);

      final pu = peerId.toNativeUtf8();
      final dataPtr = pkgffi.malloc.allocate<ffi.Uint8>(jsonBytes.length);
      int result;
      try {
        dataPtr.asTypedList(jsonBytes.length).setAll(0, jsonBytes);
        result = _ffi.sendC2CControlNative(pu, dataPtr, jsonBytes.length, 2);
      } finally {
        pkgffi.malloc.free(pu);
        pkgffi.malloc.free(dataPtr);
      }
      if (result != 1) {
        throw Exception('Failed to send reaction');
      }
    } catch (e) {
      rethrow;
    }
  }

  // Storage key used by the offline-message queue for group messages.
  // Prefixed so it can't collide with the 64-char hex peer IDs used for the
  // C2C queue, which share the same persistence backing store.
  String _groupOfflineQueueKey(String groupId) => 'group:$groupId';

  Future<void> sendGroupText(String groupId, String text,
      {String? cloudCustomData}) async {
    await sendGroupTextWithResult(groupId, text, cloudCustomData: cloudCustomData);
  }

  Future<ChatMessage> sendGroupTextWithResult(String groupId, String text,
      {String? clientMessageID, String? cloudCustomData}) async {
    final outgoing = parseOutgoingChatText(text);
    _validateOutgoingText(outgoing);
    text = outgoing.text;
    // Consume any armed reply-quote cloudCustomData (the composer reply flow
    // routes group sends through the same provider.sendText, which can't pass
    // it). Always consume — even on the offline branch — so an armed value can
    // never leak into a later send.
    cloudCustomData = _consumeArmedCloudCustomData(cloudCustomData);
    _validateOutgoingAnnotation(cloudCustomData);
    // P0-C1: parallel of the C2C offline-queue behavior. Group messages
    // used to be sent fire-and-forget even when we had no DHT connection
    // — Tox would silently drop them with no path for recovery, and the
    // user only learned about it when peers asked why their replies went
    // nowhere. Now: if we're not connected, queue the message and surface
    // it as pending; drain on the next conn:success.
    //
    // "Connected" has to mean the GROUP, not just our DHT link. A group
    // restored from the savefile, or just rejoined, stays CONNECTING until a
    // peer handshake completes — seconds to minutes after conn:success — and
    // in that state tox_group_send_message SUCCEEDS while delivering to
    // nobody (gc_send_message: `sent > 0 || confirmed_peers == 0`). NGC has
    // no history sync, so a message "sent" then was lost for good while
    // showing as delivered. Queue it; it drains when native reports the
    // group's first confirmed peer (a groupJoinNotification).
    if (!_isConnected || !_groupWireReady(groupId)) {
      // Offline: the armed read-receipt intent is consumed HERE (it must not
      // leak onto an unrelated next send) and stamped on the pending row. The
      // intent is author-local metadata -- it never travels on the wire -- so
      // the queue item does not need it: drain flips this same row in place
      // (copyWith), and the row persists the flag across a restart. It used to
      // be dropped, so a group message composed offline lost its receipt
      // indicator/menu once the page was reloaded from history.
      return _queueOfflineGroupText(
        groupId,
        text,
        cloudCustomData: cloudCustomData,
        clientMessageID: clientMessageID,
        contentKind: outgoing.contentKind,
        needReadReceipt: _consumeArmedNeedReadReceipt(),
      );
    }
    final annotated = _sendAnnotatedTextChecked(
      groupId, text, outgoing.contentKind, cloudCustomData, group: true,
    );
    if (annotated == null) _sendGroupTextByKindChecked(groupId, text, outgoing.contentKind);
    // Read the cross-peer id IMMEDIATELY after the synchronous send: it is
    // thread-local and only describes the send that just happened.
    final alias = _groupSendAlias(groupId);
    final msgID = _usableClientMessageID(clientMessageID)
        ? clientMessageID!
        : '${DateTime.now().millisecondsSinceEpoch}_${_msgIDSequence++}_${_selfId}_$groupId';
    final out = ChatMessage(
      text: text,
      fromUserId: _selfId,
      isSelf: true,
      timestamp: DateTime.now(),
      groupId: groupId,
      msgID: msgID,
      cloudCustomData: cloudCustomData,
      annotationDelivered: annotated?.queued ?? false,
      needReadReceipt: _consumeArmedNeedReadReceipt(),
      contentKind: outgoing.contentKind,
      altMsgIds: [if (alias != null) alias],
    );
    _lastByPeer[groupId] = out;
    _unreadByPeer[_unreadKey(groupId)] = 0;
    _appendHistory(groupId, out);
    _messages.add(out);
    return out;
  }

  Future<ChatMessage> _queueOfflineGroupText(String groupId, String text,
      {String? cloudCustomData,
      String? clientMessageID,
      required ChatMessageContentKind contentKind,
      bool needReadReceipt = false}) async {
    _validateTextTransportPayload(text);
    if (contentKind == ChatMessageContentKind.action && text.isEmpty) {
      throw _InvalidTextTransportPayload('ACTION payload must not be empty.');
    }
    // INVARIANT (drain depends on this): the queue item and the pending row
    // MUST share this one `now` — `_sendPendingGroupMessages` identifies this
    // item's row by EXACT-ms timestamp equality. Don't split into two calls.
    final now = DateTime.now();
    final storageKey = _groupOfflineQueueKey(groupId);
    // Compute msgID before enqueuing so the queue item carries the durable id.
    final msgID = _usableClientMessageID(clientMessageID)
        ? clientMessageID!
        : '${now.millisecondsSinceEpoch}_${_msgIDSequence++}_${_selfId}_$groupId';
    await _addToOfflineQueue(storageKey, (
      kind: 'text',
      text: text,
      filePath: null,
      fileName: null,
      timestamp: now,
      msgID: msgID,
      cloudCustomData: cloudCustomData,
      contentKind: contentKind,
      control: null,
    ));
    final msg = ChatMessage(
      text: text,
      fromUserId: _selfId,
      isSelf: true,
      timestamp: now,
      groupId: groupId,
      isPending: true,
      msgID: msgID,
      // Persist the armed reply/forward metadata on the pending bubble so it
      // survives restart before reconnect (drain flips this same row to
      // delivered, keeping it). Parity with the C2C offline path.
      cloudCustomData: cloudCustomData,
      needReadReceipt: needReadReceipt,
      contentKind: contentKind,
    );
    _lastByPeer[groupId] = msg;
    _appendHistory(groupId, msg);
    _messages.add(msg);
    return msg;
  }

  /// Drains pending group messages for [groupId]. Called after a
  /// conn:success transition, when we believe we can reach the DHT and
  /// therefore the peers we're grouped with. There is no per-group-member
  /// presence in Tox's old-conference or new-group APIs (peers come and
  /// go independently), so the trigger is the overall connection state
  /// rather than per-peer online status as it is for C2C.
  Future<void> retryPendingGroupMessages(String groupId) {
    if (groupId.isEmpty) {
      throw ArgumentError.value(groupId, 'groupId', 'must not be empty');
    }
    return _sendPendingGroupMessages(groupId);
  }

  final Set<String> _groupDrainInFlight = <String>{};
  final Set<String> _groupDrainRerun = <String>{};

  /// Single-flight per group. The drain is triggered from more than one place
  /// (conn:success, a group's self-join, the manual retry) and suspends on
  /// persistence between items: two overlapping runs each held their own
  /// queue snapshot and could put the same message on the wire twice.
  Future<void> _sendPendingGroupMessages(String groupId) async {
    if (!_groupDrainInFlight.add(groupId)) {
      _groupDrainRerun.add(groupId); // pick up whatever the trigger was about
      return;
    }
    try {
      do {
        _groupDrainRerun.remove(groupId);
        final claimed = <String>[];
        try {
          await _sendPendingGroupMessagesOnce(groupId, claimed);
        } finally {
          _claimedSends.removeAll(claimed);
        }
      } while (_groupDrainRerun.contains(groupId) && !_pollDisposed);
    } finally {
      _groupDrainInFlight.remove(groupId);
      _groupDrainRerun.remove(groupId);
    }
  }

  Future<void> _sendPendingGroupMessagesOnce(
      String groupId, List<String> claimed) async {
    final storageKey = _groupOfflineQueueKey(groupId);
    final pending = List<OfflineMessageItem>.from(_getOfflineQueue(storageKey));
    if (pending.isEmpty) return;
    _logger?.log(
        '[FfiChatService] _sendPendingGroupMessages: draining ${pending.length} item(s) for groupId=$groupId');
    var history = _historyById[groupId];
    for (final item in pending) {
      // We only queue text items today; skip anything that snuck in as a
      // file (group file transfer is unsupported anyway — see sendGroupFile).
      if (item.kind != 'text' || item.text.isEmpty) {
        await _offlineQueuePersistence.removeItem(storageKey, item);
        continue;
      }
      if (!_isConnected || !_groupWireReady(groupId)) {
        // Not (yet) deliverable: keep the rest queued. The drain runs again on
        // the next conn:success and when this group reports its self-join or
        // its first confirmed peer.
        _logger?.log(
            '[FfiChatService] _sendPendingGroupMessages: $groupId not deliverable yet; ${pending.length - pending.indexOf(item)} item(s) kept in queue');
        break;
      }
      // dispose() may have freed the native instance while the previous
      // iteration awaited persistence.
      if (_pollDisposed) return;
      if (!_claimForDispatch(storageKey, item, history, claimed)) {
        // A tombstone, cancelled, owned by someone else, or gone since the
        // snapshot.
        await _settleRefusedItem(storageKey, groupId, item, history);
        continue;
      }
      if (item.control == OfflineSendControl.retry) {
        final cleared =
            await _clearRetryFailureDurably(groupId, history, item);
        if (!cleared ||
            _pollDisposed ||
            !_isConnected ||
            !_groupWireReady(groupId)) {
          // Keep it queued; the drain runs again on the next trigger.
          _claimedSends.remove(item.msgID);
          claimed.remove(item.msgID);
          break;
        }
        // The clear may have loaded the conversation.
        history ??= _historyById[groupId];
      }
      var dispatched = false;
      // See the C2C drain: set once the send succeeded, before the removal.
      var sent = false;
      try {
        final annotated = _sendAnnotatedTextChecked(
          groupId, item.text, item.contentKind, item.cloudCustomData, group: true,
        );
        if (annotated == null) _sendGroupTextByKindChecked(groupId, item.text, item.contentKind);
        sent = true;
        _markDispatched(item);
        // The row was created while offline, so it has no cross-peer alias:
        // the pseudo id only exists once the message is actually on the wire.
        // Capture it now, immediately after the synchronous send, and stamp it
        // onto the existing row below — a queued group message must be able to
        // collect read receipts exactly like a directly-sent one.
        final drainedAlias = _groupSendAlias(groupId);
        // Stamp the alias BEFORE the first await. A peer can receipt this
        // message while we are still persisting the queue removal, and a
        // receipt that arrives against an alias-less row now resolves to
        // nothing and is DROPPED by the unresolved-control path — the flip
        // side of the pollution fix. The durable queue-clear ordering below is
        // unchanged; this only moves an in-memory field write earlier.
        //
        // NOT gated on isPending: history loading clears isPending on every
        // row from a previous session, while the queue item survives the
        // restart and drains here. A row composed offline before a restart
        // used to be skipped, so it never got the alias and no read receipt
        // could ever correlate to it. Identity is the queue item's own msgID
        // (_offlineRowMatchesItem), not the pending flag -- so a non-pending
        // row is only taken on that exact identity: a legacy item without a
        // msgID matches by millisecond, which two identical texts can share,
        // and it keeps the pending gate. A row that already carries a `gmid:`
        // alias was sent and is never re-stamped.
        var stampedSettledRow = false;
        if (drainedAlias != null && history != null) {
          final itemMs = item.timestamp.millisecondsSinceEpoch;
          final exactIdentity = item.msgID?.isNotEmpty ?? false;
          for (int i = history.length - 1; i >= 0; i--) {
            final msg = history[i];
            if (msg.isSelf &&
                (msg.isPending || exactIdentity) &&
                msg.filePath == null &&
                msg.text == item.text &&
                msg.contentKind == item.contentKind &&
                !msg.altMsgIds.any((id) => id.startsWith('gmid:')) &&
                _offlineRowMatchesItem(msg, item, itemMs)) {
              history[i] = msg.copyWith(
                altMsgIds: [...msg.altMsgIds, drainedAlias],
                annotationDelivered: annotated?.queued,
              );
              stampedSettledRow = !msg.isPending;
              break;
            }
          }
        }
        // #25 Option B: durably clear the queue entry NOW (after send, before
        // the history reconcile) so a crash can't make the next drain re-send.
        // Same reorder as the C2C drain paths.
        await _offlineQueuePersistence.removeItem(storageKey, item);
        // #28 / #25 Property 5 (group): the send succeeded AND the queue entry
        // is durably gone. Any throw past here is a post-dispatch reconcile
        // failure, NOT a send failure — the catch must not mark it failed or
        // re-remove. (A removeItem throw above leaves dispatched=false, which is
        // treated as not-yet-dispatched, matching the C2C drain.)
        dispatched = true;
        // Flip the matching pending bubble to delivered. Identity via
        // _offlineRowMatchesItem (msgID-first, exact-ms fallback) — not a ±10s
        // window, which could cross two identical group texts queued close
        // together. (Same Bug-F-class fix as the C2C drain matchers.)
        if (history != null) {
          final itemMs = item.timestamp.millisecondsSinceEpoch;
          for (int i = history.length - 1; i >= 0; i--) {
            final msg = history[i];
            // A row an earlier attempt marked failed (exact identity only)
            // is delivered now as well.
            final exactFailed = msg.isFailed &&
                (item.msgID?.isNotEmpty ?? false) &&
                msg.msgID == item.msgID;
            if (msg.isSelf &&
                (msg.isPending || exactFailed) &&
                msg.filePath == null &&
                msg.text == item.text &&
                msg.contentKind == item.contentKind &&
                _offlineRowMatchesItem(msg, item, itemMs)) {
              // The alias was stamped before the awaits above; this only
              // clears the pending (or failed) flag.
              history[i] = msg.copyWith(isPending: false, isFailed: false,
                  annotationDelivered: annotated?.queued);
              _lastByPeer[groupId] = history[i];
              try {
                await _saveHistory(groupId);
              } catch (_) {}
              if (exactFailed) {
                _reportFailureCleared(msg.msgID);
                try {
                  _messages.add(history[i]);
                } catch (_) {}
              }
              break;
            }
          }
          // A restarted (already non-pending) row skipped the flip above, so
          // its new alias must be persisted here or the next restart drops it
          // while the queue item is already gone.
          if (stampedSettledRow) {
            try {
              await _saveHistory(groupId);
            } catch (_) {}
          }
        }
        await Future.delayed(const Duration(milliseconds: 100));
      } on _InvalidTextTransportPayload catch (e, stackTrace) {
        _logger?.logError(
            '[FfiChatService] _sendPendingGroupMessages: invalid queued text '
            'for group $groupId; leaving queue item pending',
            e,
            stackTrace);
        break;
      } on _TextTransportSendError catch (e, stackTrace) {
        if (dispatched) {
          _logger?.logError(
              '[FfiChatService] _sendPendingGroupMessages: post-dispatch '
              'reconcile failed for an already-sent group text (delivered; row '
              'self-heals on reload)',
              e,
              stackTrace);
          continue;
        }
        _logger?.logError(
            '[FfiChatService] _sendPendingGroupMessages: native send failed '
            'for group $groupId; leaving queue item pending',
            e,
            stackTrace);
        break;
      } catch (e, stackTrace) {
        if (dispatched) {
          // #25 Property 5 (group): the message WAS sent and the queue entry
          // removed; only the post-dispatch history reconcile threw. Do NOT mark
          // it failed (it was delivered) and do NOT re-remove — the pending row
          // self-heals to delivered on the next reload.
          _logger?.logError(
              '[FfiChatService] _sendPendingGroupMessages: post-dispatch '
              'reconcile failed for an already-sent group text (delivered; row '
              'self-heals on reload)',
              e,
              stackTrace);
          continue;
        }
        // #28: a genuine pre-dispatch send failure. Mirror the C2C drain —
        // surface a failed bubble (flip the pending row non-pending) instead of
        // silently dropping the message, then clear the queue entry (one drain
        // attempt per online transition, matching C2C semantics). Previously this
        // catch only removed the item, leaving the bubble stuck pending forever
        // and the message lost with no UI signal.
        if (sent) {
          // Delivered, but the queue entry could not be removed: retry the
          // removal once, show the row as delivered (the reconcile after the
          // removal never ran), and never report it failed.
          _logger?.logError(
              '[FfiChatService] queued item sent but its queue entry could '
              'not be removed',
              e,
              stackTrace);
          try {
            await _offlineQueuePersistence.removeItem(storageKey, item);
          } catch (_) {}
          await _reconcileSentItem(groupId, history, item);
          continue;
        }
        _logger?.logError(
            '[FfiChatService] _sendPendingGroupMessages: drain failed for group $groupId',
            e,
            stackTrace);
        if (!await _commitDrainFailure(storageKey, groupId, history, item,
            isFile: false)) {
          break;
        }
      }
    }
  }

  Future<void> _drainAllPendingGroupMessages() async {
    for (final gid in List<String>.from(_knownGroups)) {
      // Spawned unawaited from the poll body; each retry batch suspends on
      // persistence, so dispose()/uninit can land between iterations.
      if (_pollDisposed) return;
      try {
        await retryPendingGroupMessages(gid);
      } catch (e, st) {
        _logger?.logError(
            '[FfiChatService] _drainAllPendingGroupMessages: error for $gid',
            e,
            st);
      }
    }
  }

  Future<void> sendGroupFile(String groupId, String filePath) async {
    // Tox protocol only supports peer-to-peer file transfer, not group file transfer.
    // Throw a user-facing message so the UI can show it via onSDKFailed.
    throw Exception(
        'File transfer in group chats is not supported. Please send files in a private chat.');
  }

  /// H-B: tox_file_send caps the filename at 255 UTF-8 bytes. Multi-byte
  /// names (Chinese, emoji, …) hit the limit at ~85 chars and the C side
  /// silently rejects the transfer. Truncate to [maxBytes] UTF-8 bytes
  /// while preserving the file extension and snapping to a valid UTF-8
  /// boundary so the resulting name is still well-formed.
  String _truncateFileNameForTox(String name, {int maxBytes = 250}) {
    final bytes = utf8.encode(name);
    if (bytes.length <= maxBytes) return name;
    final ext = p.extension(name); // includes leading dot, e.g. ".jpg"
    final extBytes = utf8.encode(ext).length;
    final base = p.basenameWithoutExtension(name);
    final baseBudget = maxBytes - extBytes;
    if (baseBudget <= 0) {
      // Pathological case: extension alone exceeds the budget. Drop the
      // extension and truncate the base by bytes.
      int lo = 0, hi = base.length;
      while (lo < hi) {
        final mid = (lo + hi + 1) >> 1;
        if (utf8.encode(base.substring(0, mid)).length <= maxBytes) {
          lo = mid;
        } else {
          hi = mid - 1;
        }
      }
      return base.substring(0, lo);
    }
    // Binary search the longest character prefix of [base] whose UTF-8
    // encoding fits in [baseBudget] bytes.
    int lo = 0, hi = base.length;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (utf8.encode(base.substring(0, mid)).length <= baseBudget) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return base.substring(0, lo) + ext;
  }

  /// H-B: when [originalPath]'s basename is too long for tox, materialise
  /// a symlink (or a fallback copy) under a temp dir whose name is the
  /// truncated form. Returns the path the FFI layer should send. The
  /// caller is responsible for cleaning up the temp entry — we currently
  /// rely on the OS temp-dir reaper since the transfer outlives the call.
  Future<String> _materializeSafeSendPath(String originalPath) async {
    final basename = p.basename(originalPath);
    final safeName = _truncateFileNameForTox(basename);
    if (safeName == basename) return originalPath;
    try {
      final dir = await Directory.systemTemp.createTemp('tim2tox_send_');
      final linkPath = p.join(dir.path, safeName);
      try {
        await Link(linkPath).create(originalPath);
        return linkPath;
      } catch (_) {
        // Symlink creation failed (Windows w/o privileges, FUSE mounts,
        // etc.). Fall back to a copy so the send still succeeds.
        await File(originalPath).copy(linkPath);
        return linkPath;
      }
    } catch (e, st) {
      _logger?.logError(
          '[FfiChatService] _materializeSafeSendPath: failed to materialise truncated basename=${p.basename(originalPath)}; falling back to original file',
          e.runtimeType,
          st);
      return originalPath;
    }
  }

  /// Send [filePath] to [peerId] over a Tox file transfer.
  ///
  /// Returns the local echo `ChatMessage` this send produced — the delivered
  /// row on the online path, the `isPending` row queued by
  /// [_queueOfflineFile] when the friend is offline — or `null` when
  /// [addToChatHistory] is false (no echo). The echo's `msgID` is the
  /// identity the UI layer must adopt for its optimistic message: without
  /// it the UIKit's `created_temp_id-*` bubble and the echo arriving on
  /// [messages] were two different rows, and every image / file send showed
  /// twice (one stuck "sending", one delivered). Text sends have always
  /// returned their echo via [sendTextWithResult]; this is the same contract.
  Future<ChatMessage?> sendFile(
    String peerId,
    String filePath, {
    bool addToChatHistory = true,
    bool throwIfOffline = false,
  }) async {
    // Normalize friend ID to 64 characters (public key length)
    final normalizedPeerId = _normalizeFriendId(peerId);
    // Check if file exists
    final file = File(filePath);
    if (!await file.exists()) {
      throw Exception('File does not exist');
    }
    final fileSize = await file.length();
    if (fileSize == 0) {
      throw Exception('File is empty');
    }
    if (isSelfPeer(peerId)) {
      // Self conversation: no transfer. The row references [filePath] exactly
      // like a delivered send does. The queue drain passes
      // addToChatHistory:false (its pending row already exists) -> no row.
      if (!addToChatHistory) return null;
      return _appendSelfRow(ChatMessage(
        text: '',
        fromUserId: _selfId,
        isSelf: true,
        timestamp: DateTime.now(),
        groupId: null,
        filePath: filePath,
        fileName: p.basename(filePath),
        mediaKind: _detectKind(filePath),
        fileSize: fileSize,
        isPending: false,
        msgID:
            '${DateTime.now().millisecondsSinceEpoch}_${_msgIDSequence++}_$_selfId',
      ));
    }
    // Check if friend is online
    final friends = await getFriendList();
    final friend = friends.firstWhere((f) => f.userId == normalizedPeerId,
        orElse: () => (
              userId: normalizedPeerId,
              nickName: '',
              status: '',
              online: false
            ));
    final isOnline = friend.online;

    if (!isOnline) {
      if (throwIfOffline) {
        // Drain path: friend went offline again before our send landed.
        // Leak the signal so _sendPendingMessages can leave the queue item
        // in place for the next online transition.
        throw const _OfflineDuringDrain();
      }
      // Friend is offline - queue the file send and surface a pending bubble.
      // Drain happens on the next online transition (see _sendPendingMessages).
      if (addToChatHistory) {
        return _queueOfflineFile(normalizedPeerId, filePath, fileSize);
      }
      return null;
    }

    // H-B: if the basename exceeds tox's 255-UTF-8-byte filename limit,
    // hand the FFI a symlink/copy with a safely-truncated name. The
    // history record below still uses the original [filePath] so the UI
    // and on-disk references stay intact.
    final effectiveSendPath = await _materializeSafeSendPath(filePath);

    // Friend is online - send immediately
    final pto = normalizedPeerId.toNativeUtf8();
    final pfp = effectiveSendPath.toNativeUtf8();
    final instanceId = _ffi.getCurrentInstanceId();
    final ({int result, int? transferId}) dispatch;
    try {
      dispatch = addToChatHistory
          ? _ffi.sendFileTracked(instanceId, pto, pfp)
          : (result: _ffi.sendFileNative(instanceId, pto, pfp), transferId: null);
    } finally {
      pkgffi.malloc.free(pto);
      pkgffi.malloc.free(pfp);
    }
    final result = dispatch.result;
    if (result <= 0) {
      // -4 == FRIEND_NOT_CONNECTED: friend was reported online by the
      // pre-check but went offline before the FFI call landed. Fall through
      // to queueing instead of throwing so the UI keeps the message pending.
      if (result == -4) {
        if (throwIfOffline) {
          throw const _OfflineDuringDrain();
        }
        if (addToChatHistory) {
          return _queueOfflineFile(normalizedPeerId, filePath, fileSize);
        }
      }
      final message = switch (result) {
        -1 => 'Tox is not ready. Please wait for connection.',
        -2 => 'Invalid peer ID format.',
        -3 => 'Peer is not in your friend list.',
        -4 => 'Peer is offline. Try again when they are online.',
        -5 => 'QR card file missing or empty.',
        -6 => 'Cannot read QR card file.',
        -7 => 'Tox refused the file transfer.',
        _ => 'Failed to send file (code $result).',
      };
      throw Exception(message);
    }
    if (!addToChatHistory) {
      return null;
    }

    // add a local outgoing message immediately
    final kind = _detectKind(filePath);
    // P1-1: include the same monotonic sequence used for inbound msgIDs so
    // back-to-back outgoing file sends in the same millisecond don't collide
    // (which would let history dedupe drop the second message).
    final msgID =
        '${DateTime.now().millisecondsSinceEpoch}_${_msgIDSequence++}_$_selfId';
    final out = ChatMessage(
      text: '',
      fromUserId: _selfId,
      isSelf: true,
      timestamp: DateTime.now(),
      groupId: null,
      filePath: filePath,
      fileName: p.basename(filePath),
      mediaKind: kind,
      fileSize: fileSize,
      isPending: false,
      msgID: msgID,
    );
    // Update last message for this peer
    _lastByPeer[normalizedPeerId] = out;
    final transferId = dispatch.transferId;
    if (transferId != null) {
      _trackedFileSends[(instanceId, transferId)] =
          (peerId: normalizedPeerId, path: filePath, msgId: msgID);
    } else {
      // Older native libraries identify progress by peer only.
      _lastSentPathByPeer[normalizedPeerId] = filePath;
      _pathToMsgID[filePath] = msgID;
      _msgIDToSentPath[msgID] = filePath;
    }
    // Add to history FIRST, then trigger stream update
    // This ensures getHistory() returns the new message when stream listener refreshes
    _appendHistory(normalizedPeerId, out);
    // Trigger stream update - listener will refresh from getHistory()
    _messages.add(out);
    return out;
  }

  // File transfer control methods
  void _handleTrackedFileSendEvent(String event) {
    final parts = event.split(':');
    if (parts.length < 3) return;
    final instanceId = int.tryParse(parts[1]);
    final transferId = int.tryParse(parts[2]);
    if (instanceId == null ||
        transferId == null ||
        !_ownsEventInstance(instanceId)) {
      return;
    }
    final key = (instanceId, transferId);
    final send = _trackedFileSends[key];
    if (send == null) return;
    if (parts[0] == 'file_send_failed') {
      _trackedFileSends.remove(key);
      _recordFileSendOutcome(send.peerId, send.msgId, failed: true);
      return;
    }
    if (parts.length != 5) return;
    final sent = int.tryParse(parts[3]);
    final total = int.tryParse(parts[4]);
    if (sent == null || total == null) return;
    if (sent == total && total >= 0) {
      _trackedFileSends.remove(key);
      _recordFileSendOutcome(send.peerId, send.msgId, failed: false);
    }
    _progressCtrl.add((
      instanceId: instanceId,
      peerId: send.peerId,
      path: send.path,
      received: sent,
      total: total,
      isSend: true,
      msgID: send.msgId,
    ));
  }

  void _recordFileSendOutcome(
    String peerId,
    String msgId, {
    required bool failed,
  }) {
    final history = _historyById[peerId];
    if (history == null) return;
    final index = history.indexWhere((row) => row.msgID == msgId);
    if (index < 0 || history[index].isCancelled) return;
    final terminal = history[index].copyWith(
      isPending: false,
      isFailed: failed,
      isOutgoingFileComplete: !failed,
    );
    history[index] = terminal;
    if (_lastByPeer[peerId]?.msgID == msgId) _lastByPeer[peerId] = terminal;
    _messages.add(terminal);
    unawaited(_saveHistory(peerId).catchError((Object error, StackTrace st) {
      _logger?.logError('Failed to persist outgoing file transfer result', error, st);
    }));
  }

  Future<void> _cancelFileTransferBestEffort(
    String peerId,
    int fileNumber, {
    required int? instanceId,
    required String reason,
  }) async {
    try {
      await rejectFileTransfer(peerId, fileNumber, instanceId: instanceId);
    } catch (error, stackTrace) {
      _logger?.logError(
        '[FfiChatService] file_request: native CANCEL cleanup failed ($reason), peerId=$peerId, fileNumber=$fileNumber, instanceId=$instanceId',
        error,
        stackTrace,
      );
    }
  }

  Future<void> _handleFileAcceptFailure({
    required String uid,
    required int fileNumber,
    required int? instanceId,
    required bool hasPendingRow,
    required String transferKind,
    required Object error,
    required StackTrace stackTrace,
  }) async {
    _logger?.logError(
      '[FfiChatService] file_request: acceptFileTransfer ($transferKind) failed',
      error,
      stackTrace,
    );
    final reason =
        error is FileControlException ? error.receiveFailureReason : null;
    if (reason != null) {
      // Checklist M5: emitted before the cleanup drops the tracking entry.
      _emitReceiveFailure(uid, fileNumber, reason);
    }
    await runFileAcceptFailureCleanup(
      hasPendingRow: hasPendingRow,
      markPendingFailed: () => _markFileTransferFailed(uid, fileNumber, null),
      cancelNative: () =>
          rejectFileTransfer(uid, fileNumber, instanceId: instanceId),
      onCancelFailure: (cleanupError, cleanupStackTrace) {
        _logger?.logError(
          '[FfiChatService] file_request: native CANCEL cleanup failed after accept error, uid=$uid, fileNumber=$fileNumber, instanceId=$instanceId',
          cleanupError,
          cleanupStackTrace,
        );
      },
    );
  }

  /// Accept file transfer. [instanceId] must be the receiver's instance (from file_request event);
  /// if omitted, uses current instance (wrong in multi-instance when event is for another instance).
  Future<void> acceptFileTransfer(String peerId, int fileNumber,
      {int? instanceId}) async {
    // Normalize friend ID to 64 characters (public key length)
    final normalizedPeerId = _normalizeFriendId(peerId);
    final pto = normalizedPeerId.toNativeUtf8();
    final effectiveInstanceId = instanceId ?? _ffi.getCurrentInstanceId();
    final result = _ffi.fileControlNative(
        effectiveInstanceId, pto, fileNumber, 0); // 0 = RESUME
    pkgffi.malloc.free(pto);
    if (result <= 0) {
      final message = Tim2ToxFfi.fileControlErrorMessage(result) ??
          'Failed to accept file transfer (code $result).';
      throw FileControlException(result, message);
    }
  }

  /// True when the host set the auto-download limit to 0 or less: it takes
  /// no incoming files (see the file_request handler).
  Future<bool> _incomingFilesDisabled() async {
    final prefs = _prefs;
    if (prefs == null) return false;
    try {
      return await prefs.getAutoDownloadSizeLimit() <= 0;
    } catch (_) {
      return false;
    }
  }

  Future<void> rejectFileTransfer(String peerId, int fileNumber,
      {int? instanceId}) async {
    final normalizedPeerId = _normalizeFriendId(peerId);
    final pto = normalizedPeerId.toNativeUtf8();
    final effectiveInstanceId = instanceId ?? _ffi.getCurrentInstanceId();
    final result = _ffi.fileControlNative(
        effectiveInstanceId, pto, fileNumber, 2); // 2 = CANCEL
    pkgffi.malloc.free(pto);
    if (result <= 0) {
      final message = switch (result) {
        -1 => 'Invalid arguments.',
        -2 => 'Friend not found.',
        -3 => 'File transfer not found.',
        -4 => 'File control failed.',
        _ => 'Failed to reject file transfer (code $result).',
      };
      throw Exception(message);
    }
    // Clean up mapping after rejection
    _cleanupFileNumberMapping(normalizedPeerId, peerId, fileNumber);
  }

  Future<void> pauseFileTransfer(String peerId, int fileNumber) async {
    // Normalize to 64 chars (public key) - FFI file_control expects exactly 64 hex chars
    final normalizedPeerId = _normalizeFriendId(peerId);
    final pto = normalizedPeerId.toNativeUtf8();
    final result = _ffi.fileControlNative(
        _ffi.getCurrentInstanceId(), pto, fileNumber, 1); // 1 = PAUSE
    pkgffi.malloc.free(pto);
    if (result <= 0) {
      final message = switch (result) {
        -1 => 'Invalid arguments.',
        -2 => 'Friend not found.',
        -3 => 'File transfer not found.',
        -4 => 'File control failed.',
        _ => 'Failed to pause file transfer (code $result).',
      };
      throw Exception(message);
    }
  }

  Future<void> resumeFileTransfer(String peerId, int fileNumber) async {
    // Normalize to 64 chars (public key) - FFI file_control expects exactly 64 hex chars
    final normalizedPeerId = _normalizeFriendId(peerId);
    final pto = normalizedPeerId.toNativeUtf8();
    final result = _ffi.fileControlNative(
        _ffi.getCurrentInstanceId(), pto, fileNumber, 0); // 0 = RESUME
    pkgffi.malloc.free(pto);
    if (result <= 0) {
      final message = Tim2ToxFfi.fileControlErrorMessage(result) ??
          'Failed to resume file transfer (code $result).';
      throw FileControlException(result, message);
    }
  }

  Future<void> cancelFileTransfer(String peerId, int fileNumber) async {
    final normalizedPeerId = _normalizeFriendId(peerId);
    final pto = normalizedPeerId.toNativeUtf8();
    final result = _ffi.fileControlNative(
        _ffi.getCurrentInstanceId(), pto, fileNumber, 2); // 2 = CANCEL
    pkgffi.malloc.free(pto);
    if (result <= 0) {
      final message = switch (result) {
        -1 => 'Invalid arguments.',
        -2 => 'Friend not found.',
        -3 => 'File transfer not found.',
        -4 => 'File control failed.',
        _ => 'Failed to cancel file transfer (code $result).',
      };
      throw Exception(message);
    }
    // Clean up mapping after cancellation
    _cleanupFileNumberMapping(normalizedPeerId, peerId, fileNumber);
  }

  /// Helper method to safely clean up _fileNumberToMsgID mapping
  /// This ensures only the specific msgID's mapping is removed, preventing fileNumber reuse issues
  void _cleanupFileNumberMapping(
      String normalizedUid, String uid, int fileNumber) {
    // Find msgID from _fileReceiveProgress first
    String? msgID;
    if (_fileReceiveProgress.containsKey((normalizedUid, fileNumber))) {
      msgID = _fileReceiveProgress[(normalizedUid, fileNumber)]!.msgID;
    } else if (_fileReceiveProgress.containsKey((uid, fileNumber))) {
      msgID = _fileReceiveProgress[(uid, fileNumber)]!.msgID;
    }

    if (msgID != null) {
      // Only remove mapping for this specific msgID
      _fileNumberToMsgID.removeWhere((key, value) =>
          key.$2 == fileNumber &&
          (key.$1 == normalizedUid || key.$1 == uid) &&
          value == msgID);
      _logger?.log(
          '[FfiChatService] Cleaned up _fileNumberToMsgID mapping for fileNumber=$fileNumber, msgID=$msgID');
    } else {
      // If msgID not found, remove all entries with this fileNumber (fallback)
      _fileNumberToMsgID.remove((normalizedUid, fileNumber));
      _fileNumberToMsgID.remove((uid, fileNumber));
      _logger?.log(
          '[FfiChatService] Cleaned up _fileNumberToMsgID mapping for fileNumber=$fileNumber (msgID not found, removed all entries)');
    }
  }

  void _removeFileTransferByMsgID(String msgID) {
    _msgIDToFileTransfer.remove(msgID);
    _fileTransferInstanceByMsgID.remove(msgID);
  }

  Future<bool> tryBootstrapNode(
      String host, int port, String publicKeyHex) async {
    if (!_isValidBootstrapNodeInput(host, port, publicKeyHex)) {
      return false;
    }
    final phost = host.toNativeUtf8();
    final pkey = publicKeyHex.toNativeUtf8();
    try {
      return _ffi.addBootstrapNode(
              _ffi.getCurrentInstanceId(), phost, port, pkey) !=
          0;
    } finally {
      pkgffi.malloc.free(phost);
      pkgffi.malloc.free(pkey);
    }
  }

  static bool _isValidBootstrapNodeInput(
      String host, int port, String publicKeyHex) {
    if (port < 1 || port > 65535) return false;
    if (host.isEmpty || host.length > 255 || host != host.trim()) return false;
    if (RegExp(r'[\s\u0000-\u001F\u007F]').hasMatch(host)) return false;
    return RegExp(r'^[0-9A-Fa-f]{64}$').hasMatch(publicKeyHex);
  }

  Future<bool> addBootstrapNode(
      String host, int port, String publicKeyHex) async {
    final accepted = await tryBootstrapNode(host, port, publicKeyHex);
    if (accepted) {
      await _prefs?.setCurrentBootstrapNode(host, port, publicKeyHex);
    }
    return accepted;
  }

  /// Get UDP port this Tox instance is bound to
  /// Returns port number on success, 0 on failure
  int getUdpPort() {
    return _ffi.getUdpPort(_ffi.getCurrentInstanceId());
  }

  /// Get DHT ID (public key) of this Tox instance
  /// Returns DHT ID as hex string (64 characters), or null on error
  /// Create test instance with options (for testing)
  /// Returns instance handle on success, 0 on failure
  int createTestInstanceEx(String initPath,
      {bool localDiscoveryEnabled = true, bool ipv6Enabled = true}) {
    final p = initPath.toNativeUtf8();
    try {
      final handle = _ffi.createTestInstanceExNative(
          p, localDiscoveryEnabled ? 1 : 0, ipv6Enabled ? 1 : 0);
      return handle;
    } finally {
      pkgffi.malloc.free(p);
    }
  }

  /// Send DHT nodes request
  /// publicKey: public key of the node to query (64 hex chars)
  /// ip: IP address of the node to query
  /// port: UDP port of the node to query
  /// targetPublicKey: public key of the node we're looking for (64 hex chars)
  /// Returns true on success, false on failure
  bool dhtSendNodesRequest(
          String publicKey, String ip, int port, String targetPublicKey) =>
      dhtSendNodesRequestChecked(publicKey, ip, port, targetPublicKey) == null;

  /// [dhtSendNodesRequest] with the refusal reason.
  ///
  /// Returns `null` when toxcore accepted the request, otherwise WHY it was
  /// refused. The distinction matters to anything that turns a refusal into a
  /// verdict about the node: [DhtSendNodesRequestError.badIp] (typically an
  /// unresolvable host) and [DhtSendNodesRequestError.badPort] describe the
  /// descriptor, while [DhtSendNodesRequestError.udpDisabled] /
  /// [DhtSendNodesRequestError.notReady] / [DhtSendNodesRequestError.fail]
  /// describe this device.
  DhtSendNodesRequestError? dhtSendNodesRequestChecked(
      String publicKey, String ip, int port, String targetPublicKey) {
    final pPublicKey = publicKey.toNativeUtf8();
    final pIp = ip.toNativeUtf8();
    final pTargetPublicKey = targetPublicKey.toNativeUtf8();
    try {
      final result = _ffi.dhtSendNodesRequestNative(
          pPublicKey, pIp, port, pTargetPublicKey);
      return DhtSendNodesRequestError.fromNative(result);
    } finally {
      pkgffi.malloc.free(pPublicKey);
      pkgffi.malloc.free(pIp);
      pkgffi.malloc.free(pTargetPublicKey);
    }
  }

  // DHT nodes response callback storage
  void Function(String publicKey, String ip, int port)?
      _dhtNodesResponseCallback;

  /// Internal handler for DHT nodes response (called from static trampoline)
  void _onDhtNodesResponse(String publicKey, String ip, int port) {
    _dhtNodesResponseCallback?.call(publicKey, ip, port);
  }

  void _registerIrcCallbacks() {
    _ffi.ircSetConnectionStatusCallback(
        _ircConnectionStatusNativeFunction(), ffi.Pointer.fromAddress(0));
    _ffi.ircSetUserListCallback(
        _ircUserListNativeFunction(), ffi.Pointer.fromAddress(0));
    _ffi.ircSetUserJoinPartCallback(
        _ircUserJoinPartNativeFunction(), ffi.Pointer.fromAddress(0));
    _ircCallbacksOwner = this;
  }

  /// Tear down a registration made by [setDhtNodesResponseCallback].
  ///
  /// Clears the Dart-side handler AND the native registration (and the
  /// instance-routing entry for non-default instances), so a transient
  /// consumer — e.g. a bootstrap-node reachability probe — can borrow the
  /// single callback slot and hand it back instead of leaking a live
  /// `NativeCallable` registration for the rest of the session.
  void clearDhtNodesResponseCallback() {
    _dhtNodesResponseCallback = null;
    _clearDhtNodesResponseRegistration();
  }

  /// Set DHT nodes response callback
  /// callback: callback function (publicKey, ip, port) -> void
  /// Note: This callback may be called from Tox's background thread
  /// Supports multi-instance scenarios by routing based on instance ID
  void setDhtNodesResponseCallback(
      void Function(String publicKey, String ip, int port) callback) {
    _dhtNodesResponseCallback = callback;
    _clearDhtNodesResponseRegistration();

    // Get current instance ID for routing
    // Note: This requires that setCurrentInstance has been called before setting the callback
    int? currentInstanceId;
    try {
      // Try to get current instance ID by checking if we can get a valid instance
      // We'll use a workaround: store the service in the map with instance ID
      // The instance ID will be determined when the callback is actually set
      currentInstanceId = _getCurrentInstanceId();
    } catch (e) {
      // If we can't get instance ID, fall back to global service (backward compatibility)
      _globalService = this;
    }

    // Register this service instance in the global map for routing
    if (currentInstanceId != null && currentInstanceId != 0) {
      _instanceId = currentInstanceId;
      synchronized(_instanceServicesLock, () {
        _instanceServices[currentInstanceId!] = this;
        _knownInstanceIds.add(currentInstanceId!);
      });

      // Bind via NativeCallable.listener so the trampoline is invoked on this
      // isolate's event loop instead of Tox's background event_thread. The
      // shared listener routes by instance_id (userData) to the right service.
      _ffi.setDhtNodesResponseCallbackNative(
          currentInstanceId!,
          _dhtNodesResponseNativeFunction(),
          ffi.Pointer<ffi.Void>.fromAddress(currentInstanceId!));
      _dhtNodesResponseRegisteredInstanceId = currentInstanceId;
    } else {
      // Fallback to global service for default instance (backward compatibility)
      _globalService = this;
      _ffi.setDhtNodesResponseCallbackNative(
          0, _dhtNodesResponseNativeFunction(), ffi.nullptr);
      _dhtNodesResponseRegisteredInstanceId = 0;
    }
  }

  /// Get current instance ID (helper method)
  /// Returns the current instance ID, or null if using default instance
  int? _getCurrentInstanceId() {
    try {
      final instanceId = _ffi.getCurrentInstanceId();
      // Return null for default instance (0), otherwise return the instance ID
      return instanceId != 0 ? instanceId : null;
    } catch (e) {
      // If FFI call fails, return null (default instance)
      return null;
    }
  }

  void _clearDhtNodesResponseRegistration() {
    final registeredInstanceId = _dhtNodesResponseRegisteredInstanceId;
    if (registeredInstanceId != null) {
      try {
        _ffi.setDhtNodesResponseCallbackNative(
            registeredInstanceId, ffi.nullptr, ffi.nullptr);
      } catch (_) {}
      if (registeredInstanceId != 0) {
        synchronized(_instanceServicesLock, () {
          _instanceServices.remove(registeredInstanceId);
          _knownInstanceIds.remove(registeredInstanceId);
        });
      }
      _dhtNodesResponseRegisteredInstanceId = null;
    }
  }

  void _clearIrcCallbacks() {
    if (_ircCallbacksOwner != this) {
      return;
    }
    if (_ffi.ircIsLibraryLoaded() != 1) {
      _ircCallbacksOwner = null;
      return;
    }
    try {
      _ffi.ircSetConnectionStatusCallback(ffi.nullptr, ffi.nullptr);
      _ffi.ircSetUserListCallback(ffi.nullptr, ffi.nullptr);
      _ffi.ircSetUserJoinPartCallback(ffi.nullptr, ffi.nullptr);
    } catch (_) {}
    _ircCallbacksOwner = null;
  }

  String? getDhtId() {
    final buf = pkgffi.malloc.allocate<ffi.Int8>(65);
    try {
      final len = _ffi.getDhtIdNative(buf, 65);
      if (len > 0 && len <= 64) {
        return buf.cast<pkgffi.Utf8>().toDartString(length: len);
      }
      return null;
    } finally {
      pkgffi.malloc.free(buf);
    }
  }

  /// Compatibility alias for [tryBootstrapNode].
  ///
  /// A successful result only means the Tox bootstrap request was accepted;
  /// it does not prove remote reachability or RTT. [timeout] is retained for
  /// source compatibility and is intentionally unused.
  @Deprecated('Use tryBootstrapNode; this does not test reachability')
  Future<bool> testBootstrapNode(String host, int port, String publicKeyHex,
      {Duration timeout = const Duration(seconds: 3)}) async {
    return tryBootstrapNode(host, port, publicKeyHex);
  }

  Future<Uint8List?> _readAvatarBytes(String? avatarPath) async {
    if (avatarPath == null || avatarPath.isEmpty) return null;
    try {
      final file = File(avatarPath);
      if (!await file.exists()) return null;
      final length = await file.length();
      if (length <= 0 || length > avatarAutoAcceptMaxBytes) return null;
      return file.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  Future<String?> _calculateAvatarHash(String? avatarPath) async {
    final bytes = await _readAvatarBytes(avatarPath);
    return bytes == null ? null : sha256.convert(bytes).toString();
  }

  void _sendAvatarBytes(String friendId, Uint8List bytes) {
    final result = _ffi.sendAvatar(_serviceInstanceId, friendId, bytes);
    if (result <= 0) {
      throw Exception('Failed to send avatar (code $result).');
    }
  }

  void _sendAvatarDeletion(String friendId) {
    final result = _ffi.deleteAvatar(_serviceInstanceId, friendId);
    if (result <= 0) {
      throw Exception('Failed to delete avatar (code $result).');
    }
  }

  Future<void> _sendAvatarToFriendIfNeeded(String friendId,
      {String? avatarPathOverride}) async {
    if (!_isConnected) return;

    final avatarPath = avatarPathOverride ?? await _prefs?.getAvatarPath();
    // Both branches below dispatch into the native instance.
    if (_pollDisposed) return;
    if (avatarPath == null || avatarPath.isEmpty) {
      try {
        _sendAvatarDeletion(friendId);
      } catch (error, stackTrace) {
        _logger?.logError(
          '[FfiChatService] avatar deletion dispatch failed',
          error.runtimeType,
          stackTrace,
        );
      }
      return;
    }

    final bytes = await _readAvatarBytes(avatarPath);
    if (bytes == null) return;
    if (_pollDisposed) return;
    try {
      _sendAvatarBytes(friendId, bytes);
    } catch (error, stackTrace) {
      _logger?.logError(
        '[FfiChatService] avatar dispatch failed',
        error.runtimeType,
        stackTrace,
      );
    }
  }

  // Send avatar to all online friends when connection is established
  Future<void> _sendAvatarToAllFriendsOnConnect() async {
    // Wait a bit for friend list to be populated
    await Future.delayed(const Duration(milliseconds: 500));
    // Spawned unawaited from the poll body, so dispose() does not track it:
    // re-check after every suspension before touching the native instance.
    if (_pollDisposed) return;
    // Get all friends and send avatar to those who are online
    final friends = await getFriendList();
    for (final friend in friends) {
      if (_pollDisposed) return;
      if (friend.online) {
        // Awaited (not fire-and-forget) so it stays inside this TRACKED
        // task and cannot escape dispose()'s descendant drain.
        await _sendAvatarToFriendIfNeeded(friend.userId);
      }
    }
  }

  // Send avatar to all online friends when avatar changes.
  // [avatarPathOverride] is used when the caller already knows the correct path
  // (e.g. updateAvatar), avoiding a stale read from the prefs adapter.
  Future<void> sendAvatarToAllFriends({String? avatarPathOverride}) async {
    if (!_isConnected) return;

    final avatarPath = avatarPathOverride ?? await _prefs?.getAvatarPath();
    final hasAvatar = avatarPath != null && avatarPath.isNotEmpty;
    final bytes = hasAvatar ? await _readAvatarBytes(avatarPath) : null;
    if (hasAvatar && bytes == null) return;
    if (bytes != null) {
      final currentHash = sha256.convert(bytes).toString();
      await _prefs?.setSelfAvatarHash(currentHash);
    }

    final friends = await getFriendList();
    for (final friend in friends) {
      if (!friend.online) continue;
      try {
        if (bytes == null) {
          _sendAvatarDeletion(friend.userId);
        } else {
          _sendAvatarBytes(friend.userId, bytes);
        }
      } catch (error, stackTrace) {
        _logger?.logError(
          '[FfiChatService] avatar fan-out failed',
          error.runtimeType,
          stackTrace,
        );
      }
    }
  }

  // Get Downloads directory path (cross-platform)
  // First checks user-configured directory, then falls back to default Downloads
  /// Get downloads directory
  /// For desktop platforms (Windows/Linux/macOS), prioritizes the directory configured in settings page
  /// For mobile platforms (Android/iOS), uses platform-specific default directories
  Future<String?> _getDownloadsDirectory() async {
    try {
      // First, check if user has configured a custom downloads directory in settings page
      // This is especially important for desktop platforms where users can configure their preferred directory
      final customDir = await _prefs?.getDownloadsDirectory();
      _logger?.log(
          '[FfiChatService] _getDownloadsDirectory: custom configured=${customDir != null && customDir.isNotEmpty}');
      if (customDir != null && customDir.isNotEmpty) {
        final dir = Directory(customDir);
        if (await dir.exists()) {
          _logger?.log(
              '[FfiChatService] _getDownloadsDirectory: using existing configured directory');
          return customDir;
        } else {
          // Custom directory doesn't exist, try to create it
          try {
            await dir.create(recursive: true);
            _logger?.log(
                '[FfiChatService] _getDownloadsDirectory: created configured directory');
            return customDir;
          } catch (e) {
            // Failed to create, fall back to default
            _logger?.log(
                '[FfiChatService] _getDownloadsDirectory: failed to create configured directory, falling back (type=${e.runtimeType})');
          }
        }
      }

      // Fall back to default Downloads directory
      // For desktop platforms: use system Downloads directory (~/Downloads or %USERPROFILE%\Downloads)
      // For mobile platforms: platform-specific directories
      if (Platform.isMacOS || Platform.isLinux || Platform.isWindows) {
        // Use path_provider to get system Downloads directory for desktop platforms
        try {
          final downloadsDir = await getDownloadsDirectory();
          if (downloadsDir != null) {
            if (!await downloadsDir.exists()) {
              await downloadsDir.create(recursive: true);
            }
            _logger?.log(
                '[FfiChatService] _getDownloadsDirectory: using path_provider directory');
            return downloadsDir.path;
          }
        } catch (e) {
          // If path_provider fails, fall back to manual path construction
          _logger?.log(
              '[FfiChatService] _getDownloadsDirectory: path_provider failed type=${e.runtimeType}');
        }
        // Fallback: manual path construction for desktop platforms
        if (Platform.isMacOS || Platform.isLinux) {
          final home = Platform.environment['HOME'];
          if (home != null) {
            final downloadsDir = Directory(p.join(home, 'Downloads'));
            if (!await downloadsDir.exists()) {
              await downloadsDir.create(recursive: true);
            }
            _logger?.log(
                '[FfiChatService] _getDownloadsDirectory: using HOME fallback directory');
            return downloadsDir.path;
          }
        } else if (Platform.isWindows) {
          final userProfile = Platform.environment['USERPROFILE'];
          if (userProfile != null) {
            final downloadsDir = Directory(p.join(userProfile, 'Downloads'));
            if (!await downloadsDir.exists()) {
              await downloadsDir.create(recursive: true);
            }
            return downloadsDir.path;
          }
        }
      } else if (Platform.isAndroid) {
        // Android 10+ scoped storage: writes to /storage/emulated/0/Download
        // are denied without MANAGE_EXTERNAL_STORAGE. The previous 4-level
        // parent-traversal from getExternalStorageDirectory() reached that
        // shared path and silently failed under scoped storage. Use the
        // app-private documents directory + a Downloads subfolder instead;
        // files saved here are visible to the app and survive backups.
        final appDir = await getApplicationDocumentsDirectory();
        final downloadsDir = Directory(p.join(appDir.path, 'Downloads'));
        if (!await downloadsDir.exists()) {
          await downloadsDir.create(recursive: true);
        }
        return downloadsDir.path;
      } else if (Platform.isIOS) {
        // iOS: use app documents directory (can't access system Downloads)
        // Files saved here will be accessible via Files app if UIFileSharingEnabled is set in Info.plist
        final appDir = await getApplicationDocumentsDirectory();
        final downloadsDir = Directory(p.join(appDir.path, 'Downloads'));
        if (!await downloadsDir.exists()) {
          await downloadsDir.create(recursive: true);
        }
        return downloadsDir.path;
      }
    } catch (e) {}
    return null;
  }

  /// Get the avatars directory path. Uses per-account path if set, then the
  /// injected resolver (X6 — lets toxee route through `AppPaths`), then the
  /// `<appSupport>/avatars` default for tim2tox standalone tests.
  Future<String> _getAvatarsDir() async {
    if (_avatarsPath != null && _avatarsPath!.isNotEmpty) {
      final dir = Directory(_avatarsPath!);
      if (!await dir.exists()) await dir.create(recursive: true);
      return _avatarsPath!;
    }
    if (_pathResolver != null) {
      final resolved = _assertResolverPath(
        await _pathResolver!.resolveAvatarsDirectory(),
        'resolveAvatarsDirectory',
      );
      final dir = Directory(resolved);
      if (!await dir.exists()) await dir.create(recursive: true);
      return dir.path;
    }
    final appDir = await getApplicationSupportDirectory();
    final dir = Directory(p.join(appDir.path, 'avatars'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir.path;
  }

  // Move avatar file to avatars directory with a timestamped filename so that
  // each avatar version gets a unique path.  This forces Flutter's Image.file
  // (which keys on file path) to resolve the new image instead of reusing the
  // in-memory cache of the previous version.
  Future<String?> _moveAvatarToAvatarsDir(
      String sourcePath, String friendId) async {
    try {
      final sourceFile = File(sourcePath);
      if (!await sourceFile.exists()) {
        return null;
      }
      final avatarsDirPath = await _getAvatarsDir();
      final ext = p.extension(sourcePath);
      final ts = DateTime.now().millisecondsSinceEpoch;
      final destPath =
          p.join(avatarsDirPath, 'friend_${friendId}_avatar_$ts$ext');

      await sourceFile.copy(destPath);

      // Remove previous avatar files for this friend so stale versions don't
      // accumulate on disk.
      try {
        final dir = Directory(avatarsDirPath);
        if (await dir.exists()) {
          await for (final entity in dir.list()) {
            if (entity is File &&
                entity.path != destPath &&
                p
                    .basename(entity.path)
                    .startsWith('friend_${friendId}_avatar')) {
              try {
                await entity.delete();
              } catch (_) {}
            }
          }
        }
      } catch (_) {}

      try {
        await sourceFile.delete();
      } catch (_) {}
      return destPath;
    } catch (e) {
      return null;
    }
  }

  // Move regular file to Downloads directory (except images which stay in avatars)
  /// Moves a completed receive into the Downloads directory (settings
  /// configurable). Returns the final path, the source path when there is no
  /// Downloads directory, or null when the source is gone. THROWS when the
  /// move fails (checklist M5: the caller reports why — e.g. storage full —
  /// and cleans up); a partial copy is never left under the real name.
  Future<String?> _moveFileToDownloads(
      String sourcePath, String fileName) async {
    final sourceFile = File(sourcePath);
    if (!await sourceFile.exists()) {
      _logger?.log(
          '[FfiChatService] _moveFileToDownloads: source does not exist basename=${p.basename(sourcePath)}');
      return null;
    }
    final downloadsDir = await _getDownloadsDirectory();
    if (downloadsDir == null) {
      _logger?.log(
          '[FfiChatService] _moveFileToDownloads: downloadsDir is null, returning source path');
      return sourcePath; // Return original path if Downloads not available
    }
    final finalPath = await finalizeReceivedFile(
      source: sourcePath,
      destDir: downloadsDir,
      fileName: fileName,
      uniqueTag: '${DateTime.now().microsecondsSinceEpoch}',
      moveSource: _isTransientSourcePath(sourcePath),
    );
    _logger?.log(
        '[FfiChatService] _moveFileToDownloads: finalized basename=${p.basename(finalPath)}');
    return finalPath;
  }

  /// Finalizing a completed receive failed: fail the row, tell the user why
  /// (storage full or not), and drop the unfinalized source + marker.
  void _onFinalizeFailed(String uid, int? fileNumber, String? msgID,
      String nativePath, Object error) {
    if (fileNumber != null) {
      _emitReceiveFailure(
          uid,
          fileNumber,
          isNoSpaceError(error)
              ? FileReceiveFailureReason.noSpace
              : FileReceiveFailureReason.io,
          msgID: msgID);
    }
    // Decided BEFORE the tracking entry is cleared: afterwards a newer
    // receive reusing this (peer, file number) could no longer be seen.
    final pathReused = _nativePathReused(uid, fileNumber, msgID);
    // If a newer receive already reuses (peer, file number), fail THIS row by
    // msgID only: clearing by file number would drop the newer transfer's
    // tracking, and its path must not be touched.
    _markFileTransferFailed(uid, pathReused ? null : fileNumber, msgID);
    if (!pathReused) unawaited(_discardUnfinalizedReceive(nativePath));
  }

  // Public method to update avatar (called from profile page)
  Future<void> updateAvatar(String? avatarPath) async {
    if (avatarPath == null || avatarPath.isEmpty) {
      await _prefs?.setSelfAvatarHash(null);
      await _prefs?.setAvatarPath(null);
      if (_selfId.isNotEmpty) {
        _avatarUpdatedCtrl.add(_selfId);
      }
      await sendAvatarToAllFriends();
      return;
    }

    final newHash = await _calculateAvatarHash(avatarPath);
    if (newHash == null) return;

    await _prefs?.setSelfAvatarHash(newHash);
    // Keep the adapter's scoped key in sync with the path the UI just set.
    // Without this, the adapter may return a stale value from its scoped key
    // when the UI wrote to the unscoped Prefs key.
    await _prefs?.setAvatarPath(avatarPath);
    if (_selfId.isNotEmpty) {
      _avatarUpdatedCtrl.add(_selfId);
    }

    await sendAvatarToAllFriends(avatarPathOverride: avatarPath);
  }

  // Drain queued sends when a friend transitions offline -> online.
  //
  // One drain attempt per transition (no retry loops); successes flip the
  // matching pending bubble to delivered, failures flip it to non-pending so
  // the UI can show a failed state.
  //
  // Crash safety: we do NOT bulk-clear the queue before draining. Instead,
  // each item is removed from the in-memory cache and persisted to disk
  // individually — on success after dispatch, on failure after marking the
  // bubble failed. A `kill -9` / OOM mid-drain therefore leaves any
  // not-yet-attempted items on disk, satisfying the `clearOnLoad: false`
  // durability contract.
  Future<void> retryPendingC2cMessages(String peerId) {
    if (peerId.isEmpty) {
      throw ArgumentError.value(peerId, 'peerId', 'must not be empty');
    }
    return _sendPendingMessages(peerId);
  }

  Future<void> _sendPendingMessages(String peerId) async {
    final claimed = <String>[];
    try {
      await _sendPendingMessagesClaiming(peerId, claimed);
    } finally {
      _claimedSends.removeAll(claimed);
    }
  }

  // ---- Single-message send control ---------------------------------------
  //
  // A drain works from a snapshot of the queue and suspends on persistence
  // between items, so removing an item from the queue alone cannot stop it:
  // the drain re-checks every item right before dispatch (_claimForDispatch)
  // and claims its msgID. Claim and the native send happen in one
  // synchronous stretch, and cancellation decides synchronously too, so the
  // two are serialized by the isolate: cancel wins while the item is only
  // queued, and reports [SendControlResult.alreadyClaimed] once a drain owns
  // it.

  /// msgIDs a drain has claimed for dispatch (released when that drain
  /// ends; a sent item is gone from the queue by then).
  final Set<String> _claimedSends = <String>{};

  /// msgIDs a cancel or retry is working on (held across its queue write):
  /// no drain may claim them and no other send-control call may start.
  final Set<String> _sendControlOps = <String>{};

  /// Retry msgIDs whose row failure a drain is clearing durably right before
  /// dispatch (see [_clearRetryFailureDurably]). Only that window: a failure
  /// committed afterwards is genuine and must not be vetoed.
  final Set<String> _clearingRetryFailures = <String>{};

  /// msgIDs whose native send succeeded this session. Kept apart from the
  /// queue: when the queue removal after a send fails, the item lingers, and
  /// it must neither be cancelled (it is out) nor dispatched again.
  final Set<String> _dispatchedSends = <String>{};

  void _markDispatched(OfflineMessageItem item) {
    final id = item.msgID;
    if (id != null && id.isNotEmpty) _dispatchedSends.add(id);
  }

  bool _rowCancelled(List<ChatMessage>? history, String? msgID) =>
      msgID != null &&
      msgID.isNotEmpty &&
      history != null &&
      history.any((m) => m.isSelf && m.msgID == msgID && m.isCancelled);

  /// A peer receipt or a native delivery ACK reached this row: it was
  /// delivered, whatever an earlier attempt recorded.
  static bool _deliveryProven(ChatMessage row) => row.isReceived || row.isRead;

  /// Index of our own row [msgID] in [history], or -1.
  static int _ownRowIndex(List<ChatMessage> history, String msgID) =>
      history.lastIndexWhere((m) => m.isSelf && m.msgID == msgID);

  /// Index of [captured]'s row in [history] now, after an await: by msgID
  /// (its current version), or by identity for a legacy row without one.
  static int _currentRowIndex(List<ChatMessage> history, ChatMessage captured) {
    final id = captured.msgID;
    return id != null && id.isNotEmpty
        ? _ownRowIndex(history, id)
        : history.lastIndexWhere((m) => identical(m, captured));
  }

  static OfflineMessageItem _withControl(
          OfflineMessageItem item, String? control) =>
      (
        kind: item.kind,
        text: item.text,
        filePath: item.filePath,
        fileName: item.fileName,
        timestamp: item.timestamp,
        msgID: item.msgID,
        cloudCustomData: item.cloudCustomData,
        contentKind: item.contentKind,
        control: control,
      );

  /// Hands [row] to listeners and keeps the conversation preview on it.
  void _publishRow(String historyKey, ChatMessage row) {
    final last = _lastByPeer[historyKey];
    if (last != null && last.msgID == row.msgID) _lastByPeer[historyKey] = row;
    try {
      _messages.add(row);
    } catch (_) {}
  }

  /// Whether a drain may dispatch [item] now; claims its msgID when so.
  /// False when it is a tombstone, when a cancel or retry is working on it,
  /// when another drain owns it or already sent it, when its row was
  /// cancelled, or when it is no longer queued since the snapshot was taken.
  bool _claimForDispatch(String storageKey, OfflineMessageItem item,
      List<ChatMessage>? history, List<String> claimed) {
    if (!OfflineSendControl.dispatchable(item.control)) return false;
    final id = item.msgID;
    final hasId = id != null && id.isNotEmpty;
    if (hasId &&
        (_sendControlOps.contains(id) ||
            _claimedSends.contains(id) ||
            _dispatchedSends.contains(id) ||
            _rowCancelled(history, id))) {
      return false;
    }
    if (!_getOfflineQueue(storageKey).contains(item)) return false;
    if (hasId) {
      _claimedSends.add(id);
      claimed.add(id);
    }
    return true;
  }

  /// Settles a queue item the drain refused to dispatch. A tombstone is
  /// reconciled with its row ([_settleTombstone]). A plain item is dropped
  /// when it was already sent this session (its post-send removal failed) or
  /// when its row is durably cancelled (written by builds that cancelled the
  /// row before the queue item). Items a cancel or retry is working on are
  /// left to it.
  Future<void> _settleRefusedItem(String storageKey, String historyKey,
      OfflineMessageItem item, List<ChatMessage>? history) async {
    final id = item.msgID;
    if (id != null && _sendControlOps.contains(id)) return;
    if (!OfflineSendControl.dispatchable(item.control)) {
      await _settleTombstone(storageKey, historyKey, item, history);
      return;
    }
    final sentAlready = id != null && _dispatchedSends.contains(id);
    if (!sentAlready && !_rowCancelled(history, id)) return;
    try {
      await _offlineQueuePersistence.removeItem(storageKey, item);
    } catch (_) {}
  }

  /// Makes the row of a cancelled / failed tombstone say so durably, then
  /// removes the tombstone. Delivery proof beats a failed tombstone (the row
  /// stays delivered). The tombstone stays when the row is not in the loaded
  /// window or the history write fails; it is never dispatched either way,
  /// and the next drain tries again.
  ///
  /// [owner] is the cancel that holds this message's op guard itself.
  Future<void> _settleTombstone(String storageKey, String historyKey,
      OfflineMessageItem item, List<ChatMessage>? history,
      {bool owner = false}) async {
    if (history == null) return;
    // [item] may be a drain's snapshot: a retry may have turned it back into
    // a send (and sent it) meanwhile. Only the tombstone still queued counts.
    if (!_getOfflineQueue(storageKey).contains(item)) return;
    final id = item.msgID;
    final hasId = id != null && id.isNotEmpty;
    if (hasId && !owner && _sendControlOps.contains(id)) return;
    final at = _tombstoneRowIndex(history, item);
    if (at < 0) {
      // A legacy item without a msgID whose row is not in the window can
      // never be matched again; it is never dispatched, so let it go.
      if (!hasId) {
        try {
          await _offlineQueuePersistence.removeItem(storageKey, item);
        } catch (_) {}
      }
      return;
    }
    final row = history[at];
    ChatMessage settled = row;
    if (item.control == OfflineSendControl.cancelled) {
      if (!row.isCancelled) {
        settled =
            row.copyWith(isPending: false, isFailed: false, isCancelled: true);
      }
    } else if (!row.isCancelled &&
        !_deliveryProven(row) &&
        !(hasId && _dispatchedSends.contains(id))) {
      if (!row.isFailed || row.isPending) {
        settled = row.copyWith(isPending: false, isFailed: true);
      }
    }
    if (!identical(settled, row)) {
      history[at] = settled;
      if (row.isFailed && !settled.isFailed) _reportFailureCleared(row.msgID);
      _publishRow(historyKey, settled);
    }
    try {
      await _saveHistoryStrict(historyKey);
      await _offlineQueuePersistence.removeItem(storageKey, item);
    } catch (_) {}
  }

  /// The row a tombstone [item] is about: by msgID, or for a legacy item
  /// without one by its content and exact instant. -1 when not loaded.
  int _tombstoneRowIndex(List<ChatMessage> history, OfflineMessageItem item) {
    final id = item.msgID;
    if (id != null && id.isNotEmpty) return _ownRowIndex(history, id);
    final itemMs = item.timestamp.millisecondsSinceEpoch;
    final isFile = item.filePath?.isNotEmpty ?? false;
    return history.lastIndexWhere((m) =>
        m.isSelf &&
        (isFile
            ? m.filePath == item.filePath
            : (m.filePath == null &&
                m.text == item.text &&
                m.contentKind == item.contentKind)) &&
        _offlineRowMatchesItem(m, item, itemMs));
  }

  /// (history key, queue key, item) of the queued TEXT item [msgID] in a
  /// C2C ([isGroup] false) or group conversation, whatever its control, or
  /// null.
  ({String historyKey, String queueKey, OfflineMessageItem item})?
      _queuedTextItem(String conversation, String msgID, bool isGroup) {
    final historyKey = isGroup ? conversation : _normalizeFriendId(conversation);
    final keys = isGroup
        ? <String>[_groupOfflineQueueKey(conversation)]
        : <String>{historyKey, conversation}.toList();
    for (final key in keys) {
      for (final item in _getOfflineQueue(key)) {
        if (item.msgID == msgID && item.kind == 'text') {
          return (historyKey: historyKey, queueKey: key, item: item);
        }
      }
    }
    return null;
  }

  /// Cancels our queued text [msgID] in [conversation] (a peer key, or a
  /// group id with [isGroup]) before any drain hands it to transport. The
  /// row stays, marked [ChatMessage.isCancelled], and is never sent, also
  /// after a restart.
  ///
  /// The cancel commits when the queue item durably becomes a cancelled
  /// tombstone; nothing in memory changes before that, so a failed write
  /// leaves everything as it was ([SendControlResult.persistFailed]). The
  /// tombstone is removed once the row durably says cancelled.
  Future<SendControlResult> cancelQueuedMessage(
      String conversation, String msgID,
      {bool isGroup = false}) async {
    if (msgID.isEmpty || (!isGroup && isSelfPeer(conversation))) {
      return SendControlResult.notApplicable;
    }
    if (_claimedSends.contains(msgID) || _dispatchedSends.contains(msgID)) {
      return SendControlResult.alreadyClaimed;
    }
    if (_sendControlOps.contains(msgID)) {
      return SendControlResult.notApplicable;
    }
    final found = _queuedTextItem(conversation, msgID, isGroup);
    if (found == null || !OfflineSendControl.dispatchable(found.item.control)) {
      return SendControlResult.notApplicable;
    }
    // From here on no drain can claim it (checked synchronously before any
    // dispatch).
    _sendControlOps.add(msgID);
    try {
      final tombstone = _withControl(found.item, OfflineSendControl.cancelled);
      try {
        if (!await _offlineQueuePersistence.replaceItem(
            found.queueKey, found.item, tombstone)) {
          return SendControlResult.notApplicable;
        }
      } catch (_) {
        return SendControlResult.persistFailed;
      }
      await _settleTombstone(found.queueKey, found.historyKey, tombstone,
          _historyById[found.historyKey],
          owner: true);
      return SendControlResult.success;
    } finally {
      _sendControlOps.remove(msgID);
    }
  }

  /// Our own row [msgID] in a loaded conversation: its conversation (a peer
  /// key, or a group id with [isGroup]) and the row as it is now, or null.
  ({String conversation, bool isGroup, ChatMessage row})? findOwnLoadedRow(
      String msgID) {
    if (msgID.isEmpty) return null;
    for (final entry in _historyById.entries) {
      final at = _ownRowIndex(entry.value, msgID);
      if (at < 0) continue;
      final row = entry.value[at];
      return (
        conversation: entry.key,
        isGroup: row.groupId?.isNotEmpty ?? false,
        row: row,
      );
    }
    return null;
  }

  /// Re-queues our FAILED text [msgID] under the same msgID and row (no new
  /// bubble) and drains it when the peer / group is reachable. Only rows
  /// confirmed failed qualify; a second call finds the row pending and is
  /// [SendControlResult.notApplicable]. Stable local ids are not end-to-end
  /// exactly-once delivery.
  ///
  /// The retry commits when the queue durably holds a
  /// [OfflineSendControl.retry] item for it (a failed tombstone is turned
  /// into one). The row may still say failed on disk after that; the drain
  /// clears that durably before it sends.
  Future<SendControlResult> retryFailedMessage(
      String conversation, String msgID,
      {bool isGroup = false}) async {
    if (msgID.isEmpty || (!isGroup && isSelfPeer(conversation))) {
      return SendControlResult.notApplicable;
    }
    final historyKey =
        isGroup ? conversation : _normalizeFriendId(conversation);
    final history = _historyById[historyKey];
    final index = history == null
        ? -1
        : history.lastIndexWhere((m) =>
            m.isSelf &&
            m.msgID == msgID &&
            m.isFailed &&
            !m.isCancelled &&
            (m.filePath == null || m.filePath!.isEmpty));
    if (history == null || index < 0) return SendControlResult.notApplicable;
    if (_claimedSends.contains(msgID) || _sendControlOps.contains(msgID)) {
      return SendControlResult.notApplicable;
    }
    // Already queued (plain or retry, e.g. a retry whose failure clear did
    // not reach disk before a restart) or cancelled: nothing to add.
    final existing = _queuedTextItem(conversation, msgID, isGroup);
    if (existing != null &&
        existing.item.control != OfflineSendControl.failed) {
      return SendControlResult.notApplicable;
    }
    _sendControlOps.add(msgID);
    try {
      final before = history[index];
      try {
        if (existing != null) {
          if (!await _offlineQueuePersistence.replaceItem(
              existing.queueKey,
              existing.item,
              _withControl(existing.item, OfflineSendControl.retry))) {
            return SendControlResult.notApplicable;
          }
        } else {
          await _addToOfflineQueue(
              isGroup ? _groupOfflineQueueKey(conversation) : historyKey, (
            kind: 'text',
            text: before.text,
            filePath: null,
            fileName: null,
            // The row's own instant: the drain's legacy matcher keys on it.
            timestamp: before.timestamp,
            msgID: msgID,
            cloudCustomData: before.cloudCustomData,
            contentKind: before.contentKind,
            control: OfflineSendControl.retry,
          ));
        }
      } catch (_) {
        return SendControlResult.persistFailed;
      }
      final at = _ownRowIndex(history, msgID);
      if (at >= 0) {
        final pending = history[at].copyWith(isPending: true, isFailed: false);
        history[at] = pending;
        _publishRow(historyKey, pending);
        unawaited(_saveHistory(historyKey));
      }
    } finally {
      _sendControlOps.remove(msgID);
    }
    if (isGroup) {
      unawaited(_sendPendingGroupMessages(conversation));
    } else if (_friendOnlineStatus[historyKey] == 'online') {
      unawaited(_sendPendingMessages(historyKey));
    }
    return SendControlResult.success;
  }

  /// Before a [OfflineSendControl.retry] item is dispatched: its row may
  /// still say failed on disk, and a send after that would let a later Retry
  /// send it again. Durably clear the failure first. False keeps the item
  /// queued (the marker stays, so the next attempt clears again): also when
  /// the conversation's history cannot be loaded, since its row may be the
  /// failed one. A row that left the loaded window (over 1000 newer rows) is
  /// sent as is; a Retry cannot reach it there.
  ///
  /// For the whole wait a stale failure copy cannot merge into the row
  /// ([_clearingRetryFailures], see sentThisSession); a failure that still
  /// shows up meanwhile keeps the item queued. Nothing awaits between this
  /// and the native send, which marks the msgID dispatched.
  Future<bool> _clearRetryFailureDurably(String historyKey,
      List<ChatMessage>? history, OfflineMessageItem item) async {
    if (item.control != OfflineSendControl.retry) return true;
    final id = item.msgID;
    if (id == null || id.isEmpty) return true;
    _clearingRetryFailures.add(id);
    try {
      return await _clearRetryFailureOf(historyKey, history, id);
    } finally {
      _clearingRetryFailures.remove(id);
    }
  }

  Future<bool> _clearRetryFailureOf(
      String historyKey, List<ChatMessage>? history, String id) async {
    if (history == null) {
      try {
        await _loadHistory(historyKey);
      } catch (_) {}
      history = _historyById[historyKey];
      if (history == null) return false;
    }
    final at = _ownRowIndex(history, id);
    if (at < 0) return true;
    final row = history[at];
    if (row.isCancelled) return false;
    if (row.isFailed || !row.isPending) {
      history[at] = row.copyWith(isPending: true, isFailed: false);
    }
    try {
      await _saveHistoryStrict(historyKey);
    } catch (_) {
      return false;
    }
    final now = _ownRowIndex(history, id);
    if (now >= 0 && (history[now].isFailed || history[now].isCancelled)) {
      return false;
    }
    _reportFailureCleared(id);
    return true;
  }

  /// A queued [item] failed to send and nothing went out. The failure is
  /// committed as a [OfflineSendControl.failed] tombstone before the row
  /// changes, so the item never leaves the queue before the row durably says
  /// failed. Returns false when the item stays queued as it is: no row of it
  /// is loaded (it is retried on the next online transition rather than
  /// dropped) or the queue write failed.
  Future<bool> _commitDrainFailure(String storageKey, String historyKey,
      List<ChatMessage>? history, OfflineMessageItem item,
      {required bool isFile}) async {
    if (history == null || _failedRowIndex(history, item, isFile: isFile) < 0) {
      return false;
    }
    final tombstone = _withControl(item, OfflineSendControl.failed);
    try {
      if (!await _offlineQueuePersistence.replaceItem(
          storageKey, item, tombstone)) {
        return false;
      }
    } catch (_) {
      return false;
    }
    await _settleTombstone(storageKey, historyKey, tombstone, history);
    return true;
  }

  /// The row a failed drain of [item] marks failed: its pending row, or
  /// (after a restart, which clears isPending) the row with the item's exact
  /// msgID unless a receipt proved it delivered. Never a cancelled row.
  int _failedRowIndex(List<ChatMessage> history, OfflineMessageItem item,
      {required bool isFile}) {
    final itemMs = item.timestamp.millisecondsSinceEpoch;
    final exactId = item.msgID;
    for (int i = history.length - 1; i >= 0; i--) {
      final msg = history[i];
      if (!msg.isSelf || msg.isCancelled) continue;
      final sameContent = isFile
          ? msg.filePath == item.filePath
          : (msg.filePath == null &&
              msg.text == item.text &&
              msg.contentKind == item.contentKind);
      if (!sameContent || !_offlineRowMatchesItem(msg, item, itemMs)) continue;
      if (msg.isPending) return i;
      if (exactId != null &&
          exactId.isNotEmpty &&
          msg.msgID == exactId &&
          !_deliveryProven(msg)) {
        return i;
      }
    }
    return -1;
  }

  Future<void> _sendPendingMessagesClaiming(
      String peerId, List<String> claimed) async {
    if (isSelfPeer(peerId)) return _reconcileLegacySelfQueue();
    final normalizedPeerId = _normalizeFriendId(peerId);

    // Snapshot the items to drain. The persistence cache still holds them;
    // they will be removed one-by-one as each is processed.
    final keyForNormalized = _getOfflineQueue(normalizedPeerId);
    final hasNormalizedQueue = keyForNormalized.isNotEmpty;
    final keyForRaw = (peerId != normalizedPeerId && !hasNormalizedQueue)
        ? _getOfflineQueue(peerId)
        : const <OfflineMessageItem>[];
    if (keyForNormalized.isEmpty && keyForRaw.isEmpty) {
      return;
    }
    // The peerId variant under which each item is currently stored matters
    // for the per-item removal: we must remove from the exact key the queue
    // was loaded under, otherwise the cache won't find it.
    final storageKey = hasNormalizedQueue ? normalizedPeerId : peerId;
    final messagesToSend = List<OfflineMessageItem>.from(
        hasNormalizedQueue ? keyForNormalized : keyForRaw);

    final historyKey =
        _historyById[normalizedPeerId] != null ? normalizedPeerId : peerId;
    var history = _historyById[historyKey];

    for (final item in messagesToSend) {
      if (!_claimForDispatch(storageKey, item, history, claimed)) {
        // A tombstone, cancelled, owned by someone else, or gone since the
        // snapshot.
        await _settleRefusedItem(storageKey, historyKey, item, history);
        continue;
      }
      // Only a retry item awaits here: for every other item the claim and the
      // native send stay one synchronous stretch (cancel arbitration).
      if (item.control == OfflineSendControl.retry &&
          !await _clearRetryFailureDurably(historyKey, history, item)) {
        // Keep it queued: the next online transition clears and sends it.
        _claimedSends.remove(item.msgID);
        claimed.remove(item.msgID);
        break;
      }
      // The clear may have loaded the conversation.
      history ??= _historyById[historyKey];
      final isFile = item.kind == 'file' ||
          (item.filePath != null && item.filePath!.isNotEmpty);
      // #25 Option B: `dispatched` flips true the instant the FFI send has
      // succeeded and the queue entry has been durably removed (inside the
      // drain, via onDispatched), BEFORE the history reconcile. codex Property
      // 5: the reconcile can still throw AFTER dispatch — without this flag the
      // catch below would `_commitDrainFailure` an already-DELIVERED message
      // (false "failed" UX) and double-remove. Guard on it so the failure path
      // only runs for a genuine pre-dispatch send failure.
      var dispatched = false;
      // True once the FFI send succeeded, even if the durable queue removal
      // that follows throws: the message is out, so it must never be marked
      // failed.
      var sent = false;
      try {
        // The queue entry is removed INSIDE the drain, right after the FFI send
        // succeeds and before the history reconcile (via onDispatched) —
        // shrinking the dup-send-on-crash window.
        Future<void> remover() async {
          _markDispatched(item);
          sent = true;
          await _offlineQueuePersistence.removeItem(storageKey, item);
          dispatched = true;
        }

        if (isFile) {
          await _drainFileItem(normalizedPeerId, history, item,
              onDispatched: remover);
        } else if (item.text.isNotEmpty) {
          await _drainTextItem(normalizedPeerId, history, item,
              onDispatched: remover);
        } else {
          // Degenerate empty item (no text, no file): nothing to send — just
          // clear it so it doesn't linger in the queue forever.
          await remover();
        }
        await Future.delayed(const Duration(milliseconds: 100));
      } on _OfflineDuringDrain {
        // Friend disconnected again before/during this item's send. Leave
        // the queue item AND the pending bubble untouched so the next
        // online transition retries. Abort the rest of the loop since the
        // remaining items would all hit the same offline state.
        _logger?.log(
            '[FfiChatService] _sendPendingMessages: friend $normalizedPeerId went offline mid-drain; ${messagesToSend.length - messagesToSend.indexOf(item)} item(s) kept in queue');
        break;
      } on _InvalidTextTransportPayload catch (e, stackTrace) {
        _logger?.logError(
            '[FfiChatService] _sendPendingMessages: invalid queued text '
            'for $normalizedPeerId; leaving queue item pending',
            e,
            stackTrace);
        break;
      } on _TextTransportSendError catch (e, stackTrace) {
        if (dispatched) {
          // codex Property 5: same post-dispatch reconcile rule as below.
          _logger?.logError(
              '[FfiChatService] _sendPendingMessages: post-dispatch reconcile '
              'failed for an already-sent ${isFile ? "file" : "text"} item '
              '(message delivered; row will self-heal on reload)',
              e,
              stackTrace);
          continue;
        }
        _logger?.logError(
            '[FfiChatService] _sendPendingMessages: native send failed '
            'for text item; leaving queue item pending',
            e,
            stackTrace);
        break;
      } catch (e, stackTrace) {
        if (dispatched) {
          // codex Property 5: the message WAS sent + the queue entry removed;
          // only the post-dispatch history reconcile threw. Do NOT mark it
          // failed (it was delivered) and do NOT re-remove. Log and move on —
          // the pending row self-heals to delivered on the next reload.
          _logger?.logError(
              '[FfiChatService] _sendPendingMessages: post-dispatch reconcile '
              'failed for an already-sent ${isFile ? "file" : "text"} item '
              '(message delivered; row will self-heal on reload)',
              e,
              stackTrace);
          continue;
        }
        if (sent) {
          // Delivered, but the queue entry could not be removed: retry the
          // removal once, show the row as delivered (the reconcile after the
          // removal never ran), and never report it failed.
          _logger?.logError(
              '[FfiChatService] queued item sent but its queue entry could '
              'not be removed',
              e,
              stackTrace);
          try {
            await _offlineQueuePersistence.removeItem(storageKey, item);
          } catch (_) {}
          await _reconcileSentItem(normalizedPeerId, history, item);
          continue;
        }
        _logger?.logError(
            '[FfiChatService] _sendPendingMessages: drain failed for ${isFile ? "file" : "text"} item',
            e,
            stackTrace);
        // One drain attempt per online transition: a real failure (not
        // offline-during-drain) leaves the queue once the row durably says
        // failed. Without a loaded row the item stays for the next transition.
        if (!await _commitDrainFailure(storageKey, historyKey, history, item,
            isFile: isFile)) {
          break;
        }
      }
    }
  }

  // Replay a queued text item: locate the matching pending history record
  // (preserving its original timestamp + msgID) and flip it to delivered
  // after the FFI accepts the send.
  //
  // [onDispatched] (#25 Option B) is awaited immediately AFTER the FFI send
  // succeeds and BEFORE the history reconcile — the caller uses it to durably
  // remove this item from the offline queue. This shrinks the
  // duplicate-send-on-crash window to the irreducible `FFI send → one durable
  // persist` gap: a crash after send but before [onDispatched] re-sends on the
  // next drain (dup); a crash after [onDispatched] but before reconcile leaves
  // the queue clear (no resend) and the history row pending (self-heals to
  // delivered on reload). No message-loss mode.
  Future<void> _drainTextItem(String normalizedPeerId,
      List<ChatMessage>? history, OfflineMessageItem item,
      {Future<void> Function()? onDispatched}) async {
    // The drain trigger was an offline→online transition, but the friend
    // can flip back to offline before we reach this item. Pre-check the
    // cached online status (refreshed by the same getFriendList poll that
    // drives drain) and bail with the offline sentinel so the queue
    // item and pending bubble stay intact for the next transition.
    if (_friendOnlineStatus[normalizedPeerId] == 'offline') {
      throw const _OfflineDuringDrain();
    }

    ChatMessage? pendingMsg;
    int? pendingMsgIndex;
    if (history != null) {
      // codex (Bug F follow-up): match THIS item's pending row via
      // _offlineRowMatchesItem — msgID-first (durable; the queue item now
      // carries the pending row's msgID), with EXACT-ms timestamp as the
      // backward-compat fallback for legacy no-msgID queue files. NOT a ±10s
      // window: a window matcher that took the most-recent row could, with two
      // identical offline texts queued within 10s, reconcile the WRONG (newer)
      // pending row; and since reload clears `isPending` on history rows
      // (message_history_persistence.dart, "mark all historical messages as
      // not pending"), that mis-ownership becomes sticky across a crash.
      final itemMs = item.timestamp.millisecondsSinceEpoch;
      for (int i = history.length - 1; i >= 0; i--) {
        final msg = history[i];
        if (msg.isSelf &&
            msg.isPending &&
            msg.filePath == null &&
            msg.text == item.text &&
            msg.contentKind == item.contentKind &&
            _offlineRowMatchesItem(msg, item, itemMs)) {
          pendingMsg = msg;
          pendingMsgIndex = i;
          break;
        }
      }
    }

    final annotated = _sendAnnotatedTextChecked(
      normalizedPeerId, item.text, item.contentKind, item.cloudCustomData, group: false,
    );
    if (annotated == null) {
      _sendC2cTextByKindChecked(normalizedPeerId, item.text, item.contentKind);
    }
    ChatMessage settled(ChatMessage row) {
      final nativeId = annotated?.nativeId;
      return row.copyWith(
        isPending: false,
        isFailed: false,
        annotationDelivered: annotated?.queued,
        altMsgIds: nativeId != null && !row.altMsgIds.contains(nativeId)
            ? [...row.altMsgIds, nativeId] : null,
      );
    }

    // #25 Option B: durably clear the queue entry NOW (after send, before the
    // history reconcile) so a crash can't make the next drain re-send.
    if (onDispatched != null) await onDispatched();

    if (pendingMsg != null && pendingMsgIndex != null && history != null) {
      // Re-found after the await: the window may have been trimmed and a
      // receipt may have replaced the row meanwhile.
      final at = _currentRowIndex(history, pendingMsg);
      if (at >= 0) {
        final current = history[at];
        if (current.isFailed) _reportFailureCleared(current.msgID);
        final updatedMsg = settled(current);
        history[at] = updatedMsg;
        _lastByPeer[normalizedPeerId] = updatedMsg;
        try {
          await _saveHistory(normalizedPeerId);
        } catch (_) {}
        try {
          _messages.add(updatedMsg);
        } catch (_) {}
      }
    } else {
      // Fallback: no matching *pending* row in the in-memory history (lost
      // across restart, trimmed, or composition→item timestamp drift > 10s).
      //
      // Bug F fix: appendHistory's content-dedup no longer covers self-sends,
      // so this fallback must guarantee its OWN idempotency or a re-drain could
      // append a duplicate of an already-delivered self row. Re-scan for THIS
      // item's own row (pending OR already-delivered) via _offlineRowMatchesItem
      // (msgID-first, exact-ms fallback) and reconcile it in place instead of
      // appending. NOT a window: a 10s window was too broad — it could match a
      // DIFFERENT identical-text message that merely happens to be nearby, and
      // wrongly suppress this send, re-creating Bug F in the fallback path.
      ChatMessage? existing;
      int? existingIndex;
      if (history != null) {
        final itemMs = item.timestamp.millisecondsSinceEpoch;
        for (int i = history.length - 1; i >= 0; i--) {
          final msg = history[i];
          if (msg.isSelf &&
              msg.filePath == null &&
              msg.text == item.text &&
              msg.contentKind == item.contentKind &&
              _offlineRowMatchesItem(msg, item, itemMs)) {
            existing = msg;
            existingIndex = i;
            break;
          }
        }
      }
      if (existing != null && existingIndex != null && history != null) {
        // Already present (e.g. a prior drain delivered it): ensure it reads as
        // delivered, but do NOT append a second row. A row an earlier attempt
        // marked failed (the item survived because its removal did not reach
        // disk) is delivered now: clear the failure and re-emit that change.
        final wasFailed = existing.isFailed;
        final updatedMsg = existing.isPending || wasFailed || annotated != null
            ? settled(existing)
            : existing;
        history[existingIndex] = updatedMsg;
        _lastByPeer[normalizedPeerId] = updatedMsg;
        try {
          await _saveHistory(normalizedPeerId);
        } catch (_) {}
        if (wasFailed) {
          _reportFailureCleared(updatedMsg.msgID);
          try {
            _messages.add(updatedMsg);
          } catch (_) {}
        }
      } else {
        // Genuinely absent: create a fresh delivered message but keep the
        // original composition timestamp.
        //
        // codex: REUSE the queue item's durable msgID (the id of the original
        // pending row) instead of minting a new one. Otherwise, if this branch
        // saves history and the process dies before the queue item is removed,
        // the surviving item carries the old id while history has a new id — the
        // next drain can't correlate them and may resend/duplicate. Only
        // synthesize a fresh id for legacy items that predate the queue-item
        // msgID field (item.msgID == null).
        final itemMsgID = item.msgID;
        final String msgID;
        if (itemMsgID != null && itemMsgID.isNotEmpty) {
          msgID = itemMsgID;
        } else {
          final sequence = _msgIDSequence++;
          msgID =
              '${item.timestamp.millisecondsSinceEpoch}_${sequence}_$_selfId';
        }
        final msg = settled(ChatMessage(
          text: item.text,
          fromUserId: _selfId,
          isSelf: true,
          timestamp: item.timestamp,
          groupId: null,
          isPending: false,
          msgID: msgID,
          cloudCustomData: item.cloudCustomData,
          contentKind: item.contentKind,
        ));
        _lastByPeer[normalizedPeerId] = msg;
        _appendHistory(normalizedPeerId, msg);
        _messages.add(msg);
        await _saveHistory(normalizedPeerId);
      }
    }
  }

  // Replay a queued file item via sendFile(addToChatHistory: false): the
  // pending bubble already exists from when it was queued, so we just
  // flip it to delivered after the FFI accepts the transfer.
  //
  // [onDispatched] (#25 Option B): same contract as _drainTextItem — awaited
  // after the FFI transfer is accepted and before the history reconcile, to
  // durably clear the queue entry and minimize the dup-send-on-crash window.
  Future<void> _drainFileItem(String normalizedPeerId,
      List<ChatMessage>? history, OfflineMessageItem item,
      {Future<void> Function()? onDispatched}) async {
    final filePath = item.filePath;
    if (filePath == null || filePath.isEmpty) return;
    if (!await File(filePath).exists()) {
      throw Exception(
          'Queued file no longer exists: basename=${p.basename(filePath)}');
    }
    ChatMessage? pendingMsg;
    int? pendingMsgIndex;
    if (history != null) {
      // Identity via _offlineRowMatchesItem (msgID-first, exact-ms fallback) —
      // not a ±10s window. filePath is also matched, but two queued sends of
      // the SAME file would still need msgID/timestamp to disambiguate; a
      // window matcher could flip the wrong one.
      final itemMs = item.timestamp.millisecondsSinceEpoch;
      for (int i = history.length - 1; i >= 0; i--) {
        final msg = history[i];
        // A row an earlier attempt marked failed is this item's row too.
        if (msg.isSelf &&
            (msg.isPending || msg.isFailed) &&
            msg.filePath == filePath &&
            _offlineRowMatchesItem(msg, item, itemMs)) {
          pendingMsg = msg;
          pendingMsgIndex = i;
          break;
        }
      }
    }
    await sendFile(normalizedPeerId, filePath,
        addToChatHistory: false, throwIfOffline: true);
    // #25 Option B: durably clear the queue entry after the transfer is
    // accepted, before the history reconcile (see _drainTextItem).
    if (onDispatched != null) await onDispatched();
    if (pendingMsg != null && pendingMsgIndex != null && history != null) {
      final at = _currentRowIndex(history, pendingMsg);
      if (at >= 0) {
        final current = history[at];
        if (current.isFailed) _reportFailureCleared(current.msgID);
        final updatedMsg = current.copyWith(isPending: false, isFailed: false);
        history[at] = updatedMsg;
        _lastByPeer[normalizedPeerId] = updatedMsg;
        try {
          await _saveHistory(normalizedPeerId);
        } catch (_) {}
        try {
          _messages.add(updatedMsg);
        } catch (_) {}
      }
    }
  }

  /// Called with the msgID of an own message that had been marked failed
  /// and was delivered by a later replay, so hosts can drop whatever they
  /// recorded about the failure (Tim2ToxSdkPlatform: its failed-message
  /// store, which would otherwise force the row back to SEND_FAIL).
  void Function(String msgID)? onFailureCleared;

  void _reportFailureCleared(String? msgID) {
    if (msgID == null || msgID.isEmpty) return;
    try {
      onFailureCleared?.call(msgID);
    } catch (_) {}
  }

  /// The row of a queued [item] that WAS sent although the drain threw
  /// afterwards (the queue removal): delivered, neither pending nor failed.
  /// Exact identity only (the item's msgID, or the exact-ms legacy match).
  Future<void> _reconcileSentItem(String key, List<ChatMessage>? history,
      OfflineMessageItem item) async {
    if (history == null) return;
    final itemMs = item.timestamp.millisecondsSinceEpoch;
    for (int i = history.length - 1; i >= 0; i--) {
      final msg = history[i];
      if (!msg.isSelf || !_offlineRowMatchesItem(msg, item, itemMs)) continue;
      if (!msg.isPending && !msg.isFailed) {
        // Already settled, but the drain may have changed it in memory
        // (a group row's fresh `gmid:` alias): persist that.
        try {
          await _saveHistory(key);
        } catch (_) {}
        return;
      }
      if (msg.isFailed) _reportFailureCleared(msg.msgID);
      final updated = msg.copyWith(isPending: false, isFailed: false);
      history[i] = updated;
      _lastByPeer[key] = updated;
      try {
        await _saveHistory(key);
      } catch (_) {}
      try {
        _messages.add(updated);
      } catch (_) {}
      return;
    }
  }

  // Load offline message queue from disk (delegate to persistence service).
  // Queue persists across restart; drain runs on the next online transition.
  //
  // The histories are loaded before it: rows still queued show pending again.
  Future<void> _loadOfflineQueue() async {
    await _installQueueStorageCodec();
    await _offlineQueuePersistence.loadQueue(clearOnLoad: false);
    for (final id in _historyById.keys.toList()) {
      final changed = _restoreQueuedPending(id);
      final last = _lastByPeer[id];
      final restored = last == null ? null : changed[last.msgID];
      if (restored != null) _lastByPeer[id] = restored;
    }
  }

  /// Clear all account data (history, offline queue, files)
  /// This is used when user deletes their account
  Future<void> clearAllAccountData() async {
    // Clear in-memory data
    _lastByPeer.clear();
    _unreadByPeer.clear();

    // Clear all history files using persistence service
    await _messageHistoryPersistence.clearAllHistories();

    // Clear offline message queue using persistence service
    await _offlineQueuePersistence.clearQueueFile();
  }

  /// P1-3: Mark a single in-flight file transfer as failed.
  ///
  /// Called from the [_handleFileDone] error paths so a thrown exception
  /// inside the file-completion handler doesn't leave the message stuck in
  /// "receiving" state forever. We clear it from the tracking maps and flip
  /// the corresponding history record to non-pending so the UI can render an
  /// error state instead of a spinning progress bar.
  void _markFileTransferFailed(String uid, int? fileNumber, String? msgID) {
    try {
      final normalizedUid = uid.length > 64 ? _normalizeFriendId(uid) : uid;
      // Locate msgID by fileNumber if not supplied directly.
      String? resolvedMsgID = msgID;
      if (resolvedMsgID == null && fileNumber != null) {
        resolvedMsgID = _fileNumberToMsgID[(normalizedUid, fileNumber)] ??
            _fileNumberToMsgID[(uid, fileNumber)];
      }

      // Drop tracking entries so the next file_request with the same
      // fileNumber isn't matched to this dead transfer.
      if (fileNumber != null) {
        _fileReceiveProgress.remove((normalizedUid, fileNumber));
        _fileReceiveProgress.remove((uid, fileNumber));
        _pendingFileTransfers.remove((normalizedUid, fileNumber));
        _pendingFileTransfers.remove((uid, fileNumber));
        _fileNumberToMsgID.remove((normalizedUid, fileNumber));
        _fileNumberToMsgID.remove((uid, fileNumber));
        _lastProgressTs.remove((normalizedUid, fileNumber));
        _lastProgressTs.remove((uid, fileNumber));
        _pausedTransfers.remove((normalizedUid, fileNumber));
        _pausedTransfers.remove((uid, fileNumber));
      }
      if (resolvedMsgID != null) {
        _removeFileTransferByMsgID(resolvedMsgID);
      }

      // Flip the corresponding history record to non-pending with an empty
      // filePath so the UI knows it's no longer in-flight. We don't have a
      // dedicated MessageStatus.failed enum on ChatMessage today; the
      // combination "isPending=false + filePath==null" is the contract the
      // UI uses for "transfer didn't complete".
      if (resolvedMsgID != null) {
        final history = _historyById[normalizedUid] ?? _historyById[uid];
        if (history != null) {
          for (int i = 0; i < history.length; i++) {
            final m = history[i];
            if (m.msgID == resolvedMsgID && m.isPending) {
              final updated = m.copyWith(isPending: false, filePath: '');
              history[i] = updated;
              _messages.add(updated);
              // H-F: do not silently swallow save errors — at least leave
              // a trail so the failure isn't invisible. The unawaited()
              // is intentional; we don't want to block the caller on disk
              // I/O, but we still want a log if the write blew up.
              unawaited(_saveHistory(normalizedUid).catchError((e, st) {
                _logger?.logError(
                    '[FfiChatService] _markFileTransferFailed: history save failed for $normalizedUid',
                    e,
                    st);
              }));
              break;
            }
          }
        }
      }
    } catch (e, st) {
      _logger?.logError(
          '[FfiChatService] _markFileTransferFailed: error', e, st);
    }
  }

  /// Publishes a [FileReceiveFailure] for the tracked receive
  /// ([uid], [fileNumber]); reads the tracking entry, so call it BEFORE
  /// `_markFileTransferFailed` clears it.
  void _emitReceiveFailure(
      String uid, int fileNumber, FileReceiveFailureReason reason,
      {String? msgID}) {
    final normalizedUid = uid.length > 64 ? _normalizeFriendId(uid) : uid;
    var progress = _fileReceiveProgress[(normalizedUid, fileNumber)] ??
        _fileReceiveProgress[(uid, fileNumber)];
    // A newer receive may already reuse the file number: never describe this
    // failure with its name.
    if (msgID != null && progress != null && progress.msgID != msgID) {
      progress = null;
    }
    if (_fileReceiveFailureCtrl.isClosed) return;
    _fileReceiveFailureCtrl.add(FileReceiveFailure(
      peerId: normalizedUid,
      reason: reason,
      fileName: progress?.fileName,
      fileSize: progress?.total,
      msgID: msgID ?? progress?.msgID,
    ));
  }

  /// A `file_recv_failed:` event: native already cancelled the transfer and
  /// deleted the partial file + marker, so this only fails the row and tells
  /// the user. Deliberately NOT `_handleFileControl`: that schedules a delayed
  /// delete of the transfer's path, which could hit a newer transfer that
  /// reuses the same deterministic path.
  void _handleNativeReceiveFailure(String uid, int fileNumber, int instanceId,
      FileReceiveFailureReason? reason) {
    final normalizedUid = uid.length > 64 ? _normalizeFriendId(uid) : uid;
    final progress = _fileReceiveProgress[(normalizedUid, fileNumber)] ??
        _fileReceiveProgress[(uid, fileNumber)];
    final msgID = progress?.msgID ??
        _fileNumberToMsgID[(normalizedUid, fileNumber)] ??
        _fileNumberToMsgID[(uid, fileNumber)];
    final reasonName = reason?.name ?? 'disconnected';
    if (msgID == null) {
      // Not a tracked chat file (e.g. an avatar transfer): nothing to show.
      _logger?.log(
          '[FfiChatService] file_recv_failed: status=untracked reason=$reasonName');
      return;
    }
    final trackedInstance = _fileTransferInstanceByMsgID[msgID];
    if (trackedInstance != null && trackedInstance != instanceId) {
      _logger?.log(
          '[FfiChatService] file_recv_failed: status=instance_mismatch reason=$reasonName');
      return;
    }
    if (reason != null) {
      _emitReceiveFailure(uid, fileNumber, reason, msgID: msgID);
    }
    _markFileTransferFailed(uid, fileNumber, msgID);
    _logger?.log(
        '[FfiChatService] file_recv_failed: status=failed reason=$reasonName');
  }

  /// Deletes the native "not finalized" marker of a received file (checklist
  /// M5), once the file has been finalized. A leftover marker makes the next
  /// session delete the data file at [nativePath].
  Future<void> _releaseReceiveMarker(
      String nativePath, String uid, int? fileNumber, String? msgID) async {
    if (_nativePathReused(uid, fileNumber, msgID)) return;
    try {
      final marker = File(receiveMarkerPathFor(nativePath));
      if (await marker.exists()) await marker.delete();
    } catch (_) {}
  }

  /// The native storage path embeds the friend and the Tox file number, which
  /// toxcore reuses once a transfer ends. If a NEWER receive already occupies
  /// ([uid], [fileNumber]) — tracked under another msgID — the path (data file
  /// and marker) now belongs to it and must not be touched by the older one.
  bool _nativePathReused(String uid, int? fileNumber, String? msgID) {
    if (fileNumber == null || msgID == null) return false;
    final normalizedUid = uid.length > 64 ? _normalizeFriendId(uid) : uid;
    for (final key in [(normalizedUid, fileNumber), (uid, fileNumber)]) {
      final tracked = _fileReceiveProgress[key]?.msgID ?? _fileNumberToMsgID[key];
      if (tracked != null && tracked != msgID) return true;
    }
    return false;
  }

  /// Finalization failed: the row is failed and references nothing, so the
  /// source (still in file_recv) and its marker are dropped now. The caller
  /// has already checked that no newer receive reuses that path.
  Future<void> _discardUnfinalizedReceive(String nativePath) async {
    if (!_isTransientSourcePath(nativePath)) return;
    try {
      final f = File(nativePath);
      if (await f.exists()) await f.delete();
    } catch (_) {}
    try {
      final marker = File(receiveMarkerPathFor(nativePath));
      if (await marker.exists()) await marker.delete();
    } catch (_) {}
  }

  /// Handle live peer-initiated file_control events (cancel, pause, resume)
  /// and Dart-side synthesized timeouts.
  ///
  /// The poll parser already routes the native event prefixes here, so this
  /// path is active and must stay privacy-safe and idempotent.
  void _handleFileControl(
      {required String uid, required int fileNumber, required String control}) {
    final normalizedUid = uid.length > 64 ? _normalizeFriendId(uid) : uid;
    final key = (normalizedUid, fileNumber);
    final altKey = (uid, fileNumber);
    switch (control) {
      case 'cancel':
      case 'timeout':
        final progress =
            _fileReceiveProgress[key] ?? _fileReceiveProgress[altKey];
        final msgID = progress?.msgID ??
            _fileNumberToMsgID[key] ??
            _fileNumberToMsgID[altKey];
        // Best-effort: delete the half-received file on disk.
        final tempPath = progress?.tempPath;
        final actualPath = progress?.actualPath;
        for (final candidate in [tempPath, actualPath]) {
          if (candidate != null && candidate.isNotEmpty) {
            try {
              final f = File(candidate);
              // Don't await on the poll loop; fire and forget.
              unawaited(f.exists().then((exists) async {
                if (exists) {
                  try {
                    await f.delete();
                  } catch (_) {}
                }
              }).catchError((_) {}));
            } catch (_) {}
          }
        }
        _markFileTransferFailed(uid, fileNumber, msgID);
        _logger?.log(
            '[FfiChatService] _handleFileControl: status=cleaned up transfer control=$control');
        break;
      case 'pause':
        _pausedTransfers.add(key);
        _logger?.log(
            '[FfiChatService] _handleFileControl: status=paused control=$control');
        break;
      case 'resume':
        _pausedTransfers.remove(key);
        _pausedTransfers.remove(altKey);
        // Reset the idle clock so the timeout sweeper doesn't immediately
        // kill a freshly-resumed transfer.
        _lastProgressTs[key] = DateTime.now().millisecondsSinceEpoch;
        _logger?.log(
            '[FfiChatService] _handleFileControl: status=resumed control=$control');
        break;
      default:
        _logger?.log(
            '[FfiChatService] _handleFileControl: status=unknown control=$control');
    }
  }

  /// P1-7: Walk in-flight receives and treat ones with no progress update in
  /// [_fileTransferIdleTimeout] as dead. Called from the poll loop.
  /// P1-7 refined (H-D): 180s + at-least-one-chunk heuristic. We only
  /// declare a transfer dead if we've already seen *some* progress on it
  /// — a transfer that's been pending with zero bytes received is more
  /// likely a peer that hasn't started yet (still establishing the onion
  /// path, queued behind another transfer, etc.) than a wedged one.
  void _checkFileTransferTimeouts() {
    if (_fileReceiveProgress.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final cutoff = now - _fileTransferIdleTimeout.inMilliseconds;
    final stale = <(String peerId, int fileNumber)>[];
    for (final entry in _fileReceiveProgress.entries) {
      final key = entry.key;
      if (_pausedTransfers.contains(key)) continue;
      final ts = _lastProgressTs[key];
      if (ts == null) {
        // Seed the clock on first sight so the very first timeout window
        // applies from when we noticed the transfer rather than epoch=0.
        _lastProgressTs[key] = now;
        continue;
      }
      if (ts < cutoff) {
        // H-D: only cull transfers that have actually started receiving
        // bytes. Zero-progress transfers are noisy at startup and on
        // flaky networks — log them but leave them alone.
        if (entry.value.received <= 0) {
          _logger?.log(
              '[FfiChatService] _checkFileTransferTimeouts: idle but zero-progress uid=${key.$1} fileNumber=${key.$2} — leaving alone (H-D heuristic)');
          continue;
        }
        stale.add(key);
      }
    }
    for (final key in stale) {
      _logger?.log(
          '[FfiChatService] _checkFileTransferTimeouts: stale transfer uid=${key.$1} fileNumber=${key.$2} — cleaning up');
      _handleFileControl(uid: key.$1, fileNumber: key.$2, control: 'timeout');
    }
  }

  /// Cancel all pending file transfers (called on exit or startup)
  /// This prevents chat window from showing "receiving" status for incomplete transfers
  Future<void> _cancelPendingFileTransfers() async {
    // P1-9: tell the remote peers we're bailing on every in-flight transfer
    // before we wipe local state. Without this, a peer keeps sending chunks
    // into a closed socket until tox itself times out (~minutes). Best-effort:
    // a failed native cancel must not block dispose.
    if (_pendingFileTransfers.isNotEmpty) {
      final entries = List<({(String, int) key, String msgID})>.from(
          _pendingFileTransfers.entries
              .map((e) => (key: e.key, msgID: e.value)));
      for (final e in entries) {
        final (peerUid, fileNumber) = e.key;
        try {
          final pto = peerUid.toNativeUtf8();
          // 2 = CANCEL (matches the constant used elsewhere in this file).
          final receiveInstanceId = _fileTransferInstanceByMsgID[e.msgID] ??
              _ffi.getCurrentInstanceId();
          _ffi.fileControlNative(receiveInstanceId, pto, fileNumber, 2);
          pkgffi.malloc.free(pto);
        } catch (_) {
          // Swallow — we're tearing down anyway, and the native layer may
          // already be partially uninitialised.
        }
      }
    }

    // Iterate through all conversation histories
    for (final entry in _historyById.entries) {
      final conversationId = entry.key;
      final messages = entry.value;
      bool hasUpdates = false;

      // Find and remove/update pending file messages
      for (int i = messages.length - 1; i >= 0; i--) {
        final msg = messages[i];
        // Check if this is a pending file message that is being received (not sent)
        // Only cancel incoming file transfers (isSelf=false) that are still pending
        // and have a temporary receiving path or are file/media messages
        if (!msg.isSelf &&
            msg.isPending &&
            msg.filePath != null &&
            (msg.filePath!.contains('/receiving_') || msg.mediaKind != null)) {
          // Remove the message from history to avoid showing "receiving" status
          messages.removeAt(i);
          hasUpdates = true;
        }
      }

      // Save updated history if there were changes
      if (hasUpdates) {
        await _saveHistory(conversationId);
        // Update last message if needed
        if (messages.isNotEmpty) {
          // `messages` IS the persistence cache list: pick from a copy, never
          // re-sort the cache in place (it holds arrival order, GH-6).
          final newestFirst = List<ChatMessage>.from(messages);
          sortChatMessagesChronologically(newestFirst, newestFirst: true);
          _lastByPeer[conversationId] = newestFirst.first;
        } else {
          _lastByPeer.remove(conversationId);
        }
      }
    }

    // Clear all file transfer tracking maps
    _fileReceiveProgress.clear();
    _pendingFileTransfers.clear();
    _msgIDToFileTransfer.clear();
    _fileTransferInstanceByMsgID.clear();
    _fileNumberToMsgID.clear();
    _lastProgressTs.clear();
    _pausedTransfers.clear();

    // P1-10: clear partially-received files off disk for this account so we
    // don't leave orphaned `receiving_*` blobs after logout. Scoped strictly
    // to [_fileRecvDir] — the per-account dir resolved during init — so we
    // don't touch another account's transfers.
    final recvDir = _fileRecvDir;
    if (recvDir != null && recvDir.isNotEmpty) {
      try {
        final dir = Directory(recvDir);
        if (await dir.exists()) {
          await for (final ent in dir.list(followLinks: false)) {
            if (ent is File && p.basename(ent.path).startsWith('receiving_')) {
              try {
                await ent.delete();
              } catch (_) {}
            }
          }
          // H-E: detect orphan *complete* files — files that the C layer
          // finished writing under a non-`receiving_` name but for which
          // we never recorded a history entry (Dart crashed mid-handoff,
          // _handleFileDone never ran, etc.). Synthesizing a history row
          // here requires sender/msgID/timestamp metadata we don't have
          // post-crash, so for now we only log + leave the file in place.
          // Auto-deleting user data here would be worse than the leak.
          // TODO(H-E): synthesize history entry from any available
          // _fileReceiveProgress remnants persisted on disk.
          try {
            await for (final ent in dir.list(followLinks: false)) {
              if (ent is! File) continue;
              final basename = p.basename(ent.path);
              if (basename.startsWith('receiving_')) continue;
              int size = -1;
              try {
                size = await ent.length();
              } catch (_) {}
              _logger?.log(
                  '[FfiChatService] orphan file in receive directory: basename=$basename size=$size — TODO(H-E) synthesize history entry');
            }
          } catch (e, st) {
            _logger?.logError(
                '[FfiChatService] _cancelPendingFileTransfers: orphan scan failed type=${e.runtimeType}',
                e.runtimeType,
                st);
          }
        }
      } catch (e, st) {
        _logger?.logError(
            '[FfiChatService] _cancelPendingFileTransfers: failed to scan/clean receive directory type=${e.runtimeType}',
            e.runtimeType,
            st);
      }
    }
  }

  Future<void>? _disposeFuture;

  /// Single-flight: concurrent/repeated dispose() calls coalesce onto one
  /// teardown run, so a second call can never re-observe "drained" state and
  /// uninit an instance the first call deliberately quarantined.
  Future<void> dispose() => _disposeFuture ??= _disposeImpl();

  Future<void> _disposeImpl() async {
    _liveLocationTransport.dispose();
    await rendezvous.dispose();
    _disposing = true;
    _sessionClosed = true;
    // Order matters here — the previous arrangement had a race where a poll
    // tick or in-flight callback could `appendHistory` between
    // `flushPendingSaves()` and `clearAllCached()`, resurrecting the
    // just-cleared cache and then losing the message when the debounce timer
    // fired against an empty service. M5 additionally moves the offline queue
    // save earlier so it runs while the queue cache and persistence are still
    // live — not after `_ffi.uninit()` and stream-close (where the queue
    // could be empty or unreachable). To close those windows:
    //
    //   1. Stop every source of new `appendHistory` calls (route, poller,
    //      profile timer, instance-map registration, in-flight file callbacks).
    //   2. Flush pending writes to disk: history flushPendingSaves AND
    //      offline-queue save, run adjacent so they share the "no new work"
    //      window.
    //   3. Switch the persistence layer into its "disposed" mode so any
    //      defensive late call falls through to a synchronous save instead of
    //      scheduling a timer that will never fire.
    //   4. Finally clear caches and tear down FFI / streams.

    // 1. Stop new work.
    _draftDisposing = true;
    final selfReconcile = _selfQueueReconcile;
    if (selfReconcile != null) {
      try {
        await selfReconcile;
      } catch (_) {}
    }
    // The Tox instance behind the latched address is going away; a service
    // object that is re-init'ed after dispose must re-probe. See
    // [_selfToxIdCacheByInstance].
    _selfToxIdCacheByInstance.clear();
    if (_globalService == this) {
      _globalService = null;
    }
    _clearIrcCallbacks();
    _clearDhtNodesResponseRegistration();
    _lastSentPathByPeer.clear();
    _trackedFileSends.clear();

    if (_instanceId != null && _instanceId! != 0) {
      synchronized(_instanceServicesLock, () {
        _instanceServices.remove(_instanceId!);
        _knownInstanceIds.remove(_instanceId!);
      });
    }

    // Stop the poll loop DETERMINISTICALLY before anything native goes away:
    // flag first (so a run that is mid-await neither re-arms the timer nor
    // touches the FFI again), drop the scheduler/callback refs, then wait for
    // an in-flight run to finish. See [_pollDisposed].
    _pollDisposed = true;
    _poller?.cancel();
    _poller = null;
    _scheduleNextPollRef = null;
    _pollTimerCallback = null;
    _pollingStarted = false;
    _profileSaveTimer?.cancel();
    _profileSaveTimer = null;
    final activePoll = _activePoll;
    var pollDrained = true;
    if (activePoll != null) {
      try {
        await activePoll.timeout(const Duration(seconds: 10));
      } on TimeoutException {
        // The zombie poll is still mid-await somewhere. It must never see
        // the teardown flags cleared again — see the end of this method.
        pollDrained = false;
        _logger?.log(
            '[FfiChatService] dispose: in-flight poll did not finish in 10s');
      }
    }
    // The poll body used to fire-and-forget these; they are tracked now so a
    // suspended one cannot resume into freed native state after uninit.
    if (_pollDescendants.isNotEmpty) {
      try {
        await Future.wait(_pollDescendants.toList())
            .timeout(const Duration(seconds: 10));
      } on TimeoutException {
        pollDrained = false;
        _logger?.log(
            '[FfiChatService] dispose: background tasks did not finish in 10s');
      }
    }

    await _drainTrackedHistoryLoadsForDispose();
    // Read-barrier writes are fire-and-forget from setActivePeer; drain them
    // here, while persistence is still live, so an open-then-logout does not
    // lose the "conversation read" state.
    await _drainReadBarrierWritesForDispose();

    // The migration calls the native cipher between file writes. Finish it
    // while the profile key is still live; failures are retryable on open.
    try {
      await _profileStorageMigration;
    } catch (_) {}

    await _scratchFiles.dispose();

    // Cancel any in-flight file transfers — must happen after the poller has
    // been killed so cancellation callbacks don't race a fresh poll tick.
    await _cancelPendingFileTransfers();

    // 2. Flush pending debounced history writes. By this point no new
    // appendHistory should arrive, so the snapshot the flush takes is final.
    // Offline queue mutations are durable at their add/remove boundary; wait
    // for any already-submitted mutation instead of issuing a redundant save.
    try {
      await _messageHistoryPersistence.flushPendingSaves();
    } catch (_) {
      // Best-effort: don't block dispose on a single conversation's save error.
    }
    try {
      await _offlineQueuePersistence.flushPendingMutations();
    } catch (_) {
      // Best-effort: don't block dispose if a queue mutation fails.
    }
    await _draftOperationTail;
    // Group-invite writes already queued (unanswered/joining invites, the
    // offline-invite queue) finish while native is still alive; nothing new
    // is queued (_sessionClosed). The invite-list latch then keeps a straggler
    // from snapshotting native's list after uninit and erasing the copy.
    try {
      await Future.wait<void>(
              [_pendingInvitesPersistTail, _offlineInviteQueueTail])
          .timeout(const Duration(seconds: 10));
    } on TimeoutException {
      _logger?.log('[FfiChatService] dispose: group-invite writes did not '
          'finish in 10s');
    }
    _groupInvitePersistClosed = true;
    _joiningInvites.clear();

    // 3. End the persistence session. `dispose()` awaits an internal
    // `flushPendingSaves` (idempotent against the explicit flush in step 2),
    // then drops all session state and invalidates in-flight loads. A late
    // append / save after this (defensive — should not happen given step 1)
    // is refused rather than writing a partial list over a file; the next
    // init() reopens the store via `_loadAllHistories`.
    await _messageHistoryPersistence.dispose();

    // 4. Clear caches and tear down.
    _messageHistoryPersistence.clearAllCached();
    _unreadByPeer.clear();
    _knownGroups.clear();
    _quitGroups.clear();
    _blockedUsers.clear();
    _lastByPeer.clear();
    _typingUntil.clear();
    _processingFileDone.clear();
    _observedApplicationWordings.clear();
    _seededApplications.clear();
    _seededApplicationNicknames.clear();
    _activePeerId = null;
    _openChatMentions = null;
    _unreadMentionGroups.clear();

    // P1-18: previously-leaked maps. Empty them so a re-init of the service
    // (e.g. account switch) doesn't carry state over from the dead account.
    _pathToMsgID.clear();
    _friendOnlineStatus.clear();
    _pendingAvatarTransfers.clear();
    _receivedAvatarHashes.clear();
    _messageReceivers.clear();
    _messageReaders.clear();
    _readerTallyPartlyUnknown.clear();
    _receiverTallyPartlyUnknown.clear();
    // Receipt bookkeeping is ACCOUNT state: carrying the parked group receipts
    // (or the "already receipted this row" claims) into the next account would
    // aim them at the wrong identity's groups. The durable half stays on disk
    // under the previous account's scope and is re-read when it logs back in.
    _pendingGroupReadReceiptsMem.clear();
    _groupReadReceiptQueueHydration.clear();
    _readReceiptedGroupRows.clear();
    _progressKeyCache.clear();
    _lastProgressEmitTime.clear();
    _lastProgressTs.clear();
    _pausedTransfers.clear();
    _msgIDToSentPath.clear();

    // P1-17: release the persistent NativeCallable allocated for login and
    // close the IRC stream controllers that were previously leaked across
    // disposes. `close()` on these controllers is safe even if no listener
    // was ever attached.
    try {
      _loginNativeCallable?.close();
    } catch (_) {}
    _loginNativeCallable = null;
    await _ircConnectionStatusCtrl.close();
    await _ircUserListCtrl.close();
    await _ircUserJoinPartCtrl.close();

    // Publish the outcome BEFORE the branch acts on it, so a host reading
    // `nativeInstanceStopped` after `dispose()` completes always sees the truth
    // about this run regardless of which branch it took.
    _nativeInstanceStopped = pollDrained;
    if (pollDrained) {
      _ffi.uninit();
    } else {
      // A task outlived the drain window. Freeing the native instance now
      // would turn its eventual resume into a use-after-free; QUARANTINE the
      // instance instead (deliberate bounded leak — the _disposing latch
      // already condemns this service object, so nothing reuses it).
      // The NEXT fresh service's init() detaches this quarantined instance
      // (tim2tox_ffi_detach_default_instance: gate-first, listeners/contexts
      // stripped, UnInitSDK on the retained singleton) instead of
      // early-returning onto the old account. Detaching HERE would recreate
      // the very UAF the quarantine avoids — the undrained task is still
      // live at this moment; by the next init it has had the whole
      // inter-session gap to die. Residual (documented) window: a task that
      // survives INTO the next session's detach.
      _logger?.log(
          '[FfiChatService] dispose: leaving native instance allocated — an '
          'undrained background task could still touch it');
      try {
        // Provenance flag for the NEXT init's detach, BOUND to this
        // session's epoch: only this branch may authorize tearing the stale
        // instance down, and never a successor session (codex).
        _ffi.quarantineDefaultInstance(_sessionEpoch);
      } on Object catch (_) {
        // Older native lib without the export: legacy behavior stands.
      }
    }
    await _messages.close();
    _inboundAnnotations.clear();
    await _messageUpdates.close();
    await _connectionStatus.close();
    await _progressCtrl.close();
    await _fileRequestCtrl.close();
    await _fileReceiveFailureCtrl.close();
    await _reactionCtrl.close();
    await _receiptEventsCtrl.close();
    await _avatarUpdatedCtrl.close();
    await _nicknameUpdatedCtrl.close();
    await _conversationDraftChanges.close();
    await _pendingGroupInvitesChangedCtrl.close();
    await _groupJoinFailuresCtrl.close();
    // Object is now fully torn down and safe to re-init (init -> login ->
    // startPolling). Two deliberate exceptions keep the latch set forever:
    // a dispose that THREW above, and a zombie in-flight poll that outlived
    // the 10s drain — if a later startPolling() cleared _pollDisposed, that
    // still-suspended run would wake and touch the freed native instance.
    if (pollDrained) {
      _disposing = false;
      // _draftDisposing deliberately STAYS latched even after a clean
      // dispose: the draft path publishes into _conversationDraftChanges — a
      // FINAL StreamController this method closes below and init() never
      // recreates — so re-enabling setConversationDraft would persist the
      // draft and then throw on publish. Unlike the poll loop (whose fields
      // are all rebuilt by startPolling), stream consumers of a disposed
      // service are gone for good; callers get a loud StateError instead of
      // a half-working draft feature.
      // The object is reusable again (init -> login -> startPolling), so the
      // NEXT dispose after a re-init cycle must run a fresh teardown rather
      // than return this completed future. A wedged dispose keeps both the
      // latch and the future: the object is condemned either way.
      _disposeFuture = null;
    }
  }
}

class QueuedMessageDeletionError extends StateError {
  QueuedMessageDeletionError()
      : super('Cancel the queued send or wait for it to finish before deleting it.');
}

/// [FfiChatService.joinGroup] was asked to join a group we are already in.
class GroupAlreadyJoinedException implements Exception {
  const GroupAlreadyJoinedException(this.requestedId);
  final String requestedId;
  @override
  String toString() => 'GroupAlreadyJoinedException($requestedId)';
}

/// A group invite the user has not answered yet (auto-accept off).
/// Why a group refused our join (see [FfiChatService.groupJoinFailures]).
enum GroupJoinFailureReason { invalidPassword, groupFull, unknown }

class GroupJoinFailure {
  const GroupJoinFailure({
    required this.groupId,
    required this.chatId,
    required this.reason,
    this.established = false,
    this.inviteId = '',
  });

  /// The invite the refused join came from, handed back (unanswered) by
  /// native: accepting it again — with a password — is how a PRIVATE group
  /// is retried (it cannot be joined by chat id).
  final String inviteId;

  /// A group we already held, refused on reconnect: still in the list.
  final bool established;

  final String groupId;

  /// The group's public chat id (64 hex), empty when native could not read
  /// it. Joining it again (with a password) is how the user retries.
  final String chatId;
  final GroupJoinFailureReason reason;

  static GroupJoinFailureReason reasonFromWire(String reason) =>
      switch (reason) {
        'invalid_password' => GroupJoinFailureReason.invalidPassword,
        'peer_limit' => GroupJoinFailureReason.groupFull,
        _ => GroupJoinFailureReason.unknown,
      };
}

class PendingGroupInvite {
  const PendingGroupInvite({
    required this.id,
    required this.inviterUserId,
    required this.kind,
    required this.groupName,
    required this.receivedAt,
    this.cookieHex = '',
  });

  factory PendingGroupInvite.fromJson(Map<String, dynamic> json) =>
      PendingGroupInvite(
        id: json['id'] as String? ?? '',
        inviterUserId: json['inviter'] as String? ?? '',
        kind: json['kind'] as String? ?? 'group',
        groupName: json['name'] as String? ?? '',
        receivedAt: DateTime.fromMillisecondsSinceEpoch(
            (json['receivedMs'] as num?)?.toInt() ?? 0),
        cookieHex: json['cookie'] as String? ?? '',
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'inviter': inviterUserId,
        'kind': kind,
        'name': groupName,
        'receivedMs': receivedAt.millisecondsSinceEpoch,
        'cookie': cookieHex,
      };

  /// Pass to [FfiChatService.acceptGroupInvite] / `rejectGroupInvite`.
  final String id;

  /// The inviting FRIEND's long-term public key (64 hex).
  final String inviterUserId;

  /// `group` (NGC), `conference` or `av_conference`.
  final String kind;

  /// From the invite packet; empty for conferences (they carry no name).
  final String groupName;

  final DateTime receivedAt;

  /// The invite cookie (hex). Only needed to re-create the invite in native
  /// after a restart; not a secret beyond what the inviter already sent us.
  final String cookieHex;
}
