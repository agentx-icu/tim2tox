import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:typed_data';

import 'package:ffi/ffi.dart' as pkgffi;

import '../ffi/tim2tox_ffi.dart';
import '../live_location/live_location.dart';

/// Account-owned adapter for the native ephemeral queue. Control events are
/// delivered synchronously before higher layers can send on an obsolete roster.
final class FfiLiveLocationTransport implements LiveLocationTransport {
  FfiLiveLocationTransport(
    this._ffi, {
    required this.instanceId,
    required int Function() sessionEpoch,
  }) : _sessionEpoch = sessionEpoch;

  static const _keyLength = 64;
  static const _frameLength = 512;
  static const _groupHeader = 6;
  static const _eventCapacity = 1 + 2 * _keyLength + _frameLength;
  static const _queueCapacity = 128;
  static final _key = RegExp(r'^[a-f0-9]{64}$', caseSensitive: false);

  final Tim2ToxFfi _ffi;
  final int instanceId;
  final int Function() _sessionEpoch;
  final _packets = StreamController<LiveLocationPacket>.broadcast(sync: true);
  final _revocations = StreamController<LiveLocationRevocation>.broadcast(
    sync: true,
  );
  bool _closed = false;
  bool _draining = false;

  @override
  bool get available {
    if (_closed || !_ffi.hasLiveLocationTransport) return false;
    final epoch = _sessionEpoch();
    return epoch > 0 && _ffi.getSessionEpoch(instanceId) == epoch;
  }

  @override
  Stream<LiveLocationPacket> get packets => _packets.stream;

  Stream<LiveLocationRevocation> get revocations => _revocations.stream;

  @override
  bool send(LiveLocationTarget target, String peer, String wire) {
    if (!available || !_key.hasMatch(target.id) || !_key.hasMatch(peer)) {
      return false;
    }
    final epoch = _sessionEpoch();
    if (epoch <= 0) return false;
    final bytes = utf8.encode(wire);
    if (bytes.isEmpty ||
        bytes.length > _frameLength - _groupHeader - (target.group ? 0 : 1)) {
      return false;
    }

    final targetPtr = target.id.toNativeUtf8();
    final peerPtr = peer.toNativeUtf8();
    final data = pkgffi.malloc<ffi.Uint8>(bytes.length);
    try {
      data.asTypedList(bytes.length).setAll(0, bytes);
      return _ffi.liveLocationSend(
            instanceId,
            epoch,
            target.group ? 1 : 0,
            targetPtr,
            peerPtr,
            data,
            bytes.length,
          ) ==
          1;
    } finally {
      pkgffi.malloc.free(data);
      pkgffi.malloc.free(peerPtr);
      pkgffi.malloc.free(targetPtr);
    }
  }

  String? groupChatId(String groupId) {
    if (!available || groupId.isEmpty) return null;
    final group = groupId.toNativeUtf8();
    final buffer = pkgffi.malloc<ffi.Uint8>(_keyLength + 1);
    try {
      final count = _ffi.liveLocationChatId(
        instanceId,
        _sessionEpoch(),
        group,
        buffer,
        _keyLength + 1,
      );
      if (count != 1) return null;
      final id = latin1.decode(buffer.asTypedList(_keyLength));
      return _key.hasMatch(id) ? id : null;
    } finally {
      pkgffi.malloc.free(buffer);
      pkgffi.malloc.free(group);
    }
  }

  Set<String>? groupRoster(String chatId) {
    if (!available || !_key.hasMatch(chatId)) return null;
    final epoch = _sessionEpoch();
    if (epoch <= 0) return null;
    final group = chatId.toNativeUtf8();
    var capacity = 128 * _keyLength;
    var buffer = pkgffi.malloc<ffi.Uint8>(capacity);
    try {
      var length = _ffi.liveLocationRoster(
        instanceId,
        epoch,
        group,
        buffer,
        capacity,
      );
      if (length < -1) {
        final required = -length;
        if (required > 65535 * _keyLength || required % _keyLength != 0) {
          return null;
        }
        final larger = pkgffi.malloc<ffi.Uint8>(required);
        pkgffi.malloc.free(buffer);
        buffer = larger;
        capacity = required;
        length = _ffi.liveLocationRoster(
          instanceId,
          epoch,
          group,
          buffer,
          capacity,
        );
      }
      if (length < 0 || length > capacity || length % _keyLength != 0) {
        return null;
      }
      final keys = latin1.decode(buffer.asTypedList(length));
      final members = <String>{};
      for (var offset = 0; offset < keys.length; offset += _keyLength) {
        final member = keys.substring(offset, offset + _keyLength);
        if (!_key.hasMatch(member)) return null;
        members.add(member);
      }
      return Set.unmodifiable(members);
    } finally {
      pkgffi.malloc.free(buffer);
      pkgffi.malloc.free(group);
    }
  }

  void drain() {
    if (!available ||
        _draining ||
        (!_revocations.hasListener && !_packets.hasListener)) {
      return;
    }
    final epoch = _sessionEpoch();
    if (epoch <= 0) return;
    _draining = true;
    final buffer = pkgffi.malloc<ffi.Uint8>(_eventCapacity);
    try {
      for (var i = 0; i < _queueCapacity && !_closed; i++) {
        final length = _ffi.liveLocationPoll(
          instanceId,
          epoch,
          buffer,
          _eventCapacity,
        );
        if (length <= 0 || length > _eventCapacity) break;
        _emit(buffer.asTypedList(length));
      }
    } finally {
      pkgffi.malloc.free(buffer);
      _draining = false;
    }
  }

  void _emit(Uint8List bytes) {
    final kind = bytes[0];
    if (kind == 6 && bytes.length == 1) {
      _revocations.add(const LiveLocationRevocation());
      return;
    }
    if (bytes.length < 1 + _keyLength) return;
    final id = latin1.decode(bytes.sublist(1, 1 + _keyLength));
    if (!_key.hasMatch(id)) return;
    switch (kind) {
      case 3:
      case 5:
        if (bytes.length == 1 + _keyLength) {
          _revocations.add(
            LiveLocationRevocation(
              target: LiveLocationTarget(id: id, group: kind == 5),
            ),
          );
        }
        return;
    }

    const payloadOffset = 1 + 2 * _keyLength;
    if (bytes.length < payloadOffset) return;
    final sender = latin1.decode(bytes.sublist(1 + _keyLength, payloadOffset));
    if (!_key.hasMatch(sender)) return;
    if (kind == 4 && bytes.length == payloadOffset) {
      _revocations.add(
        LiveLocationRevocation(
          target: LiveLocationTarget(id: id, group: true),
          peer: sender,
        ),
      );
      return;
    }
    if ((kind == 1 && id != sender) || (kind != 1 && kind != 2)) return;
    final payloadLength = bytes.length - payloadOffset;
    if (payloadLength < 1 ||
        payloadLength > _frameLength - _groupHeader - (kind == 1 ? 1 : 0)) {
      return;
    }
    try {
      _packets.add(
        LiveLocationPacket(
          target: LiveLocationTarget(id: id, group: kind == 2),
          sender: sender,
          wire: utf8.decode(bytes.sublist(payloadOffset)),
        ),
      );
    } on FormatException {
      // Foreign or invalid payloads never enter the application protocol.
    }
  }

  void dispose() {
    if (_closed) return;
    _closed = true;
    // A listener can dispose from a synchronous callback. Finish its current
    // delivery before closing the corresponding broadcast controller.
    scheduleMicrotask(() {
      unawaited(_packets.close());
      unawaited(_revocations.close());
    });
  }
}
