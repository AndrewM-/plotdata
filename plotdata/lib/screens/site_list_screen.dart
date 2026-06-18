import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../providers/database_provider.dart';
import '../screen_accents.dart';
import '../repositories/plot_repository.dart';
import '../repositories/project_repository.dart';
import '../models/plot.dart';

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
    return ListTile(
      leading: const Icon(Icons.place_outlined, color: kSitesAccent, size: 32),
      title: Text(plot.siteNumber),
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
