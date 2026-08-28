import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../services/app_info.dart';

/// Single source of truth for the schema version: written to sc_metadata by
/// [DatabaseHelper.createSchema] / migrations and shown on the About screen.
const int kSchemaVersion = 17;

class DatabaseWriteException implements Exception {
  final String message;
  const DatabaseWriteException(this.message);

  @override
  String toString() => message;
}

class DatabaseHelper {
  DatabaseHelper._();
  static final DatabaseHelper instance = DatabaseHelper._();

  Database? _db;
  Future<Database>? _openFuture;

  // When non-null, the database opens this path instead of the default file.
  String? _customPath;

  String? get openPath => _customPath;

  /// Switch the active database file. Call close() before this.
  void setPath(String? path) {
    _customPath = path;
  }

  Future<Database> get database async {
    if (_db != null) return _db!;
    _openFuture ??= _open();
    return _openFuture!;
  }

  Future<void> close() async {
    _openFuture = null;
    await _db?.close();
    _db = null;
  }

  /// Folds the `-wal`/`-shm` sidecars back into the main `.scdb` so the on-disk
  /// file is self-contained — useful before the file is copied off the device or
  /// the app is closed/uninstalled. No-op when no database is open; never throws
  /// (a failed checkpoint is harmless, the WAL just replays on next open).
  Future<void> checkpoint() async {
    final db = _db;
    if (db == null) return;
    try {
      await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
    } catch (_) {}
  }

  /// Rebuilds the database file with VACUUM to reclaim free space — e.g. the
  /// pages freed when a species list is re-imported (importNamedList hard-
  /// deletes the old rows). Soft-deleted records (deleted_at) are untouched:
  /// VACUUM only reclaims genuinely-free pages, it does not purge live rows.
  /// Then checkpoints and TRUNCATEs the WAL so the on-disk .scdb actually
  /// shrinks rather than leaving the freed space in the -wal sidecar.
  Future<void> vacuum() async {
    final db = await database;
    await db.execute('VACUUM');
    await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
  }

  Future<Database> _open() async {
    final String path;
    if (_customPath != null) {
      path = _customPath!;
    } else {
      final dir = await getApplicationDocumentsDirectory();
      path = p.join(dir.path, 'plotdata.scdb');
    }

    Database db;
    if (_customPath != null) {
      // External file: open without version callbacks so onCreate never fires.
      db = await openDatabase(
        path,
        onConfigure: (d) async {
          await d.execute('PRAGMA foreign_keys = ON;');
        },
      );
    } else {
      db = await openDatabase(
        path,
        version: 1,
        onConfigure: (d) async {
          await d.execute('PRAGMA foreign_keys = ON;');
        },
        onCreate: _onCreate,
      );
    }

    // WAL mode must be set outside sqflite callbacks.
    await db.rawQuery('PRAGMA journal_mode = WAL;');
    await _migrate(db);
    _db = db;
    return db;
  }

  // Adds tables/columns introduced after the initial schema without breaking existing files.
  static Future<void> _migrate(Database db) async {
    await _addColumnIfMissing(db, 'sc_plant_records', 'deleted_at', 'TEXT');
    await _addColumnIfMissing(db, 'sc_plots', 'deleted_at', 'TEXT');
    await _addColumnIfMissing(db, 'sc_projects', 'deleted_at', 'TEXT');
    // Schema v6: name confidence + specimen collected on plant records
    await _addColumnIfMissing(
        db, 'sc_plant_records', 'name_confidence', "TEXT DEFAULT 'Field ID'");
    await _addColumnIfMissing(
        db, 'sc_plant_records', 'specimen_collected', 'INTEGER NOT NULL DEFAULT 0');
    // Schema v5: named field sets (v11: uniqueness via partial index, not inline UNIQUE)
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sc_field_sets (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        created_at TEXT NOT NULL,
        deleted_at TEXT
      )
    ''');
    await _addColumnIfMissing(db, 'sc_custom_field_defs', 'field_set_id', 'INTEGER');
    await _addColumnIfMissing(db, 'sc_custom_field_defs', 'deleted_at', 'TEXT');
    await _addColumnIfMissing(db, 'sc_projects', 'field_set_id', 'INTEGER');
    // Schema v7: photos for plant records and plots
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sc_record_photos (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        record_id INTEGER NOT NULL,
        file_path TEXT NOT NULL,
        created_at TEXT NOT NULL,
        deleted_at TEXT,
        FOREIGN KEY (record_id) REFERENCES sc_plant_records(id)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sc_plot_photos (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        plot_id INTEGER NOT NULL,
        file_path TEXT NOT NULL,
        created_at TEXT NOT NULL,
        deleted_at TEXT,
        FOREIGN KEY (plot_id) REFERENCES sc_plots(id)
      )
    ''');
    // Schema v8: GPS coordinates on photos
    await _addColumnIfMissing(db, 'sc_record_photos', 'latitude', 'REAL');
    await _addColumnIfMissing(db, 'sc_record_photos', 'longitude', 'REAL');
    await _addColumnIfMissing(db, 'sc_plot_photos', 'latitude', 'REAL');
    await _addColumnIfMissing(db, 'sc_plot_photos', 'longitude', 'REAL');
    // Schema v9: per-project species lists (NULL = global, value = project-specific)
    await _addColumnIfMissing(db, 'sc_species_list', 'project_id', 'INTEGER');
    // Schema v10: named reusable species lists (v11: uniqueness via partial index)
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sc_named_species_lists (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        source_file TEXT,
        imported_at TEXT,
        created_at TEXT NOT NULL,
        deleted_at TEXT
      )
    ''');
    await _addColumnIfMissing(db, 'sc_species_list', 'list_id', 'INTEGER');
    await _addColumnIfMissing(db, 'sc_projects', 'species_list_id', 'INTEGER');
    // Schema v11: only live rows may block duplicates — rebuild tables that
    // still carry an inline UNIQUE constraint, then enforce uniqueness with
    // partial unique indexes scoped to deleted_at IS NULL.
    await _migrateToV11(db);
    // Schema v12: common name, family, establishment means (Darwin Core origin)
    // and weed category on the species list, for searching scientific names by
    // common/family name and for reporting. All additive and nullable.
    await _addColumnIfMissing(db, 'sc_species_list', 'family', 'TEXT');
    await _addColumnIfMissing(db, 'sc_species_list', 'common_name', 'TEXT');
    await _addColumnIfMissing(db, 'sc_species_list', 'establishment_means', 'TEXT');
    await _addColumnIfMissing(db, 'sc_species_list', 'weed_category', 'TEXT');
    // Schema v13: national / state conservation status, so a listed threatened
    // species (any non-empty status) can be flagged for sample collection. Names
    // are deliberately country-neutral — "national" maps to EPBC in Australia or
    // ESA in the USA; "state" maps to the relevant state/province column. Both
    // additive and nullable.
    await _addColumnIfMissing(db, 'sc_species_list', 'national_status', 'TEXT');
    await _addColumnIfMissing(db, 'sc_species_list', 'state_status', 'TEXT');
    // Schema v14: site location in decimal degrees, captured once when a site is
    // created so the point is still recorded even if no site photo is taken. A
    // fail-safe against human error; normally the GIS-checked photo/track data
    // is used. Both additive and nullable.
    await _addColumnIfMissing(db, 'sc_plots', 'latitude', 'REAL');
    await _addColumnIfMissing(db, 'sc_plots', 'longitude', 'REAL');
    // Schema v15: optional per-field default value. Pre-fills the field on a
    // *new* plant record (a sensible default such as a trace cover-abundance
    // satisfies a mandatory field without typing); never alters existing
    // records. Stored as text like every custom value. Additive and nullable.
    await _addColumnIfMissing(db, 'sc_custom_field_defs', 'default_value', 'TEXT');
    // Schema v16: per-site suspension of mandatory custom fields. Lets a site be
    // recorded as a bare species list (plants seen between plots) or a photo-only
    // herbarium run, without satisfying the field set's mandatory fields.
    // Additive; 0 = normal (fields required), 1 = suspended.
    await _addColumnIfMissing(
        db, 'sc_plots', 'mandatory_suspended', 'INTEGER NOT NULL DEFAULT 0');
    // Schema v17: a field set is chosen per *site*, not just per project.
    await _migrateToV17(db);
    await db.insert(
      'sc_metadata',
      {'key': 'schema_version', 'value': '$kSchemaVersion'},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Tables whose inline UNIQUE constraint must be replaced by a partial
  /// unique index (SQLite cannot drop an inline constraint, so rebuild).
  static const _v11Rebuilds = <String, String>{
    'sc_plots': '''
      CREATE TABLE sc_plots_new (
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
    ''',
    'sc_field_sets': '''
      CREATE TABLE sc_field_sets_new (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        created_at TEXT NOT NULL,
        deleted_at TEXT
      )
    ''',
    'sc_named_species_lists': '''
      CREATE TABLE sc_named_species_lists_new (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        source_file TEXT,
        imported_at TEXT,
        created_at TEXT NOT NULL,
        deleted_at TEXT
      )
    ''',
    'sc_custom_field_defs': '''
      CREATE TABLE sc_custom_field_defs_new (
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
    ''',
  };

  static Future<void> _migrateToV11(Database db) async {
    final needRebuild = <String>[];
    for (final table in _v11Rebuilds.keys) {
      final rows = await db.rawQuery(
        "SELECT sql FROM sqlite_master WHERE type='table' AND name=?",
        [table],
      );
      if (rows.isEmpty) continue;
      final sql = (rows.first['sql'] as String?) ?? '';
      if (sql.toUpperCase().contains('UNIQUE')) needRebuild.add(table);
    }

    if (needRebuild.isNotEmpty) {
      // foreign_keys cannot change inside a transaction.
      await db.execute('PRAGMA foreign_keys = OFF');
      try {
        await db.transaction((txn) async {
          for (final table in needRebuild) {
            await txn.execute(_v11Rebuilds[table]!);
            final newCols =
                (await txn.rawQuery('PRAGMA table_info(${table}_new)'))
                    .map((r) => r['name'] as String)
                    .toSet();
            final cols = (await txn.rawQuery('PRAGMA table_info($table)'))
                .map((r) => r['name'] as String)
                .where(newCols.contains)
                .join(', ');
            await txn.execute(
                'INSERT INTO ${table}_new ($cols) SELECT $cols FROM $table');
            await txn.execute('DROP TABLE $table');
            await txn.execute('ALTER TABLE ${table}_new RENAME TO $table');
          }
          // Ordinary indexes were dropped with the old tables.
          if (needRebuild.contains('sc_plots')) {
            await txn.execute(
              'CREATE INDEX IF NOT EXISTS idx_sc_plots_project_site ON sc_plots(project_id, site_number)',
            );
          }
        });
      } finally {
        await db.execute('PRAGMA foreign_keys = ON');
      }
      final violations = await db.rawQuery('PRAGMA foreign_key_check');
      if (violations.isNotEmpty) {
        throw DatabaseWriteException(
            'Foreign key check failed after schema v11 migration: $violations');
      }
    }

    await createPartialUniqueIndexes(db);
  }

  /// Partial unique indexes: duplicates are only blocked among live rows.
  ///
  /// Only the two v17 left alone. The site and field-def indexes are created by
  /// [_createV17Indexes] in their looser form, and must NOT be recreated here:
  /// this runs on every open, ahead of the v17 step that drops the old names,
  /// so reinstating the strict `(project_id, site_number)` index would throw the
  /// moment two sites legitimately share a name under different field sets —
  /// making the file unopenable as soon as the feature is actually used.
  static Future<void> createPartialUniqueIndexes(Database db) async {
    await db.execute('''
      CREATE UNIQUE INDEX IF NOT EXISTS uidx_field_sets_live_name
        ON sc_field_sets(name) WHERE deleted_at IS NULL
    ''');
    await db.execute('''
      CREATE UNIQUE INDEX IF NOT EXISTS uidx_named_lists_live_name
        ON sc_named_species_lists(name) WHERE deleted_at IS NULL
    ''');
  }

  /// Schema v17: a field set is chosen per *site*, not just per project.
  ///
  /// A Queensland Secondary Regional Ecosystem transect is several different
  /// surveys at one place — canopy intersect, tree density, basal area,
  /// groundcover quadrats — each needing its own custom field list. They are
  /// recorded as separate sites sharing a site name, which forces two of the
  /// v11 unique indexes to be relaxed (see [_createV17Indexes]).
  static Future<void> _migrateToV17(Database db) async {
    // Adding a column with a REFERENCES clause is legal while foreign keys are
    // on *because* its default is NULL, so no table rebuild is needed here.
    final addedPlotFieldSet = await _addColumnIfMissing(
        db, 'sc_plots', 'field_set_id', 'INTEGER REFERENCES sc_field_sets(id)');
    // Short code (a word such as "Canopy" or "Basal") decorates site titles and
    // report headings, where the full set name will not fit.
    await _addColumnIfMissing(db, 'sc_field_sets', 'short_code', 'TEXT');
    // Tree density and canopy intersect record individual trees, so one species
    // legitimately repeats within a site; this lifts the duplicate-record check.
    await _addColumnIfMissing(
        db, 'sc_field_sets', 'allow_repeats', 'INTEGER NOT NULL DEFAULT 0');
    // Carry-forward fields seed from the previous record in the same site (a
    // scan or quadrat number), rather than from a fixed default_value.
    await _addColumnIfMissing(
        db, 'sc_custom_field_defs', 'carry_forward', 'INTEGER NOT NULL DEFAULT 0');

    // Which field sets a project offers at site level, and in what report order.
    // A row's presence is the switch — no row, not offered — which is what keeps
    // NSW schemes out of a Queensland project. No rows for a project means the
    // pre-v17 behaviour exactly: every site inherits the project's field set.
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sc_project_field_sets (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        project_id INTEGER NOT NULL REFERENCES sc_projects(id) ON DELETE CASCADE,
        field_set_id INTEGER NOT NULL REFERENCES sc_field_sets(id),
        report_order INTEGER NOT NULL,
        created_at TEXT NOT NULL
      )
    ''');

    // Resolve each existing site's field set onto the site itself, once. Sites
    // store the resolved id rather than inheriting at read time so that editing
    // a project's default can never retroactively change the schema a site was
    // recorded under. Guarded on the column having just been added: re-running
    // would be harmless but would rewrite every plot row on every app start.
    if (addedPlotFieldSet) {
      await db.execute('''
        UPDATE sc_plots SET field_set_id = (
          SELECT p.field_set_id FROM sc_projects p
          WHERE p.id = sc_plots.project_id
        ) WHERE field_set_id IS NULL
      ''');
    }

    await _createV17Indexes(db);
  }

  /// The two v11 partial unique indexes that v17 supersedes, plus the roster's
  /// own index. The superseded indexes are dropped by their old names and the
  /// replacements created under new names, so the whole thing stays idempotent
  /// under `IF NOT EXISTS` on every subsequent open.
  ///
  /// Both replacements are strictly *looser* than what they replace, so an
  /// existing file can never fail to build them.
  static Future<void> _createV17Indexes(Database db) async {
    // A site name may now repeat within a project, once per field set. The
    // COALESCE is load-bearing: SQLite treats NULLs as distinct in a unique
    // index, so indexing the bare column would silently stop blocking duplicate
    // sites in every project that has no field set assigned at all.
    await db.execute('DROP INDEX IF EXISTS uidx_plots_live_site');
    await db.execute('''
      CREATE UNIQUE INDEX IF NOT EXISTS uidx_plots_live_site_set
        ON sc_plots(project_id, site_number, COALESCE(field_set_id, -1))
        WHERE deleted_at IS NULL
    ''');
    // Field names were unique across *every* set, so a second set containing a
    // "Count" or "Cover %" could not be created at all. They only need to be
    // unique within their own set: values are keyed by field_name inside a
    // single record, and a record belongs to one site, hence to one field set.
    await db.execute('DROP INDEX IF EXISTS uidx_field_defs_live_name');
    await db.execute('''
      CREATE UNIQUE INDEX IF NOT EXISTS uidx_field_defs_live_set_name
        ON sc_custom_field_defs(COALESCE(field_set_id, -1), field_name)
        WHERE deleted_at IS NULL
    ''');
    await db.execute('''
      CREATE UNIQUE INDEX IF NOT EXISTS uidx_project_field_sets
        ON sc_project_field_sets(project_id, field_set_id)
    ''');
  }

  /// Adds [column] when the table lacks it. Returns true when it was actually
  /// added, so a caller can run a one-off backfill only on the upgrade itself.
  static Future<bool> _addColumnIfMissing(
      Database db, String table, String column, String type) async {
    final info = await db.rawQuery('PRAGMA table_info($table)');
    final exists = info.any((col) => col['name'] == column);
    if (exists) return false;
    await db.execute('ALTER TABLE $table ADD COLUMN $column $type');
    return true;
  }

  Future<void> _onCreate(Database db, int version) =>
      DatabaseHelper.createSchema(db);

  static Future<void> createSchema(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sc_metadata (
        key TEXT PRIMARY KEY,
        value TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS sc_named_species_lists (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        source_file TEXT,
        imported_at TEXT,
        created_at TEXT NOT NULL,
        deleted_at TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS sc_projects (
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
      CREATE TABLE IF NOT EXISTS sc_plots (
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
      'CREATE INDEX IF NOT EXISTS idx_sc_plots_project_site ON sc_plots(project_id, site_number)',
    );

    await db.execute('''
      CREATE TABLE IF NOT EXISTS sc_plant_records (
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
      'CREATE INDEX IF NOT EXISTS idx_sc_plant_records_full_name ON sc_plant_records(full_name)',
    );

    await db.execute('''
      CREATE TABLE IF NOT EXISTS sc_species_list (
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

    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_sc_species_genus ON sc_species_list(genus)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_sc_species_full_name ON sc_species_list(full_name)',
    );

    await db.execute('''
      CREATE TABLE IF NOT EXISTS sc_field_sets (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        created_at TEXT NOT NULL,
        deleted_at TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS sc_custom_field_defs (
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
      CREATE TABLE IF NOT EXISTS sc_record_photos (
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
      CREATE TABLE IF NOT EXISTS sc_plot_photos (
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

    await createPartialUniqueIndexes(db);

    final now = DateTime.now().toUtc().toIso8601String();
    final appVersion = await AppInfo.instance.version;
    final metadataRows = [
      {'key': 'schema_version', 'value': '$kSchemaVersion'},
      {'key': 'created_by', 'value': 'PlotData $appVersion'},
      {'key': 'created_at', 'value': now},
      {'key': 'last_modified_at', 'value': now},
      {'key': 'species_list_name', 'value': ''},
      {'key': 'species_list_source', 'value': ''},
      {'key': 'species_list_imported', 'value': ''},
    ];

    for (final row in metadataRows) {
      await db.insert(
        'sc_metadata',
        row,
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }
  }
}
