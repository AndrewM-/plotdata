import 'package:flutter_test/flutter_test.dart';
import 'package:plotdata/models/plot.dart';
import 'package:plotdata/repositories/database_helper.dart';
import 'package:plotdata/repositories/plot_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers/test_db.dart';

/// The v10 schema exactly as createSchema wrote it before session 24 —
/// inline UNIQUE constraints on sc_plots, sc_field_sets,
/// sc_named_species_lists and sc_custom_field_defs.
Future<void> createV10Schema(Database db) async {
  await db.execute('''
    CREATE TABLE sc_metadata (
      key TEXT PRIMARY KEY,
      value TEXT
    )
  ''');
  await db.execute('''
    CREATE TABLE sc_named_species_lists (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL UNIQUE,
      source_file TEXT,
      imported_at TEXT,
      created_at TEXT NOT NULL,
      deleted_at TEXT
    )
  ''');
  await db.execute('''
    CREATE TABLE sc_projects (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      project_name TEXT NOT NULL,
      plot_source_system TEXT NOT NULL,
      plot_source_filename TEXT,
      plot_source_created TEXT,
      notes TEXT,
      created_at TEXT NOT NULL,
      deleted_at TEXT,
      field_set_id INTEGER REFERENCES sc_field_sets(id),
      species_list_id INTEGER REFERENCES sc_named_species_lists(id)
    )
  ''');
  await db.execute('''
    CREATE TABLE sc_plots (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      project_id INTEGER NOT NULL,
      site_number TEXT NOT NULL,
      surveyor TEXT,
      survey_date TEXT,
      notes TEXT,
      created_at TEXT NOT NULL,
      deleted_at TEXT,
      FOREIGN KEY (project_id) REFERENCES sc_projects(id) ON DELETE CASCADE,
      UNIQUE (project_id, site_number)
    )
  ''');
  await db.execute(
    'CREATE INDEX idx_sc_plots_project_site ON sc_plots(project_id, site_number)',
  );
  await db.execute('''
    CREATE TABLE sc_plant_records (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      plot_id INTEGER NOT NULL,
      genus TEXT NOT NULL,
      species_epithet TEXT,
      full_name TEXT NOT NULL,
      custom_values_json TEXT,
      notes TEXT,
      name_confidence TEXT NOT NULL DEFAULT 'Field ID',
      specimen_collected INTEGER NOT NULL DEFAULT 0,
      created_at TEXT NOT NULL,
      deleted_at TEXT,
      FOREIGN KEY (plot_id) REFERENCES sc_plots(id) ON DELETE CASCADE
    )
  ''');
  await db.execute(
    'CREATE INDEX idx_sc_plant_records_full_name ON sc_plant_records(full_name)',
  );
  await db.execute('''
    CREATE TABLE sc_species_list (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      genus TEXT NOT NULL,
      species_epithet TEXT,
      full_name TEXT NOT NULL,
      global_use_count INTEGER NOT NULL DEFAULT 0,
      project_id INTEGER,
      list_id INTEGER REFERENCES sc_named_species_lists(id)
    )
  ''');
  await db.execute(
    'CREATE INDEX idx_sc_species_genus ON sc_species_list(genus)',
  );
  await db.execute(
    'CREATE INDEX idx_sc_species_full_name ON sc_species_list(full_name)',
  );
  await db.execute('''
    CREATE TABLE sc_field_sets (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL UNIQUE,
      created_at TEXT NOT NULL,
      deleted_at TEXT
    )
  ''');
  await db.execute('''
    CREATE TABLE sc_custom_field_defs (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      field_name TEXT NOT NULL UNIQUE,
      field_label TEXT NOT NULL,
      field_type TEXT NOT NULL,
      combo_items TEXT,
      is_mandatory INTEGER NOT NULL DEFAULT 0,
      display_order INTEGER NOT NULL DEFAULT 0,
      field_set_id INTEGER REFERENCES sc_field_sets(id),
      deleted_at TEXT
    )
  ''');
  await db.execute('''
    CREATE TABLE sc_record_photos (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      record_id INTEGER NOT NULL,
      file_path TEXT NOT NULL,
      created_at TEXT NOT NULL,
      deleted_at TEXT,
      latitude REAL,
      longitude REAL,
      FOREIGN KEY (record_id) REFERENCES sc_plant_records(id)
    )
  ''');
  await db.execute('''
    CREATE TABLE sc_plot_photos (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      plot_id INTEGER NOT NULL,
      file_path TEXT NOT NULL,
      created_at TEXT NOT NULL,
      deleted_at TEXT,
      latitude REAL,
      longitude REAL,
      FOREIGN KEY (plot_id) REFERENCES sc_plots(id)
    )
  ''');
  final now = DateTime.now().toUtc().toIso8601String();
  for (final row in [
    {'key': 'schema_version', 'value': '10'},
    {'key': 'created_by', 'value': 'PlotData 0.1.20'},
    {'key': 'created_at', 'value': now},
    {'key': 'last_modified_at', 'value': now},
  ]) {
    await db.insert('sc_metadata', row);
  }
}

void main() {
  initTestDb();

  late TestDb testDb;

  setUp(() async {
    testDb = TestDb();
    // Build the file with the OLD v10 schema, not the current one.
    await testDb.create(withSchema: false);
    final db = await databaseFactory.openDatabase(testDb.path);
    await createV10Schema(db);

    const now = '2026-06-01T00:00:00.000Z';
    final projectId = await db.insert('sc_projects', {
      'project_name': 'P1',
      'plot_source_system': 'SMASH',
      'created_at': now,
    });
    // One soft-deleted site and one live site in the same project.
    await db.insert('sc_plots', {
      'project_id': projectId,
      'site_number': 'S1',
      'created_at': now,
      'deleted_at': now,
    });
    await db.insert('sc_plots', {
      'project_id': projectId,
      'site_number': 'S2',
      'created_at': now,
    });
    // A soft-deleted field set and named list whose names should become reusable.
    await db.insert('sc_field_sets',
        {'name': 'Old set', 'created_at': now, 'deleted_at': now});
    await db.insert('sc_named_species_lists',
        {'name': 'Old list', 'created_at': now, 'deleted_at': now});
    await db.close();
  });

  tearDown(() async {
    await testDb.dispose();
  });

  test('opening a v10 file migrates it to schema v11', () async {
    // The normal open path runs _migrate.
    final db = await DatabaseHelper.instance.database;

    final versionRows = await db.query('sc_metadata',
        where: "key = 'schema_version'", limit: 1);
    expect(versionRows.single['value'], '$kSchemaVersion');

    // The partial unique indexes exist — two of them in the looser v17 form
    // that admits a per-site field set.
    final indexes = await db.rawQuery(
      "SELECT name, sql FROM sqlite_master WHERE type='index' AND name LIKE 'uidx_%'",
    );
    final names = indexes.map((r) => r['name']).toSet();
    expect(names, {
      'uidx_plots_live_site_set',
      'uidx_field_sets_live_name',
      'uidx_named_lists_live_name',
      'uidx_field_defs_live_set_name',
      'uidx_project_field_sets',
    });
    for (final row in indexes) {
      // The roster index is not soft-delete scoped: rows there are removed
      // outright when a field set stops being offered.
      if (row['name'] == 'uidx_project_field_sets') continue;
      expect((row['sql'] as String).toLowerCase(),
          contains('where deleted_at is null'));
    }

    // The inline UNIQUE constraints were rebuilt away.
    for (final table in [
      'sc_plots',
      'sc_field_sets',
      'sc_named_species_lists',
      'sc_custom_field_defs',
    ]) {
      final rows = await db.rawQuery(
        "SELECT sql FROM sqlite_master WHERE type='table' AND name=?",
        [table],
      );
      expect((rows.single['sql'] as String).toUpperCase(),
          isNot(contains('UNIQUE')),
          reason: '$table should no longer have an inline UNIQUE');
    }

    // Existing rows survived the rebuild.
    final plots = await db.query('sc_plots', orderBy: 'site_number');
    expect(plots, hasLength(2));
    expect(plots.first['site_number'], 'S1');
    expect(plots.first['deleted_at'], isNotNull);
    expect(plots.last['site_number'], 'S2');
    expect(plots.last['deleted_at'], isNull);
  });

  test('a previously-blocked insert now succeeds after migration', () async {
    final db = await DatabaseHelper.instance.database;
    final projectId = (await db.query('sc_projects', columns: ['id']))
        .single['id'] as int;

    // S1 only exists soft-deleted — recreating it must succeed now.
    final id = await PlotRepository.instance
        .insertPlot(Plot(projectId: projectId, siteNumber: 'S1'));
    expect(id, greaterThan(0));

    // But a live duplicate (S2) is still blocked.
    expect(
      () => PlotRepository.instance
          .insertPlot(Plot(projectId: projectId, siteNumber: 'S2')),
      throwsA(isA<DuplicateSiteException>()),
    );

    // Soft-deleted field-set / named-list names are reusable.
    const now = '2026-06-02T00:00:00.000Z';
    final fsId = await db
        .insert('sc_field_sets', {'name': 'Old set', 'created_at': now});
    expect(fsId, greaterThan(0));
    final nlId = await db.insert(
        'sc_named_species_lists', {'name': 'Old list', 'created_at': now});
    expect(nlId, greaterThan(0));
  });

  test('migration is idempotent on a second open', () async {
    await DatabaseHelper.instance.database;
    await DatabaseHelper.instance.close();

    // Re-open: _migrate runs again and must not throw or duplicate anything.
    final db = await DatabaseHelper.instance.database;
    final versionRows = await db.query('sc_metadata',
        where: "key = 'schema_version'", limit: 1);
    expect(versionRows.single['value'], '$kSchemaVersion');
    final plots = await db.query('sc_plots');
    expect(plots, hasLength(2));
  });
}
