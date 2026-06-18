import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../models/field_set.dart';
import '../models/project.dart';
import '../providers/database_provider.dart';
import '../screen_accents.dart';
import '../repositories/field_set_repository.dart';
import '../repositories/project_repository.dart';
import '../repositories/species_repository.dart';

class ProjectEntryScreen extends ConsumerStatefulWidget {
  final int? projectId;

  const ProjectEntryScreen({super.key, this.projectId});

  @override
  ConsumerState<ProjectEntryScreen> createState() => _ProjectEntryScreenState();
}

class _ProjectEntryScreenState extends ConsumerState<ProjectEntryScreen> {
  final _nameController = TextEditingController();
  final _filenameController = TextEditingController();
  final _notesController = TextEditingController();
  String _selectedSystem = 'SMASH';
  List<FieldSet> _fieldSets = [];
  int? _selectedFieldSetId;
  List<Map<String, dynamic>> _namedLists = [];
  int? _selectedSpeciesListId;
  bool _isSaving = false;

  static const _systems = ['SMASH', 'FieldMaps', 'Other'];

  bool get _canSave => _nameController.text.trim().isNotEmpty && !_isSaving;

  @override
  void initState() {
    super.initState();
    _nameController.addListener(() => setState(() {}));
    _loadFieldSets();
    _loadNamedLists();
    if (widget.projectId != null) {
      _loadProject();
    }
  }

  Future<void> _loadFieldSets() async {
    final sets = await FieldSetRepository.instance.getFieldSets();
    if (mounted) setState(() => _fieldSets = sets);
  }

  Future<void> _loadNamedLists() async {
    final lists = await SpeciesRepository.instance.getAllNamedLists();
    if (mounted) setState(() => _namedLists = lists);
  }

  Future<void> _loadProject() async {
    final project =
        await ProjectRepository.instance.getProjectById(widget.projectId!);
    if (project != null && mounted) {
      setState(() {
        _nameController.text = project.projectName;
        _selectedSystem = _normalizeSystem(project.plotSourceSystem);
        _filenameController.text = project.plotSourceFilename ?? '';
        _notesController.text = project.notes ?? '';
        _selectedFieldSetId = project.fieldSetId;
        _selectedSpeciesListId = project.speciesListId;
      });
    }
  }

  String _normalizeSystem(String s) {
    switch (s.toLowerCase()) {
      case 'smash':
        return 'SMASH';
      case 'fieldmaps':
        return 'FieldMaps';
      default:
        return _systems.contains(s) ? s : 'Other';
    }
  }

  Future<void> _save() async {
    if (!_canSave) return;
    setState(() => _isSaving = true);

    try {
      final project = Project(
        id: widget.projectId,
        projectName: _nameController.text.trim(),
        plotSourceSystem: _selectedSystem,
        plotSourceFilename: _filenameController.text.trim().isEmpty
            ? null
            : _filenameController.text.trim(),
        notes: _notesController.text.trim().isEmpty
            ? null
            : _notesController.text.trim(),
        createdAt: '',
        fieldSetId: _selectedFieldSetId,
        speciesListId: _selectedSpeciesListId,
      );

      int savedId;
      if (widget.projectId == null) {
        savedId = await ProjectRepository.instance.insertProject(project);
      } else {
        await ProjectRepository.instance.updateProject(project);
        savedId = widget.projectId!;
      }

      ref.read(currentProjectProvider.notifier).state = savedId;
      ref.invalidate(customFieldDefsForProjectProvider(savedId));
      ref.invalidate(currentProjectSpeciesListIdProvider);

      if (mounted) {
        // Return to the project list (this screen is always pushed from it);
        // the user opens the project from there to reach its site list.
        context.pop();
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _showSpeciesListPicker() async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: const Text('(none)'),
                selected: _selectedSpeciesListId == null,
                trailing: _selectedSpeciesListId == null
                    ? const Icon(Icons.check)
                    : null,
                onTap: () {
                  setState(() => _selectedSpeciesListId = null);
                  Navigator.pop(ctx);
                },
              ),
              for (final list in _namedLists) ...[
                const Divider(height: 1),
                ListTile(
                  title: Text(list['name'] as String),
                  subtitle:
                      Text('${list['species_count'] ?? 0} species'),
                  selected: _selectedSpeciesListId == list['id'] as int?,
                  trailing:
                      _selectedSpeciesListId == list['id'] as int?
                          ? const Icon(Icons.check)
                          : null,
                  onTap: () {
                    setState(
                        () => _selectedSpeciesListId = list['id'] as int);
                    Navigator.pop(ctx);
                  },
                ),
              ],
              const Divider(),
              ListTile(
                leading: const Icon(Icons.add),
                title: const Text('Import new list…'),
                onTap: () async {
                  Navigator.pop(ctx);
                  await context.push('/import-species');
                  await _loadNamedLists();
                },
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  void dispose() {
    _nameController.dispose();
    _filenameController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.projectId == null ? 'New Project' : 'Edit Project';

    final selectedListName = _selectedSpeciesListId != null
        ? (_namedLists
                .where((l) => l['id'] == _selectedSpeciesListId)
                .firstOrNull?['name'] as String?) ??
            '(none)'
        : '(none)';

    return Scaffold(
      backgroundColor: kScaffoldCream,
      appBar: AppBar(
        backgroundColor: kProjectsAccent,
        foregroundColor: Colors.white,
        title: Text(title),
        leading: BackButton(onPressed: () => context.pop()),
        actions: [
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Colors.white),
            onPressed: _canSave ? _save : null,
            child: _isSaving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Save'),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _nameController,
              decoration: const InputDecoration(
                labelText: 'Project name *',
                border: OutlineInputBorder(),
              ),
              textCapitalization: TextCapitalization.words,
              autofocus: widget.projectId == null,
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              initialValue: _selectedSystem,
              decoration: const InputDecoration(
                labelText: 'Plot source system *',
                border: OutlineInputBorder(),
              ),
              items: _systems
                  .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                  .toList(),
              onChanged: (v) => setState(() => _selectedSystem = v!),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _filenameController,
              decoration: const InputDecoration(
                labelText: 'Source filename',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _notesController,
              decoration: const InputDecoration(
                labelText: 'Notes',
                border: OutlineInputBorder(),
              ),
              maxLines: 3,
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<int?>(
              initialValue: _selectedFieldSetId,
              decoration: const InputDecoration(
                labelText: 'Custom field set',
                border: OutlineInputBorder(),
              ),
              items: [
                const DropdownMenuItem<int?>(
                  value: null,
                  child: Text('None'),
                ),
                ..._fieldSets.map((s) => DropdownMenuItem<int?>(
                      value: s.id,
                      child: Text(s.name),
                    )),
              ],
              onChanged: (v) => setState(() => _selectedFieldSetId = v),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () async {
                  await context.push('/field-sets');
                  _loadFieldSets();
                },
                child: const Text('Manage field sets'),
              ),
            ),
            const SizedBox(height: 8),
            // Species list picker
            InkWell(
              onTap: _showSpeciesListPicker,
              borderRadius: BorderRadius.circular(4),
              child: InputDecorator(
                decoration: const InputDecoration(
                  labelText: 'Species list',
                  border: OutlineInputBorder(),
                  suffixIcon: Icon(Icons.arrow_drop_down),
                ),
                child: Text(selectedListName),
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () async {
                  await context.push('/species-lists');
                  _loadNamedLists();
                },
                child: const Text('Manage lists…'),
              ),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _canSave ? _save : null,
              child: _isSaving
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white),
                    )
                  : const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }
}
