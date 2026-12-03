import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tim2tox_dart/live_location/live_location.dart';
import 'package:tim2tox_dart/live_location/live_location_wire.dart';

final alice = 'a' * 64;
final bob = 'b' * 64;
final charlie = 'c' * 64;
final group = LiveLocationTarget(id: 'd' * 64, group: true);

final class _Network {
  final peers = <String, _Transport>{};
  final sends = <(String, String, LiveLocationPacket)>[];
  bool Function(String, String, LiveLocationFrame) allow = (_, __, ___) => true;
  Duration elapsed = Duration.zero;
  DateTime get now => DateTime.utc(2026, 12, 3).add(elapsed);

  _Transport connect(String id) => peers[id] = _Transport(this, id);

  void inject(String to, LiveLocationPacket packet) {
    scheduleMicrotask(() {
      final events = peers[to]?.events;
      if (events != null && !events.isClosed) events.add(packet);
    });
  }

  Iterable<(String, String, LiveLocationPacket)> get fixes => sends.where(
    (entry) =>
        LiveLocationFrame.tryDecode(entry.$3.wire)?.type ==
        LiveLocationType.fix,
  );

  Future<void> pump() => Future<void>.delayed(Duration.zero);
}

final class _Transport implements LiveLocationTransport {
  _Transport(this.network, this.id);
  final _Network network;
  final String id;
  final events = StreamController<LiveLocationPacket>.broadcast(sync: true);
  @override
  bool available = true;
  @override
  Stream<LiveLocationPacket> get packets => events.stream;
  @override
  bool send(LiveLocationTarget target, String peer, String wire) {
    final opposite = target.group
        ? target
        : LiveLocationTarget(id: id, group: false);
    final packet = LiveLocationPacket(target: opposite, sender: id, wire: wire);
    network.sends.add((id, peer, packet));
    final frame = LiveLocationFrame.tryDecode(wire)!;
    if (network.allow(id, peer, frame)) network.inject(peer, packet);
    return true;
  }
}

final class _Endpoint {
  _Endpoint(this.network, String id) : transport = network.connect(id) {
    controller = LiveLocationController(
      transport: transport,
      locate: () async {
        reads++;
        return nextFix == null ? fix() : await nextFix!.future;
      },
      isAllowed: (_, key) => !blocked.contains(key),
      canLocate: () async => authorized,
      now: () => network.now,
      elapsed: () => network.elapsed,
      autoTick: false,
    );
    addTearDown(() async {
      controller.dispose();
      await network.pump();
      await transport.events.close();
    });
  }

  final _Network network;
  final _Transport transport;
  late final LiveLocationController controller;
  final blocked = <String>{};
  int reads = 0;
  bool authorized = true;
  Completer<LiveLocationFix?>? nextFix;

  LiveLocationFix fix() => LiveLocationFix(
    latitude: 37.1234567,
    longitude: -122.4576543,
    at: network.now,
    accuracyMeters: 12,
  );

  void share(
    LiveLocationTarget target,
    Set<String> audience, {
    bool precise = false,
  }) {
    expect(
      controller.startShare(
        target,
        audience: audience,
        duration: const Duration(minutes: 15),
        precise: precise,
      ),
      isTrue,
    );
  }
}

void main() {
  test(
    'group viewing discloses a coarse sample only to the frozen roster',
    () async {
      final network = _Network();
      final a = _Endpoint(network, alice);
      final b = _Endpoint(network, bob);
      final c = _Endpoint(network, charlie);
      a.share(group, {bob});
      b.controller.openView(group, peers: {alice});
      c.controller.openView(group, peers: {alice});
      await network.pump();
      await a.controller.tick();
      await network.pump();

      expect(a.reads, 1);
      expect(b.reads + c.reads, 0);
      expect(b.controller.locations[alice]?.fix.latitude, 37.12);
      expect(b.controller.locations[alice]?.fix.longitude, -122.46);
      expect(b.controller.locations[alice]?.precise, isFalse);
      expect(c.controller.locations, isEmpty);
      expect(network.fixes.map((entry) => entry.$2), [bob]);

      a.controller.revokePeer(group, bob);
      b.controller.openView(group, peers: {alice});
      network.elapsed += const Duration(seconds: 25);
      await network.pump();
      await a.controller.tick();
      expect(a.reads, 1);
      expect(a.controller.sharing, isNull);
    },
  );

  test(
    'direct viewing exchanges distinct local conversation identifiers',
    () async {
      final network = _Network();
      final a = _Endpoint(network, alice);
      final b = _Endpoint(network, bob);
      a.share(LiveLocationTarget(id: bob, group: false), {bob}, precise: true);
      b.controller.openView(
        LiveLocationTarget(id: alice, group: false),
        peers: {alice},
      );
      await network.pump();
      await a.controller.tick();
      await network.pump();

      expect(
        b.controller.locations[alice]!.fix.latitude,
        closeTo(37.1234567, 1e-7),
      );
      expect(b.controller.locations[alice]!.precise, isTrue);
      expect(b.reads, 0);
      a.controller.stopShare();
      await network.pump();
      expect(b.controller.locations, isEmpty);
    },
  );

  test(
    'lost stop and replay cannot keep the marker past its original lease',
    () async {
      final network = _Network();
      final a = _Endpoint(network, alice);
      final b = _Endpoint(network, bob);
      a.share(group, {bob});
      b.controller.openView(group, peers: {alice});
      await network.pump();
      await a.controller.tick();
      await network.pump();
      final frame = network.fixes.single.$3;
      expect(b.controller.locations, isNotEmpty);

      network.allow = (_, __, frame) => frame.type != LiveLocationType.stop;
      a.controller.stopShare();
      network.elapsed += const Duration(seconds: 70);
      network.inject(bob, frame);
      await network.pump();
      expect(b.controller.locations, isNotEmpty);
      network.elapsed += const Duration(seconds: 5);
      await b.controller.tick();
      network.inject(bob, frame);
      await network.pump();
      expect(b.controller.locations, isEmpty);
    },
  );

  test(
    'a lease arriving after the receiving page closes does not restart it',
    () async {
      final network = _Network();
      final a = _Endpoint(network, alice);
      final b = _Endpoint(network, bob);
      network.allow = (_, __, frame) => frame.type != LiveLocationType.lease;
      a.share(group, {bob});
      b.controller.openView(group, peers: {alice});
      await network.pump();
      final late = network.sends.singleWhere(
        (entry) =>
            LiveLocationFrame.tryDecode(entry.$3.wire)!.type ==
            LiveLocationType.lease,
      );
      b.controller.closeView();
      await network.pump();
      network.inject(alice, late.$3);
      await network.pump();
      await a.controller.tick();
      expect(a.reads, 0);
      expect(network.fixes, isEmpty);
    },
  );

  test(
    'lost unwatch and a delayed renewal cannot restart expired sampling',
    () async {
      final network = _Network();
      final a = _Endpoint(network, alice);
      final b = _Endpoint(network, bob);
      a.share(group, {bob});
      b.controller.openView(group, peers: {alice});
      await network.pump();
      await a.controller.tick();
      await network.pump();
      expect(a.reads, 1);

      network.elapsed += const Duration(seconds: 20);
      network.allow = (_, __, frame) =>
          frame.type != LiveLocationType.lease &&
          frame.type != LiveLocationType.unwatch;
      await b.controller.tick();
      await network.pump();
      final renewal = network.sends.lastWhere(
        (entry) =>
            LiveLocationFrame.tryDecode(entry.$3.wire)!.type ==
            LiveLocationType.lease,
      );
      expect(
        LiveLocationFrame.tryDecode(renewal.$3.wire)!.integer('leaseSeq'),
        2,
      );
      b.controller.closeView();
      network.elapsed += const Duration(seconds: 60);
      network.inject(alice, renewal.$3);
      await network.pump();
      await a.controller.tick();
      expect(a.reads, 1);
      expect(network.fixes, hasLength(1));
    },
  );

  test('fresh watch-backed renewal keeps a foreground view updating', () async {
    final network = _Network();
    final a = _Endpoint(network, alice);
    final b = _Endpoint(network, bob);
    a.share(group, {bob});
    b.controller.openView(group, peers: {alice});
    await network.pump();
    await a.controller.tick();
    await network.pump();

    for (var i = 0; i < 5; i++) {
      network.elapsed += const Duration(seconds: 20);
      await b.controller.tick();
      await network.pump();
      await a.controller.tick();
      await network.pump();
    }
    expect(a.reads, greaterThan(2));
    final updated = b.controller.locations[alice]!.receivedAt;
    expect(
      network.now.difference(updated),
      lessThan(const Duration(seconds: 25)),
    );
  });

  test('stopping during an OS read discards the pending result', () async {
    final network = _Network();
    final a = _Endpoint(network, alice);
    final b = _Endpoint(network, bob);
    a.nextFix = Completer<LiveLocationFix?>();
    a.share(group, {bob});
    b.controller.openView(group, peers: {alice});
    await network.pump();
    final pending = a.controller.tick();
    await network.pump();
    expect(a.reads, 1);
    a.controller.stopShare();
    a.nextFix!.complete(a.fix());
    await pending;
    expect(network.fixes, isEmpty);
  });

  test(
    'permission loss during the read stops publication and emits no fix',
    () async {
      final network = _Network();
      final a = _Endpoint(network, alice);
      final b = _Endpoint(network, bob);
      a.nextFix = Completer<LiveLocationFix?>();
      a.share(group, {bob});
      b.controller.openView(group, peers: {alice});
      await network.pump();
      final pending = a.controller.tick();
      await network.pump();
      a.authorized = false;
      a.nextFix!.complete(a.fix());
      await pending;
      expect(a.controller.sharing, isNull);
      expect(network.fixes, isEmpty);
    },
  );

  test('decoder rejects duplicates and invalid coordinates', () {
    final valid = LiveLocationFrame(LiveLocationType.fix, {
      'shareId': 'a' * 32,
      'leaseId': 'b' * 32,
      'seq': 1,
      'latE7': 0,
      'lonE7': -1800000000,
      'precision': 'precise',
    }).encode();
    expect(LiveLocationFrame.tryDecode(valid), isNotNull);
    final mislabeled = valid
        .replaceAll('"precision":"precise"', '"precision":"approximate"')
        .replaceAll('"latE7":0', '"latE7":17');
    expect(LiveLocationFrame.tryDecode(mislabeled), isNull);
    expect(
      LiveLocationFrame.tryDecode(
        valid.replaceAll('"seq":1', '"seq":1,"seq":2'),
      ),
      isNull,
    );
    expect(
      LiveLocationFrame.tryDecode(
        valid.replaceAll('"latE7":0', '"latE7":900000001'),
      ),
      isNull,
    );
    expect(
      LiveLocationFrame.tryDecode(valid.replaceAll('"v":1', '"v":2')),
      isNull,
    );
  });
}
