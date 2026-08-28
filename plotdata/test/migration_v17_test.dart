import 'package:flutter_test/flutter_test.dart';
import 'package:plotdata/models/plot.dart';
import 'package:plotdata/repositories/database_helper.dart';
import 'package:plotdata/repositories/plot_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers/test_db.dart';

/// The v16 schema exactly as it stood before site-level field sets: no
/// field_set_id on sc_plots, no roster table, and the two unique indexes that
/// v17 relaxes.
Future<void> createV16Schema(Database db) async {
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
    CREATE TABLE sc_field_sets (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL,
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
      latitude REAL,
      longitude REAL,
      mandatory_suspended INTEGER NOT NULL DEFAULT 0,
      FOREIGN KEY (project_id) REFERENCES sc_projects(id) ON DELETE CASCADE
    )
  ''');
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
  await db.execute('''
    CREATE TABLE sc_species_list (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      genus TEXT NOT NULL,
      species_epithet TEXT,
      full_name TEXT NOT NULL,
      global_use_count INTEGER NOT NULL DEFAULT 0,
      project_id INTEGER,
      list_id INTEGER REFERENCES sc_named_species_lists(id),
      family TEXT,
      common_name TEXT,
      establishment_means TEXT,
      weed_category TEXT,
      national_status TEXT,
      state_status TEXT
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
      deleted_at TEXT,
      default_value TEXT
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
  await db.execute(
    'CREATE INDEX idx_sc_plots_project_site ON sc_plots(project_id, site_number)',
  );
  await db.execute('CREATE UNIQUE INDEX uidx_plots_live_site '
      'ON sc_plots(project_id, site_number) WHERE deleted_at IS NULL');
  await db.execute('CREATE UNIQUE INDEX uidx_field_sets_live_name '
      'ON sc_field_sets(name) WHERE deleted_at IS NULL');
  await db.execute('CREATE UNIQUE INDEX uidx_named_lists_live_name '
      'ON sc_named_species_lists(name) WHERE deleted_at IS NULL');
  await db.execute('CREATE UNIQUE INDEX uidx_field_defs_live_name '
      'ON sc_custom_field_defs(field_name) WHERE deleted_at IS NULL');
  await db.insert('sc_metadata', {'key': 'schema_version', 'value': '16'});
}

void main() {
  initTestDb();

  late TestDb testDb;
  // Ids from the fixture, read back in the tests.
  late int qldProjectId;
  late int bareProjectId;
  late int basalSetId;

  setUp(() async {
    testDb = TestDb();
    await testDb.create(withSchema: false);
    final db = await databaseFactory.openDatabase(testDb.path);
    await createV16Schema(db);

    const now = '2026-08-01T00:00:00.000Z';

    basalSetId = await db
        .insert('sc_field_sets', {'name': 'Basal area', 'created_at': now});
    await db.insert('sc_custom_field_defs', {
      'field_name': 'total',
      'field_label': 'Total',
      'field_type': 'double',
      'is_mandatory': 1,
      'display_order': 0,
      'field_set_id': basalSetId,
    });

    // A project with a field set, and one without — the two backfill cases.
    qldProjectId = await db.insert('sc_projects', {
      'project_name': 'QLD transect',
      'plot_source_system': 'SMASH',
      'created_at': now,
      'field_set_id': basalSetId,
    });
    bareProjectId = await db.insert('sc_projects', {
      'project_name': 'No field set',
      'plot_source_system': 'SMASH',
      'created_at': now,
    });

    // Live site with a record and photos, plus a soft-deleted site: the
    // migration must leave every one of them intact.
    final liveSite = await db.insert('sc_plots', {
      'project_id': qldProjectId,
      'site_number': 'T1',
      'created_at': now,
      'latitude': -27.5,
      'longitude': 153.0,
      'mandatory_suspended': 1,
    });
    await db.insert('sc_plots', {
      'project_id': qldProjectId,
      'site_number': 'T9',
      'created_at': now,
      'deleted_at': now,
    });
    await db.insert('sc_plots', {
      'project_id': bareProjectId,
      'site_number': 'B1',
      'created_at': now,
    });
    final recordId = await db.insert('sc_plant_records', {
      'plot_id': liveSite,
      'genus': 'Eucalyptus',
      'species_epithet': 'crebra',
      'full_name': 'Eucalyptus crebra',
      'custom_values_json': '{"total":"2.5"}',
      'created_at': now,
    });
    await db.insert('sc_record_photos',
        {'record_id': recordId, 'file_path': '/x/r.jpg', 'created_at': now});
    await db.insert('sc_plot_photos',
        {'plot_id': liveSite, 'file_path': '/x/s.jpg', 'created_at': now});

    await db.close();
  });

  tearDown(() async {
    await testDb.dispose();
  });

  test('v16 file migrates to v17 with columns, roster table and indexes',
      () async {
    final db = await DatabaseHelper.instance.database;

    final version = await db
        .query('sc_metadata', where: "key = 'schema_version'", limit: 1);
    expect(version.single['value'], '$kSchemaVersion');
    expect(kSchemaVersion, 17);

    Future<Set<String>> columnsOf(String table) async =>
        (await db.rawQuery('PRAGMA table_info($table)'))
            .map((r) => r['name'] as String)
            .toSet();

    expect(await columnsOf('sc_plots'), contains('field_set_id'));
    expect(await columnsOf('sc_field_sets'),
        containsAll(['short_code', 'allow_repeats']));
    expect(await columnsOf('sc_custom_field_defs'), contains('carry_forward'));
    expect(await columnsOf('sc_project_field_sets'),
        containsAll(['project_id', 'field_set_id', 'report_order']));

    final indexNames = (await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='index' AND name LIKE 'uidx_%'",
    ))
        .map((r) => r['name'])
        .toSet();
    expect(indexNames, {
      'uidx_plots_live_site_set',
      'uidx_field_sets_live_name',
      'uidx_named_lists_live_name',
      'uidx_field_defs_live_set_name',
      'uidx_project_field_sets',
    });
  });

  test('backfill resolves each site\'s field set from its project', () async {
    final db = await DatabaseHelper.instance.database;

    final plots = await db.query('sc_plots', orderBy: 'site_number');
    expect(plots, hasLength(3));

    final bySite = {
      for (final row in plots) row['site_number'] as String: row,
    };
    // Both the live and the soft-deleted site of a project with a field set.
    expect(bySite['T1']!['field_set_id'], basalSetId);
    expect(bySite['T9']!['field_set_id'], basalSetId);
    // A project with no field set leaves its sites null.
    expect(bySite['B1']!['field_set_id'], isNull);

    // Nothing else about the rows moved.
    expect(bySite['T1']!['latitude'], -27.5);
    expect(bySite['T1']!['mandatory_suspended'], 1);
    expect(bySite['T9']!['deleted_at'], isNotNull);
    expect(await db.query('sc_plant_records'), hasLength(1));
    expect(await db.query('sc_record_photos'), hasLength(1));
    expect(await db.query('sc_plot_photos'), hasLength(1));
  });

  test('a site name may repeat once per field set, but not within one',
      () async {
    await DatabaseHelper.instance.database;
    final db = await DatabaseHelper.instance.database;

    final canopySetId = await db.insert('sc_field_sets', {
      'name': 'Canopy intersect',
      'created_at': '2026-08-02T00:00:00.000Z',
    });

    // The same site name under a different field set is the whole point.
    final id = await PlotRepository.instance.insertPlot(Plot(
      projectId: qldProjectId,
      siteNumber: 'T1',
      fieldSetId: canopySetId,
    ));
    expect(id, greaterThan(0));

    // The same name under the *same* set is still a duplicate.
    expect(
      () => PlotRepository.instance.insertPlot(Plot(
        projectId: qldProjectId,
        siteNumber: 'T1',
        fieldSetId: basalSetId,
      )),
      throwsA(isA<DuplicateSiteException>()),
    );
  });

  test('a project with no field set still blocks duplicate site names',
      () async {
    await DatabaseHelper.instance.database;

    // Both sites resolve to a null field set, which SQLite would treat as
    // distinct without the COALESCE in the index.
    expect(
      () => PlotRepository.instance
          .insertPlot(Plot(projectId: bareProjectId, siteNumber: 'B1')),
      throwsA(isA<DuplicateSiteException>()),
    );
  });

  test('field names only need to be unique within their own set', () async {
    final db = await DatabaseHelper.instance.database;

    final groundSetId = await db.insert('sc_field_sets', {
      'name': 'Groundcover',
      'created_at': '2026-08-02T00:00:00.000Z',
    });

    // "total" already exists in the basal area set. Before v17 this was
    // globally unique and a second set could not reuse the name.
    final id = await db.insert('sc_custom_field_defs', {
      'field_name': 'total',
      'field_label': 'Total',
      'field_type': 'double',
      'is_mandatory': 0,
      'display_order': 0,
      'field_set_id': groundSetId,
    });
    expect(id, greaterThan(0));

    // Within one set the name is still unique.
    await expectLater(
      db.insert('sc_custom_field_defs', {
        'field_name': 'total',
        'field_label': 'Total again',
        'field_type': 'double',
        'is_mandatory': 0,
        'display_order': 1,
        'field_set_id': groundSetId,
      }),
      throwsA(isA<DatabaseException>()),
    );
  });

  test('a file with two same-named sites still reopens', () async {
    // Regression: _migrateToV11 recreates the *old* (project_id, site_number)
    // unique index on every open, before v17 drops it. Once the headline
    // feature has been used - two sites sharing a name under different field
    // sets - recreating that index violates uniqueness and the whole migration
    // throws, leaving the file unopenable.
    final db = await DatabaseHelper.instance.database;
    final canopySetId = await db.insert('sc_field_sets', {
      'name': 'Canopy intersect',
      'created_at': '2026-08-02T00:00:00.000Z',
    });
    await PlotRepository.instance.insertPlot(Plot(
      projectId: qldProjectId,
      siteNumber: 'T1',
      fieldSetId: canopySetId,
    ));
    // T1 already exists under the basal set from the fixture.
    await DatabaseHelper.instance.close();

    final reopened = await DatabaseHelper.instance.database;
    final sites = await reopened.query('sc_plots',
        where: "site_number = 'T1' AND deleted_at IS NULL");
    expect(sites, hasLength(2));
  });

  test('a file with a field name reused across sets still reopens', () async {
    // The other route into the same regression, and the one reachable without
    // the site picker: two field sets sharing a field label (a "Scan" in both
    // canopy and basal) is exactly what v17 set out to allow, but the old
    // globally-unique field_name index was still being recreated on open.
    final db = await DatabaseHelper.instance.database;
    final groundSetId = await db.insert('sc_field_sets', {
      'name': 'Groundcover',
      'created_at': '2026-08-02T00:00:00.000Z',
    });
    await db.insert('sc_custom_field_defs', {
      'field_name': 'total', // already used by the fixture's basal area set
      'field_label': 'Total',
      'field_type': 'double',
      'is_mandatory': 0,
      'display_order': 0,
      'field_set_id': groundSetId,
    });
    await DatabaseHelper.instance.close();

    final reopened = await DatabaseHelper.instance.database;
    final defs = await reopened.query('sc_custom_field_defs',
        where: "field_name = 'total' AND deleted_at IS NULL");
    expect(defs, hasLength(2));
  });

  test('migration is idempotent and does not re-run the backfill', () async {
    final db = await DatabaseHelper.instance.database;

    // Deliberately clear one site's field set: a second open must leave it
    // alone, proving the backfill is guarded to the upgrade itself rather than
    // running on every launch.
    await db.update('sc_plots', {'field_set_id': null},
        where: "site_number = 'T1'");
    await DatabaseHelper.instance.close();

    final reopened = await DatabaseHelper.instance.database;
    final row = (await reopened
            .query('sc_plots', where: "site_number = 'T1'", limit: 1))
        .single;
    expect(row['field_set_id'], isNull);

    final version = await reopened
        .query('sc_metadata', where: "key = 'schema_version'", limit: 1);
    expect(version.single['value'], '$kSchemaVersion');
  });
}
