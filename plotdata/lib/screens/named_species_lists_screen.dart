import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../repositories/database_helper.dart';
import '../repositories/species_repository.dart';
import '../screen_accents.dart';

class NamedSpeciesListsScreen extends StatefulWidget {
  const NamedSpeciesListsScreen({super.key});

  @override
  State<NamedSpeciesListsScreen> createState() =>
      _NamedSpeciesListsScreenState();
}

class _NamedSpeciesListsScreenState extends State<NamedSpeciesListsScreen> {
  List<Map<String, dynamic>> _lists = [];
  final _dateFormat = DateFormat('dd MMM yyyy');

  @override
  void initState() {
    super.initState();
    _loadLists();
  }

  Future<void> _loadLists() async {
    final lists = await SpeciesRepository.instance.getAllNamedLists();
    if (mounted) setState(() => _lists = lists);
  }

  Future<void> _rename(Map<String, dynamic> list) async {
    final id = list['id'] as int;
    final currentName = list['name'] as String;
    final controller = TextEditingController(text: currentName);

    final newName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rename list'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(
            labelText: 'List name',
            border: OutlineInputBorder(),
          ),
          autofocus: true,
          onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Rename'),
          ),
        ],
      ),
    );

    controller.dispose();
    if (newName == null || newName.isEmpty || newName == currentName) return;

    try {
      await SpeciesRepository.instance.renameNamedList(id, newName);
      await _loadLists();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not rename: $e')),
        );
      }
    }
  }

  Future<void> _delete(Map<String, dynamic> list) async {
    final id = list['id'] as int;
    final name = list['name'] as String;

    final db = await DatabaseHelper.instance.database;
    final projectRows = await db.rawQuery(
      'SELECT COUNT(*) as cnt FROM sc_projects WHERE species_list_id = ? AND deleted_at IS NULL',
      [id],
    );
    final assignedCount = (projectRows.first['cnt'] as int?) ?? 0;

    if (!mounted) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete list?'),
        content: Text(
          assignedCount > 0
              ? 'This list is assigned to $assignedCount project(s). '
                  'Those projects will have no species list until reassigned.\n\n'
                  'Delete "$name"?'
              : 'Delete "$name"?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(ctx).colorScheme.error,
            ),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    await SpeciesRepository.instance.deleteNamedList(id);
    await _loadLists();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kScaffoldCream,
      appBar: AppBar(
        title: const Text('Species Lists'),
        backgroundColor: kProjectsAccent,
        foregroundColor: Colors.white,
      ),
      body: _lists.isEmpty
          ? const Center(child: Text('No species lists imported yet.'))
          : ListView.builder(
              itemCount: _lists.length,
              itemBuilder: (context, index) {
                final list = _lists[index];
                final name = list['name'] as String;
                final count = (list['species_count'] as int?) ?? 0;
                final sourceFile = list['source_file'] as String?;
                final importedAt = list['imported_at'] as String?;

                String? importedDate;
                if (importedAt != null) {
                  try {
                    importedDate = _dateFormat
                        .format(DateTime.parse(importedAt).toLocal());
                  } catch (_) {}
                }

                final subtitleParts = ['$count species'];
                if (sourceFile?.isNotEmpty == true) subtitleParts.add(sourceFile!);
                if (importedDate != null) subtitleParts.add(importedDate);
                final subtitle = subtitleParts.join(' · ');

                return ListTile(
                  title: Text(name),
                  subtitle: Text(subtitle),
                  // Tap opens the list so its contents can be checked before it
                  // is trusted — a mis-imported list is otherwise invisible.
                  onTap: () async {
                    await context.push('/species-lists/${list['id']}');
                    if (mounted) await _loadLists();
                  },
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.chevron_right, color: Colors.grey),
                      PopupMenuButton<_ListAction>(
                        onSelected: (action) {
                          switch (action) {
                            case _ListAction.view:
                              context
                                  .push('/species-lists/${list['id']}')
                                  .then((_) {
                                if (mounted) _loadLists();
                              });
                            case _ListAction.rename:
                              _rename(list);
                            case _ListAction.delete:
                              _delete(list);
                          }
                        },
                        itemBuilder: (ctx) => [
                          const PopupMenuItem(
                            value: _ListAction.view,
                            child: Text('View species'),
                          ),
                          const PopupMenuItem(
                            value: _ListAction.rename,
                            child: Text('Rename'),
                          ),
                          const PopupMenuItem(
                            value: _ListAction.delete,
                            child: Text('Delete'),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }
}

enum _ListAction { view, rename, delete }
