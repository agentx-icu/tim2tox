part of 'live_location_controller.dart';

final class _Publication {
  _Publication({
    required this.target,
    required this.duration,
    required this.startedAt,
    required this.end,
    required this.precise,
    required Set<String> audience,
  }) : peers = {for (final peer in audience) peer: _Recipient()};

  final String id = _randomId();
  final LiveLocationTarget target;
  final Duration duration;
  final DateTime startedAt;
  final Duration end;
  final bool precise;
  final Map<String, _Recipient> peers;
  Duration nextSample = Duration.zero;
  DateTime? lastSentAt;
  int sequence = 0;

  LiveLocationShare get summary => LiveLocationShare(
    target: target,
    duration: duration,
    startedAt: startedAt,
    audience: peers.keys.toSet(),
    precise: precise,
  );
}

final class _RecipientPage {
  _RecipientPage(this.id);

  final String id;
  final _offers = <String, Duration>{};
  int _watchSequence = 0;
  String? _lastOffer;
  int sequence = 0;

  String? offerFor(int watchSequence, Duration now) {
    _offers.removeWhere((_, issued) => issued + _watchLifetime <= now);
    if (watchSequence < _watchSequence) return null;
    if (watchSequence == _watchSequence) {
      return _offers.containsKey(_lastOffer) ? _lastOffer : null;
    }
    _watchSequence = watchSequence;
    final offer = _randomId();
    _lastOffer = offer;
    _offers[offer] = now;
    while (_offers.length > 3) {
      _offers.remove(_offers.keys.first);
    }
    return offer;
  }

  Duration? consumeOffer(String id, Duration now) {
    final issued = _offers.remove(id);
    if (issued == null || issued + _watchLifetime <= now) return null;
    return issued + _leaseLifetime;
  }

  String? leaseId;
  Duration expires = Duration.zero;
}

final class _Recipient {
  _RecipientPage? active;
  _RecipientPage? pending;
  final retired = <String>{};
  bool stopped = false;

  bool hasLease(Duration now) => !stopped && (active?.expires ?? now) > now;

  _RecipientPage? find(String id) {
    if (active?.id == id) return active;
    if (pending?.id == id) return pending;
    return null;
  }

  _RecipientPage offer(String id) {
    return find(id) ?? (pending = _RecipientPage(id));
  }

  void activate(_RecipientPage page) {
    if (identical(page, active)) return;
    final old = active;
    if (old != null) retire(old.id);
    if (stopped) return;
    active = page;
    pending = null;
  }

  void retire(String id) {
    if (active?.id == id) active = null;
    if (pending?.id == id) pending = null;
    retired.add(id);
    if (retired.length >= _retirementLimit) {
      stopped = true;
      active = null;
      pending = null;
    }
  }
}

final class _LocationView {
  _LocationView(this.target, Set<String> peers)
    : peers = {for (final peer in peers) peer: _ViewPeer()};

  final String id = _randomId();
  final LiveLocationTarget target;
  final Map<String, _ViewPeer> peers;
}

final class _ViewPeer {
  final watches = <int, Duration>{};
  final grants = <String, _ReadGrant>{};
  final retired = <String>{};
  _ReadGrant? active;
  int watchSeq = 0;
  Duration nextWatch = Duration.zero;
  bool stopped = false;

  void retire(String id) {
    grants.remove(id);
    if (active?.id == id) active = null;
    retired.add(id);
    if (retired.length >= _retirementLimit) {
      stopped = true;
      watches.clear();
      grants.clear();
      active = null;
    }
  }

  bool expire(Duration now) {
    final hadSample = active?.sample != null;
    watches.removeWhere((_, sent) => sent + _watchLifetime <= now);
    for (final entry in grants.entries.toList()) {
      final grant = entry.value;
      if (grant.deadline <= now) {
        retire(entry.key);
      } else {
        grant.leases.removeWhere((_, end) => end <= now);
      }
    }
    if (active?.sample == null) return hadSample;
    if (active!.displayUntil > now) return false;
    active!.sample = null;
    return true;
  }
}

final class _ReadGrant {
  _ReadGrant(
    this.id,
    this.offerId,
    this.watchSeq,
    this.deadline,
    this.offerUntil,
  );

  final String id;
  String offerId;
  Duration offerUntil;
  String? lastUsedOffer;
  int watchSeq;
  Duration deadline;
  final leases = <String, Duration>{};
  Duration nextRenewal = Duration.zero;
  Duration displayUntil = Duration.zero;
  int leaseSeq = 0;
  int lastSequence = 0;
  LiveLocationSample? sample;
}

final class _PacketBudget {
  int _minute = -1;
  int _total = 0;
  final _perPeer = <(LiveLocationTarget, String), int>{};

  bool allow(LiveLocationTarget target, String peer, Duration now) {
    final minute = now.inMinutes;
    if (_minute != minute) {
      clear();
      _minute = minute;
    }
    final key = (target, peer);
    final count = _perPeer[key] ?? 0;
    if (_total >= 1024 ||
        count >= 30 ||
        (count == 0 && _perPeer.length >= 64)) {
      return false;
    }
    _perPeer[key] = count + 1;
    _total++;
    return true;
  }

  void clear() {
    _perPeer.clear();
    _total = 0;
  }
}
