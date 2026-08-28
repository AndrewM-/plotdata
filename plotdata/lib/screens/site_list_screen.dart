import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../providers/database_provider.dart';
import '../screen_accents.dart';
import '../site_title.dart';
import '../repositories/plot_repository.dart';
import '../repositories/project_repository.dart';
import '../models/plot.dart';
import '../services/backup_service.dart';
import '../services/crash_log_service.dart';

class SiteListScreen extends ConsumerStatefulWidget {
  final int projectId;

  const SiteListScreen({super.key, required this.projectId});

  @override
  ConsumerState<SiteListScreen> createState() => _SiteListScreenState();
}

class _SiteListScreenState extends ConsumerState<SiteListScreen> {
  final _searchController = TextEditingController();
  String _searchQuery = '';
  String _projectName = 'Sites';

  @override
  void initState() {
    super.initState();
    _searchController.addListener(() {
      setState(() => _searchQuery = _searchController.text.toLowerCase());
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(currentProjectProvider.notifier).state = widget.projectId;
      _loadProjectName();
    });
  }

  Future<void> _loadProjectName() async {
    final project = await ProjectRepository.instance.getProjectById(widget.projectId);
    if (mounted && project != null) {
      setState(() => _projectName = project.projectName);
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final plotsAsync = ref.watch(plotsWithStatsProvider);

    return Scaffold(
      backgroundColor: kScaffoldCream,
      appBar: AppBar(
        backgroundColor: kSitesAccent,
        foregroundColor: Colors.white,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Sites'),
            Text(
              _projectName,
              style: const TextStyle(fontSize: 12, color: Colors.white70),
            ),
          ],
        ),
        leading: BackButton(onPressed: () => context.pop()),
        actions: [
          IconButton(
            icon: const Icon(Icons.photo_library_outlined),
            tooltip: 'Photo report',
            onPressed: () =>
                context.push('/projects/${widget.projectId}/report'),
          ),
          IconButton(
            icon: const Icon(Icons.ios_share),
            tooltip: 'Export / Report',
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              builder: (_) => _ExportBottomSheet(
                projectId: widget.projectId,
                projectName: _projectName,
              ),
            ),
          ),
          PopupMenuButton<_SiteListMenuAction>(
            onSelected: (action) async {
              switch (action) {
                case _SiteListMenuAction.projectDetails:
                  await context.push('/projects/${widget.projectId}/edit');
                  // The project may have been renamed in the edit form.
                  _loadProjectName();
              }
            },
            itemBuilder: (ctx) => const [
              PopupMenuItem(
                value: _SiteListMenuAction.projectDetails,
                child: Text('Project details'),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: TextField(
              controller: _searchController,
              decoration: InputDecoration(
                hintText: 'Search sites…',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _searchQuery = '');
                        },
                      )
                    : null,
                border: const OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ),
          Expanded(
            child: plotsAsync.when(
              data: (plots) {
                final filtered = _searchQuery.isEmpty
                    ? plots
                    : plots
                        .where((pw) => pw.plot.siteNumber
                            .toLowerCase()
                            .contains(_searchQuery))
                        .toList();

                if (filtered.isEmpty) {
                  return Center(
                    child: Text(
                      _searchQuery.isEmpty
                          ? 'No sites yet. Tap + to add one.'
                          : 'No sites match "$_searchQuery".',
                    ),
                  );
                }

                return ListView.builder(
                  itemCount: filtered.length,
                  itemBuilder: (context, index) {
                    final item = filtered[index];
                    return _SiteTile(
                      item: item,
                      projectId: widget.projectId,
                    );
                  },
                );
              },
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text('Error: $e')),
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => context.push('/projects/${widget.projectId}/sites/new'),
        tooltip: 'Add new site',
        backgroundColor: kSitesAccent,
        foregroundColor: Colors.white,
        child: const Icon(Icons.add, semanticLabel: 'Add new site'),
      ),
    );
  }
}

class _SiteTile extends ConsumerWidget {
  final PlotWithStats item;
  final int projectId;

  const _SiteTile({required this.item, required this.projectId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final plot = item.plot;
    // Several sites in a project can share a site name, one per survey type,
    // so the field set's short code is what tells them apart in the list.
    final fieldSet = plot.id == null
        ? null
        : ref.watch(fieldSetForSiteProvider(plot.id!)).valueOrNull;
    return ListTile(
      leading: const Icon(Icons.place_outlined, color: kSitesAccent, size: 32),
      title: Text(siteTitle(plot.siteNumber, fieldSet)),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (plot.surveyDate != null) Text(plot.surveyDate!),
          if (plot.surveyor != null) Text(plot.surveyor!),
          Text(
            '${item.recordCount} ${item.recordCount == 1 ? 'record' : 'records'}',
            style: const TextStyle(fontSize: 12, color: Colors.grey),
          ),
        ],
      ),
      isThreeLine: plot.surveyDate != null || plot.surveyor != null,
      onTap: () {
        ref.read(currentPlotProvider.notifier).state = plot.id;
        context.push('/projects/$projectId/sites/${plot.id}');
      },
      onLongPress: () => _showOptions(context, ref, plot),
    );
  }

  void _showOptions(BuildContext context, WidgetRef ref, Plot plot) {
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
                context.push('/projects/$projectId/sites/${plot.id}/edit');
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete, color: Colors.red),
              title: const Text('Delete', style: TextStyle(color: Colors.red)),
              onTap: () {
                Navigator.of(ctx).pop();
                _confirmDelete(context, ref, plot);
              },
            ),
          ],
        ),
      ),
    );
  }

  void _confirmDelete(BuildContext context, WidgetRef ref, Plot plot) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Site'),
        content: Text(
          'Delete site "${plot.siteNumber}"? This will also delete '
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
              await PlotRepository.instance.deletePlot(plot.id!);
              if (ref.read(currentPlotProvider) == plot.id) {
                ref.read(currentPlotProvider.notifier).state = null;
              }
            },
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }
}

enum _SiteListMenuAction { projectDetails }

// ── Export bottom sheet ───────────────────────────────────────────────────────

/// Builds and shares a ZIP for a single project (JSON + photos, plus an HTML
/// species report on final exports). Scoped to the project named in the app bar
/// so it is always clear which project is being exported.
class _ExportBottomSheet extends StatefulWidget {
  const _ExportBottomSheet({
    required this.projectId,
    required this.projectName,
  });

  final int projectId;
  final String projectName;

  @override
  State<_ExportBottomSheet> createState() => _ExportBottomSheetState();
}

class _ExportBottomSheetState extends State<_ExportBottomSheet> {
  BackupStats? _stats;
  bool _loadingStats = true;
  bool _building = false;
  bool _buildingReport = false;
  bool _isFinal = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadStats();
  }

  Future<void> _loadStats() async {
    try {
      final stats = await BackupService.instance.computeStats(widget.projectId);
      if (mounted) setState(() { _stats = stats; _loadingStats = false; });
    } catch (e) {
      if (mounted) setState(() { _loadingStats = false; _error = e.toString(); });
    }
  }

  Future<void> _buildAndShare() async {
    setState(() { _building = true; _error = null; });
    try {
      final zipPath = await BackupService.instance.createBackupZip(
        projectId: widget.projectId,
        projectName: widget.projectName,
        isFinal: _isFinal,
      );
      await BackupService.instance.shareBackupViaEmail(
        zipPath,
        projectName: widget.projectName,
        isFinal: _isFinal,
      );
    } catch (e, st) {
      await CrashLogService.instance.logError('createBackupZip', e, st);
      if (mounted) setState(() { _error = '$e\n\n$st'; });
    } finally {
      if (mounted) setState(() { _building = false; });
    }
  }

  /// Regenerates and overwrites the project's single mobile-readable HTML report
  /// in accessible storage (`plotdata/photos/<project>/`), copying its photos in.
  /// Independent of the export/share above; an export refreshes it too.
  Future<void> _updateStorageReport() async {
    setState(() { _buildingReport = true; _error = null; });
    try {
      final path = await BackupService.instance.writeAccessibleReport(
        projectId: widget.projectId,
        projectName: widget.projectName,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(path == null
            ? 'Grant "All files access" to save the report to storage.'
            : 'Report updated: ${path.split('/').last} (in plotdata/photos).'),
      ));
    } catch (e, st) {
      await CrashLogService.instance.logError('writeAccessibleReport', e, st);
      if (mounted) setState(() { _error = '$e\n\n$st'; });
    } finally {
      if (mounted) setState(() { _buildingReport = false; });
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
            Text('Export / Report', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              widget.projectName,
              style: theme.textTheme.titleSmall
                  ?.copyWith(color: kSitesAccent, fontWeight: FontWeight.w600),
            ),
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
                        'This export is large. Some email providers may reject'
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
              subtitle: const Text(
                  'Survey complete — adds species report; prefixes filename "final_"'),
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
                    ? 'Building export…'
                    : 'Create & Share Export'),
              ),
            ),

            const SizedBox(height: 8),

            // Update the single in-storage HTML report (no share). An export
            // refreshes it too; this is for updating it on its own.
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: (_building || _buildingReport || _loadingStats)
                    ? null
                    : _updateStorageReport,
                icon: _buildingReport
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.description_outlined),
                label: Text(_buildingReport
                    ? 'Updating report…'
                    : 'Update report in storage'),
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
                      'Export failed',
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
