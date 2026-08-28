import 'package:sqflite/sqflite.dart';
import '../constants.dart';
import 'database_helper.dart';

/// How typed search terms match a species name.
enum SpeciesMatchMode {
  /// Each term must match the start of a word in the name (MS-Access style).
  startsWith,

  /// Each term may appear anywhere in the name (substring / Survey123 style).
  contains,
}

/// A species search split into two capped sections: species already recorded
/// in the current project, and the rest of the assigned list. Each list is
/// capped; the matching `*Total` is the full count so the UI can show "+N more".
class SpeciesSearchResult {
  final List<Map<String, dynamic>> projectMatches;
  final int projectTotal;
  final List<Map<String, dynamic>> listMatches;
  final int listTotal;

  const SpeciesSearchResult({
    required this.projectMatches,
    required this.projectTotal,
    required this.listMatches,
    required this.listTotal,
  });
}

/// True when a species-list row is a listed threatened species — i.e. it
/// carries a non-empty national or state/province conservation status. This is
/// the single trigger for the bold scientific-name flag across the app
/// (search dropdown, record list, record detail). A blank/whitespace status is
/// treated as not listed.
bool isListedThreatened(Map<String, dynamic> speciesRow) {
  final national = (speciesRow['national_status'] as String?)?.trim() ?? '';
  final state = (speciesRow['state_status'] as String?)?.trim() ?? '';
  return national.isNotEmpty || state.isNotEmpty;
}

class SpeciesRepository {
  SpeciesRepository._();
  static final SpeciesRepository instance = SpeciesRepository._();

  // ── Named list management ─────────────────────────────────────────────────

  Future<List<Map<String, dynamic>>> getAllNamedLists() async {
    final db = await DatabaseHelper.instance.database;
    return db.rawQuery('''
SELECT sl.id, sl.name, sl.source_file, sl.imported_at,
       COUNT(sp.id) AS species_count
FROM sc_named_species_lists sl
LEFT JOIN sc_species_list sp ON sp.list_id = sl.id
WHERE sl.deleted_at IS NULL
GROUP BY sl.id
ORDER BY sl.name ASC
''');
  }

  /// Every species row belonging to named list [id], A→Z by scientific name.
  ///
  /// For the list viewer, so a surveyor can confirm what a list actually
  /// contains before assigning it to a project — the app previously offered no
  /// way to look inside an imported list at all. Only the columns the viewer
  /// shows are selected, which keeps even a 9000-row list cheap to hold in
  /// memory and filter without paging.
  Future<List<Map<String, dynamic>>> getSpeciesForList(int listId) async {
    final db = await DatabaseHelper.instance.database;
    return db.rawQuery('''
SELECT id, full_name, genus, species_epithet, common_name, family,
       establishment_means, weed_category, national_status, state_status
FROM sc_species_list
WHERE list_id = ?
ORDER BY full_name COLLATE NOCASE ASC
''', [listId]);
  }

  /// Returns the name of the live named list with [id], or null if it does
  /// not exist or is soft-deleted.
  Future<String?> getNamedListName(int id) async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query(
      'sc_named_species_lists',
      columns: ['name'],
      where: 'id = ? AND deleted_at IS NULL',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['name'] as String?;
  }

  /// Inserts or re-uses a named list, replaces all its species, returns list id.
  Future<int> importNamedList({
    required String name,
    required List<Map<String, dynamic>> species,
    String? sourceFile,
  }) async {
    final db = await DatabaseHelper.instance.database;
    final now = DateTime.now().toUtc().toIso8601String();

    return db.transaction((txn) async {
      await txn.rawInsert(
        'INSERT OR IGNORE INTO sc_named_species_lists (name, source_file, imported_at, created_at) VALUES (?, ?, ?, ?)',
        [name, sourceFile, now, now],
      );
      // Only a live list may be re-used; a soft-deleted list with the same
      // name must never be written into (the partial unique index lets the
      // insert above create a fresh live list alongside it).
      final rows = await txn.query(
        'sc_named_species_lists',
        columns: ['id'],
        where: 'name = ? AND deleted_at IS NULL',
        whereArgs: [name],
        limit: 1,
      );
      final id = rows.first['id'] as int;

      await txn.rawDelete('DELETE FROM sc_species_list WHERE list_id = ?', [id]);

      final batch = txn.batch();
      for (final sp in species) {
        batch.insert('sc_species_list', {
          'genus': sp['genus'],
          'species_epithet': sp['species_epithet'],
          'full_name': sp['full_name'],
          // v12 columns flow straight through; null when the source had no
          // matching column (e.g. a single-column scientific-name-only list).
          'family': sp['family'],
          'common_name': sp['common_name'],
          'establishment_means': sp['establishment_means'],
          'weed_category': sp['weed_category'],
          'national_status': sp['national_status'],
          'state_status': sp['state_status'],
          'global_use_count': 0,
          'list_id': id,
          'project_id': null,
        });
      }
      await batch.commit(noResult: true);

      await txn.update(
        'sc_named_species_lists',
        {'imported_at': now, 'source_file': sourceFile},
        where: 'id = ?',
        whereArgs: [id],
      );

      return id;
    });
  }

  Future<void> renameNamedList(int id, String newName) async {
    final db = await DatabaseHelper.instance.database;
    // Only a live list blocks the rename; soft-deleted names are reusable.
    final clash = await db.query(
      'sc_named_species_lists',
      columns: ['id'],
      where: 'name = ? AND deleted_at IS NULL AND id != ?',
      whereArgs: [newName, id],
      limit: 1,
    );
    if (clash.isNotEmpty) {
      throw DatabaseWriteException(
          'A species list named "$newName" already exists.');
    }
    await db.update(
      'sc_named_species_lists',
      {'name': newName},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> deleteNamedList(int id) async {
    final db = await DatabaseHelper.instance.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.update(
      'sc_named_species_lists',
      {'deleted_at': now},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  // ── Species queries ───────────────────────────────────────────────────────

  /// Runs the species search and splits the matches into two sections, each
  /// capped and reported with a total so the UI can show a "+N more" line.
  ///
  /// [mode] controls how typed terms match a species name:
  ///  - [SpeciesMatchMode.contains]: each term may appear anywhere in the name
  ///    (substring), with names that *start* with the first term ranked above
  ///    mid-word matches.
  ///  - [SpeciesMatchMode.startsWith]: each term must match the start of a word
  ///    in the name; names whose first word starts with the first term rank
  ///    highest.
  Future<SpeciesSearchResult> searchSpecies({
    required String query,
    required int currentProjectId,
    int? namedListId,
    SpeciesMatchMode mode = SpeciesMatchMode.contains,
    int projectCap = 5,
    int listCap = 10,
  }) async {
    final db = await DatabaseHelper.instance.database;

    final terms =
        query.trim().split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();

    // Build the SELECT (with its two leading placeholders) and the term/scope
    // WHERE clause once; both the page query and the COUNT reuse them. Args are
    // anonymous `?` bound positionally, so the list order must match the SQL.
    final firstTerm = terms.isEmpty ? '' : terms.first.toLowerCase();

    // selectPart placeholders, in order: project_count subquery (currentProjectId),
    // prefix_rank pattern (first-term prefix), is_working_name subquery
    // (currentProjectId, working-name confidence value).
    const selectPart = '''
SELECT
  sl.id,
  sl.genus,
  sl.species_epithet,
  sl.full_name,
  sl.common_name,
  sl.family,
  sl.establishment_means,
  sl.weed_category,
  sl.national_status,
  sl.state_status,
  sl.global_use_count,
  (
    SELECT COUNT(*) FROM sc_plant_records pr
    INNER JOIN sc_plots p ON pr.plot_id = p.id
    WHERE p.project_id = ?
      AND pr.full_name = sl.full_name
  ) AS project_count,
  CASE WHEN LOWER(sl.full_name) LIKE ? THEN 0 ELSE 1 END AS prefix_rank,
  EXISTS(
    SELECT 1 FROM sc_plant_records pr
    INNER JOIN sc_plots p ON pr.plot_id = p.id
    WHERE p.project_id = ?
      AND pr.full_name = sl.full_name
      AND pr.name_confidence = ?
      AND pr.deleted_at IS NULL
  ) AS is_working_name
FROM sc_species_list sl''';
    final selectArgs = <dynamic>[
      currentProjectId,
      '$firstTerm%',
      currentProjectId,
      kWorkingNameConfidence,
    ];

    // WHERE: list/overflow scope (namedListId, currentProjectId) then terms.
    const scope = '(sl.list_id = ? OR sl.project_id = ?)';
    final whereArgs = <dynamic>[namedListId ?? -1, currentProjectId];

    // Each term must match the scientific name, the common name, or the family
    // (so a forgotten scientific name can be found by its common name — the
    // serrated-tussock → Nassella trichotoma case). The same per-term pattern
    // is bound to all three fields; common_name / family may be NULL, hence the
    // COALESCE to empty string.
    final termClauses = <String>[];
    for (var i = 0; i < terms.length; i++) {
      final lt = terms[i].toLowerCase();
      final String pat;
      if (mode == SpeciesMatchMode.startsWith) {
        // MS-Access left match: the first term anchors the start of the name
        // (the genus); later terms match the start of a following word, so
        // "euc sal" still finds "Eucalyptus saligna".
        pat = i == 0 ? '$lt%' : '% $lt%';
      } else {
        pat = '%$lt%';
      }
      termClauses.add('(LOWER(sl.full_name) LIKE ?'
          " OR LOWER(COALESCE(sl.common_name, '')) LIKE ?"
          " OR LOWER(COALESCE(sl.family, '')) LIKE ?)");
      whereArgs.add(pat);
      whereArgs.add(pat);
      whereArgs.add(pat);
    }

    final whereTerms =
        termClauses.isEmpty ? '' : ' AND ${termClauses.join(' AND ')}';

    Future<List<Map<String, dynamic>>> page(bool recorded, int cap) {
      final having = recorded ? 'project_count > 0' : 'project_count = 0';
      final sql = '$selectPart\n'
          'WHERE $scope$whereTerms\n'
          'GROUP BY sl.id\n'
          'HAVING $having\n'
          'ORDER BY prefix_rank ASC, project_count DESC, sl.full_name ASC\n'
          'LIMIT ?';
      return db.rawQuery(sql, [...selectArgs, ...whereArgs, cap]);
    }

    Future<int> total(bool recorded) async {
      final having = recorded ? 'project_count > 0' : 'project_count = 0';
      final sql = 'SELECT COUNT(*) AS c FROM (\n'
          '$selectPart\n'
          'WHERE $scope$whereTerms\n'
          'GROUP BY sl.id\n'
          'HAVING $having)';
      final rows = await db.rawQuery(sql, [...selectArgs, ...whereArgs]);
      return (rows.first['c'] as int?) ?? 0;
    }

    final results = await Future.wait([
      page(true, projectCap),
      total(true),
      page(false, listCap),
      total(false),
    ]);

    return SpeciesSearchResult(
      projectMatches: results[0] as List<Map<String, dynamic>>,
      projectTotal: results[1] as int,
      listMatches: results[2] as List<Map<String, dynamic>>,
      listTotal: results[3] as int,
    );
  }

  /// Family → genera, for the scientific-name recall screen (family mode).
  ///
  /// Scoped exactly like [searchSpecies] (`list_id = ? OR project_id = ?`), so a
  /// surveyor browses the same assigned list they are entering against. Returns
  /// families A→Z, each with its distinct genera A→Z; rows with a null family
  /// are excluded (they can't be browsed by family). Case-insensitive ordering.
  Future<List<({String family, List<String> genera})>> getFamiliesWithGenera({
    required int projectId,
    int? namedListId,
  }) async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.rawQuery('''
SELECT DISTINCT family, genus
FROM sc_species_list
WHERE (list_id = ? OR project_id = ?)
  AND family IS NOT NULL
  AND genus IS NOT NULL
ORDER BY family COLLATE NOCASE, genus COLLATE NOCASE
''', [namedListId ?? -1, projectId]);

    // Group the flat (family, genus) rows in Dart, preserving the SQL order so
    // the result stays family/genus sorted without re-sorting here.
    final result = <({String family, List<String> genera})>[];
    for (final row in rows) {
      final family = row['family'] as String;
      final genus = row['genus'] as String;
      if (result.isNotEmpty && result.last.family == family) {
        result.last.genera.add(genus);
      } else {
        result.add((family: family, genera: [genus]));
      }
    }
    return result;
  }

  /// Whether the scoped list carries any non-null common name. Lets the recall
  /// sheet tell a single-column (scientific-name-only) list apart from a list
  /// that simply has no match for the typed term, so it can show an honest
  /// "no common-name data" message rather than a misleading "no matches". Family
  /// presence is read directly from [getFamiliesWithGenera] being empty.
  Future<bool> hasCommonNameData({
    required int projectId,
    int? namedListId,
  }) async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.rawQuery('''
SELECT 1 FROM sc_species_list
WHERE (list_id = ? OR project_id = ?) AND common_name IS NOT NULL
LIMIT 1
''', [namedListId ?? -1, projectId]);
    return rows.isNotEmpty;
  }

  /// Common-name contains search, for the recall screen (common-name mode).
  ///
  /// Scoped like [searchSpecies]; matches `LOWER(common_name) LIKE '%term%'`
  /// (case-insensitive substring per the requirement), excludes null common
  /// names, ordered by common name. Returns distinct
  /// `{common_name, full_name, genus}` rows.
  Future<List<Map<String, dynamic>>> searchByCommonName({
    required int projectId,
    int? namedListId,
    required String term,
  }) async {
    final db = await DatabaseHelper.instance.database;
    final pattern = '%${term.trim().toLowerCase()}%';
    return db.rawQuery('''
SELECT DISTINCT common_name, full_name, genus
FROM sc_species_list
WHERE (list_id = ? OR project_id = ?)
  AND common_name IS NOT NULL
  AND LOWER(common_name) LIKE ?
ORDER BY common_name COLLATE NOCASE
''', [namedListId ?? -1, projectId, pattern]);
  }

  /// Notable species in scope: any carrying a weed category or a national /
  /// state conservation status. Powers the recall sheet's Status mode, which
  /// lists threatened and weed species so a surveyor is primed not to record a
  /// listed species as a common congeneric lookalike (Dendrobium nindii read as
  /// D. discolor). Sorted by scientific name so congeners sit together — the
  /// likely confusions are adjacent. Scoped `list_id = ? OR project_id = ?` like
  /// the other recall queries. Returns distinct rows with the columns the sheet
  /// needs to render name, common name and the status pills.
  Future<List<Map<String, dynamic>>> getNotableSpecies({
    required int projectId,
    int? namedListId,
  }) async {
    final db = await DatabaseHelper.instance.database;
    return db.rawQuery('''
SELECT DISTINCT full_name, common_name, family,
       weed_category, national_status, state_status
FROM sc_species_list
WHERE (list_id = ? OR project_id = ?)
  AND (TRIM(COALESCE(national_status, '')) <> ''
    OR TRIM(COALESCE(state_status, '')) <> ''
    OR TRIM(COALESCE(weed_category, '')) <> '')
ORDER BY full_name COLLATE NOCASE
''', [namedListId ?? -1, projectId]);
  }

  Future<List<String>> getDistinctGenera(
    int currentProjectId, {
    int? namedListId,
  }) async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.rawQuery('''
SELECT genus
FROM sc_species_list
WHERE (list_id = ? OR project_id = ?)
GROUP BY genus
ORDER BY SUM(global_use_count) DESC, genus ASC
''', [namedListId ?? -1, currentProjectId]);
    return rows.map((r) => r['genus'] as String).toList();
  }

  Future<List<Map<String, dynamic>>> getSpeciesForGenus({
    required String genus,
    required int projectId,
    int? namedListId,
  }) async {
    final db = await DatabaseHelper.instance.database;
    return db.rawQuery('''
SELECT
  sl.*,
  (
    SELECT COUNT(*) FROM sc_plant_records pr
    INNER JOIN sc_plots p ON pr.plot_id = p.id
    WHERE p.project_id = ?
      AND pr.full_name = sl.full_name
  ) + MIN(sl.global_use_count, 999) / 1000.0 AS sort_key
FROM sc_species_list sl
WHERE (sl.list_id = ? OR sl.project_id = ?)
  AND sl.genus = ?
ORDER BY sort_key DESC, sl.species_epithet ASC
''', [projectId, namedListId ?? -1, projectId, genus]);
  }

  /// Looks up a species-list row by exact [fullName] (any scope), or null when
  /// no list carries that name. Used by Record Detail to show the read-only
  /// common name / family for the current scientific name and to refresh them
  /// live when the name is edited to (or away from) a known species.
  Future<Map<String, dynamic>?> getSpeciesByFullName(String fullName) async {
    final db = await DatabaseHelper.instance.database;
    // The same scientific name can exist on several lists — e.g. an older
    // single-column import (no common name / family) alongside a newer
    // multi-column one. Prefer a row that actually carries metadata, then the
    // most recently inserted, so the read-only common/family on Record Detail
    // reflect the richer record rather than an arbitrary first match.
    final rows = await db.rawQuery(
      '''
SELECT * FROM sc_species_list
WHERE full_name = ?
ORDER BY
  CASE WHEN common_name IS NOT NULL OR family IS NOT NULL THEN 0 ELSE 1 END,
  id DESC
LIMIT 1
''',
      [fullName],
    );
    return rows.isEmpty ? null : rows.first;
  }

  /// Inserts the species into sc_species_list if it doesn't already exist.
  /// Returns the existing or newly created row.
  /// [projectId] is stored on the row when provided; null = global.
  Future<Map<String, dynamic>> upsertSpeciesIfMissing({
    required String fullName,
    required String genus,
    String? speciesEpithet,
    int? projectId,
  }) async {
    final db = await DatabaseHelper.instance.database;
    final existing = await db.query(
      'sc_species_list',
      where: 'full_name = ?',
      whereArgs: [fullName],
      limit: 1,
    );
    if (existing.isNotEmpty) return existing.first;
    final row = <String, dynamic>{
      'genus': genus,
      'species_epithet': speciesEpithet,
      'full_name': fullName,
      'global_use_count': 0,
    };
    if (projectId != null && projectId > 0) {
      row['project_id'] = projectId;
    }
    final id = await db.insert('sc_species_list', row,
        conflictAlgorithm: ConflictAlgorithm.ignore);
    return {'id': id, ...row};
  }
}
