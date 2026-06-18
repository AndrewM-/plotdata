import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:permission_handler/permission_handler.dart';

import '../providers/database_provider.dart';
import '../screen_accents.dart';
import '../repositories/database_helper.dart';
import '../services/app_info.dart';
import '../services/crash_log_service.dart';
import '../services/file_service.dart';
import '../widgets/crash_log_dialog.dart';

/// The app's own licence, shown verbatim from the About screen. Matches the
/// LICENSE file at the repository root.
const String _mitLicenceText = '''
MIT License

Copyright (c) 2026 Andrew Mitchell

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.''';

class AboutScreen extends ConsumerStatefulWidget {
  const AboutScreen({super.key});

  @override
  ConsumerState<AboutScreen> createState() => _AboutScreenState();
}

class _AboutScreenState extends ConsumerState<AboutScreen> {
  String _appName = 'PlotData';
  String _version = '';
  String _buildNumber = '';
  bool? _storageGranted;
  int? _dbSizeBytes;
  bool _compacting = false;

  @override
  void initState() {
    super.initState();
    _loadInfo();
  }

  Future<void> _loadInfo() async {
    final appName = await AppInfo.instance.appName;
    final version = await AppInfo.instance.version;
    final buildNumber = await AppInfo.instance.buildNumber;
    bool? storageGranted;
    try {
      storageGranted =
          (await Permission.manageExternalStorage.status).isGranted;
    } catch (_) {
      // Permission plugin unavailable (e.g. desktop) — leave unknown.
    }
    final dbSize = await _currentDbSize();
    if (mounted) {
      setState(() {
        _appName = appName;
        _version = version;
        _buildNumber = buildNumber;
        _storageGranted = storageGranted;
        _dbSizeBytes = dbSize;
      });
    }
  }

  /// On-disk size of the open .scdb file, or null when no file is open or it
  /// can't be read.
  Future<int?> _currentDbSize() async {
    final path = ref.read(currentFileProvider);
    if (path == null) return null;
    try {
      return await File(path).length();
    } catch (_) {
      return null;
    }
  }

  static String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  /// Confirms, then VACUUMs the open database to reclaim free space (soft-
  /// deleted records are kept). Reports how much the file shrank.
  Future<void> _compactDatabase() async {
    if (_compacting) return;
    final path = ref.read(currentFileProvider);
    if (path == null) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Compact database?'),
        content: const Text(
          'Reclaims unused space left behind by re-imported species lists and '
          'edits. Removed (soft-deleted) records are kept and stay '
          'recoverable. This may take a moment on a large file.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Compact'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() => _compacting = true);
    int? before;
    int? after;
    try {
      before = await _currentDbSize();
      await DatabaseHelper.instance.vacuum();
      after = await _currentDbSize();
    } catch (e, st) {
      await CrashLogService.instance.logError('AboutScreen._compactDatabase', e, st);
      if (mounted) {
        setState(() => _compacting = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Compact failed: $e')),
        );
      }
      return;
    }

    if (!mounted) return;
    setState(() {
      _compacting = false;
      _dbSizeBytes = after;
    });
    final freed = (before != null && after != null) ? before - after : 0;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(freed > 0
            ? 'Database compacted — freed ${_formatBytes(freed)}.'
            : 'Database compacted — already compact.'),
      ),
    );
  }

  void _showLicence() {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('MIT License'),
        content: const SingleChildScrollView(
          child: Text(_mitLicenceText, style: TextStyle(fontSize: 13)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _grantStorageAccess() async {
    final granted = await FileService.instance
        .ensureAllFilesAccess(context, forcePrompt: true);
    if (granted && mounted) {
      await FileService.instance.offerStrandedMigration(context, ref);
    }
    if (mounted) await _loadInfo();
  }

  @override
  Widget build(BuildContext context) {
    final currentFile = ref.watch(currentFileProvider);
    final versionText = _buildNumber.isNotEmpty
        ? 'v$_version (build $_buildNumber)'
        : 'v$_version';

    return Scaffold(
      backgroundColor: kScaffoldCream,
      appBar: AppBar(
        title: const Text('About'),
        backgroundColor: kProjectsAccent,
        foregroundColor: Colors.white,
      ),
      body: ListView(
        children: [
          ListTile(
            leading: const Icon(Icons.info_outline),
            title: Text(_appName),
            subtitle: Text(versionText),
          ),
          ListTile(
            leading: const Icon(Icons.rocket_launch_outlined),
            title: const Text('Quick Start Guide'),
            subtitle: const Text('A one-page walkthrough to get recording'),
            onTap: () => context.push('/quick-start'),
          ),
          ListTile(
            leading: const Icon(Icons.menu_book_outlined),
            title: const Text('User Manual'),
            subtitle: const Text('Full guide — available offline in the field'),
            onTap: () => context.push('/manual'),
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.schema_outlined),
            title: const Text('Schema version'),
            subtitle: Text('$kSchemaVersion'),
          ),
          ListTile(
            leading: const Icon(Icons.insert_drive_file_outlined),
            title: const Text('Current file'),
            subtitle: Text(currentFile ?? 'No file open'),
          ),
          ListTile(
            leading: const Icon(Icons.sd_storage_outlined),
            title: const Text('Storage access'),
            subtitle: Text(switch (_storageGranted) {
              true =>
                'Granted — files saved to Internal storage\\plotdata\\projects',
              false =>
                'Not granted — files saved to app-private storage (not '
                    'visible over USB). Tap to grant.',
              null => 'Checking…',
            }),
            onTap: _storageGranted == false ? _grantStorageAccess : null,
          ),
          ListTile(
            leading: const Icon(Icons.cleaning_services_outlined),
            title: const Text('Compact database'),
            subtitle: Text(_compacting
                ? 'Compacting…'
                : currentFile == null
                    ? 'Open a file to compact it'
                    : _dbSizeBytes != null
                        ? 'Current size ${_formatBytes(_dbSizeBytes!)} — tap to '
                            'reclaim unused space'
                        : 'Tap to reclaim unused space'),
            trailing: _compacting
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : null,
            onTap: (currentFile == null || _compacting) ? null : _compactDatabase,
          ),
          ListTile(
            leading: const Icon(Icons.bug_report_outlined),
            title: const Text('Crash log'),
            subtitle: const Text('View recent errors'),
            onTap: () => showCrashLogDialog(context),
          ),
          const ListTile(
            leading: Icon(Icons.person_outline),
            title: Text('Author'),
            subtitle: Text('Andrew Mitchell'),
          ),
          ListTile(
            leading: const Icon(Icons.description_outlined),
            title: const Text('Licence'),
            subtitle: const Text('MIT License — tap to view'),
            onTap: _showLicence,
          ),
          // Plain-language summary of the MIT "AS IS / no warranty" clause —
          // visible here so it is actually read, plus a backup nudge (the real
          // risk for a field data tool is data loss). De-emphasised on purpose.
          ListTile(
            leading: Icon(
              Icons.warning_amber_outlined,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            title: const Text('Disclaimer'),
            subtitle: Text(
              'Provided as free, open-source software with no warranty — use at '
              'your own risk. Always keep backups of your survey data.',
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
