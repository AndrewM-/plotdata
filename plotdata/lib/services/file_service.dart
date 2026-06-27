import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../providers/database_provider.dart';
import '../repositories/database_helper.dart';
import '../services/crash_log_service.dart';

/// A recently opened project: which .scdb file it lives in plus the project
/// row inside that file. De-duplicated on (filePath, projectId).
class RecentProject {
  final String filePath;
  final String fileName;
  final int projectId;
  final String projectName;
  final String lastOpened; // ISO-8601 UTC

  const RecentProject({
    required this.filePath,
    required this.fileName,
    required this.projectId,
    required this.projectName,
    required this.lastOpened,
  });

  Map<String, dynamic> toJson() => {
        'filePath': filePath,
        'fileName': fileName,
        'projectId': projectId,
        'projectName': projectName,
        'lastOpened': lastOpened,
      };

  factory RecentProject.fromJson(Map<String, dynamic> json) => RecentProject(
        filePath: json['filePath'] as String,
        fileName: json['fileName'] as String,
        projectId: json['projectId'] as int,
        projectName: json['projectName'] as String,
        lastOpened: json['lastOpened'] as String,
      );
}

class FileService {
  static final FileService instance = FileService._();
  FileService._();

  static const _recentProjectsKey = 'recent_projects';
  static const _strandedMigrationKey = 'stranded_migration_done';
  static const _allFilesPromptedKey = 'all_files_access_prompted';

  static const _publicProjectsPath = '/storage/emulated/0/plotdata/projects';
  static const _publicPhotosPath = '/storage/emulated/0/plotdata/photos';

  /// Shows the system file picker and validates the selected file.
  /// Returns the path on success, null if cancelled or invalid.
  Future<String?> openScdbFile(BuildContext context, WidgetRef ref) async {
    // Derive the best initial directory: most-recent project's file parent → PlotData folder → none.
    String? initialDir;
    final recent = await getRecentProjects();
    if (recent.isNotEmpty) {
      initialDir = File(recent.first.filePath).parent.path;
    } else {
      if (Directory(_publicProjectsPath).existsSync()) {
        initialDir = _publicProjectsPath;
      }
    }

    FilePickerResult? result;
    try {
      result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['scdb'],
        initialDirectory: initialDir,
      );
    } catch (e) {
      if (context.mounted) _showError(context, 'Could not open file picker: $e');
      return null;
    }

    if (result == null || result.files.isEmpty) return null;
    final path = result.files.single.path;
    if (path == null) return null;

    if (!context.mounted) return null;
    return openFromPath(context, ref, path);
  }

  /// Validates an already-known path and activates it as the current database.
  /// Used for both direct opens and recent-project taps.
  Future<String?> openFromPath(
      BuildContext context, WidgetRef ref, String path) async {
    Database? db;
    try {
      if (!File(path).existsSync()) {
        throw 'File not found: $path';
      }

      try {
        db = await openDatabase(path, onConfigure: (d) async {
          await d.execute('PRAGMA foreign_keys = ON;');
        });
      } on DatabaseException catch (e) {
        throw 'This file is not a valid database: $e';
      }

      // sc_metadata must exist
      final metaTables = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' AND name='sc_metadata'",
      );
      if (metaTables.isEmpty) {
        throw 'Incompatible file: sc_metadata table not found';
      }

      // schema_version must be >= 4 (migrations are additive; _migrate() upgrades on open)
      final versionRows =
          await db.query('sc_metadata', where: "key = 'schema_version'");
      final version = versionRows.isNotEmpty
          ? int.tryParse(versionRows.first['value'] as String? ?? '')
          : null;
      if (version == null || version < 4) {
        throw 'Incompatible file: schema version must be 4 or higher (found ${version ?? "none"})';
      }

      // sc_species_list must exist (may be empty — user can import later)
      final speciesTables = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' AND name='sc_species_list'",
      );
      if (speciesTables.isEmpty) {
        throw 'Incompatible file: sc_species_list table not found';
      }

      // sc_projects must exist
      final projectTables = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' AND name='sc_projects'",
      );
      if (projectTables.isEmpty) {
        throw 'Incompatible file: sc_projects table not found';
      }

      // Update last_modified_at
      final now = DateTime.now().toUtc().toIso8601String();
      await db.insert(
        'sc_metadata',
        {'key': 'last_modified_at', 'value': now},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

      await db.close();
      db = null;

      // Swap DatabaseHelper to the new path
      await DatabaseHelper.instance.close();
      DatabaseHelper.instance.setPath(path);

      // Reset and invalidate all Riverpod state that depends on the database.
      // databaseProvider caches the resolved Database handle; without
      // invalidating it here it would keep serving the just-closed connection
      // from the previous open, so currentProjectSpeciesListIdProvider (which
      // queries through it) resolves to null and the species search comes up
      // empty after re-opening a file from the File Hub.
      ref.invalidate(databaseProvider);
      ref.read(currentFileProvider.notifier).state = path;
      ref.read(currentProjectProvider.notifier).state = null;
      ref.read(currentPlotProvider.notifier).state = null;
      ref.invalidate(projectsProvider);
      ref.invalidate(projectsWithStatsProvider);
      ref.invalidate(plotsProvider);
      ref.invalidate(plotsWithStatsProvider);
      ref.invalidate(plantRecordsProvider);

      return path;
    } catch (e) {
      await db?.close();
      if (context.mounted) _showError(context, e.toString());
      return null;
    }
  }

  void _showError(BuildContext context, String message) {
    if (!context.mounted) return;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cannot open file'),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  // ── Recent projects ─────────────────────────────────────────────────────────

  /// Records that [projectId] in [filePath] was opened. Most recent first,
  /// at most 5 entries, de-duplicated on (filePath, projectId). Refreshes the
  /// stored project name when it has changed.
  Future<void> addRecentProject({
    required String filePath,
    required int projectId,
    required String projectName,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final current = await getRecentProjects();
    final updated = [
      RecentProject(
        filePath: filePath,
        fileName: _basename(filePath),
        projectId: projectId,
        projectName: projectName,
        lastOpened: now,
      ),
      ...current.where(
          (e) => !(e.filePath == filePath && e.projectId == projectId)),
    ].take(5).toList();
    await _saveRecentProjects(updated);
  }

  Future<void> removeRecentProject(String filePath, int projectId) async {
    final current = await getRecentProjects();
    final updated = current
        .where((e) => !(e.filePath == filePath && e.projectId == projectId))
        .toList();
    await _saveRecentProjects(updated);
  }

  /// Drops every recent entry pointing at [filePath] (a file may back several
  /// projects). Used after the file itself is deleted.
  Future<void> removeRecentByPath(String filePath) async {
    final current = await getRecentProjects();
    final updated = current.where((e) => e.filePath != filePath).toList();
    await _saveRecentProjects(updated);
  }

  /// Permanently deletes the `.scdb` at [path] and its `-wal`/`-shm` sidecars,
  /// then drops its recent-list entries. If it was the active database, closes
  /// it and clears [currentFileProvider] first so nothing keeps writing to a
  /// file that no longer exists. Lets a user remove a stale duplicate that the
  /// recents list has flagged. Throws [DatabaseWriteException] if the main file
  /// cannot be deleted.
  Future<void> deleteScdbFile(WidgetRef ref, String path) async {
    if (DatabaseHelper.instance.openPath == path) {
      await DatabaseHelper.instance.close();
      DatabaseHelper.instance.setPath(null);
      ref.read(currentFileProvider.notifier).state = null;
    }
    for (final suffix in ['', '-wal', '-shm']) {
      final f = File('$path$suffix');
      if (!f.existsSync()) continue;
      try {
        await f.delete();
      } on FileSystemException catch (e, st) {
        await CrashLogService.instance.logError('deleteScdbFile', e, st);
        // Only the main database file is fatal; a stuck sidecar is harmless.
        if (suffix.isEmpty) {
          throw DatabaseWriteException('Could not delete file: $e');
        }
      }
    }
    await removeRecentByPath(path);
  }

  Future<List<RecentProject>> getRecentProjects() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_recentProjectsKey);
    if (raw == null) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((e) => RecentProject.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> _saveRecentProjects(List<RecentProject> entries) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _recentProjectsKey,
      jsonEncode(entries.map((e) => e.toJson()).toList()),
    );
  }

  /// Re-points recent-project entries from [oldPath] to [newPath] after a
  /// file has been moved.
  Future<void> _updateRecentProjectPaths(String oldPath, String newPath) async {
    final current = await getRecentProjects();
    final updated = current
        .map((e) => e.filePath == oldPath
            ? RecentProject(
                filePath: newPath,
                fileName: _basename(newPath),
                projectId: e.projectId,
                projectName: e.projectName,
                lastOpened: e.lastOpened,
              )
            : e)
        .toList();
    await _saveRecentProjects(updated);
  }

  static String _basename(String path) =>
      path.replaceAll('\\', '/').split('/').last;

  // ── File creation ───────────────────────────────────────────────────────────

  /// Creates a new blank .scdb file, activates it, and returns its path.
  /// Saves to /storage/emulated/0/plotdata/projects/ (USB-visible) when the
  /// "All files access" permission is granted, falling back to the app
  /// documents directory with a warning snackbar.
  /// Returns null if the user cancels or an error occurs.
  Future<String?> createNewScdbFile(BuildContext context, WidgetRef ref) async {
    final name = await _showFilenameDialog(context);
    if (name == null || name.isEmpty) return null;
    if (!context.mounted) return null;

    final filename = name.endsWith('.scdb') ? name : '$name.scdb';
    final projectsDir = Directory(_publicProjectsPath);
    final exportDir = Directory('/storage/emulated/0/plotdata/export');

    // Try public external storage (requires MANAGE_EXTERNAL_STORAGE on API 30+).
    final String filePath;
    bool usedPublic = false;
    var publicPath = await _resolvePublicPath(context, projectsDir, filename);

    // No "All files access": don't silently drop the file into app-private
    // storage — that's the source of confusing same-named duplicates (and the
    // copy is lost on uninstall and invisible over USB). Warn first, offering to
    // grant access and retry, or to save privately deliberately.
    if (publicPath == null && context.mounted) {
      final decision = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Save to app-private storage?'),
          content: const Text(
            'Without "All files access" this file is saved to app-private '
            'storage. It will not be visible over USB, will be lost if the app '
            'is uninstalled or updated, and can create confusing same-named '
            'copies.\n\nGrant access to save it to shared storage instead?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop('cancel'),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop('private'),
              child: const Text('Save privately'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop('grant'),
              child: const Text('Grant access'),
            ),
          ],
        ),
      );
      if (decision == null || decision == 'cancel') return null;
      if (decision == 'grant' && context.mounted) {
        final granted = await ensureAllFilesAccess(context, forcePrompt: true);
        if (granted && context.mounted) {
          publicPath = await _resolvePublicPath(context, projectsDir, filename);
        }
      }
    }

    if (publicPath != null) {
      // Also ensure the sibling export dir exists for future use.
      try { await exportDir.create(recursive: true); } catch (_) {}
      filePath = publicPath;
      usedPublic = true;
    } else {
      // Fallback: app-private documents directory (user was warned above).
      final appDir = await getApplicationDocumentsDirectory();
      filePath = p.join(appDir.path, filename);
    }

    // Log the actual resolved path so the user can verify it via the crash log.
    await CrashLogService.instance
        .logInfo('createNewScdbFile', 'Resolved path: $filePath (public=$usedPublic)');

    if (File(filePath).existsSync()) {
      if (context.mounted) {
        _showError(context,
            'A file named "$filename" already exists at ${usedPublic ? projectsDir.path : 'app storage'}');
      }
      return null;
    }

    try {
      final db = await openDatabase(
        filePath,
        onConfigure: (d) async {
          await d.execute('PRAGMA foreign_keys = ON;');
        },
      );
      await DatabaseHelper.createSchema(db);
      await db.rawQuery('PRAGMA journal_mode = WAL;');
      await db.close();
    } catch (e) {
      if (context.mounted) _showError(context, 'Could not create file: $e');
      return null;
    }

    // Activate the new file.
    await DatabaseHelper.instance.close();
    DatabaseHelper.instance.setPath(filePath);
    // Invalidate databaseProvider so it re-resolves the new connection (see
    // openFromPath); the rest depends on it.
    ref.invalidate(databaseProvider);
    ref.read(currentFileProvider.notifier).state = filePath;
    ref.read(currentProjectProvider.notifier).state = null;
    ref.read(currentPlotProvider.notifier).state = null;
    ref.invalidate(projectsProvider);
    ref.invalidate(projectsWithStatsProvider);
    ref.invalidate(plotsProvider);
    ref.invalidate(plotsWithStatsProvider);
    ref.invalidate(plantRecordsProvider);

    return filePath;
  }

  /// Checks/requests "All files access" and returns whether it is granted.
  ///
  /// On API 30+ Permission.manageExternalStorage.request() opens the system
  /// "All files access" settings page; the user must toggle PlotData on and
  /// return. An explanatory dialog is shown before triggering it.
  /// Used by the new-file flow and the About screen's Storage access row.
  Future<bool> ensureAllFilesAccess(BuildContext context,
      {bool forcePrompt = false}) async {
    try {
      var status = await Permission.manageExternalStorage.status;
      if (status.isGranted) return true;

      // The permission was already requested once and not granted. Don't
      // re-prompt on every new-file creation — fall back to app-private
      // storage silently. The About screen passes forcePrompt:true so the
      // user can still grant it deliberately later.
      final prefs = await SharedPreferences.getInstance();
      final alreadyPrompted = prefs.getBool(_allFilesPromptedKey) ?? false;
      if (alreadyPrompted && !forcePrompt) return false;

      if (!context.mounted) return false;
      final proceed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('All files access'),
          content: const Text(
            'PlotData needs "All files access" so your .scdb files are '
            'saved to Internal storage\\plotdata\\projects and visible over '
            'USB. Android will open a settings page — turn the permission '
            'on and come back.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Not now'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Continue'),
            ),
          ],
        ),
      );
      // Remember that we asked, regardless of the choice, so a decline doesn't
      // turn into a per-file-creation flood of prompts.
      await prefs.setBool(_allFilesPromptedKey, true);
      if (proceed != true) return false;
      status = await Permission.manageExternalStorage.request();
      return status.isGranted;
    } catch (_) {
      return false;
    }
  }

  /// Resolves the shared-storage directory for a new [subDir] ('sites' or
  /// 'records') photo belonging to [projectName], creating it. Layout:
  /// `/storage/emulated/0/plotdata/photos/<project>/<subDir>`, so photos are
  /// accessible over USB and survive a reinstall (unlike app-private storage).
  /// Returns null when "All files access" is not granted, so the caller can
  /// fall back to app-private storage. Only checks the permission status — it
  /// never prompts, so taking a photo can't trigger a settings dialog.
  Future<String?> resolvePhotoDir(String projectName, String subDir) async {
    final base = await resolveProjectPhotoDir(projectName);
    if (base == null) return null;
    try {
      final dir = Directory(p.join(base, subDir));
      await dir.create(recursive: true);
      return dir.path;
    } catch (_) {
      return null;
    }
  }

  /// Resolves the per-project base photo directory in shared storage
  /// (`/storage/emulated/0/plotdata/photos/<project>`), creating it. This is the
  /// folder that holds the `sites/` and `records/` sub-folders and the project's
  /// HTML report. Returns null when "All files access" is not granted; checks
  /// the permission status only and never prompts.
  Future<String?> resolveProjectPhotoDir(String projectName) async {
    try {
      if (!(await Permission.manageExternalStorage.status).isGranted) {
        return null;
      }
      final dir =
          Directory(p.join(_publicPhotosPath, _safeFolderName(projectName)));
      await dir.create(recursive: true);
      return dir.path;
    } catch (_) {
      return null;
    }
  }

  /// Makes [name] usable as a single folder name: replaces path-illegal
  /// characters with '_' and drops trailing dots/spaces (which Android/FAT
  /// reject). Falls back to a placeholder when nothing usable remains.
  static String _safeFolderName(String name) {
    final cleaned = name
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
        .trim()
        .replaceAll(RegExp(r'\.+$'), '')
        .trim();
    return cleaned.isEmpty ? 'Unnamed project' : cleaned;
  }

  /// Checks/requests "All files access", creates [dir], and returns the full
  /// file path. Returns null if permission is denied or [dir] cannot be created.
  Future<String?> _resolvePublicPath(
      BuildContext context, Directory dir, String filename) async {
    try {
      if (!await ensureAllFilesAccess(context)) return null;
      await dir.create(recursive: true);
      return p.join(dir.path, filename);
    } catch (_) {
      return null;
    }
  }

  /// One-time offer to move .scdb files (plus -wal/-shm sidecars) stranded in
  /// the app-private documents directory into shared storage, updating
  /// recent-project entries to the new paths. Silent when nothing is stranded.
  /// Callers must ensure "All files access" is granted first.
  Future<void> offerStrandedMigration(BuildContext context, WidgetRef ref,
      {Directory? destDir}) async {
    destDir ??= Directory(_publicProjectsPath);
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_strandedMigrationKey) == true) return;

      final appDir = await getApplicationDocumentsDirectory();
      final stranded = appDir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.toLowerCase().endsWith('.scdb'))
          .toList();
      if (stranded.isEmpty) {
        await prefs.setBool(_strandedMigrationKey, true);
        return;
      }

      if (!context.mounted) return;
      final names = stranded.map((f) => p.basename(f.path)).join('\n');
      final move = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Move existing files?'),
          content: Text(
            'Move ${stranded.length} existing file(s) to '
            'Internal storage\\plotdata\\projects?\n\n$names',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Not now'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Move'),
            ),
          ],
        ),
      );
      await prefs.setBool(_strandedMigrationKey, true);
      if (move != true) return;

      await destDir.create(recursive: true);
      var moved = 0;
      for (final f in stranded) {
        final dest = p.join(destDir.path, p.basename(f.path));
        if (File(dest).existsSync()) {
          await CrashLogService.instance.logInfo('strandedMigration',
              'Skipped ${f.path}: $dest already exists');
          continue;
        }
        final wasOpen = DatabaseHelper.instance.openPath == f.path;
        try {
          // Close the database before moving its files out from under it.
          if (wasOpen) await DatabaseHelper.instance.close();
          for (final suffix in ['', '-wal', '-shm']) {
            final src = File('${f.path}$suffix');
            if (!src.existsSync()) continue;
            try {
              await src.rename('$dest$suffix');
            } on FileSystemException {
              // Cross-device move: copy then delete.
              await src.copy('$dest$suffix');
              await src.delete();
            }
          }
          await _updateRecentProjectPaths(f.path, dest);
          if (wasOpen) {
            // Re-open lazily from the new path.
            DatabaseHelper.instance.setPath(dest);
            ref.read(currentFileProvider.notifier).state = dest;
          }
          moved++;
        } catch (e, st) {
          await CrashLogService.instance.logError('strandedMigration', e, st);
        }
      }
      if (moved > 0 && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
                'Moved $moved file(s) to Internal storage\\plotdata\\projects'),
          ),
        );
      }
    } catch (e, st) {
      await CrashLogService.instance.logError('strandedMigration', e, st);
    }
  }

  Future<String?> _showFilenameDialog(BuildContext context) async {
    final controller = TextEditingController(text: 'fieldwork');
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New file'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(
            labelText: 'File name',
            suffixText: '.scdb',
            border: OutlineInputBorder(),
          ),
          autofocus: true,
          textCapitalization: TextCapitalization.none,
          onSubmitted: (v) => Navigator.of(ctx).pop(v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: const Text('Create'),
          ),
        ],
      ),
    );
  }
}
