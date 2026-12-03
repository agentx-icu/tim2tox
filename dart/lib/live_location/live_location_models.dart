final class LiveLocationTarget {
  const LiveLocationTarget({required this.id, required this.group});

  /// An NGC chat ID for a group, or a long-term public key for a friend.
  final String id;
  final bool group;

  @override
  bool operator ==(Object other) =>
      other is LiveLocationTarget &&
      other.group == group &&
      other.id.toLowerCase() == id.toLowerCase();

  @override
  int get hashCode => Object.hash(id.toLowerCase(), group);
}

final class LiveLocationPacket {
  const LiveLocationPacket({
    required this.target,
    required this.sender,
    required this.wire,
  });

  final LiveLocationTarget target;

  /// Authenticated by the transport, never read from the message payload.
  final String sender;
  final String wire;
}

final class LiveLocationRevocation {
  const LiveLocationRevocation({this.target, this.peer});

  /// A null target revokes the entire native instance.
  final LiveLocationTarget? target;

  /// A null peer revokes the whole target.
  final String? peer;
}

abstract interface class LiveLocationTransport {
  bool get available;
  Stream<LiveLocationPacket> get packets;
  bool send(LiveLocationTarget target, String peer, String wire);
}

final class LiveLocationFix {
  const LiveLocationFix({
    required this.latitude,
    required this.longitude,
    required this.at,
    this.accuracyMeters,
    this.approximate = false,
  });

  final double latitude;
  final double longitude;
  final DateTime at;
  final double? accuracyMeters;
  final bool approximate;
}

final class LiveLocationSample {
  const LiveLocationSample({
    required this.fix,
    required this.precise,
    required this.receivedAt,
  });

  final LiveLocationFix fix;
  final bool precise;
  final DateTime receivedAt;
}

final class LiveLocationShare {
  LiveLocationShare({
    required this.target,
    required this.duration,
    required this.startedAt,
    required Set<String> audience,
    required this.precise,
  }) : audience = Set.unmodifiable(audience);

  final LiveLocationTarget target;
  final Duration duration;
  final DateTime startedAt;
  final Set<String> audience;
  final bool precise;
}
