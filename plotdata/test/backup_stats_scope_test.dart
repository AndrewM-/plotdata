import 'package:flutter_test/flutter_test.dart';
import 'package:plotdata/repositories/database_helper.dart';
import 'package:plotdata/services/backup_service.dart';

import 'helpers/test_db.dart';

/// Guards that BackupService.computeStats is scoped to a single project: a
/// second project's sites/records/photos must never leak into the figures the
/// export sheet shows (and therefore into the ZIP).
void main() {
  initTestDb();

  late TestDb testDb;

  setUp(() async {
    testDb = TestDb();
    await testDb.create();
  });

  tearDown(() async {
    await testDb.dispose();
  });

  const now = '2026-06-18T00:00:00Z';

  Future<void> seed() async {
    final db = await DatabaseHelper.instance.database;

    Future<int> project(String name) => db.insert('sc_projects', {
          'project_name': name,
          'plot_source_system': 'SMASH',
          'created_at': now,
        });
    var siteSeq = 0;
    Future<int> site(int projectId, {String? deletedAt}) => db.insert('sc_plots', {
          'project_id': projectId,
          'site_number': 'S${siteSeq++}',
          'created_at': now,
          'deleted_at': deletedAt,
        });
    Future<int> record(int plotId, {String? deletedAt}) =>
        db.insert('sc_plant_records', {
          'plot_id': plotId,
          'genus': 'Acacia',
          'full_name': 'Acacia saligna',
          'created_at': now,
          'deleted_at': deletedAt,
        });
    Future<void> recordPhoto(int recordId) => db.insert('sc_record_photos', {
          'record_id': recordId,
          'file_path': '/tmp/does_not_exist_$recordId.jpg',
          'created_at': now,
        });
    Future<void> sitePhoto(int plotId) => db.insert('sc_plot_photos', {
          'plot_id': plotId,
          'file_path': '/tmp/does_not_exist_site_$plotId.jpg',
          'created_at': now,
        });

    // Project A: 2 sites, 2 live records (+1 soft-deleted), 1 record photo,
    // 1 site photo.
    final a = await project('Project A');
    final a1 = await site(a);
    final a2 = await site(a);
    final ar = await record(a1);
    await record(a2);
    await record(a2, deletedAt: now); // excluded from live count
    await recordPhoto(ar);
    await sitePhoto(a1);

    // Project B: different counts entirely — must not bleed into A's stats.
    final b = await project('Project B');
    final b1 = await site(b);
    final br = await record(b1);
    await recordPhoto(br);
    await sitePhoto(b1);
  }

  test('computeStats counts only the requested project', () async {
    await seed();

    final statsA = await BackupService.instance.computeStats(1);
    expect(statsA.projectCount, 1);
    expect(statsA.siteCount, 2);
    expect(statsA.recordCount, 2); // soft-deleted record excluded
    expect(statsA.photoCount, 2); // 1 record photo + 1 site photo

    final statsB = await BackupService.instance.computeStats(2);
    expect(statsB.siteCount, 1);
    expect(statsB.recordCount, 1);
    expect(statsB.photoCount, 2);
  });
}
