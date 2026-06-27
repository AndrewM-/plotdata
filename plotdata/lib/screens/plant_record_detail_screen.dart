import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../models/custom_field_def.dart';
import '../models/photo_record.dart';
import '../models/plant_record.dart';
import '../models/project.dart';
import '../providers/database_provider.dart';
import '../screen_accents.dart';
import '../repositories/photo_repository.dart';
import '../repositories/plant_record_repository.dart';
import '../repositories/project_repository.dart';
import '../repositories/species_repository.dart';
import '../widgets/custom_field_form.dart';
import '../widgets/name_confidence_field.dart';
import '../widgets/photo_gallery_widget.dart';

class PlantRecordDetailScreen extends ConsumerStatefulWidget {
  final int projectId;
  final int siteId;
  final int recordId;

  const PlantRecordDetailScreen({
    super.key,
    required this.projectId,
    required this.siteId,
    required this.recordId,
  });

  @override
  ConsumerState<PlantRecordDetailScreen> createState() =>
      _PlantRecordDetailScreenState();
}

class _PlantRecordDetailScreenState
    extends ConsumerState<PlantRecordDetailScreen> {
  PlantRecord? _record;
  List<CustomFieldDef>? _defs;
  Map<String, String> _customValues = {};
  List<PhotoRecord> _photos = [];
  String _projectName = '';
  String _nameConfidence = 'Field ID';
  bool _specimenCollected = false;
  late TextEditingController _notesController;
  late TextEditingController _nameController;
  // The scientific name is read-only by default so it can't be changed by an
  // accidental tap during fast field entry; the pencil toggles editing on.
  bool _editingName = false;
  bool _loading = true;
  bool _saving = false;

  // Read-only common name / family for the current scientific name, looked up
  // from the species list. They appear when the name matches a known species
  // and clear when it is edited to something not on any list. Made-up names
  // simply have neither (many natives lack a unique common name; every listed
  // species has a family).
  String? _commonName;
  String? _family;
  // Conservation status for the current scientific name, looked up alongside the
  // common name / family. Country-neutral labels (national / state). Either being
  // non-empty marks the species listed-threatened and bolds the name.
  String? _nationalStatus;
  String? _stateStatus;
  Timer? _nameLookupDebounce;

  bool get _isThreatened =>
      (_nationalStatus?.trim().isNotEmpty ?? false) ||
      (_stateStatus?.trim().isNotEmpty ?? false);

  @override
  void initState() {
    super.initState();
    _notesController = TextEditingController();
    _nameController = TextEditingController();
    _load();
  }

  Future<void> _load() async {
    final results = await Future.wait([
      PlantRecordRepository.instance.getPlantRecordById(widget.recordId),
      ref.read(customFieldDefsForProjectProvider(widget.projectId).future),
      PhotoRepository.instance.getPhotosForRecord(widget.recordId),
      ProjectRepository.instance.getProjectById(widget.projectId),
    ]);
    final record = results[0] as PlantRecord?;
    final defs = results[1] as List<CustomFieldDef>;
    final photos = results[2] as List<PhotoRecord>;
    final project = results[3] as Project?;
    if (!mounted) return;
    setState(() {
      _record = record;
      _defs = defs;
      _photos = photos;
      _projectName = project?.projectName ?? '';
      if (record != null) {
        _customValues = record.customValuesJson != null
            ? Map<String, String>.from(
                jsonDecode(record.customValuesJson!) as Map,
              )
            : {};
        _nameConfidence = record.nameConfidence;
        _specimenCollected = record.specimenCollected;
        _notesController.text = record.notes ?? '';
        _nameController.text = record.fullName;
      }
      _loading = false;
    });
    if (record != null) {
      await _lookupNameMeta(record.fullName);
    }
  }

  /// Refreshes the read-only common name / family for [name] from the species
  /// list. Clears both when the name is blank or matches no listed species.
  Future<void> _lookupNameMeta(String name) async {
    final trimmed = name.trim();
    final row = trimmed.isEmpty
        ? null
        : await SpeciesRepository.instance.getSpeciesByFullName(trimmed);
    if (!mounted) return;
    setState(() {
      _commonName = row?['common_name'] as String?;
      _family = row?['family'] as String?;
      _nationalStatus = row?['national_status'] as String?;
      _stateStatus = row?['state_status'] as String?;
    });
  }

  void _onNameChanged(String value) {
    _nameLookupDebounce?.cancel();
    _nameLookupDebounce = Timer(
      const Duration(milliseconds: 200),
      () => _lookupNameMeta(value),
    );
  }

  Future<void> _addPhoto(String filePath, double? lat, double? lon) async {
    await PhotoRepository.instance.insertRecordPhoto(
      widget.recordId,
      filePath,
      lat,
      lon,
    );
    final photos = await PhotoRepository.instance.getPhotosForRecord(
      widget.recordId,
    );
    if (mounted) setState(() => _photos = photos);
  }

  Future<void> _deletePhoto(PhotoRecord photo) async {
    await PhotoRepository.instance.deleteRecordPhoto(photo.id!);
    final photos = await PhotoRepository.instance.getPhotosForRecord(
      widget.recordId,
    );
    if (mounted) setState(() => _photos = photos);
  }

  @override
  void dispose() {
    _nameLookupDebounce?.cancel();
    _notesController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  /// Writes the current form state back to the record. Does not navigate.
  /// Returns silently when there is nothing to save.
  Future<void> _persist() async {
    if (_record == null) return;

    // A corrected scientific name fixes misidentifications (e.g. a renamed
    // genus, Isotoma → Lithotoma) and free-text spelling slips. Split on the
    // first space like the entry screens, and register the corrected name in
    // the project's species list so it's reusable. A blank field keeps the
    // existing name rather than wiping it.
    var genus = _record!.genus;
    var epithet = _record!.speciesEpithet;
    var fullName = _record!.fullName;
    final typed = _nameController.text.trim();
    if (typed.isNotEmpty && typed != _record!.fullName) {
      final spaceIdx = typed.indexOf(' ');
      genus = spaceIdx == -1 ? typed : typed.substring(0, spaceIdx);
      epithet = spaceIdx == -1 ? null : typed.substring(spaceIdx + 1).trim();
      fullName = typed;
      await SpeciesRepository.instance.upsertSpeciesIfMissing(
        fullName: fullName,
        genus: genus,
        speciesEpithet: epithet,
        projectId: widget.projectId,
      );
    }

    final updated = PlantRecord(
      id: _record!.id,
      plotId: _record!.plotId,
      genus: genus,
      speciesEpithet: epithet,
      fullName: fullName,
      customValuesJson: jsonEncode(_customValues),
      notes: _notesController.text.trim(),
      nameConfidence: _nameConfidence,
      specimenCollected: _specimenCollected,
      createdAt: _record!.createdAt,
    );
    await PlantRecordRepository.instance.updatePlantRecord(updated);
    // Keep the in-memory record in sync so a subsequent exit doesn't re-detect
    // the name as "changed" and so the displayed value is correct.
    if (mounted) setState(() => _record = updated);
  }

  /// Saves and leaves. Wired to the Save button, the Back button, and the
  /// system back gesture (via PopScope) so an edit — a corrected name in
  /// particular — is never silently lost on the way out.
  Future<void> _saveAndExit() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await _persist();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
    if (mounted) context.pop();
  }

  Future<void> _confirmDelete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove record?'),
        content: Text(
          'Remove ${_record!.fullName}? The data is not permanently deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed == true && _record?.id != null) {
      await PlantRecordRepository.instance.deletePlantRecord(_record!.id!);
      if (mounted) context.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // Intercept the system back gesture so the record is saved on the way
      // out, then complete the pop ourselves.
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _saveAndExit();
      },
      child: Scaffold(
        backgroundColor: kScaffoldCream,
        appBar: AppBar(
          backgroundColor: kSitesAccent,
          foregroundColor: Colors.white,
          title: const Text('Plant Record'),
          leading: BackButton(onPressed: _saveAndExit),
          actions: [
            if (!_loading && _record != null)
              _saving
                  ? const Padding(
                      padding: EdgeInsets.all(14),
                      child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : IconButton(
                      icon: const Icon(Icons.save),
                      tooltip: 'Save',
                      onPressed: _saveAndExit,
                    ),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _record == null
            ? const Center(child: Text('Record not found.'))
            : _buildBody(),
      ),
    );
  }

  /// Read-only common name / family and conservation status for the current
  /// scientific name. Renders nothing when none is known (a made-up name, or a
  /// name not on any list).
  Widget _buildNameMeta() {
    final common = _commonName?.trim();
    final family = _family?.trim();
    final national = _nationalStatus?.trim();
    final state = _stateStatus?.trim();
    final hasCommon = common != null && common.isNotEmpty;
    final hasFamily = family != null && family.isNotEmpty;
    final hasNational = national != null && national.isNotEmpty;
    final hasState = state != null && state.isNotEmpty;
    if (!hasCommon && !hasFamily && !hasNational && !hasState) {
      return const SizedBox.shrink();
    }

    // Larger than a normal caption: a surveyor wearing glasses set for the
    // ground (1.5 m+) still needs to read these comfortably on the device.
    final style = TextStyle(
      fontSize: 18,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    // Conservation status uses the error colour and bold weight to mirror the
    // bolded name and read as a "collect a sample / photograph" trigger.
    final statusStyle = TextStyle(
      fontSize: 18,
      fontWeight: FontWeight.bold,
      color: Theme.of(context).colorScheme.error,
    );
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (hasCommon) Text(common, style: style),
          if (hasFamily) Text(family, style: style),
          if (hasNational)
            Text('National status: $national', style: statusStyle),
          if (hasState) Text('State status: $state', style: statusStyle),
        ],
      ),
    );
  }

  Widget _buildBody() {
    final defs = _defs!;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: _editingName
                    ? TextField(
                        controller: _nameController,
                        autofocus: true,
                        style: TextStyle(
                          fontStyle: FontStyle.italic,
                          fontSize: 20,
                          fontWeight: _isThreatened
                              ? FontWeight.bold
                              : FontWeight.normal,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Scientific name',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        textCapitalization: TextCapitalization.words,
                        onChanged: _onNameChanged,
                        onSubmitted: (_) =>
                            setState(() => _editingName = false),
                      )
                    : Text(
                        _nameController.text,
                        style: TextStyle(
                          fontStyle: FontStyle.italic,
                          fontSize: 20,
                          fontWeight: _isThreatened
                              ? FontWeight.bold
                              : FontWeight.normal,
                        ),
                      ),
              ),
              IconButton(
                icon: Icon(_editingName ? Icons.check : Icons.edit_outlined),
                tooltip: _editingName ? 'Done editing name' : 'Edit name',
                onPressed: () => setState(() => _editingName = !_editingName),
              ),
            ],
          ),
          _buildNameMeta(),
          const SizedBox(height: 16),
          if (defs.isNotEmpty) ...[
            CustomFieldForm(
              defs: defs,
              initialValues: _customValues,
              onChanged: (v) => setState(() => _customValues = v),
            ),
            const SizedBox(height: 8),
          ],
          NameConfidenceField(
            initialValue: _nameConfidence,
            onChanged: (v) => setState(() => _nameConfidence = v),
          ),
          CheckboxListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('Specimen collected'),
            value: _specimenCollected,
            onChanged: (v) => setState(() => _specimenCollected = v ?? false),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _notesController,
            decoration: const InputDecoration(
              labelText: 'Notes',
              border: OutlineInputBorder(),
            ),
            maxLines: 3,
          ),
          const SizedBox(height: 16),
          PhotoGalleryWidget(
            photos: _photos,
            storageSubDir: 'records',
            projectName: _projectName,
            onAdd: _addPhoto,
            onDelete: _deletePhoto,
          ),
          const SizedBox(height: 24),
          Center(
            child: OutlinedButton.icon(
              onPressed: _confirmDelete,
              icon: const Icon(Icons.delete_outline),
              label: const Text('Remove record'),
              style: OutlinedButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error,
                side: BorderSide(color: Theme.of(context).colorScheme.error),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
