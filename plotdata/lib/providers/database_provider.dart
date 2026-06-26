import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import '../models/custom_field_def.dart';
import '../models/plant_record.dart';
import '../models/plot.dart';
import '../models/project.dart';
import '../repositories/database_change_notifier.dart';
import '../repositories/database_helper.dart';
import '../repositories/plant_record_repository.dart';
import '../repositories/plot_repository.dart';
import '../repositories/project_repository.dart';
import '../repositories/species_repository.dart';

final databaseProvider = FutureProvider<Database>((ref) {
  return DatabaseHelper.instance.database;
});

final currentProjectProvider = StateProvider<int?>((ref) => null);
final currentPlotProvider = StateProvider<int?>((ref) => null);
final currentFileProvider = StateProvider<String?>((ref) => null);

final sessionSiteNumbersProvider = StateProvider<List<String>>((ref) => []);

/// Whether the active site has its mandatory custom fields suspended, so it can
/// be recorded as a bare species list or photo-only run. Seeded from the plot
/// when a site is opened (see SiteDetailScreen) and persisted per-plot on
/// toggle. Only one site is active at a time, mirroring [currentPlotProvider].
final siteMandatorySuspendedProvider = StateProvider<bool>((ref) => false);

final projectsProvider = StreamProvider<List<Project>>((ref) {
  return ProjectRepository.instance.getAllProjectsStream();
});

final projectsWithStatsProvider = StreamProvider<List<ProjectWithStats>>((ref) {
  return ProjectRepository.instance.getAllWithStatsStream();
});

final plotsProvider = StreamProvider<List<Plot>>((ref) {
  final projectId = ref.watch(currentProjectProvider);
  return PlotRepository.instance.getPlotsForProjectStream(projectId);
});

final plotsWithStatsProvider = StreamProvider<List<PlotWithStats>>((ref) {
  final projectId = ref.watch(currentProjectProvider);
  return PlotRepository.instance.getPlotsWithStatsStream(projectId);
});

final plantRecordsProvider = StreamProvider<List<PlantRecord>>((ref) {
  final plotId = ref.watch(currentPlotProvider);
  return PlantRecordRepository.instance.getRecordsForPlotStream(plotId);
});

// ── Species entry mode ────────────────────────────────────────────────────────

enum SpeciesEntryMode { twoDropdown, singleBox }

class SpeciesEntryModeNotifier extends Notifier<SpeciesEntryMode> {
  @override
  SpeciesEntryMode build() {
    _loadFromPrefs();
    return SpeciesEntryMode.singleBox;
  }

  Future<void> _loadFromPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString('species_entry_mode');
    if (stored == SpeciesEntryMode.twoDropdown.name) {
      state = SpeciesEntryMode.twoDropdown;
    }
  }

  Future<void> toggle() async {
    state = state == SpeciesEntryMode.twoDropdown
        ? SpeciesEntryMode.singleBox
        : SpeciesEntryMode.twoDropdown;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('species_entry_mode', state.name);
  }

  /// Sets the entry mode explicitly and persists it (used by the name-recall
  /// sheet, which flips to twoDropdown for a genus pick or singleBox for a
  /// scientific-name pick). No-op when already in [mode].
  Future<void> set(SpeciesEntryMode mode) async {
    if (mode == state) return;
    state = mode;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('species_entry_mode', state.name);
  }
}

final speciesEntryModeProvider =
    NotifierProvider<SpeciesEntryModeNotifier, SpeciesEntryMode>(
  SpeciesEntryModeNotifier.new,
);

/// A one-shot value handed from the name-recall sheet to the live entry widget:
/// the chosen genus (for [SpeciesEntryMode.twoDropdown]) or full scientific
/// name (for [SpeciesEntryMode.singleBox]). The entry widget consumes it on
/// build and clears it back to null so it never re-fires on a later rebuild.
typedef SpeciesEntrySeed = ({SpeciesEntryMode mode, String value});

final speciesEntrySeedProvider = StateProvider<SpeciesEntrySeed?>((ref) => null);

// ── Species search match mode (Starts with / Contains) ────────────────────────

class SpeciesMatchModeNotifier extends Notifier<SpeciesMatchMode> {
  @override
  SpeciesMatchMode build() {
    _loadFromPrefs();
    // Default preserves the historical substring behaviour.
    return SpeciesMatchMode.contains;
  }

  Future<void> _loadFromPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString('species_match_mode');
    if (stored == SpeciesMatchMode.startsWith.name) {
      state = SpeciesMatchMode.startsWith;
    }
  }

  Future<void> set(SpeciesMatchMode mode) async {
    if (mode == state) return;
    state = mode;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('species_match_mode', mode.name);
  }
}

final speciesMatchModeProvider =
    NotifierProvider<SpeciesMatchModeNotifier, SpeciesMatchMode>(
  SpeciesMatchModeNotifier.new,
);

// ── Species list for current project ─────────────────────────────────────────

final currentProjectSpeciesListIdProvider = FutureProvider<int?>((ref) async {
  final projectId = ref.watch(currentProjectProvider);
  if (projectId == null) return null;
  final db = await ref.watch(databaseProvider.future);
  final rows = await db.query('sc_projects',
      columns: ['species_list_id'],
      where: 'id = ?',
      whereArgs: [projectId]);
  return rows.isEmpty ? null : rows.first['species_list_id'] as int?;
});

/// Name of the named species list assigned to the current project, or null
/// when no list is assigned (or the list was soft-deleted).
final currentProjectSpeciesListNameProvider =
    FutureProvider<String?>((ref) async {
  final listId =
      await ref.watch(currentProjectSpeciesListIdProvider.future);
  if (listId == null) return null;
  return SpeciesRepository.instance.getNamedListName(listId);
});

// ── Custom field definitions ──────────────────────────────────────────────────

/// Ticks whenever any repository writes to the database. Cached
/// [FutureProvider]s `ref.watch` this so they rebuild on edits made through a
/// different screen — e.g. recreating a field set's fields must refresh the
/// entry form, which is keyed by field set, not by project save.
final databaseChangeProvider = StreamProvider<void>((ref) {
  return DatabaseChangeNotifier.instance.changes;
});

/// All non-deleted field defs (used by the field set management screen).
final customFieldDefsProvider = FutureProvider<List<CustomFieldDef>>((ref) async {
  ref.watch(databaseChangeProvider);
  final db = await DatabaseHelper.instance.database;
  final rows = await db.query(
    'sc_custom_field_defs',
    where: 'deleted_at IS NULL',
    orderBy: 'display_order ASC',
  );
  return rows.map(CustomFieldDef.fromMap).toList();
});

/// Defs for the field set assigned to [projectId]. Returns [] when the project
/// has no field set assigned, or the project is not found.
final customFieldDefsForProjectProvider =
    FutureProvider.family<List<CustomFieldDef>, int>((ref, projectId) async {
  ref.watch(databaseChangeProvider);
  final db = await DatabaseHelper.instance.database;
  final projectRows = await db.query(
    'sc_projects',
    columns: ['field_set_id'],
    where: 'id = ? AND deleted_at IS NULL',
    whereArgs: [projectId],
    limit: 1,
  );
  if (projectRows.isEmpty) return [];
  final fieldSetId = projectRows.first['field_set_id'] as int?;
  if (fieldSetId == null) return [];
  final rows = await db.query(
    'sc_custom_field_defs',
    where: 'field_set_id = ? AND deleted_at IS NULL',
    whereArgs: [fieldSetId],
    orderBy: 'display_order ASC',
  );
  return rows.map(CustomFieldDef.fromMap).toList();
});
