import 'dart:convert';

const liveLocationBodyLimit = 505;
const _sequenceLimit = 0x7fffffff;
final _nonce = RegExp(r'^[a-f0-9]{32}$');
final _key = RegExp(r'^[a-f0-9]{64}$');
final _start = RegExp(r'^\s*\{');
final _field = RegExp(
  r'\s*"([a-zA-Z][a-zA-Z0-9]*)"\s*:\s*("[a-z0-9]+"|-?(?:0|[1-9][0-9]*))\s*([,}])',
);

bool liveLocationKey(String value) =>
    value.length == 64 && _key.hasMatch(value.toLowerCase());

enum LiveLocationType { watch, offer, lease, fix, stop, unwatch }

final class LiveLocationFrame {
  const LiveLocationFrame(this.type, this.fields);

  final LiveLocationType type;
  final Map<String, Object> fields;

  String text(String field) => fields[field]! as String;
  int integer(String field) => fields[field]! as int;

  String encode() => jsonEncode({'v': 1, 'type': type.name, ...fields});

  static LiveLocationFrame? tryDecode(String wire) {
    if (wire.isEmpty ||
        wire.length > liveLocationBodyLimit ||
        utf8.encode(wire).length > liveLocationBodyLimit) {
      return null;
    }
    final start = _start.firstMatch(wire);
    if (start == null) return null;
    final values = <String, Object>{};
    var cursor = start.end;
    while (true) {
      final match = _field.matchAsPrefix(wire, cursor);
      if (match == null || values.containsKey(match[1])) return null;
      final property = match[1]!;
      final lexeme = match[2]!;
      final Object? value = lexeme.startsWith('"')
          ? lexeme.substring(1, lexeme.length - 1)
          : int.tryParse(lexeme);
      if (value == null) return null;
      values[property] = value;
      cursor = match.end;
      if (match[3] == '}') break;
    }
    if (wire.substring(cursor).trim().isNotEmpty || values.remove('v') != 1) {
      return null;
    }
    final kind = values.remove('type');
    final type = LiveLocationType.values
        .where((t) => t.name == kind)
        .firstOrNull;
    if (type == null || !_valid(type, values)) return null;
    return LiveLocationFrame(type, values);
  }

  static bool _valid(LiveLocationType type, Map<String, Object> fields) {
    bool nonce(String key) {
      final value = fields[key];
      return value is String && value.length == 32 && _nonce.hasMatch(value);
    }

    bool range(String key, int low, int high) {
      final value = fields[key];
      return value is int && value >= low && value <= high;
    }

    bool seq(String key) => range(key, 1, _sequenceLimit);

    return switch (type) {
      LiveLocationType.watch =>
        fields.length == 2 && nonce('viewerId') && seq('watchSeq'),
      LiveLocationType.offer =>
        fields.length == 5 &&
            nonce('viewerId') &&
            seq('watchSeq') &&
            nonce('shareId') &&
            nonce('offerId') &&
            range('remainingSec', 1, 1800),
      LiveLocationType.lease =>
        fields.length == 5 &&
            nonce('viewerId') &&
            nonce('shareId') &&
            nonce('offerId') &&
            seq('leaseSeq') &&
            nonce('leaseId'),
      LiveLocationType.fix =>
        fields.length == (fields.containsKey('accuracyM') ? 7 : 6) &&
            nonce('shareId') &&
            nonce('leaseId') &&
            seq('seq') &&
            range('latE7', -900000000, 900000000) &&
            range('lonE7', -1800000000, 1800000000) &&
            (fields['precision'] == 'precise' ||
                (fields['precision'] == 'approximate' &&
                    (fields['latE7']! as int) % 100000 == 0 &&
                    (fields['lonE7']! as int) % 100000 == 0)) &&
            (!fields.containsKey('accuracyM') ||
                range('accuracyM', 0, 20000000)),
      LiveLocationType.stop => fields.length == 1 && nonce('shareId'),
      LiveLocationType.unwatch =>
        fields.length == 2 && nonce('viewerId') && nonce('shareId'),
    };
  }
}
