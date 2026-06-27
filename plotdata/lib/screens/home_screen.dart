import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../providers/database_provider.dart';
import '../screen_accents.dart';
import '../repositories/project_repository.dart';
import '../services/app_info.dart';
import '../services/file_service.dart';
import '../widgets/crash_log_dialog.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  List<RecentProject> _recentProjects = [];
  String _version = '';
  final _dateFormat = DateFormat('dd MMM yyyy HH:mm');

  @override
  void initState() {
    super.initState();
    _loadRecent();
    _loadVersion();
  }

  Future<void> _loadRecent() async {
    final projects = await FileService.instance.getRecentProjects();
    if (mounted) setState(() => _recentProjects = projects);
  }

  Future<void> _loadVersion() async {
    final version = await AppInfo.instance.version;
    if (mounted) setState(() => _version = version);
  }

  Future<void> _openFile() async {
    final path = await FileService.instance.openScdbFile(context, ref);
    if (path == null || !mounted) return;
    context.push('/projects');
  }

  Future<void> _createNewFile() async {
    final path = await FileService.instance.createNewScdbFile(context, ref);
    if (path == null || !mounted) return;
    await _loadRecent();
    if (!mounted) return;
    final isPrivate = !path.startsWith('/storage/emulated/0/plotdata/projects/');
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          isPrivate
              ? 'Saved to $path\nCheck crash log if file not visible via USB.'
              : 'Saved to $path',
        ),
        duration: const Duration(seconds: 8),
      ),
    );
    // Land on the project list (consistent with opening an existing file), so
    // the user can create their first project via the + button instead of
    // dead-ending on the Import Species screen.
    context.push('/projects');
  }

  Future<void> _importSpecies() async {
    if (ref.read(currentFileProvider) == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Open a .scdb file first to import species.')),
      );
      return;
    }
    if (mounted) context.push('/import-species');
  }

  Future<void> _openRecentProject(RecentProject entry) async {
    if (!File(entry.filePath).existsSync()) {
      // Never remove silently — always ask first (user preference).
      final remove = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('File not found'),
          content: Text(
            '"${entry.fileName}" could not be found at its saved location.\n\n'
            'Remove "${entry.projectName}" from the recent projects list?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Keep'),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Remove'),
            ),
          ],
        ),
      );
      if (remove == true && mounted) {
        await FileService.instance
            .removeRecentProject(entry.filePath, entry.projectId);
        await _loadRecent();
      }
      return;
    }

    final path =
        await FileService.instance.openFromPath(context, ref, entry.filePath);
    if (path == null || !mounted) return;

    // The file opened, but the project may have been deleted since.
    final project =
        await ProjectRepository.instance.getProjectById(entry.projectId);
    if (!mounted) return;
    if (project == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Project no longer exists in this file')),
      );
      await FileService.instance
          .removeRecentProject(entry.filePath, entry.projectId);
      await _loadRecent();
      if (mounted) context.push('/projects');
      return;
    }

    ref.read(currentProjectProvider.notifier).state = entry.projectId;
    // Refresh lastOpened and pick up any rename.
    await FileService.instance.addRecentProject(
      filePath: path,
      projectId: entry.projectId,
      projectName: project.projectName,
    );
    await _loadRecent();
    // Push the project list under the site list so backing out of the site
    // list returns to the project list, not all the way to the File Hub.
    if (mounted) {
      context.push('/projects');
      context.push('/projects/${entry.projectId}/sites');
    }
  }

  /// Long-press actions for a recent entry: open it, drop it from the list
  /// (sidestep a duplicate), or delete the file from the device (fix it).
  Future<void> _showRecentOptions(RecentProject entry) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(entry.projectName,
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 2),
                  Text(entry.filePath,
                      style:
                          const TextStyle(fontSize: 12, color: Colors.grey)),
                ],
              ),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.folder_open_outlined),
              title: const Text('Open'),
              onTap: () => Navigator.of(ctx).pop('open'),
            ),
            ListTile(
              leading: const Icon(Icons.playlist_remove),
              title: const Text('Remove from list'),
              subtitle: const Text('Leaves the file on the device'),
              onTap: () => Navigator.of(ctx).pop('remove'),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.red),
              title: const Text('Delete file from device…',
                  style: TextStyle(color: Colors.red)),
              onTap: () => Navigator.of(ctx).pop('delete'),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    switch (action) {
      case 'open':
        await _openRecentProject(entry);
      case 'remove':
        await FileService.instance
            .removeRecentProject(entry.filePath, entry.projectId);
        await _loadRecent();
      case 'delete':
        await _confirmDeleteFile(entry);
    }
  }

  Future<void> _confirmDeleteFile(RecentProject entry) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete file?'),
        content: Text(
          'Permanently delete this database file (and its working files) from '
          'the device? This cannot be undone.\n\n'
          '${entry.fileName}\nLocation: ${entry.filePath}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      await FileService.instance.deleteScdbFile(ref, entry.filePath);
      await _loadRecent();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Deleted ${entry.fileName}')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not delete: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentFile = ref.watch(currentFileProvider);
    final fileName = currentFile?.replaceAll('\\', '/').split('/').last;

    // Flag a recent only when its filename exists at two or more *different*
    // paths — the trap that lets data land in a stale copy. A single file that
    // backs several projects shares one path, so it must NOT be flagged; hence
    // we track the set of distinct paths per filename, not a raw count.
    final pathsByName = <String, Set<String>>{};
    for (final e in _recentProjects) {
      (pathsByName[e.fileName.toLowerCase()] ??= <String>{}).add(e.filePath);
    }

    return Scaffold(
      backgroundColor: kScaffoldCream,
      appBar: AppBar(
        backgroundColor: kScaffoldCream,
        elevation: 0,
        scrolledUnderElevation: 0,
        actions: [
          PopupMenuButton<_HomeMenuAction>(
            onSelected: (action) {
              switch (action) {
                case _HomeMenuAction.speciesLists:
                  if (ref.read(currentFileProvider) == null) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                          content: Text('Open a .scdb file first.')),
                    );
                    return;
                  }
                  context.push('/species-lists');
                case _HomeMenuAction.nameConfidenceOptions:
                  context.push('/name-confidence-options');
                case _HomeMenuAction.about:
                  context.push('/about');
              }
            },
            itemBuilder: (ctx) => const [
              PopupMenuItem(
                value: _HomeMenuAction.speciesLists,
                child: Text('Species lists'),
              ),
              PopupMenuItem(
                value: _HomeMenuAction.nameConfidenceOptions,
                child: Text('Name-confidence options'),
              ),
              PopupMenuItem(
                value: _HomeMenuAction.about,
                child: Text('About'),
              ),
            ],
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Text(
                      'PlotData',
                      style: TextStyle(
                        fontSize: 48,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _version.isEmpty ? '' : 'v$_version',
                      style: const TextStyle(fontSize: 16),
                    ),
                    if (fileName != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        fileName,
                        style: const TextStyle(fontSize: 13),
                      ),
                    ],
                    const SizedBox(height: 48),
                    ElevatedButton(
                      onPressed: _openFile,
                      child: const Text('Open .scdb file'),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton(
                      onPressed: _createNewFile,
                      child: const Text('New .scdb file'),
                    ),
                    const SizedBox(height: 12),
                    TextButton(
                      onPressed: _importSpecies,
                      child: const Text('Import species list'),
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Recent Projects',
                    style: TextStyle(fontSize: 14),
                  ),
                  const SizedBox(height: 8),
                  if (_recentProjects.isEmpty)
                    const Text(
                      'No recent projects',
                      style: TextStyle(fontSize: 14),
                    )
                  else
                    ..._recentProjects.map(
                      (entry) => _RecentProjectTile(
                        entry: entry,
                        dateFormat: _dateFormat,
                        isDuplicateName:
                            (pathsByName[entry.fileName.toLowerCase()]?.length ??
                                    0) >
                                1,
                        onTap: () => _openRecentProject(entry),
                        onLongPress: () => _showRecentOptions(entry),
                      ),
                    ),
                  const SizedBox(height: 16),
                  Center(
                    child: TextButton(
                      onPressed: () => showCrashLogDialog(context),
                      child: const Text(
                        'View crash log',
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum _HomeMenuAction { speciesLists, nameConfidenceOptions, about }

class _RecentProjectTile extends StatelessWidget {
  final RecentProject entry;
  final DateFormat dateFormat;

  /// True when another recent entry has the same filename in a different folder.
  /// Surfaced as a warning so the user doesn't open a stale same-named copy.
  final bool isDuplicateName;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  const _RecentProjectTile({
    required this.entry,
    required this.dateFormat,
    required this.isDuplicateName,
    required this.onTap,
    required this.onLongPress,
  });

  /// A human-readable location for [path] so two same-named files in different
  /// folders are distinguishable: shared (USB-visible) storage vs the app's
  /// private storage vs some other folder.
  static String _locationLabel(String path) {
    final norm = path.replaceAll('\\', '/');
    if (norm.startsWith('/storage/emulated/0/plotdata/projects/')) {
      return 'Shared · plotdata/projects';
    }
    if (norm.contains('/Android/data/')) {
      return 'App-private storage';
    }
    final i = norm.lastIndexOf('/');
    return i > 0 ? norm.substring(0, i) : norm;
  }

  @override
  Widget build(BuildContext context) {
    final lastOpened = DateTime.tryParse(entry.lastOpened)?.toLocal();
    final displayDate = lastOpened != null ? dateFormat.format(lastOpened) : '';
    final subtitle =
        displayDate.isEmpty ? entry.fileName : '${entry.fileName} · $displayDate';
    final location = _locationLabel(entry.filePath);
    final warnColor = Theme.of(context).colorScheme.error;

    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              isDuplicateName ? Icons.warning_amber_rounded : Icons.folder_outlined,
              size: 18,
              color: isDuplicateName ? warnColor : null,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.projectName,
                    style: const TextStyle(fontSize: 14),
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    subtitle,
                    style: const TextStyle(fontSize: 12),
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    location,
                    style: TextStyle(
                      fontSize: 11,
                      color: isDuplicateName ? warnColor : Colors.grey,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (isDuplicateName)
                    Text(
                      'Same filename in another folder — check this is the live copy',
                      style: TextStyle(fontSize: 11, color: warnColor),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
