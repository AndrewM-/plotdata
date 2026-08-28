import 'package:flutter_test/flutter_test.dart';
import 'package:plotdata/repositories/database_helper.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers/test_db.dart';

/// The v11 schema exactly as createSchema wrote it before session 30 — the
/// session-29 partial-unique-index layout, but sc_species_list still without
/// the v12 columns (family / common_name / establishment_means / weed_category).
/// Verbatim on purpose: do not "fix" it to match the current schema.
Future<void> createV11Schema(Database db) async {
  await db.execute('''
    CREATE TABLE sc_metadata (key TEXT PRIMARY KEY, value TEXT)
  ''');
  await db.execute('''
    CREATE TABLE sc_named_species_lists (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL,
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
      FOREIGN KEY (project_id) REFERENCES sc_projects(id) ON DELETE CASCADE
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
  // v11 sc_species_list: NO family / common_name / establishment_means /
  // weed_category yet — that is exactly what _migrate must add.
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
      name TEXT NOT NULL,
      created_at TEXT NOT NULL,
      deleted_at TEXT
    )
  ''');
  await db.execute('''
    CREATE TABLE sc_custom_field_defs (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      field_name TEXT NOT NULL,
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
  // The session-29 partial unique indexes already exist in a v11 file.
  await db.execute(
    'CREATE UNIQUE INDEX uidx_plots_live_site ON sc_plots(project_id, site_number) WHERE deleted_at IS NULL',
  );
  await db.execute(
    'CREATE UNIQUE INDEX uidx_field_sets_live_name ON sc_field_sets(name) WHERE deleted_at IS NULL',
  );
  await db.execute(
    'CREATE UNIQUE INDEX uidx_named_lists_live_name ON sc_named_species_lists(name) WHERE deleted_at IS NULL',
  );
  await db.execute(
    'CREATE UNIQUE INDEX uidx_field_defs_live_name ON sc_custom_field_defs(field_name) WHERE deleted_at IS NULL',
  );

  final now = DateTime.now().toUtc().toIso8601String();
  for (final row in [
    {'key': 'schema_version', 'value': '11'},
    {'key': 'created_by', 'value': 'PlotData 0.2.4'},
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
    await testDb.create(withSchema: false);
    final db = await databaseFactory.openDatabase(testDb.path);
    await createV11Schema(db);
    // A pre-existing species row that predates the new columns.
    await db.insert('sc_species_list', {
      'genus': 'Themeda',
      'species_epithet': 'triandra',
      'full_name': 'Themeda triandra',
    });
    await db.close();
  });

  tearDown(() async {
    await testDb.dispose();
  });

  test('opening a v11 file adds the v12+v13+v14+v15 columns and lands on the current schema version',
      () async {
    final db = await DatabaseHelper.instance.database;

    // Tracks kSchemaVersion rather than a literal: this file's job is to prove
    // the v12–v15 columns arrive, not to pin the current version, and a literal
    // here silently goes stale on every later bump.
    final versionRows = await db.query('sc_metadata',
        where: "key = 'schema_version'", limit: 1);
    expect(versionRows.single['value'], '$kSchemaVersion');

    final cols = (await db.rawQuery('PRAGMA table_info(sc_species_list)'))
        .map((r) => r['name'] as String)
        .toSet();
    expect(
        cols,
        containsAll({
          'family',
          'common_name',
          'establishment_means',
          'weed_category',
          'national_status',
          'state_status',
        }));

    // v14: sc_plots gained latitude/longitude.
    final plotCols = (await db.rawQuery('PRAGMA table_info(sc_plots)'))
        .map((r) => r['name'] as String)
        .toSet();
    expect(plotCols, containsAll({'latitude', 'longitude'}));

    // v15: sc_custom_field_defs gained default_value.
    final defCols =
        (await db.rawQuery('PRAGMA table_info(sc_custom_field_defs)'))
            .map((r) => r['name'] as String)
            .toSet();
    expect(defCols, contains('default_value'));

    // The pre-existing row survived and the new columns default to null.
    final row = (await db.query('sc_species_list',
            where: 'full_name = ?', whereArgs: ['Themeda triandra']))
        .single;
    expect(row['family'], isNull);
    expect(row['common_name'], isNull);
    expect(row['establishment_means'], isNull);
    expect(row['weed_category'], isNull);
    expect(row['national_status'], isNull);
    expect(row['state_status'], isNull);
  });

  test('migration is idempotent on a second open', () async {
    await DatabaseHelper.instance.database;
    await DatabaseHelper.instance.close();

    final db = await DatabaseHelper.instance.database;
    final versionRows = await db.query('sc_metadata',
        where: "key = 'schema_version'", limit: 1);
    expect(versionRows.single['value'], '$kSchemaVersion');
    final cols = (await db.rawQuery('PRAGMA table_info(sc_species_list)'))
        .map((r) => r['name'] as String)
        .toSet();
    expect(cols, containsAll({'common_name', 'national_status', 'state_status'}));
  });
}
