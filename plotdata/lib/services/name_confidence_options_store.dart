import 'dart:io';

import 'crash_log_service.dart';
import 'name_confidence_lookup_service.dart';

/// Device-side persistence for the app-global name-confidence option list.
///
/// Stored as `name_confidence.json` under the same lookups directory the
/// Session-29 field-set lookups use, so one curated list is shared across every
/// `.scdb` file the surveyor opens. The value the field stores is a literal
/// string in `sc_plant_records.name_confidence`; this list only curates the
/// *suggestions*, so editing it can never orphan data.
class NameConfidenceOptionsStore {
  NameConfidenceOptionsStore._();
  static final NameConfidenceOptionsStore instance =
      NameConfidenceOptionsStore._();

  static const _lookupsDir = '/storage/emulated/0/plotdata/lookups';
  static const _fileName = 'name_confidence.json';
  String get path => '$_lookupsDir/$_fileName';

  /// Loads the managed options. Returns the seed defaults when the file does
  /// not yet exist (first run) or cannot be read/parsed, so the field always
  /// has something sensible to offer. A deliberately-saved empty list is
  /// honoured (returns empty) — only a missing/broken file falls back to seeds.
  Future<List<String>> load() async {
    try {
      final file = File(path);
      if (!await file.exists()) {
        return List.of(NameConfidenceLookupService.seedDefaults);
      }
      final content = await file.readAsString();
      return NameConfidenceLookupService.parseJson(content);
    } catch (e, st) {
      await CrashLogService.instance
          .logError('NameConfidenceOptionsStore.load', e, st);
      return List.of(NameConfidenceLookupService.seedDefaults);
    }
  }

  /// Writes the options to the lookup file, creating the directory if needed.
  Future<void> save(List<String> options) async {
    await Directory(_lookupsDir).create(recursive: true);
    final json = NameConfidenceLookupService.buildJson(options);
    await File(path).writeAsString(json);
  }
}
