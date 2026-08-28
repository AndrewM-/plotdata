import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../models/custom_field_def.dart';
import '../models/field_set.dart';
import '../repositories/database_helper.dart';
import '../repositories/field_set_repository.dart';
import '../screen_accents.dart';
import '../services/crash_log_service.dart';
import '../services/field_set_lookup_service.dart';

/// Device folder where reusable field-set lookup JSON files live.
const _lookupsDir = '/storage/emulated/0/plotdata/lookups';

/// User choice when an imported set's name clashes with a live set.
enum _ClashAction { replace, rename, cancel }

// ── Field set list ────────────────────────────────────────────────────────────

class FieldSetManagementScreen extends StatefulWidget {
  const FieldSetManagementScreen({super.key});

  @override
  State<FieldSetManagementScreen> createState() =>
      _FieldSetManagementScreenState();
}

class _FieldSetManagementScreenState extends State<FieldSetManagementScreen> {
  List<FieldSet> _sets = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final sets = await FieldSetRepository.instance.getFieldSets();
      if (mounted) setState(() { _sets = sets; _loading = false; });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _createSet() async {
    final name = await _nameDialog(context, title: 'New field set');
    if (name == null || name.isEmpty) return;
    try {
      await FieldSetRepository.instance.createFieldSet(name);
      _load();
    } on DatabaseWriteException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.toString())));
      }
    }
  }

  Future<void> _renameSet(FieldSet set) async {
    final name = await _nameDialog(context, title: 'Rename', initial: set.name);
    if (name == null || name.isEmpty || name == set.name) return;
    try {
      await FieldSetRepository.instance.renameFieldSet(set.id!, name);
      _load();
    } on DatabaseWriteException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.toString())));
      }
    }
  }

  Future<void> _deleteSet(FieldSet set) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete field set?'),
        content: Text(
          '"${set.name}" will be removed. Projects using this set will have no '
          'custom fields until reassigned. The data is not permanently deleted.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Delete')),
        ],
      ),
    );
    if (confirmed == true) {
      await FieldSetRepository.instance.deleteFieldSet(set.id!);
      _load();
    }
  }

  /// Imports a field set from a lookup JSON file under [_lookupsDir]. On a
  /// name clash with a *live* set, offers Replace-in-place (reuses the set id so
  /// assigned projects stay linked) or Rename (creates a separate new set).
  Future<void> _importJson() async {
    FilePickerResult? result;
    try {
      result = await FilePicker.pickFiles(type: FileType.any);
    } catch (e) {
      _snack('Could not open file picker: $e');
      return;
    }
    if (result == null || result.files.isEmpty) return;
    final path = result.files.single.path;
    if (path == null) return;

    String content;
    try {
      final bytes = await File(path).readAsBytes();
      // UTF-8 first; fall back to Latin-1 for Windows-1252 / ISO-8859-1.
      try {
        content = utf8.decode(bytes);
      } catch (_) {
        content = latin1.decode(bytes);
      }
    } catch (e) {
      _snack('Could not read file: $e');
      return;
    }

    final ParsedFieldSet parsed;
    try {
      parsed = FieldSetLookupService.parseFieldSetJson(content);
    } on FormatException catch (e) {
      _snack('Invalid lookup file: ${e.message}');
      return;
    } catch (e, st) {
      await CrashLogService.instance.logError('_importJson parse', e, st);
      _snack('Invalid lookup file: $e');
      return;
    }

    // Clash against live sets only — v11's partial unique index permits reusing
    // a soft-deleted name.
    final existing = _sets.where(
        (s) => s.name.toLowerCase() == parsed.name.toLowerCase());
    try {
      if (existing.isNotEmpty) {
        if (!mounted) return;
        final action = await _clashDialog(parsed.name);
        if (action == _ClashAction.cancel || action == null) return;
        if (action == _ClashAction.replace) {
          await FieldSetRepository.instance
              .replaceFieldSetDefs(existing.first.id!, parsed.fields);
          await FieldSetRepository.instance.updateFieldSetAttributes(
            existing.first.id!,
            shortCode: parsed.shortCode,
            allowRepeats: parsed.allowRepeats,
          );
        } else {
          if (!mounted) return;
          final newName = await _nameDialog(context,
              title: 'New name for imported set', initial: '${parsed.name} 2');
          if (newName == null || newName.isEmpty) return;
          await _createSetFromParsed(newName, parsed);
        }
      } else {
        await _createSetFromParsed(parsed.name, parsed);
      }
    } on DatabaseWriteException catch (e) {
      _snack(e.toString());
      return;
    }
    _load();
    _snack('Imported "${parsed.name}" (${parsed.fields.length} fields)');
  }

  /// Creates a set from [parsed] under [name] — which may differ from
  /// `parsed.name` when the user renamed it to dodge a clash.
  Future<void> _createSetFromParsed(String name, ParsedFieldSet parsed) async {
    final setId = await FieldSetRepository.instance.createFieldSet(name);
    for (var i = 0; i < parsed.fields.length; i++) {
      final f = parsed.fields[i];
      await FieldSetRepository.instance.addFieldDef(
        fieldSetId: setId,
        fieldName: f.fieldName,
        fieldLabel: f.label,
        fieldType: f.type,
        comboItems: f.items,
        isMandatory: f.mandatory,
        displayOrder: i,
        defaultValue: f.defaultValue,
        carryForward: f.carryForward,
      );
    }
    if (parsed.shortCode != null || parsed.allowRepeats) {
      await FieldSetRepository.instance.updateFieldSetAttributes(
        setId,
        shortCode: parsed.shortCode,
        allowRepeats: parsed.allowRepeats,
      );
    }
  }

  Future<_ClashAction?> _clashDialog(String name) => showDialog<_ClashAction>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Field set already exists'),
          content: Text(
            'A field set named "$name" already exists. Replace its fields '
            '(projects using it keep their assignment), or import as a new set '
            'under a different name?',
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, _ClashAction.cancel),
                child: const Text('Cancel')),
            TextButton(
                onPressed: () => Navigator.pop(ctx, _ClashAction.rename),
                child: const Text('Rename')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, _ClashAction.replace),
                child: const Text('Replace')),
          ],
        ),
      );

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kScaffoldCream,
      appBar: AppBar(
        backgroundColor: kProjectsAccent,
        foregroundColor: Colors.white,
        title: const Text('Field Sets'),
        leading: BackButton(onPressed: () => context.pop()),
        actions: [
          IconButton(
            icon: const Icon(Icons.file_download),
            tooltip: 'Import from JSON',
            onPressed: _importJson,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _createSet,
        tooltip: 'New field set',
        backgroundColor: kProjectsAccent,
        foregroundColor: Colors.white,
        child: const Icon(Icons.add),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _sets.isEmpty
              ? const Center(
                  child: Text(
                    'No field sets yet.\nTap + to create one.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.grey),
                  ),
                )
              : ListView.builder(
                  itemCount: _sets.length,
                  itemBuilder: (context, i) {
                    final set = _sets[i];
                    final notes = [
                      if ((set.shortCode ?? '').isNotEmpty) set.shortCode!,
                      if (set.allowRepeats) 'repeats allowed',
                    ];
                    return ListTile(
                      title: Text(set.name),
                      subtitle: notes.isEmpty
                          ? null
                          : Text(notes.join(' · '),
                              style: const TextStyle(fontSize: 12)),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () async {
                        await context.push('/field-sets/${set.id}');
                        _load();
                      },
                      onLongPress: () => _showSetMenu(set),
                    );
                  },
                ),
    );
  }

  void _showSetMenu(FieldSet set) {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.edit),
              title: const Text('Rename'),
              onTap: () { Navigator.of(ctx).pop(); _renameSet(set); },
            ),
            ListTile(
              leading: const Icon(Icons.file_upload),
              title: const Text('Export to JSON'),
              onTap: () { Navigator.of(ctx).pop(); _exportSet(set); },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: const Text('Delete'),
              onTap: () { Navigator.of(ctx).pop(); _deleteSet(set); },
            ),
          ],
        ),
      ),
    );
  }

  /// Writes a set's defs as lookup JSON to [_lookupsDir] so it can be reused in
  /// another `.scdb`.
  Future<void> _exportSet(FieldSet set) async {
    try {
      final defs =
          await FieldSetRepository.instance.getDefsForFieldSet(set.id!);
      final json = FieldSetLookupService.buildFieldSetJson(
        set.name,
        defs,
        shortCode: set.shortCode,
        allowRepeats: set.allowRepeats,
      );
      final slug = FieldSetLookupService.slugifyFieldName(set.name);
      final fileName = '${slug.isEmpty ? 'field_set' : slug}.json';
      await Directory(_lookupsDir).create(recursive: true);
      final path = '$_lookupsDir/$fileName';
      await File(path).writeAsString(json);
      _snack('Exported to $path');
    } catch (e, st) {
      await CrashLogService.instance.logError('_exportSet', e, st);
      _snack('Export failed: $e');
    }
  }
}

// ── Field set detail (defs list) ──────────────────────────────────────────────

class FieldSetDetailScreen extends StatefulWidget {
  final int fieldSetId;

  const FieldSetDetailScreen({super.key, required this.fieldSetId});

  @override
  State<FieldSetDetailScreen> createState() => _FieldSetDetailScreenState();
}

class _FieldSetDetailScreenState extends State<FieldSetDetailScreen> {
  FieldSet? _fieldSet;
  List<CustomFieldDef> _defs = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final sets = await FieldSetRepository.instance.getFieldSets();
    final set = sets.where((s) => s.id == widget.fieldSetId).firstOrNull;
    final defs =
        await FieldSetRepository.instance.getDefsForFieldSet(widget.fieldSetId);
    if (mounted) {
      setState(() { _fieldSet = set; _defs = defs; _loading = false; });
    }
  }

  Future<void> _addDef() async {
    final result = await showDialog<_FieldDefInput>(
      context: context,
      builder: (ctx) => const _AddFieldDefDialog(),
    );
    if (result == null) return;
    try {
      await FieldSetRepository.instance.addFieldDef(
        fieldSetId: widget.fieldSetId,
        fieldName: result.fieldName,
        fieldLabel: result.fieldLabel,
        fieldType: result.fieldType,
        comboItems: result.comboItems,
        isMandatory: result.isMandatory,
        displayOrder: _defs.length,
        defaultValue: result.defaultValue,
        carryForward: result.carryForward,
      );
      _load();
    } on DatabaseWriteException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.toString())));
      }
    }
  }

  /// Edits an existing field. The slug (`field_name`) is preserved, so values
  /// already recorded against this field survive — only the label, type, combo
  /// options and mandatory flag change.
  Future<void> _editDef(CustomFieldDef def) async {
    final result = await showDialog<_FieldDefInput>(
      context: context,
      builder: (ctx) => _AddFieldDefDialog(existing: def),
    );
    if (result == null) return;
    try {
      await FieldSetRepository.instance.updateFieldDef(
        defId: def.id!,
        fieldLabel: result.fieldLabel,
        fieldType: result.fieldType,
        comboItems: result.comboItems,
        isMandatory: result.isMandatory,
        defaultValue: result.defaultValue,
        carryForward: result.carryForward,
      );
      _load();
    } on DatabaseWriteException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.toString())));
      }
    }
  }

  /// Edits the set-level attributes introduced with site-level field sets: the
  /// short code used where the full name will not fit, and whether one species
  /// may be recorded repeatedly in a site.
  Future<void> _editSetOptions() async {
    final set = _fieldSet;
    if (set == null) return;
    final result = await showDialog<_SetOptions>(
      context: context,
      builder: (ctx) => _SetOptionsDialog(set: set),
    );
    if (result == null) return;
    try {
      await FieldSetRepository.instance.updateFieldSetAttributes(
        set.id!,
        shortCode: result.shortCode,
        allowRepeats: result.allowRepeats,
      );
      _load();
    } on DatabaseWriteException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.toString())));
      }
    }
  }

  Future<void> _removeDef(CustomFieldDef def) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove field?'),
        content: Text(
          'Remove "${def.fieldLabel}"? The data is not permanently deleted.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Remove')),
        ],
      ),
    );
    if (confirmed == true) {
      await FieldSetRepository.instance.removeFieldDef(def.id!);
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kScaffoldCream,
      appBar: AppBar(
        backgroundColor: kProjectsAccent,
        foregroundColor: Colors.white,
        title: Text(_fieldSet?.name ?? 'Field Set'),
        leading: BackButton(onPressed: () => context.pop()),
        actions: [
          IconButton(
            icon: const Icon(Icons.tune),
            tooltip: 'Set options',
            onPressed: _fieldSet == null ? null : _editSetOptions,
          ),
          IconButton(
            icon: const Icon(Icons.add),
            tooltip: 'Add field',
            onPressed: _addDef,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _defs.isEmpty
              ? const Center(
                  child: Text(
                    'No fields yet.\nTap + to add one.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.grey),
                  ),
                )
              : ListView.builder(
                  itemCount: _defs.length,
                  itemBuilder: (context, i) {
                    final def = _defs[i];
                    return ListTile(
                      title: Text(def.fieldLabel),
                      subtitle: Text(
                        '${def.fieldType}'
                        '${def.isMandatory ? ' · required' : ''}'
                        '${def.carryForward ? ' · carries forward' : ''}',
                        style: const TextStyle(fontSize: 12),
                      ),
                      onTap: () => _editDef(def),
                      onLongPress: () => _editDef(def),
                      trailing: IconButton(
                        icon: const Icon(Icons.remove_circle_outline, size: 20),
                        tooltip: 'Remove field',
                        onPressed: () => _removeDef(def),
                      ),
                    );
                  },
                ),
    );
  }
}

// ── Set options dialog ────────────────────────────────────────────────────────

class _SetOptions {
  final String? shortCode;
  final bool allowRepeats;

  const _SetOptions({this.shortCode, required this.allowRepeats});
}

/// Edits the two set-level attributes that govern how a set behaves once it is
/// attached to a site, rather than what fields it contains.
class _SetOptionsDialog extends StatefulWidget {
  final FieldSet set;

  const _SetOptionsDialog({required this.set});

  @override
  State<_SetOptionsDialog> createState() => _SetOptionsDialogState();
}

class _SetOptionsDialogState extends State<_SetOptionsDialog> {
  late final TextEditingController _shortCodeController;
  late bool _allowRepeats;

  @override
  void initState() {
    super.initState();
    _shortCodeController =
        TextEditingController(text: widget.set.shortCode ?? '');
    _allowRepeats = widget.set.allowRepeats;
  }

  @override
  void dispose() {
    _shortCodeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Set options'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _shortCodeController,
              decoration: const InputDecoration(
                labelText: 'Short code',
                helperText: 'Shown after the site name, e.g. "Canopy". '
                    'Blank uses the full name.',
                helperMaxLines: 2,
                border: OutlineInputBorder(),
                isDense: true,
              ),
              textCapitalization: TextCapitalization.words,
              autofocus: true,
            ),
            const SizedBox(height: 8),
            CheckboxListTile(
              value: _allowRepeats,
              onChanged: (v) => setState(() => _allowRepeats = v ?? false),
              title: const Text('Allow repeat records'),
              subtitle: const Text(
                'For surveys that record individual trees, where one species '
                'legitimately appears many times in a site.',
                style: TextStyle(fontSize: 12),
              ),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(_SetOptions(
            shortCode: _shortCodeController.text.trim(),
            allowRepeats: _allowRepeats,
          )),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

// ── Add field def dialog ──────────────────────────────────────────────────────

class _FieldDefInput {
  final String fieldName;
  final String fieldLabel;
  final String fieldType;
  final List<String>? comboItems;
  final bool isMandatory;
  final String? defaultValue;
  final bool carryForward;

  const _FieldDefInput({
    required this.fieldName,
    required this.fieldLabel,
    required this.fieldType,
    this.comboItems,
    required this.isMandatory,
    this.defaultValue,
    this.carryForward = false,
  });
}

class _AddFieldDefDialog extends StatefulWidget {
  /// When non-null, the dialog opens in *edit* mode seeded with this def's
  /// values. The field's `field_name` (storage key) is never changed by an
  /// edit, so existing record values are preserved.
  final CustomFieldDef? existing;

  const _AddFieldDefDialog({this.existing});

  @override
  State<_AddFieldDefDialog> createState() => _AddFieldDefDialogState();
}

class _AddFieldDefDialogState extends State<_AddFieldDefDialog> {
  late final TextEditingController _labelController;
  late final TextEditingController _comboController;
  late final TextEditingController _defaultController;
  late String _fieldType;
  late bool _isMandatory;
  late bool _carryForward;

  static const _types = ['text', 'integer', 'double', 'combo'];

  bool get _isEdit => widget.existing != null;

  bool get _canAdd =>
      _labelController.text.trim().isNotEmpty &&
      (_fieldType != 'combo' || _comboController.text.trim().isNotEmpty);

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _labelController = TextEditingController(text: existing?.fieldLabel ?? '');
    _comboController = TextEditingController(
        text: existing?.comboItems?.join(', ') ?? '');
    _defaultController =
        TextEditingController(text: existing?.defaultValue ?? '');
    _fieldType = existing?.fieldType ?? 'text';
    _isMandatory = existing?.isMandatory ?? false;
    _carryForward = existing?.carryForward ?? false;
    _labelController.addListener(() => setState(() {}));
    _comboController.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _labelController.dispose();
    _comboController.dispose();
    _defaultController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(_isEdit ? 'Edit field' : 'Add field'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _labelController,
              decoration: const InputDecoration(
                labelText: 'Label *',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              textCapitalization: TextCapitalization.words,
              autofocus: true,
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _fieldType,
              decoration: const InputDecoration(
                labelText: 'Type',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              items: _types
                  .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                  .toList(),
              onChanged: (v) => setState(() => _fieldType = v!),
            ),
            if (_fieldType == 'combo') ...[
              const SizedBox(height: 12),
              TextField(
                controller: _comboController,
                decoration: const InputDecoration(
                  labelText: 'Options (comma-separated) *',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _defaultController,
              decoration: InputDecoration(
                labelText: 'Default value',
                // Still meaningful under carry-forward: it seeds the site's
                // first record, before there is a previous one to copy.
                helperText: _carryForward
                    ? 'Seeds the first record in a site'
                    : 'Pre-filled on new records only',
                border: const OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 8),
            CheckboxListTile(
              value: _isMandatory,
              onChanged: (v) => setState(() => _isMandatory = v ?? false),
              title: const Text('Required'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
            ),
            CheckboxListTile(
              value: _carryForward,
              onChanged: (v) => setState(() => _carryForward = v ?? false),
              title: const Text('Carry forward'),
              subtitle: const Text(
                'Repeats the last record\'s value; skipped in the tab order. '
                'For a scan or quadrat number entered once per sweep.',
                style: TextStyle(fontSize: 12),
              ),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: _canAdd
              ? () {
                  final label = _labelController.text.trim();
                  final comboItems = _fieldType == 'combo'
                      ? _comboController.text
                          .split(',')
                          .map((s) => s.trim())
                          .where((s) => s.isNotEmpty)
                          .toList()
                      : null;
                  final defaultValue = _defaultController.text.trim();
                  Navigator.of(context).pop(_FieldDefInput(
                    fieldName: FieldSetLookupService.slugifyFieldName(label),
                    fieldLabel: label,
                    fieldType: _fieldType,
                    comboItems: comboItems,
                    isMandatory: _isMandatory,
                    defaultValue: defaultValue.isEmpty ? null : defaultValue,
                    carryForward: _carryForward,
                  ));
                }
              : null,
          child: Text(_isEdit ? 'Save' : 'Add'),
        ),
      ],
    );
  }
}

// ── Shared helpers ────────────────────────────────────────────────────────────

Future<String?> _nameDialog(
  BuildContext context, {
  required String title,
  String initial = '',
}) async {
  final controller = TextEditingController(text: initial);
  final result = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: controller,
        decoration: const InputDecoration(
          labelText: 'Name',
          border: OutlineInputBorder(),
          isDense: true,
        ),
        autofocus: true,
        textCapitalization: TextCapitalization.words,
        onSubmitted: (v) => Navigator.of(ctx).pop(v.trim()),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
          child: const Text('OK'),
        ),
      ],
    ),
  );
  controller.dispose();
  return result;
}
