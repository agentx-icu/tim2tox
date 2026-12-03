import 'dart:collection';
import 'dart:convert';
import 'dart:ffi' as ffi;

import 'package:ffi/ffi.dart' as pkgffi;
import 'package:flutter_test/flutter_test.dart';
import 'package:tim2tox_dart/ffi/tim2tox_ffi.dart';
import 'package:tim2tox_dart/live_location/live_location.dart';
import 'package:tim2tox_dart/service/ffi_live_location_transport.dart';

void main() {
  final target = LiveLocationTarget(id: 'a' * 64, group: true);
  final sender = 'b' * 64;

  test('an older library exposes an inactive optional transport', () {
    final transport = FfiLiveLocationTransport(
      Tim2ToxFfi.forTesting(),
      instanceId: 0,
      sessionEpoch: () => 3,
    );
    addTearDown(transport.dispose);
    expect(transport.available, isFalse);
    expect(transport.send(target, sender, '{}'), isFalse);
    expect(transport.groupRoster(target.id), isNull);
  });

  test(
    'revocation is synchronous and native identity is kept outside JSON',
    () {
      final native = _FakeFfi()
        ..events.addAll([
          [4, ...target.id.codeUnits, ...sender.codeUnits],
          [
            2,
            ...target.id.codeUnits,
            ...sender.codeUnits,
            ...utf8.encode('{"sender":"untrusted"}'),
          ],
          [2, ...target.id.codeUnits, ...sender.codeUnits, 0xff],
        ]);
      final transport = FfiLiveLocationTransport(
        native,
        instanceId: 17,
        sessionEpoch: () => 9,
      );
      addTearDown(transport.dispose);
      final events = <String>[];
      final controls = transport.revocations.listen((event) {
        expect(event.target, target);
        expect(event.peer, sender);
        events.add('revoked');
      });
      final packets = transport.packets.listen((packet) {
        expect(packet.target, target);
        expect(packet.sender, sender);
        expect(packet.wire, '{"sender":"untrusted"}');
        events.add('packet');
      });
      addTearDown(controls.cancel);
      addTearDown(packets.cancel);
      transport.drain();
      expect(events, ['revoked', 'packet']);
      expect(native.polled.toSet(), {(17, 9)});
    },
  );

  test('native session replacement deactivates the old adapter', () {
    final native = _FakeFfi()..nativeEpoch = 11;
    final transport = FfiLiveLocationTransport(
      native,
      instanceId: 0,
      sessionEpoch: () => 11,
    );
    addTearDown(transport.dispose);
    expect(transport.available, isTrue);
    native.nativeEpoch = 0;
    expect(transport.available, isFalse);
    expect(transport.send(target, sender, '{}'), isFalse);
    native.nativeEpoch = 12;
    expect(transport.available, isFalse);
    expect(native.sent, isEmpty);
  });

  test('send size and session epoch are checked before native submission', () {
    final native = _FakeFfi()..nativeEpoch = 11;
    var epoch = 11;
    final transport = FfiLiveLocationTransport(
      native,
      instanceId: 0,
      sessionEpoch: () => epoch,
    );
    addTearDown(transport.dispose);
    expect(transport.send(target, sender, '{}'), isTrue);
    expect(transport.send(target, sender, 'é' * 254), isFalse);
    epoch = 0;
    expect(transport.send(target, sender, '{}'), isFalse);
    expect(native.sent, [(0, 11, target.id, sender, '{}')]);
  });
}

final class _FakeFfi extends Tim2ToxFfi {
  _FakeFfi() : super.forTesting();

  final events = Queue<List<int>>();
  int nativeEpoch = 9;

  @override
  int Function(int) get getSessionEpoch =>
      (_) => nativeEpoch;

  final polled = <(int, int)>[];
  final sent = <(int, int, String, String, String)>[];

  @override
  bool get hasLiveLocationTransport => true;

  @override
  int Function(int, int, ffi.Pointer<ffi.Uint8>, int) get liveLocationPoll =>
      (instance, epoch, buffer, capacity) {
        polled.add((instance, epoch));
        if (events.isEmpty) return 0;
        final event = events.removeFirst();
        buffer.asTypedList(event.length).setAll(0, event);
        return event.length;
      };

  @override
  int Function(
    int,
    int,
    int,
    ffi.Pointer<pkgffi.Utf8>,
    ffi.Pointer<pkgffi.Utf8>,
    ffi.Pointer<ffi.Uint8>,
    int,
  )
  get liveLocationSend => (instance, epoch, group, target, peer, data, length) {
    sent.add((
      instance,
      epoch,
      target.toDartString(),
      peer.toDartString(),
      utf8.decode(data.asTypedList(length)),
    ));
    return 1;
  };
}
