import 'dart:convert';

import 'package:sqflite/sqflite.dart';
import '../models/custom_field_def.dart';
import '../models/plant_record.dart';
import '../services/crash_log_service.dart';
import 'database_helper.dart';
import 'database_change_notifier.dart';

class PlantRecordRepository {
  PlantRecordRepository._();
  static final PlantRecordRepository instance = PlantRecordRepository._();

  Future<int> insertPlantRecord(PlantRecord record) async {
    final db = await DatabaseHelper.instance.database;
    final now = DateTime.now().toUtc().toIso8601String();
    late int newId;
    try {
      await db.transaction((txn) async {
        newId = await txn.insert('sc_plant_records', {
          'plot_id': record.plotId,
          'genus': record.genus,
          'species_epithet': record.speciesEpithet,
          'full_name': record.fullName,
          'custom_values_json': record.customValuesJson,
          'notes': record.notes,
          'name_confidence': record.nameConfidence,
          'specimen_collected': record.specimenCollected ? 1 : 0,
          'created_at': now,
        });
        await txn.rawUpdate(
          'UPDATE sc_species_list SET global_use_count = global_use_count + 1 WHERE full_name = ?',
          [record.fullName],
        );
      });
    } on DatabaseException catch (e, st) {
      await CrashLogService.instance.logError('insertPlantRecord', e, st);
      throw DatabaseWriteException(e.toString());
    }
    DatabaseChangeNotifier.instance.notify();
    return newId;
  }

  Future<void> updatePlantRecord(PlantRecord record) async {
    final db = await DatabaseHelper.instance.database;
    final map = record.toMap()..remove('created_at');
    try {
      await db.update('sc_plant_records', map,
          where: 'id = ? AND deleted_at IS NULL', whereArgs: [record.id]);
    } on DatabaseException catch (e, st) {
      await CrashLogService.instance.logError('updatePlantRecord', e, st);
      throw DatabaseWriteException(e.toString());
    }
    DatabaseChangeNotifier.instance.notify();
  }

  Future<void> deletePlantRecord(int id) async {
    final db = await DatabaseHelper.instance.database;
    final now = DateTime.now().toUtc().toIso8601String();
    try {
      await db.update(
        'sc_plant_records',
        {'deleted_at': now},
        where: 'id = ? AND deleted_at IS NULL',
        whereArgs: [id],
      );
    } on DatabaseException catch (e, st) {
      await CrashLogService.instance.logError('deletePlantRecord', e, st);
      throw DatabaseWriteException(e.toString());
    }
    DatabaseChangeNotifier.instance.notify();
  }

  Future<PlantRecord?> getPlantRecordById(int id) async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query(
      'sc_plant_records',
      where: 'id = ? AND deleted_at IS NULL',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return PlantRecord.fromMap(rows.first);
  }

  Future<List<PlantRecord>> getRecordsForPlot(int plotId) async {
    final db = await DatabaseHelper.instance.database;
    // is_threatened: 1 when any species-list row with this full_name carries a
    // non-empty national or state conservation status, so the list can bold a
    // listed threatened species. EXISTS over an indexed full_name join — cheap.
    final rows = await db.rawQuery('''
SELECT pr.*,
  EXISTS(
    SELECT 1 FROM sc_species_list sl
    WHERE sl.full_name = pr.full_name
      AND (TRIM(COALESCE(sl.national_status, '')) <> ''
        OR TRIM(COALESCE(sl.state_status, '')) <> '')
  ) AS is_threatened
FROM sc_plant_records pr
WHERE pr.plot_id = ? AND pr.deleted_at IS NULL
ORDER BY pr.created_at DESC
''', [plotId]);
    return rows.map(PlantRecord.fromMap).toList();
  }

  Stream<List<PlantRecord>> getRecordsForPlotStream(int? plotId) async* {
    if (plotId == null) {
      yield [];
      return;
    }
    yield await getRecordsForPlot(plotId);
    await for (final _ in DatabaseChangeNotifier.instance.changes) {
      yield await getRecordsForPlot(plotId);
    }
  }

  Future<List<String>> getDistinctNameConfidenceValues() async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.rawQuery(
      "SELECT DISTINCT name_confidence FROM sc_plant_records "
      "WHERE name_confidence IS NOT NULL AND deleted_at IS NULL "
      "ORDER BY name_confidence",
    );
    return rows
        .map((r) => r['name_confidence'] as String)
        .where((v) => v.isNotEmpty)
        .toList();
  }

  /// Returns true if a non-deleted record for [plotId] + [fullName] already
  /// exists with field values identical to [candidateValues].
  /// When [defs] is empty, any repeated full_name is considered a duplicate.
  /// Whether an identical record already exists in this site.
  ///
  /// [allowRepeats] short-circuits the whole check for field sets that record
  /// *individual trees* — canopy intersect, tree density — where two stems of
  /// one species in one quadrat are a legitimate pair of rows rather than a
  /// double entry. Left off, the carry-forward scan/quadrat number takes part in
  /// the comparison, so the same species in different quadrats passes while a
  /// genuine double entry in one quadrat is still caught.
  Future<bool> findDuplicateRecord(
    int plotId,
    String fullName,
    Map<String, String> candidateValues,
    List<CustomFieldDef> defs, {
    bool allowRepeats = false,
  }) async {
    if (allowRepeats) return false;
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query(
      'sc_plant_records',
      columns: ['custom_values_json'],
      where: 'plot_id = ? AND full_name = ? AND deleted_at IS NULL',
      whereArgs: [plotId, fullName],
    );
    if (rows.isEmpty) return false;
    if (defs.isEmpty) return true;

    for (final row in rows) {
      final existingJson = row['custom_values_json'] as String?;
      final Map<String, String> existing = existingJson != null
          ? Map<String, String>.from(jsonDecode(existingJson) as Map)
          : {};
      final allMatch = defs.every((def) {
        final a = (candidateValues[def.fieldName] ?? '').trim();
        final b = (existing[def.fieldName] ?? '').trim();
        return a == b;
      });
      if (allMatch) return true;
    }
    return false;
  }
}
