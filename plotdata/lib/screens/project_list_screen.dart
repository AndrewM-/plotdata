import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import '../providers/database_provider.dart';
import '../screen_accents.dart';
import '../repositories/project_repository.dart';
import '../models/project.dart';
import '../services/backup_service.dart';
import '../services/crash_log_service.dart';
import '../services/file_service.dart';

class ProjectListScreen extends ConsumerWidget {
  const ProjectListScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final projectsAsync = ref.watch(projectsWithStatsProvider);
    final currentFile = ref.watch(currentFileProvider);
    final filename = currentFile != null ? p.basename(currentFile) : null;

    return Scaffold(
      backgroundColor: kScaffoldCream,
      appBar: AppBar(
        backgroundColor: kProjectsAccent,
        foregroundColor: Colors.white,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Projects'),
            if (filename != null)
              Text(
                filename,
                style: const TextStyle(fontSize: 12, color: Colors.white70),
              ),
          ],
        ),
        leading: BackButton(onPressed: () => context.go('/')),
        actions: [
          IconButton(
            icon: const Icon(Icons.backup_outlined),
            tooltip: 'Backup / Export',
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              builder: (_) => const _BackupBottomSheet(),
            ),
          ),
        ],
      ),
      body: projectsAsync.when(
        data: (projects) => projects.isEmpty
            ? const Center(child: Text('No projects yet. Tap + to create one.'))
            : ListView.builder(
                itemCount: projects.length,
                itemBuilder: (context, index) {
                  final item = projects[index];
                  return _ProjectTile(item: item);
                },
              ),
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error: $e')),
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => context.push('/projects/new'),
        tooltip: 'Add new project',
        backgroundColor: kProjectsAccent,
        foregroundColor: Colors.white,
        child: const Icon(Icons.add, semanticLabel: 'Add new project'),
      ),
    );
  }
}

// ── Backup bottom sheet ───────────────────────────────────────────────────────

class _BackupBottomSheet extends StatefulWidget {
  const _BackupBottomSheet();

  @override
  State<_BackupBottomSheet> createState() => _BackupBottomSheetState();
}

class _BackupBottomSheetState extends State<_BackupBottomSheet> {
  BackupStats? _stats;
  bool _loadingStats = true;
  bool _building = false;
  bool _isFinal = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadStats();
  }

  Future<void> _loadStats() async {
    try {
      final stats = await BackupService.instance.computeStats();
      if (mounted) setState(() { _stats = stats; _loadingStats = false; });
    } catch (e) {
      if (mounted) setState(() { _loadingStats = false; _error = e.toString(); });
    }
  }

  Future<void> _buildAndShare() async {
    setState(() { _building = true; _error = null; });
    try {
      final zipPath = await BackupService.instance.createBackupZip(isFinal: _isFinal);
      await BackupService.instance.shareBackupViaEmail(zipPath, isFinal: _isFinal);
    } catch (e, st) {
      await CrashLogService.instance.logError('createBackupZip', e, st);
      if (mounted) setState(() { _error = '$e\n\n$st'; });
    } finally {
      if (mounted) setState(() { _building = false; });
    }
  }

  String _fmtBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final stats = _stats;

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          16,
          16,
          16 + MediaQuery.of(context).viewInsets.bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Backup / Export', style: theme.textTheme.titleMedium),
            const SizedBox(height: 16),

            // Stats summary
            if (_loadingStats)
              const Center(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: CircularProgressIndicator(),
                ),
              )
            else if (stats != null) ...[
              _StatRow('Projects', stats.projectCount),
              _StatRow('Sites', stats.siteCount),
              _StatRow('Plant records', stats.recordCount),
              _StatRow('Photos', stats.photoCount),
              const SizedBox(height: 8),
              Text(
                'Estimated ZIP size: ~${_fmtBytes(stats.estimatedBytes)}',
                style: const TextStyle(fontSize: 13, color: Colors.grey),
              ),
              if (stats.estimatedBytes > BackupService.largeSizeWarningBytes) ...[
                const SizedBox(height: 8),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.warning_amber_outlined,
                        color: Colors.orange, size: 16),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'This backup is large. Some email providers may reject'
                        ' attachments over 10 MB.',
                        style: const TextStyle(
                            fontSize: 12, color: Colors.orange),
                      ),
                    ),
                  ],
                ),
              ],
            ],

            const SizedBox(height: 12),

            // Final-export toggle
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Final export'),
              subtitle: const Text('Survey complete — prefix filename with "final_"'),
              value: _isFinal,
              onChanged: _building ? null : (v) => setState(() => _isFinal = v),
            ),

            const SizedBox(height: 8),

            // Action button
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: (_building || _loadingStats) ? null : _buildAndShare,
                icon: _building
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.share_outlined),
                label: Text(_building
                    ? 'Building backup…'
                    : 'Create & Share Backup'),
              ),
            ),

            // Error panel
            if (_error != null) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Backup failed',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: theme.colorScheme.onErrorContainer,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _error!,
                      style: TextStyle(
                          fontSize: 12,
                          color: theme.colorScheme.onErrorContainer),
                      maxLines: 5,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        style: TextButton.styleFrom(
                          foregroundColor: theme.colorScheme.onErrorContainer,
                        ),
                        onPressed: () async {
                          await Clipboard.setData(
                              ClipboardData(text: _error!));
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                  content: Text('Copied to clipboard')),
                            );
                          }
                        },
                        child: const Text('Copy details'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _StatRow extends StatelessWidget {
  final String label;
  final int count;
  const _StatRow(this.label, this.count);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(child: Text(label)),
          Text(
            count.toString(),
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

// ── Project tile ──────────────────────────────────────────────────────────────

class _ProjectTile extends ConsumerWidget {
  final ProjectWithStats item;
  const _ProjectTile({required this.item});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final project = item.project;
    return ListTile(
      leading: const Icon(Icons.folder_outlined, color: kProjectsAccent, size: 32),
      title: Text(project.projectName),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(project.plotSourceSystem),
          if (project.plotSourceFilename != null && project.plotSourceFilename!.isNotEmpty)
            Text(
              project.plotSourceFilename!,
              style: const TextStyle(fontSize: 12),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          Text(
            '${item.plotCount} ${item.plotCount == 1 ? 'plot' : 'plots'} • '
            '${item.recordCount} ${item.recordCount == 1 ? 'record' : 'records'}',
            style: const TextStyle(fontSize: 12, color: Colors.grey),
          ),
        ],
      ),
      isThreeLine: true,
      onTap: () {
        ref.read(currentProjectProvider.notifier).state = project.id;
        final filePath = ref.read(currentFileProvider);
        if (filePath != null && project.id != null) {
          FileService.instance.addRecentProject(
            filePath: filePath,
            projectId: project.id!,
            projectName: project.projectName,
          );
        }
        context.push('/projects/${project.id}/sites');
      },
      onLongPress: () => _showOptions(context, ref, project),
    );
  }

  void _showOptions(BuildContext context, WidgetRef ref, Project project) {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.edit),
              title: const Text('Edit'),
              onTap: () {
                Navigator.of(ctx).pop();
                context.push('/projects/${project.id}/edit');
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete, color: Colors.red),
              title: const Text('Delete', style: TextStyle(color: Colors.red)),
              onTap: () {
                Navigator.of(ctx).pop();
                _confirmDelete(context, ref, project);
              },
            ),
          ],
        ),
      ),
    );
  }

  void _confirmDelete(BuildContext context, WidgetRef ref, Project project) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Project'),
        content: Text(
          'Delete "${project.projectName}"? This will also delete '
          '${item.plotCount} ${item.plotCount == 1 ? 'plot' : 'plots'} and '
          '${item.recordCount} ${item.recordCount == 1 ? 'plant record' : 'plant records'}.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            onPressed: () async {
              Navigator.of(ctx).pop();
              await ProjectRepository.instance.deleteProject(project.id!);
              if (ref.read(currentProjectProvider) == project.id) {
                ref.read(currentProjectProvider.notifier).state = null;
              }
            },
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }
}
