import 'package:sqflite/sqflite.dart';
import '../models/plot.dart';
import '../services/crash_log_service.dart';
import 'database_helper.dart';
import 'database_change_notifier.dart';

class DuplicateSiteException implements Exception {
  final String siteNumber;
  const DuplicateSiteException(this.siteNumber);

  @override
  String toString() => 'Site number already exists in this project: $siteNumber';
}

class PlotWithStats {
  final Plot plot;
  final int recordCount;

  const PlotWithStats({required this.plot, required this.recordCount});
}

class PlotRepository {
  PlotRepository._();
  static final PlotRepository instance = PlotRepository._();

  Future<int> insertPlot(Plot p) async {
    final db = await DatabaseHelper.instance.database;
    final map = p.toMap()
      ..['created_at'] = DateTime.now().toUtc().toIso8601String();
    final int id;
    try {
      id = await db.insert('sc_plots', map);
    } on DatabaseException catch (e, st) {
      if (e.isUniqueConstraintError()) {
        throw DuplicateSiteException(p.siteNumber);
      }
      await CrashLogService.instance.logError('insertPlot', e, st);
      throw DatabaseWriteException(e.toString());
    }
    DatabaseChangeNotifier.instance.notify();
    return id;
  }

  Future<void> updatePlot(Plot p) async {
    final db = await DatabaseHelper.instance.database;
    try {
      await db.update('sc_plots', p.toMap(),
          where: 'id = ? AND deleted_at IS NULL', whereArgs: [p.id]);
    } on DatabaseException catch (e, st) {
      await CrashLogService.instance.logError('updatePlot', e, st);
      throw DatabaseWriteException(e.toString());
    }
    DatabaseChangeNotifier.instance.notify();
  }

  /// Toggles whether this site enforces the field set's mandatory custom fields.
  /// Persisted so a bare-list / photo-only site stays that way across restarts.
  Future<void> setMandatorySuspended(int plotId, bool suspended) async {
    final db = await DatabaseHelper.instance.database;
    try {
      await db.update(
        'sc_plots',
        {'mandatory_suspended': suspended ? 1 : 0},
        where: 'id = ? AND deleted_at IS NULL',
        whereArgs: [plotId],
      );
    } on DatabaseException catch (e, st) {
      await CrashLogService.instance.logError('setMandatorySuspended', e, st);
      throw DatabaseWriteException(e.toString());
    }
    DatabaseChangeNotifier.instance.notify();
  }

  Future<void> deletePlot(int id) async {
    final db = await DatabaseHelper.instance.database;
    final now = DateTime.now().toUtc().toIso8601String();
    try {
      await db.transaction((txn) async {
        await txn.update(
          'sc_plant_records',
          {'deleted_at': now},
          where: 'plot_id = ? AND deleted_at IS NULL',
          whereArgs: [id],
        );
        await txn.update(
          'sc_plots',
          {'deleted_at': now},
          where: 'id = ? AND deleted_at IS NULL',
          whereArgs: [id],
        );
      });
    } on DatabaseException catch (e, st) {
      await CrashLogService.instance.logError('deletePlot', e, st);
      throw DatabaseWriteException(e.toString());
    }
    DatabaseChangeNotifier.instance.notify();
  }

  Future<List<Plot>> getPlotsForProject(int projectId) async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query('sc_plots',
        where: 'project_id = ? AND deleted_at IS NULL',
        whereArgs: [projectId],
        orderBy: 'created_at DESC');
    return rows.map(Plot.fromMap).toList();
  }

  Future<Plot?> getPlotById(int id) async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query('sc_plots',
        where: 'id = ? AND deleted_at IS NULL', whereArgs: [id], limit: 1);
    return rows.isEmpty ? null : Plot.fromMap(rows.first);
  }

  Future<int> getPlantRecordCount(int plotId) async {
    final db = await DatabaseHelper.instance.database;
    final result = await db.rawQuery(
      'SELECT COUNT(*) as cnt FROM sc_plant_records WHERE plot_id = ? AND deleted_at IS NULL',
      [plotId],
    );
    return (result.first['cnt'] as int?) ?? 0;
  }

  Future<List<PlotWithStats>> getPlotsWithStats(int projectId) async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.rawQuery('''
      SELECT pl.*,
        (SELECT COUNT(*) FROM sc_plant_records
         WHERE plot_id = pl.id AND deleted_at IS NULL) AS record_count
      FROM sc_plots pl
      WHERE pl.project_id = ? AND pl.deleted_at IS NULL
      ORDER BY pl.created_at DESC
    ''', [projectId]);
    return rows
        .map((r) => PlotWithStats(
              plot: Plot.fromMap(r),
              recordCount: (r['record_count'] as int?) ?? 0,
            ))
        .toList();
  }

  Stream<List<Plot>> getPlotsForProjectStream(int? projectId) async* {
    if (projectId == null) {
      yield [];
      return;
    }
    yield await getPlotsForProject(projectId);
    await for (final _ in DatabaseChangeNotifier.instance.changes) {
      yield await getPlotsForProject(projectId);
    }
  }

  Stream<List<PlotWithStats>> getPlotsWithStatsStream(int? projectId) async* {
    if (projectId == null) {
      yield [];
      return;
    }
    yield await getPlotsWithStats(projectId);
    await for (final _ in DatabaseChangeNotifier.instance.changes) {
      yield await getPlotsWithStats(projectId);
    }
  }
}
