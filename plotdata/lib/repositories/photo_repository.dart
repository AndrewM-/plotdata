import 'package:sqflite/sqflite.dart';
import '../constants.dart';
import '../models/photo_record.dart';
import '../services/crash_log_service.dart';
import 'database_change_notifier.dart';
import 'database_helper.dart';

class PhotoRepository {
  PhotoRepository._();
  static final PhotoRepository instance = PhotoRepository._();

  // ── Plant record photos ──────────────────────────────────────────────────

  Future<List<PhotoRecord>> getPhotosForRecord(int recordId) async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query(
      'sc_record_photos',
      where: 'record_id = ? AND deleted_at IS NULL',
      whereArgs: [recordId],
      orderBy: 'created_at ASC',
    );
    return rows
        .map((r) => PhotoRecord.fromMap(r, parentKey: 'record_id'))
        .toList();
  }

  /// All non-deleted photos attached to any non-deleted record of [fullName]
  /// within [projectId] — i.e. every photo of that name in the project,
  /// regardless of which record (or which confidence) it sits on. Backs the
  /// "summon every photo of this working name" action.
  Future<List<PhotoRecord>> getPhotosForFullNameInProject(
      int projectId, String fullName) async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.rawQuery('''
SELECT rp.*
FROM sc_record_photos rp
INNER JOIN sc_plant_records pr ON rp.record_id = pr.id
INNER JOIN sc_plots p ON pr.plot_id = p.id
WHERE p.project_id = ?
  AND pr.full_name = ?
  AND pr.deleted_at IS NULL
  AND rp.deleted_at IS NULL
ORDER BY rp.created_at ASC
''', [projectId, fullName]);
    return rows
        .map((r) => PhotoRecord.fromMap(r, parentKey: 'record_id'))
        .toList();
  }

  /// One row per working name in [projectId]: a distinct full_name with at
  /// least one non-deleted `'Working name'` record. `photo_count` and
  /// `thumb_path` cover **all** non-deleted photos of that full_name in the
  /// project (matching [getPhotosForFullNameInProject]); `thumb_path` is null
  /// when the name has no photos yet. Backs the Working Names gallery screen.
  Future<List<Map<String, dynamic>>> getWorkingNamesForProject(
      int projectId) async {
    final db = await DatabaseHelper.instance.database;
    return db.rawQuery('''
SELECT pr.full_name AS full_name,
       COUNT(rp.id) AS photo_count,
       MIN(rp.file_path) AS thumb_path
FROM sc_plant_records pr
INNER JOIN sc_plots p ON pr.plot_id = p.id
LEFT JOIN sc_record_photos rp
       ON rp.record_id = pr.id AND rp.deleted_at IS NULL
WHERE p.project_id = ?
  AND pr.deleted_at IS NULL
  AND pr.full_name IN (
    SELECT pr2.full_name
    FROM sc_plant_records pr2
    INNER JOIN sc_plots p2 ON pr2.plot_id = p2.id
    WHERE p2.project_id = ?
      AND pr2.name_confidence = ?
      AND pr2.deleted_at IS NULL
  )
GROUP BY pr.full_name
ORDER BY pr.full_name ASC
''', [projectId, projectId, kWorkingNameConfidence]);
  }

  Future<int> insertRecordPhoto(
      int recordId, String filePath, double? lat, double? lon) async {
    final db = await DatabaseHelper.instance.database;
    final now = DateTime.now().toUtc().toIso8601String();
    try {
      final id = await db.insert('sc_record_photos', {
        'record_id': recordId,
        'file_path': filePath,
        'created_at': now,
        'latitude': lat,
        'longitude': lon,
      });
      DatabaseChangeNotifier.instance.notify();
      return id;
    } on DatabaseException catch (e, st) {
      await CrashLogService.instance.logError('insertRecordPhoto', e, st);
      throw DatabaseWriteException(e.toString());
    }
  }

  Future<void> deleteRecordPhoto(int id) async {
    final db = await DatabaseHelper.instance.database;
    final now = DateTime.now().toUtc().toIso8601String();
    try {
      await db.update(
        'sc_record_photos',
        {'deleted_at': now},
        where: 'id = ? AND deleted_at IS NULL',
        whereArgs: [id],
      );
      DatabaseChangeNotifier.instance.notify();
    } on DatabaseException catch (e, st) {
      await CrashLogService.instance.logError('deleteRecordPhoto', e, st);
      throw DatabaseWriteException(e.toString());
    }
  }

  // ── Plot (site) photos ───────────────────────────────────────────────────

  Future<List<PhotoRecord>> getPhotosForPlot(int plotId) async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query(
      'sc_plot_photos',
      where: 'plot_id = ? AND deleted_at IS NULL',
      whereArgs: [plotId],
      orderBy: 'created_at ASC',
    );
    return rows
        .map((r) => PhotoRecord.fromMap(r, parentKey: 'plot_id'))
        .toList();
  }

  Future<int> insertPlotPhoto(
      int plotId, String filePath, double? lat, double? lon) async {
    final db = await DatabaseHelper.instance.database;
    final now = DateTime.now().toUtc().toIso8601String();
    try {
      final id = await db.insert('sc_plot_photos', {
        'plot_id': plotId,
        'file_path': filePath,
        'created_at': now,
        'latitude': lat,
        'longitude': lon,
      });
      DatabaseChangeNotifier.instance.notify();
      return id;
    } on DatabaseException catch (e, st) {
      await CrashLogService.instance.logError('insertPlotPhoto', e, st);
      throw DatabaseWriteException(e.toString());
    }
  }

  Future<void> deletePlotPhoto(int id) async {
    final db = await DatabaseHelper.instance.database;
    final now = DateTime.now().toUtc().toIso8601String();
    try {
      await db.update(
        'sc_plot_photos',
        {'deleted_at': now},
        where: 'id = ? AND deleted_at IS NULL',
        whereArgs: [id],
      );
      DatabaseChangeNotifier.instance.notify();
    } on DatabaseException catch (e, st) {
      await CrashLogService.instance.logError('deletePlotPhoto', e, st);
      throw DatabaseWriteException(e.toString());
    }
  }
}
