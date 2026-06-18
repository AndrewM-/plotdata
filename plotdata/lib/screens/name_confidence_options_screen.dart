import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../constants.dart';
import '../services/crash_log_service.dart';
import '../services/name_confidence_lookup_service.dart';
import '../services/name_confidence_options_store.dart';
import '../screen_accents.dart';

/// Device folder where reusable lookup JSON files live (shared with field sets).
const _lookupsDir = '/storage/emulated/0/plotdata/lookups';

/// App-global editor for the name-confidence suggestion list. The list is just
/// a flat list of strings, persisted to `name_confidence.json` under the
/// lookups directory. `'Working name'` is never in this list — it is always
/// offered automatically (it drives the Mode B red tint + photo summon), so it
/// cannot be removed or renamed out from here.
class NameConfidenceOptionsScreen extends StatefulWidget {
  const NameConfidenceOptionsScreen({super.key});

  @override
  State<NameConfidenceOptionsScreen> createState() =>
      _NameConfidenceOptionsScreenState();
}

class _NameConfidenceOptionsScreenState
    extends State<NameConfidenceOptionsScreen> {
  List<String> _options = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final options = await NameConfidenceOptionsStore.instance.load();
    if (mounted) setState(() { _options = options; _loading = false; });
  }

  Future<void> _persist() async {
    try {
      await NameConfidenceOptionsStore.instance.save(_options);
    } catch (e, st) {
      await CrashLogService.instance
          .logError('NameConfidenceOptionsScreen._persist', e, st);
      _snack('Could not save: $e');
    }
  }

  Future<void> _addOption() async {
    final value = await _textDialog(context, title: 'Add option');
    final v = value?.trim() ?? '';
    if (v.isEmpty) return;
    if (_options.any((o) => o.toLowerCase() == v.toLowerCase())) {
      _snack('"$v" is already in the list.');
      return;
    }
    setState(() => _options = [..._options, v]);
    await _persist();
  }

  Future<void> _removeOption(int index) async {
    final removed = _options[index];
    setState(() => _options = [..._options]..removeAt(index));
    await _persist();
    _snack('Removed "$removed"');
  }

  // newIndex is already adjusted for the removed item by onReorderItem.
  Future<void> _reorder(int oldIndex, int newIndex) async {
    setState(() {
      final list = [..._options];
      final item = list.removeAt(oldIndex);
      list.insert(newIndex, item);
      _options = list;
    });
    await _persist();
  }

  /// Imports an option list from a lookup JSON file, replacing the current list
  /// (after confirmation). The whole list is global, so there is no per-item
  /// clash to resolve — it is a wholesale replace.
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
      try {
        content = utf8.decode(bytes);
      } catch (_) {
        content = latin1.decode(bytes);
      }
    } catch (e) {
      _snack('Could not read file: $e');
      return;
    }

    final List<String> parsed;
    try {
      parsed = NameConfidenceLookupService.parseJson(content);
    } on FormatException catch (e) {
      _snack('Invalid lookup file: ${e.message}');
      return;
    } catch (e, st) {
      await CrashLogService.instance
          .logError('NameConfidenceOptionsScreen._importJson', e, st);
      _snack('Invalid lookup file: $e');
      return;
    }

    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Replace options?'),
        content: Text(
          'Replace the current ${_options.length} option(s) with '
          '${parsed.length} imported option(s)?',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Replace')),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _options = parsed);
    await _persist();
    _snack('Imported ${parsed.length} option(s)');
  }

  /// Writes the current options as lookup JSON to [_lookupsDir] so they can be
  /// reused on another device.
  Future<void> _exportJson() async {
    try {
      final json = NameConfidenceLookupService.buildJson(_options);
      await Directory(_lookupsDir).create(recursive: true);
      final path = '$_lookupsDir/name_confidence.json';
      await File(path).writeAsString(json);
      _snack('Exported to $path');
    } catch (e, st) {
      await CrashLogService.instance
          .logError('NameConfidenceOptionsScreen._exportJson', e, st);
      _snack('Export failed: $e');
    }
  }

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
        title: const Text('Name-confidence options'),
        leading: BackButton(onPressed: () => context.pop()),
        actions: [
          IconButton(
            icon: const Icon(Icons.file_download),
            tooltip: 'Import from JSON',
            onPressed: _importJson,
          ),
          IconButton(
            icon: const Icon(Icons.file_upload),
            tooltip: 'Export to JSON',
            onPressed: _exportJson,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _addOption,
        tooltip: 'Add option',
        backgroundColor: kProjectsAccent,
        foregroundColor: Colors.white,
        child: const Icon(Icons.add),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Text(
                    "These options are offered for the Name-confidence field. "
                    "'$kWorkingNameConfidence' is always offered automatically "
                    "and isn't listed here. Drag to reorder.",
                    style: const TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                ),
                Expanded(
                  child: _options.isEmpty
                      ? const Center(
                          child: Text(
                            'No options yet.\nTap + to add one.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Colors.grey),
                          ),
                        )
                      : ReorderableListView.builder(
                          itemCount: _options.length,
                          onReorderItem: _reorder,
                          itemBuilder: (context, i) {
                            final option = _options[i];
                            return ListTile(
                              key: ValueKey('$i:$option'),
                              title: Text(option),
                              leading: const Icon(Icons.drag_handle),
                              trailing: IconButton(
                                icon: const Icon(
                                    Icons.remove_circle_outline, size: 20),
                                tooltip: 'Remove option',
                                onPressed: () => _removeOption(i),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
    );
  }
}

Future<String?> _textDialog(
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
          labelText: 'Option',
          border: OutlineInputBorder(),
          isDense: true,
        ),
        autofocus: true,
        textCapitalization: TextCapitalization.sentences,
        onSubmitted: (v) => Navigator.of(ctx).pop(v.trim()),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel')),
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
