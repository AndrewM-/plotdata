import 'package:sqflite/sqflite.dart';
import '../models/field_set.dart';
import '../models/project_field_set.dart';
import '../services/crash_log_service.dart';
import 'database_helper.dart';
import 'database_change_notifier.dart';

/// Reads and writes each project's field-set roster — which sets a project
/// offers when a site is created, and in what report order.
///
/// A project with *no* rows here behaves exactly as it did before v17: the site
/// entry screen shows no field-set picker and every site inherits the project's
/// own field set. That is the state every pre-existing project starts in, so
/// nothing changes until a project is deliberately opted in.
class ProjectFieldSetRepository {
  ProjectFieldSetRepository._();
  static final ProjectFieldSetRepository instance =
      ProjectFieldSetRepository._();

  /// The roster rows for [projectId], in report order.
  Future<List<ProjectFieldSet>> getRoster(int projectId) async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query(
      'sc_project_field_sets',
      where: 'project_id = ?',
      whereArgs: [projectId],
      orderBy: 'report_order ASC, id ASC',
    );
    return rows.map(ProjectFieldSet.fromMap).toList();
  }

  /// The live field sets [projectId] offers, in report order.
  ///
  /// Ties on `report_order` are broken by set name, so two sets sharing a
  /// number degrade to alphabetical rather than to whatever order SQLite
  /// happens to return. Soft-deleted sets are excluded even if a stale roster
  /// row still points at them.
  Future<List<FieldSet>> getRosterFieldSets(int projectId) async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.rawQuery('''
      SELECT fs.* FROM sc_project_field_sets pfs
      JOIN sc_field_sets fs ON fs.id = pfs.field_set_id
      WHERE pfs.project_id = ? AND fs.deleted_at IS NULL
      ORDER BY pfs.report_order ASC, fs.name ASC
    ''', [projectId]);
    return rows.map(FieldSet.fromMap).toList();
  }

  /// Report order per field set id, for sorting sites into report order.
  Future<Map<int, int>> getReportOrders(int projectId) async {
    final roster = await getRoster(projectId);
    return {for (final r in roster) r.fieldSetId: r.reportOrder};
  }

  /// Replaces the whole roster for [projectId] with [ordersByFieldSetId].
  ///
  /// Rows are hard-deleted rather than soft-deleted: the roster is a per-project
  /// preference, not survey data, so a tombstone would be noise. Done in one
  /// transaction so a failure part-way cannot leave a half-written roster.
  Future<void> saveRoster(
      int projectId, Map<int, int> ordersByFieldSetId) async {
    final db = await DatabaseHelper.instance.database;
    final now = DateTime.now().toUtc().toIso8601String();
    try {
      await db.transaction((txn) async {
        await txn.delete('sc_project_field_sets',
            where: 'project_id = ?', whereArgs: [projectId]);
        for (final entry in ordersByFieldSetId.entries) {
          await txn.insert('sc_project_field_sets', {
            'project_id': projectId,
            'field_set_id': entry.key,
            'report_order': entry.value,
            'created_at': now,
          });
        }
      });
    } on DatabaseException catch (e, st) {
      await CrashLogService.instance.logError('saveRoster', e, st);
      throw DatabaseWriteException(e.toString());
    }
    DatabaseChangeNotifier.instance.notify();
  }

  /// The lowest positive number not already used in [orders] — where a field
  /// set auto-added as the project default lands.
  static int lowestFreeOrder(Iterable<int> orders) {
    final used = orders.toSet();
    var n = 1;
    while (used.contains(n)) {
      n++;
    }
    return n;
  }
}
