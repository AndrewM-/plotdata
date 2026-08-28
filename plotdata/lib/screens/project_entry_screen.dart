import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../models/field_set.dart';
import '../models/project.dart';
import '../providers/database_provider.dart';
import '../screen_accents.dart';
import '../repositories/field_set_repository.dart';
import '../repositories/project_field_set_repository.dart';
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

  /// Report order per field set id — the project's roster, held here and
  /// written on save so a brand-new project (which has no id yet) can have its
  /// roster set in the same pass as the rest of its details. A set absent from
  /// this map is not offered at site level.
  final Map<int, int> _rosterOrders = {};

  /// One number box per field set, keyed by set id.
  final Map<int, TextEditingController> _orderControllers = {};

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
      _loadRoster();
    }
  }

  Future<void> _loadFieldSets() async {
    final sets = await FieldSetRepository.instance.getFieldSets();
    if (!mounted) return;
    setState(() {
      _fieldSets = sets;
      for (final s in sets) {
        _orderControllers.putIfAbsent(
          s.id!,
          () => TextEditingController(
              text: _rosterOrders[s.id!]?.toString() ?? ''),
        );
      }
    });
  }

  /// Loads the saved roster for an existing project and seeds the number boxes.
  Future<void> _loadRoster() async {
    final roster =
        await ProjectFieldSetRepository.instance.getRoster(widget.projectId!);
    if (!mounted) return;
    setState(() {
      _rosterOrders
        ..clear()
        ..addEntries(roster.map((r) => MapEntry(r.fieldSetId, r.reportOrder)));
      for (final entry in _rosterOrders.entries) {
        final c = _orderControllers[entry.key];
        if (c != null) {
          c.text = entry.value.toString();
        } else {
          _orderControllers[entry.key] =
              TextEditingController(text: entry.value.toString());
        }
      }
    });
  }

  /// Applies the number typed into a set's box. A blank or unparseable box
  /// removes the set from the roster — the presence of a number *is* the
  /// switch.
  void _setRosterOrder(int fieldSetId, String raw) {
    final n = int.tryParse(raw.trim());
    setState(() {
      if (n == null || n < 1) {
        _rosterOrders.remove(fieldSetId);
      } else {
        _rosterOrders[fieldSetId] = n;
      }
    });
  }

  /// Keeps the project's default field set inside a roster that is already in
  /// use, so a site created before the numbering is finished cannot end up on a
  /// set the picker will not offer.
  ///
  /// Deliberately does nothing when the roster is empty: an empty roster is the
  /// pre-v17 behaviour, and silently creating a one-entry roster would switch
  /// the site picker on for every project the moment someone opened its
  /// details.
  void _syncDefaultIntoRoster() {
    final id = _selectedFieldSetId;
    if (id == null || _rosterOrders.isEmpty) return;
    if (_rosterOrders.containsKey(id)) return;
    final n = ProjectFieldSetRepository.lowestFreeOrder(_rosterOrders.values);
    setState(() {
      _rosterOrders[id] = n;
      _orderControllers[id]?.text = n.toString();
    });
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

      // Written after the project, so a brand-new project has an id to hang the
      // roster off. Only live sets are persisted — a set soft-deleted while this
      // form was open would otherwise leave a dangling roster row.
      final liveIds = _fieldSets.map((s) => s.id).whereType<int>().toSet();
      await ProjectFieldSetRepository.instance.saveRoster(
        savedId,
        {
          for (final e in _rosterOrders.entries)
            if (liveIds.contains(e.key)) e.key: e.value,
        },
      );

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
    for (final c in _orderControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  /// The per-project field-set roster: every field set on the device with a
  /// number box beside it. A number means "offer this set when creating a site
  /// here, at this position in the report"; blank means not offered.
  ///
  /// This is what keeps a NSW scheme out of a Queensland project — the device's
  /// field sets are shared, but each project draws from its own subset.
  Widget _buildRosterSection() {
    if (_fieldSets.isEmpty) return const SizedBox.shrink();

    // Sets stay in name order while numbers are typed; re-sorting on each
    // keystroke would move the box out from under the finger.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 24),
        Text(
          'Field sets for this project',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 4),
        const Text(
          'Number the sets that may be chosen when creating a site, in report '
          'order. Leave blank to keep a set out of this project. No numbers at '
          'all means every site uses the project field set above.',
          style: TextStyle(fontSize: 12, color: Colors.grey),
        ),
        const SizedBox(height: 8),
        for (final set in _fieldSets)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                SizedBox(
                  width: 56,
                  child: TextField(
                    controller: _orderControllers[set.id],
                    keyboardType: TextInputType.number,
                    textAlign: TextAlign.center,
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      isDense: true,
                      contentPadding:
                          EdgeInsets.symmetric(vertical: 10, horizontal: 4),
                    ),
                    onChanged: (v) => _setRosterOrder(set.id!, v),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(set.name),
                      if (set.label != set.name || set.allowRepeats)
                        Text(
                          [
                            if (set.label != set.name) set.label,
                            if (set.allowRepeats) 'repeats allowed',
                          ].join(' · '),
                          style: const TextStyle(
                              fontSize: 12, color: Colors.grey),
                        ),
                    ],
                  ),
                ),
                if (set.id == _selectedFieldSetId)
                  const Padding(
                    padding: EdgeInsets.only(left: 8),
                    child: Chip(
                      label: Text('default', style: TextStyle(fontSize: 11)),
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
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
              onChanged: (v) {
                setState(() => _selectedFieldSetId = v);
                _syncDefaultIntoRoster();
              },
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
            _buildRosterSection(),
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
