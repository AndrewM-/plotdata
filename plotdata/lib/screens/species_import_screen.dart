import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../repositories/database_helper.dart';
import '../repositories/species_repository.dart';
import '../screen_accents.dart';
import '../services/crash_log_service.dart';
import '../services/species_csv_parser.dart';

class SpeciesImportScreen extends StatefulWidget {
  const SpeciesImportScreen({super.key});

  @override
  State<SpeciesImportScreen> createState() => _SpeciesImportScreenState();
}

class _SpeciesImportScreenState extends State<SpeciesImportScreen> {
  String? _pickedFileName;

  // Multi-column mode: a header row plus data rows the user maps to fields.
  // Null in single-column (one scientific name per line) mode.
  List<String>? _headers;
  List<List<String>>? _dataRows;
  ColumnMapping? _mapping;

  // Optional include-filter (e.g. kingdom = Plantae) so an unfiltered ALA
  // export doesn't pull in animals/fungi. _filterCol is the column index (null
  // = no filter); the value lives in _filterValueController.
  int? _filterCol;
  final _filterValueController = TextEditingController();

  // The species to import, built from either mode.
  List<ParsedSpeciesRow>? _parsed;

  final _listNameController = TextEditingController();
  bool _isImporting = false;

  bool get _isMultiColumn => _headers != null;

  RowFilter get _filter =>
      RowFilter(column: _filterCol, value: _filterValueController.text);

  @override
  void dispose() {
    _listNameController.dispose();
    _filterValueController.dispose();
    super.dispose();
  }

  Future<void> _pickFile() async {
    FilePickerResult? result;
    try {
      result = await FilePicker.pickFiles(type: FileType.any);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open file picker: $e')),
        );
      }
      return;
    }

    if (result == null || result.files.isEmpty) return;
    final path = result.files.single.path;
    if (path == null) return;

    String content;
    try {
      final bytes = await File(path).readAsBytes();
      // Try UTF-8 first; fall back to Latin-1 for Windows-1252 / ISO-8859-1 exports.
      try {
        content = utf8.decode(bytes);
      } catch (_) {
        content = latin1.decode(bytes);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not read file: $e')),
        );
      }
      return;
    }

    final rows = parseDelimitedRows(content);
    final rawName = result.files.single.name;
    final baseName = rawName.contains('.')
        ? rawName.substring(0, rawName.lastIndexOf('.'))
        : rawName;

    if (hasHeaderRow(rows)) {
      // Multi-column: show the column-mapping UI, pre-filled by header names,
      // and a safety include-filter (kingdom = Plantae when present).
      final headers = rows.first;
      final dataRows = rows.sublist(1);
      final mapping = defaultColumnMapping(headers);
      final filter = defaultRowFilter(headers);
      setState(() {
        _pickedFileName = rawName;
        _headers = headers;
        _dataRows = dataRows;
        _mapping = mapping;
        _filterCol = filter.column;
        _filterValueController.text = filter.value ?? '';
        _parsed = mapDataRows(dataRows, mapping, filter: filter);
        _listNameController.text = baseName;
      });
    } else {
      // Single-column fallback: one scientific name per line.
      final parsed = parseScientificNameLines(content);
      setState(() {
        _pickedFileName = rawName;
        _headers = null;
        _dataRows = null;
        _mapping = null;
        _filterCol = null;
        _filterValueController.clear();
        _parsed = parsed;
        _listNameController.text = baseName;
      });
    }
  }

  void _updateMapping(ColumnMapping mapping) {
    setState(() {
      _mapping = mapping;
      _recompute();
    });
  }

  /// Rebuilds the parsed species from the current mapping + filter. Call inside
  /// a setState (or wrapped in one).
  void _recompute() {
    _parsed = mapDataRows(_dataRows!, _mapping!, filter: _filter);
  }

  Future<void> _import() async {
    final species = _parsed;
    if (species == null || species.isEmpty) return;

    final listName = _listNameController.text.trim();
    if (listName.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a list name.')),
      );
      return;
    }

    final openPath = DatabaseHelper.instance.openPath;
    if (openPath == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No file is open. Cannot import species.')),
      );
      return;
    }

    // Check if a list with this name already exists.
    final existingLists = await SpeciesRepository.instance.getAllNamedLists();
    final existing = existingLists.firstWhere(
      (l) => (l['name'] as String).toLowerCase() == listName.toLowerCase(),
      orElse: () => {},
    );

    if (existing.isNotEmpty) {
      if (!mounted) return;
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Replace existing list?'),
          content: Text(
            'A list named "$listName" already exists. '
            'Importing will replace its species. Continue?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Replace'),
            ),
          ],
        ),
      );
      if (confirm != true) return;
    }

    setState(() => _isImporting = true);

    try {
      final speciesData = species.map((sp) => sp.toMap()).toList();

      await SpeciesRepository.instance.importNamedList(
        name: listName,
        species: speciesData,
        sourceFile: _pickedFileName,
      );
    } catch (e, st) {
      await CrashLogService.instance.logError(
        'SpeciesImportScreen._import db=$openPath', e, st,
      );
      if (mounted) {
        setState(() => _isImporting = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Import failed: $e')),
        );
      }
      return;
    }

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
          content:
              Text('Imported ${species.length} species as "$listName"')),
    );
    context.pop();
  }

  @override
  Widget build(BuildContext context) {
    final parsed = _parsed;

    return Scaffold(
      backgroundColor: kScaffoldCream,
      appBar: AppBar(
        backgroundColor: kProjectsAccent,
        foregroundColor: Colors.white,
        title: const Text('Import Species List'),
        leading: BackButton(onPressed: () => context.pop()),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Pick a CSV/text file. A spreadsheet export with a header row '
              '(e.g. Darwin Core: scientificName, family, vernacularName, '
              'establishmentMeans) lets you map columns below. A plain file '
              'with one scientific name per line is imported as-is.',
              style: TextStyle(color: Colors.grey),
            ),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: _pickFile,
              icon: const Icon(Icons.upload_file),
              label: Text(_pickedFileName ?? 'Choose file'),
            ),
            if (_isMultiColumn && _mapping != null) ...[
              const SizedBox(height: 16),
              _buildColumnMapping(),
            ],
            if (parsed != null) ...[
              const SizedBox(height: 16),
              Text(
                'Found ${parsed.length} species',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              if (_filterNote() != null)
                Text(
                  _filterNote()!,
                  style: const TextStyle(color: Colors.grey, fontSize: 12),
                ),
              const SizedBox(height: 8),
              _buildPreview(parsed),
              const SizedBox(height: 16),
              TextField(
                controller: _listNameController,
                decoration: const InputDecoration(
                  labelText: 'List name',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: (_isImporting || parsed.isEmpty) ? null : _import,
                child: _isImporting
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white),
                      )
                    : const Text('Import'),
              ),
            ],
            const SizedBox(height: 12),
            TextButton(
              onPressed: () => context.go('/projects'),
              child: const Text('Skip for now'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildColumnMapping() {
    final headers = _headers!;
    final m = _mapping!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Map columns',
            style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        _RequiredColumnDropdown(
          label: 'Scientific name',
          headers: headers,
          value: m.scientific,
          onChanged: (v) =>
              _updateMapping(m.copyWith(scientific: v)),
        ),
        _OptionalColumnDropdown(
          label: 'Common name',
          headers: headers,
          value: m.commonName,
          onChanged: (v) =>
              _updateMapping(m.copyWith(commonName: () => v)),
        ),
        _OptionalColumnDropdown(
          label: 'Family',
          headers: headers,
          value: m.family,
          onChanged: (v) => _updateMapping(m.copyWith(family: () => v)),
        ),
        _OptionalColumnDropdown(
          label: 'Establishment means (origin)',
          headers: headers,
          value: m.establishmentMeans,
          onChanged: (v) =>
              _updateMapping(m.copyWith(establishmentMeans: () => v)),
        ),
        _OptionalColumnDropdown(
          label: 'Weed category',
          headers: headers,
          value: m.weedCategory,
          onChanged: (v) =>
              _updateMapping(m.copyWith(weedCategory: () => v)),
        ),
        _OptionalColumnDropdown(
          label: 'National conservation status',
          headers: headers,
          value: m.nationalStatus,
          onChanged: (v) =>
              _updateMapping(m.copyWith(nationalStatus: () => v)),
        ),
        _OptionalColumnDropdown(
          label: 'State conservation status',
          headers: headers,
          value: m.stateStatus,
          onChanged: (v) =>
              _updateMapping(m.copyWith(stateStatus: () => v)),
        ),
        const Padding(
          padding: EdgeInsets.only(top: 2, bottom: 4),
          child: Text(
            'A species with a national or state status is flagged as listed '
            'threatened (bold scientific name). Pick the column for the '
            'state/province you are working in.',
            style: TextStyle(color: Colors.grey, fontSize: 12),
          ),
        ),
        const Divider(height: 24),
        const Text('Only import matching rows (optional)',
            style: TextStyle(fontWeight: FontWeight.bold)),
        const Text(
          'Keep only rows whose chosen column equals a value — e.g. '
          'kingdom = Plantae to drop animals/fungi from an unfiltered '
          'Atlas of Living Australia export.',
          style: TextStyle(color: Colors.grey, fontSize: 12),
        ),
        _OptionalColumnDropdown(
          label: 'Filter column',
          headers: headers,
          value: _filterCol,
          onChanged: (v) => setState(() {
            _filterCol = v;
            _recompute();
          }),
        ),
        if (_filterCol != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: TextField(
              controller: _filterValueController,
              decoration: const InputDecoration(
                labelText: 'Keep rows where the column equals',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (_) => setState(_recompute),
            ),
          ),
      ],
    );
  }

  /// A grey note shown under the species count when the include-filter is
  /// active, so the surveyor can see how many rows it dropped.
  String? _filterNote() {
    if (!_isMultiColumn || !_filter.isActive) return null;
    final total = _dataRows!.length;
    final kept = _parsed?.length ?? 0;
    final header = _headers![_filterCol!].trim();
    final value = _filterValueController.text.trim();
    return 'Filtered to $header = "$value" — $kept of $total rows kept.';
  }

  Widget _buildPreview(List<ParsedSpeciesRow> parsed) {
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: Colors.grey.shade700),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        children: [
          for (final sp in parsed.take(10))
            ListTile(
              dense: true,
              title: Text(_previewTitle(sp)),
              subtitle: _previewSubtitle(sp) == null
                  ? null
                  : Text(_previewSubtitle(sp)!,
                      style: const TextStyle(fontSize: 11)),
            ),
          if (parsed.length > 10)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                '… and ${parsed.length - 10} more',
                style: const TextStyle(color: Colors.grey),
              ),
            ),
        ],
      ),
    );
  }

  String _previewTitle(ParsedSpeciesRow sp) {
    final common = sp.commonName;
    return (common != null && common.isNotEmpty)
        ? '${sp.fullName} — $common'
        : sp.fullName;
  }

  String? _previewSubtitle(ParsedSpeciesRow sp) {
    final parts = <String>[];
    if (sp.family != null) parts.add(sp.family!);
    if (sp.establishmentMeans != null) parts.add(sp.establishmentMeans!);
    if (sp.weedCategory != null) parts.add(sp.weedCategory!);
    if (sp.nationalStatus != null) parts.add('Nat: ${sp.nationalStatus}');
    if (sp.stateStatus != null) parts.add('State: ${sp.stateStatus}');
    return parts.isEmpty ? null : parts.join(' · ');
  }
}

/// A column picker for a required field — every header is selectable, no
/// "(none)" entry.
class _RequiredColumnDropdown extends StatelessWidget {
  final String label;
  final List<String> headers;
  final int value;
  final ValueChanged<int> onChanged;

  const _RequiredColumnDropdown({
    required this.label,
    required this.headers,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: DropdownButtonFormField<int>(
        initialValue: value,
        isExpanded: true,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
          isDense: true,
        ),
        items: [
          for (var i = 0; i < headers.length; i++)
            DropdownMenuItem(
              value: i,
              child: Text(_headerLabel(headers[i], i),
                  overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: (v) {
          if (v != null) onChanged(v);
        },
      ),
    );
  }
}

/// A column picker for an optional field — adds a leading "(none)" entry that
/// maps the field to null.
class _OptionalColumnDropdown extends StatelessWidget {
  final String label;
  final List<String> headers;
  final int? value;
  final ValueChanged<int?> onChanged;

  const _OptionalColumnDropdown({
    required this.label,
    required this.headers,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: DropdownButtonFormField<int?>(
        initialValue: value,
        isExpanded: true,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
          isDense: true,
        ),
        items: [
          const DropdownMenuItem<int?>(value: null, child: Text('(none)')),
          for (var i = 0; i < headers.length; i++)
            DropdownMenuItem<int?>(
              value: i,
              child: Text(_headerLabel(headers[i], i),
                  overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: onChanged,
      ),
    );
  }
}

String _headerLabel(String header, int index) {
  final h = header.trim();
  return h.isEmpty ? 'Column ${index + 1}' : h;
}
