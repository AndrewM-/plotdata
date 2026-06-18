import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import '../providers/database_provider.dart';
import '../screen_accents.dart';
import '../repositories/project_repository.dart';
import '../models/project.dart';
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
