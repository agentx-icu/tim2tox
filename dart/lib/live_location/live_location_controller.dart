import 'dart:async';
import 'dart:math';

import 'live_location_models.dart';
import 'live_location_wire.dart';

part 'live_location_state.dart';

const _watchInterval = Duration(seconds: 10);
const _watchLifetime = Duration(seconds: 30);
const _renewalInterval = Duration(seconds: 20);
const _leaseLifetime = Duration(seconds: 75);
const _sampleInterval = Duration(seconds: 25);
const _fixLifetime = Duration(seconds: 30);
const _recipientLimit = 32;
const _retirementLimit = 32;
final _random = Random.secure();

Duration Function() _monotonicClock() {
  final clock = Stopwatch()..start();
  return () => clock.elapsed;
}

String _randomId() => List.generate(
  16,
  (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
).join();

Duration _earlier(Duration a, Duration b) => a <= b ? a : b;

/// One foreground publication and one foreground view. Ownership and OS
/// visibility are supplied by the host app. No history or queue is involved.
final class LiveLocationController {
  LiveLocationController({
    required LiveLocationTransport transport,
    required Future<LiveLocationFix?> Function() locate,
    required bool Function(LiveLocationTarget, String) isAllowed,
    Future<bool> Function()? canLocate,
    DateTime Function()? now,
    Duration Function()? elapsed,
    bool autoTick = true,
  }) : _transport = transport,
       _locate = locate,
       _isAllowed = isAllowed,
       _canLocate = canLocate,
       _now = now ?? DateTime.now,
       _elapsed = elapsed ?? _monotonicClock(),
       _autoTick = autoTick {
    _subscription = _transport.packets.listen(_receive);
  }

  final LiveLocationTransport _transport;
  final Future<LiveLocationFix?> Function() _locate;
  final bool Function(LiveLocationTarget, String) _isAllowed;
  final Future<bool> Function()? _canLocate;
  final DateTime Function() _now;
  final Duration Function() _elapsed;
  final bool _autoTick;
  final _changes = StreamController<void>.broadcast();
  final _budget = _PacketBudget();
  late final StreamSubscription<LiveLocationPacket> _subscription;
  Timer? _timer;
  _Publication? _publication;
  _LocationView? _view;
  bool _locating = false;
  bool _disposed = false;

  Stream<void> get changes => _changes.stream;
  LiveLocationShare? get sharing => _publication?.summary;
  DateTime? get lastSentAt => _publication?.lastSentAt;
  Duration? get remaining {
    final end = _publication?.end;
    if (end == null) return null;
    final left = end - _elapsed();
    return left < Duration.zero ? Duration.zero : left;
  }

  bool get hasViewers {
    final now = _elapsed();
    return _publication?.peers.values.any((p) => p.hasLease(now)) ?? false;
  }

  Map<String, LiveLocationSample> get locations {
    final view = _view;
    if (view == null) return const {};
    final now = _elapsed();
    return Map.unmodifiable({
      for (final row in view.peers.entries)
        if (_isAllowed(view.target, row.key) &&
            row.value.active?.sample != null &&
            row.value.active!.displayUntil > now)
          row.key: row.value.active!.sample!,
    });
  }

  bool startShare(
    LiveLocationTarget target, {
    required Set<String> audience,
    required Duration duration,
    required bool precise,
  }) {
    if (_disposed ||
        !_transport.available ||
        _publication != null ||
        !liveLocationKey(target.id) ||
        duration < const Duration(minutes: 5) ||
        duration > const Duration(minutes: 30)) {
      return false;
    }
    final peers = _selectedPeers(target, audience);
    if (peers.isEmpty || peers.length != audience.length) return false;
    _publication = _Publication(
      target: target,
      duration: duration,
      startedAt: _now(),
      end: _elapsed() + duration,
      precise: precise,
      audience: peers,
    );
    _refreshTimer();
    _notify();
    return true;
  }

  void openView(LiveLocationTarget target, {required Set<String> peers}) {
    closeView();
    if (_disposed || !_transport.available || !liveLocationKey(target.id)) {
      return;
    }
    _view = _LocationView(target, _selectedPeers(target, peers));
    _advanceView(_elapsed());
    _refreshTimer();
    _notify();
  }

  Set<String> _selectedPeers(LiveLocationTarget target, Set<String> peers) {
    if (peers.length > _recipientLimit) return {};
    return {
      for (final peer in peers.map((key) => key.toLowerCase()))
        if (liveLocationKey(peer) &&
            (target.group || peer == target.id.toLowerCase()) &&
            _isAllowed(target, peer))
          peer,
    };
  }

  void revokePeer(LiveLocationTarget target, String peer) {
    final key = peer.toLowerCase();
    final publication = _publication;
    if (publication?.target == target) {
      publication!.peers.remove(key);
      if (publication.peers.isEmpty) stopShare();
    }
    final view = _view;
    if (view?.target == target) view!.peers.remove(key);
    _notify();
  }

  void revokeTarget(LiveLocationTarget target) {
    if (_publication?.target == target) stopShare();
    if (_view?.target == target) closeView();
  }

  void stopShare() {
    final publication = _publication;
    if (publication == null) return;
    _publication = null;
    for (final entry in publication.peers.entries) {
      if (entry.value.active != null || entry.value.pending != null) {
        _send(publication.target, entry.key, LiveLocationType.stop, {
          'shareId': publication.id,
        });
      }
    }
    _refreshTimer();
    _notify();
  }

  void closeView() {
    final view = _view;
    if (view == null) return;
    _view = null;
    for (final entry in view.peers.entries) {
      for (final id in entry.value.grants.keys) {
        _send(view.target, entry.key, LiveLocationType.unwatch, {
          'viewerId': view.id,
          'shareId': id,
        });
      }
    }
    _refreshTimer();
    _notify();
  }

  void dispose() {
    if (_disposed) return;
    stopShare();
    closeView();
    _disposed = true;
    unawaited(_subscription.cancel());
    unawaited(_changes.close());
  }

  void _refreshTimer() {
    if (_publication == null && _view == null) {
      _timer?.cancel();
      _timer = null;
      _budget.clear();
    } else if (_autoTick) {
      _timer ??= Timer.periodic(const Duration(seconds: 1), (_) {
        unawaited(tick());
      });
    }
  }

  void _notify() {
    if (!_disposed) _changes.add(null);
  }

  bool _send(
    LiveLocationTarget target,
    String peer,
    LiveLocationType type,
    Map<String, Object> fields,
  ) {
    return _transport.available &&
        _isAllowed(target, peer) &&
        _transport.send(target, peer, LiveLocationFrame(type, fields).encode());
  }

  Future<void> tick() async {
    if (_disposed) return;
    if (!_transport.available) {
      stopShare();
      closeView();
      return;
    }
    final now = _elapsed();
    _advanceView(now);
    final publication = _publication;
    if (publication != null && now >= publication.end) {
      stopShare();
      return;
    }
    if (publication != null) await _sample(publication, now);
  }

  void _advanceView(Duration now) {
    final view = _view;
    if (view == null) return;
    for (final entry in view.peers.entries.toList()) {
      if (!identical(view, _view)) return;
      final peerKey = entry.key;
      if (!_isAllowed(view.target, peerKey)) {
        revokePeer(view.target, peerKey);
        continue;
      }
      final peer = entry.value;
      final markChanged = peer.expire(now);
      if (markChanged) _notify();
      if (peer.stopped) continue;
      if (peer.nextWatch <= now) {
        peer.nextWatch = now + _watchInterval;
        final seq = ++peer.watchSeq;
        peer.watches[seq] = now;
        _send(view.target, peerKey, LiveLocationType.watch, {
          'viewerId': view.id,
          'watchSeq': seq,
        });
      }
      for (final grant in peer.grants.values.toList()) {
        if (grant.nextRenewal <= now) {
          _renew(view, peerKey, grant, now);
        }
      }
    }
  }

  bool _live(_Publication publication) =>
      identical(_publication, publication) &&
      _transport.available &&
      _elapsed() < publication.end;

  Future<void> _sample(_Publication publication, Duration now) async {
    if (_locating ||
        now < publication.nextSample ||
        !publication.peers.entries.any(
          (entry) =>
              entry.value.hasLease(now) &&
              _isAllowed(publication.target, entry.key),
        )) {
      return;
    }
    publication.nextSample = now + _sampleInterval;
    _locating = true;
    try {
      if (!await _authorized(publication)) return;
      if (!publication.peers.entries.any(
        (entry) =>
            entry.value.hasLease(_elapsed()) &&
            _isAllowed(publication.target, entry.key),
      )) {
        return;
      }
      final fix = await _locate();
      if (fix == null || !await _authorized(publication)) return;
      final currentTime = _now();
      if (!_validFix(fix, currentTime)) return;
      final mode =
          publication.precise &&
          !fix.approximate &&
          (fix.accuracyMeters ?? 0) < 1000;
      final fields = _encodeFix(fix, precise: mode);
      final sequence = ++publication.sequence;
      for (final entry in publication.peers.entries.toList()) {
        if (!_live(publication)) break;
        final peer = entry.key;
        final recipient = entry.value;
        final view = recipient.active;
        if (!identical(publication.peers[peer], recipient) ||
            view == null ||
            view.expires <= _elapsed()) {
          continue;
        }
        if (_send(publication.target, peer, LiveLocationType.fix, {
          'shareId': publication.id,
          'leaseId': view.leaseId!,
          'seq': sequence,
          ...fields,
        })) {
          publication.lastSentAt = currentTime;
        }
      }
    } on Exception {
      // Providers may fail transiently. The next sampling interval can retry.
    } finally {
      _locating = false;
      _notify();
    }
  }

  Future<bool> _authorized(_Publication publication) async {
    if (!_live(publication)) return false;
    final check = _canLocate;
    if (check != null && !await check()) {
      if (identical(_publication, publication)) stopShare();
      return false;
    }
    return _live(publication);
  }

  static bool _validFix(LiveLocationFix fix, DateTime now) =>
      fix.latitude.isFinite &&
      fix.longitude.isFinite &&
      fix.latitude.abs() <= 90 &&
      fix.longitude.abs() <= 180 &&
      !fix.at.isAfter(now) &&
      now.difference(fix.at) <= _fixLifetime;

  static Map<String, Object> _encodeFix(
    LiveLocationFix fix, {
    required bool precise,
  }) {
    int scale(double value) =>
        precise ? (value * 10000000).round() : (value * 100).round() * 100000;
    final accuracy = fix.accuracyMeters;
    return {
      'latE7': scale(fix.latitude),
      'lonE7': scale(fix.longitude),
      'precision': precise ? 'precise' : 'approximate',
      if (accuracy != null &&
          accuracy.isFinite &&
          accuracy >= 0 &&
          accuracy <= 20000000)
        'accuracyM': precise
            ? accuracy.ceil()
            : max(1000, (accuracy / 1000).ceil() * 1000),
    };
  }

  void _receive(LiveLocationPacket packet) {
    if (_disposed || packet.wire.length > liveLocationBodyLimit) return;
    final target = packet.target;
    final peer = packet.sender.toLowerCase();
    final publication = _publication;
    final view = _view;
    final recipient = publication?.target == target
        ? publication!.peers[peer]
        : null;
    final viewer = view?.target == target ? view!.peers[peer] : null;
    if ((recipient == null && viewer == null) || !_isAllowed(target, peer)) {
      return;
    }
    final now = _elapsed();
    if (!_budget.allow(target, peer, now)) return;
    final frame = LiveLocationFrame.tryDecode(packet.wire);
    if (frame == null) return;
    switch (frame.type) {
      case LiveLocationType.watch:
      case LiveLocationType.lease:
      case LiveLocationType.unwatch:
        if (recipient != null && publication!.end > now) {
          _onPublicationFrame(publication, peer, recipient, frame, now);
        }
      case LiveLocationType.offer:
      case LiveLocationType.fix:
      case LiveLocationType.stop:
        if (viewer != null && !viewer.stopped) {
          _onViewFrame(view!, peer, viewer, frame, now);
        }
    }
  }

  void _onPublicationFrame(
    _Publication publication,
    String peer,
    _Recipient recipient,
    LiveLocationFrame frame,
    Duration now,
  ) {
    final viewerId = frame.text('viewerId');
    if (recipient.stopped || recipient.retired.contains(viewerId)) return;
    switch (frame.type) {
      case LiveLocationType.watch:
        final remain = (publication.end - now).inSeconds;
        if (remain < 1) return;
        final page = recipient.offer(viewerId);
        final watch = frame.integer('watchSeq');
        final offerId = page.offerFor(watch, now);
        if (offerId == null) return;
        _send(publication.target, peer, LiveLocationType.offer, {
          'viewerId': viewerId,
          'watchSeq': watch,
          'shareId': publication.id,
          'offerId': offerId,
          'remainingSec': remain,
        });
      case LiveLocationType.lease:
        if (frame.text('shareId') != publication.id) return;
        final page = recipient.find(viewerId);
        final seq = frame.integer('leaseSeq');
        if (page == null || seq <= page.sequence) return;
        final expires = page.consumeOffer(frame.text('offerId'), now);
        if (expires == null) return;
        recipient.activate(page);
        page
          ..sequence = seq
          ..leaseId = frame.text('leaseId')
          ..expires = _earlier(publication.end, expires);
        _notify();
        if (_autoTick) unawaited(_sample(publication, now));
      case LiveLocationType.unwatch:
        if (frame.text('shareId') != publication.id) return;
        recipient.retire(viewerId);
        _notify();
      default:
        return;
    }
  }

  void _onViewFrame(
    _LocationView view,
    String key,
    _ViewPeer peer,
    LiveLocationFrame frame,
    Duration now,
  ) {
    final id = frame.text('shareId');
    if (peer.retired.contains(id)) return;
    switch (frame.type) {
      case LiveLocationType.stop:
        peer.retire(id);
        _notify();
      case LiveLocationType.offer:
        _offer(view, key, peer, frame, id, now);
      case LiveLocationType.fix:
        _acceptFix(peer, frame, id, now);
      default:
        return;
    }
  }

  void _offer(
    _LocationView view,
    String key,
    _ViewPeer peer,
    LiveLocationFrame frame,
    String id,
    Duration now,
  ) {
    if (frame.text('viewerId') != view.id) return;
    final sequence = frame.integer('watchSeq');
    final sent = peer.watches.remove(sequence);
    if (sent == null || sent + _watchLifetime <= now) return;
    final deadline = sent + Duration(seconds: frame.integer('remainingSec'));
    if (deadline <= now) return;
    final offerId = frame.text('offerId');
    final existing = peer.grants[id];
    if (existing != null) {
      if (sequence <= existing.watchSeq) return;
      existing
        ..deadline = _earlier(existing.deadline, deadline)
        ..displayUntil = _earlier(existing.displayUntil, deadline)
        ..watchSeq = sequence
        ..offerId = offerId
        ..offerUntil = sent + _watchLifetime;
      if (existing.nextRenewal <= now) _renew(view, key, existing, now);
      _notify();
      return;
    }
    if (sequence <= (peer.active?.watchSeq ?? 0)) return;
    final pending = peer.grants.values
        .where((g) => g != peer.active)
        .firstOrNull;
    if (pending != null) {
      if (sequence <= pending.watchSeq) return;
      peer.retire(pending.id);
    }
    if (peer.stopped) return;
    final grant = _ReadGrant(
      id,
      offerId,
      sequence,
      deadline,
      sent + _watchLifetime,
    );
    peer.grants[id] = grant;
    _renew(view, key, grant, now);
  }

  void _renew(_LocationView view, String peer, _ReadGrant grant, Duration now) {
    if (!identical(view, _view) ||
        now >= grant.deadline ||
        now >= grant.offerUntil ||
        grant.lastUsedOffer == grant.offerId) {
      return;
    }
    grant.nextRenewal = now + _renewalInterval;
    grant.lastUsedOffer = grant.offerId;
    final lease = _randomId();
    grant.leases[lease] = _earlier(grant.deadline, now + _leaseLifetime);
    while (grant.leases.length > 3) {
      grant.leases.remove(grant.leases.keys.first);
    }
    _send(view.target, peer, LiveLocationType.lease, {
      'viewerId': view.id,
      'shareId': grant.id,
      'offerId': grant.offerId,
      'leaseSeq': ++grant.leaseSeq,
      'leaseId': lease,
    });
  }

  void _acceptFix(
    _ViewPeer peer,
    LiveLocationFrame frame,
    String id,
    Duration now,
  ) {
    final grant = peer.grants[id];
    if (grant == null || grant.deadline <= now) return;
    final leaseEnd = grant.leases[frame.text('leaseId')];
    final sequence = frame.integer('seq');
    if (leaseEnd == null || leaseEnd <= now || sequence <= grant.lastSequence) {
      return;
    }
    final old = peer.active;
    if (old != null && old != grant) {
      if (grant.watchSeq <= old.watchSeq) return;
      peer.retire(old.id);
      if (peer.stopped) return;
    }
    final received = _now();
    final precise = frame.text('precision') == 'precise';
    peer.active = grant;
    grant
      ..lastSequence = sequence
      ..displayUntil = _earlier(grant.deadline, leaseEnd)
      ..sample = LiveLocationSample(
        fix: LiveLocationFix(
          latitude: frame.integer('latE7') / 10000000,
          longitude: frame.integer('lonE7') / 10000000,
          accuracyMeters: (frame.fields['accuracyM'] as int?)?.toDouble(),
          at: received,
          approximate: !precise,
        ),
        precise: precise,
        receivedAt: received,
      );
    _notify();
  }
}
