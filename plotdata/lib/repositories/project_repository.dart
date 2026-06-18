import 'package:sqflite/sqflite.dart';
import '../models/project.dart';
import '../services/crash_log_service.dart';
import 'database_helper.dart';
import 'database_change_notifier.dart';

class ProjectWithStats {
  final Project project;
  final int plotCount;
  final int recordCount;

  const ProjectWithStats({
    required this.project,
    required this.plotCount,
    required this.recordCount,
  });
}

class ProjectRepository {
  ProjectRepository._();
  static final ProjectRepository instance = ProjectRepository._();

  Future<int> insertProject(Project p) async {
    final db = await DatabaseHelper.instance.database;
    final map = p.toMap()
      ..['created_at'] = DateTime.now().toUtc().toIso8601String();
    final int id;
    try {
      id = await db.insert('sc_projects', map);
    } on DatabaseException catch (e, st) {
      await CrashLogService.instance.logError('insertProject', e, st);
      throw DatabaseWriteException(e.toString());
    }
    DatabaseChangeNotifier.instance.notify();
    return id;
  }

  Future<void> updateProject(Project p) async {
    final db = await DatabaseHelper.instance.database;
    // created_at is set on insert and must never change on update (the edit
    // form passes an empty createdAt).
    final map = p.toMap()..remove('created_at');
    try {
      await db.update('sc_projects', map,
          where: 'id = ? AND deleted_at IS NULL', whereArgs: [p.id]);
    } on DatabaseException catch (e, st) {
      await CrashLogService.instance.logError('updateProject', e, st);
      throw DatabaseWriteException(e.toString());
    }
    DatabaseChangeNotifier.instance.notify();
  }

  Future<void> deleteProject(int id) async {
    final db = await DatabaseHelper.instance.database;
    final now = DateTime.now().toUtc().toIso8601String();
    try {
      await db.transaction((txn) async {
        // Cascade soft-delete to all plots and their plant records.
        final plots = await txn.query('sc_plots',
            columns: ['id'],
            where: 'project_id = ? AND deleted_at IS NULL',
            whereArgs: [id]);
        for (final plot in plots) {
          await txn.update(
            'sc_plant_records',
            {'deleted_at': now},
            where: 'plot_id = ? AND deleted_at IS NULL',
            whereArgs: [plot['id']],
          );
        }
        await txn.update(
          'sc_plots',
          {'deleted_at': now},
          where: 'project_id = ? AND deleted_at IS NULL',
          whereArgs: [id],
        );
        await txn.update(
          'sc_projects',
          {'deleted_at': now},
          where: 'id = ? AND deleted_at IS NULL',
          whereArgs: [id],
        );
      });
    } on DatabaseException catch (e, st) {
      await CrashLogService.instance.logError('deleteProject', e, st);
      throw DatabaseWriteException(e.toString());
    }
    DatabaseChangeNotifier.instance.notify();
  }

  Future<List<Project>> getAllProjects() async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query('sc_projects',
        where: 'deleted_at IS NULL', orderBy: 'created_at DESC');
    return rows.map(Project.fromMap).toList();
  }

  Future<Project?> getProjectById(int id) async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query('sc_projects',
        where: 'id = ? AND deleted_at IS NULL', whereArgs: [id], limit: 1);
    return rows.isEmpty ? null : Project.fromMap(rows.first);
  }

  Future<({int plotCount, int recordCount})> getProjectCounts(int id) async {
    final db = await DatabaseHelper.instance.database;
    final plotResult = await db.rawQuery(
      'SELECT COUNT(*) as cnt FROM sc_plots WHERE project_id = ? AND deleted_at IS NULL',
      [id],
    );
    final plotCount = (plotResult.first['cnt'] as int?) ?? 0;
    final recordResult = await db.rawQuery(
      'SELECT COUNT(*) as cnt FROM sc_plant_records pr '
      'JOIN sc_plots pl ON pr.plot_id = pl.id '
      'WHERE pl.project_id = ? AND pr.deleted_at IS NULL AND pl.deleted_at IS NULL',
      [id],
    );
    final recordCount = (recordResult.first['cnt'] as int?) ?? 0;
    return (plotCount: plotCount, recordCount: recordCount);
  }

  Future<List<ProjectWithStats>> getAllWithStats() async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.rawQuery('''
      SELECT p.*,
        (SELECT COUNT(*) FROM sc_plots
         WHERE project_id = p.id AND deleted_at IS NULL) AS plot_count,
        (SELECT COUNT(*) FROM sc_plant_records pr
         JOIN sc_plots pl ON pr.plot_id = pl.id
         WHERE pl.project_id = p.id
           AND pr.deleted_at IS NULL
           AND pl.deleted_at IS NULL) AS record_count
      FROM sc_projects p
      WHERE p.deleted_at IS NULL
      ORDER BY p.created_at DESC
    ''');
    return rows
        .map((r) => ProjectWithStats(
              project: Project.fromMap(r),
              plotCount: (r['plot_count'] as int?) ?? 0,
              recordCount: (r['record_count'] as int?) ?? 0,
            ))
        .toList();
  }

  Stream<List<Project>> getAllProjectsStream() async* {
    yield await getAllProjects();
    await for (final _ in DatabaseChangeNotifier.instance.changes) {
      yield await getAllProjects();
    }
  }

  Stream<List<ProjectWithStats>> getAllWithStatsStream() async* {
    yield await getAllWithStats();
    await for (final _ in DatabaseChangeNotifier.instance.changes) {
      yield await getAllWithStats();
    }
  }
}
