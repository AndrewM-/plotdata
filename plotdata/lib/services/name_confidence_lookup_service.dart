import 'dart:convert';

import '../constants.dart';

/// Pure (device-independent) parsing/building of the name-confidence options
/// lookup, plus the rule for merging managed + DB-present values into the list
/// the field actually offers. No I/O, so it is unit-testable without a device.
///
/// The option list is a flat list of strings (much simpler than a field set —
/// see [FieldSetLookupService]). JSON shape:
/// ```json
/// { "name_confidence_options": ["Field ID","Genus","Family","Uncertain"] }
/// ```
class NameConfidenceLookupService {
  NameConfidenceLookupService._();

  /// Top-level key in the lookup JSON.
  static const jsonKey = 'name_confidence_options';

  /// Options seeded as the managed list on first run, so nothing regresses for
  /// existing users. Deliberately excludes [kWorkingNameConfidence], which is
  /// always merged in separately and stays special-cased.
  static const seedDefaults = [
    'Field ID',
    'Genus',
    'Family',
    'Poor condition',
    'National Herbarium',
  ];

  /// Parses lookup JSON into a clean, de-duped, order-preserving option list.
  /// Throws [FormatException] with a human-readable message on malformed input
  /// so the caller can surface it in a snackbar. An empty array is valid (the
  /// field still offers `'Working name'` plus any DB-present values).
  static List<String> parseJson(String jsonStr) {
    final dynamic decoded;
    try {
      decoded = jsonDecode(jsonStr);
    } catch (_) {
      throw const FormatException('File is not valid JSON.');
    }
    if (decoded is! Map) {
      throw const FormatException('Expected a JSON object at the top level.');
    }
    final raw = decoded[jsonKey];
    if (raw is! List) {
      throw const FormatException('Missing "$jsonKey" array.');
    }
    final out = <String>[];
    for (final e in raw) {
      if (e is! String) {
        throw const FormatException('Every option must be a string.');
      }
      final v = e.trim();
      if (v.isEmpty) continue;
      if (!out.contains(v)) out.add(v);
    }
    return out;
  }

  /// Builds the lookup JSON (pretty-printed) for a list of options, trimming
  /// blanks and de-duping so the on-disk file stays clean.
  static String buildJson(List<String> options) {
    final cleaned = <String>[];
    for (final o in options) {
      final v = o.trim();
      if (v.isEmpty) continue;
      if (!cleaned.contains(v)) cleaned.add(v);
    }
    return const JsonEncoder.withIndent('  ').convert({jsonKey: cleaned});
  }

  /// Builds the list the name-confidence field offers:
  /// managed options, then [kWorkingNameConfidence] (always present, even if the
  /// managed list omits it), then any DB-present ad-hoc values — de-duped,
  /// first-seen order preserved.
  static List<String> buildOfferedOptions({
    required List<String> managed,
    required List<String> dbValues,
  }) {
    final out = <String>[];
    void add(String v) {
      final t = v.trim();
      if (t.isNotEmpty && !out.contains(t)) out.add(t);
    }

    for (final m in managed) {
      add(m);
    }
    add(kWorkingNameConfidence);
    for (final d in dbValues) {
      add(d);
    }
    return out;
  }
}
