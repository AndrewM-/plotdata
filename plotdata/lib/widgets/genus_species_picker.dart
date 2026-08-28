import 'dart:convert';
import 'package:dropdown_search/dropdown_search.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/plant_record.dart';
import '../providers/database_provider.dart';
import '../repositories/database_helper.dart';
import '../repositories/plant_record_repository.dart';
import '../repositories/species_repository.dart';
import 'custom_field_form.dart';

class GenusSpeciesPicker extends ConsumerStatefulWidget {
  final int plotId;

  const GenusSpeciesPicker({super.key, required this.plotId});

  @override
  ConsumerState<GenusSpeciesPicker> createState() => _GenusSpeciesPickerState();
}

class _GenusSpeciesPickerState extends ConsumerState<GenusSpeciesPicker> {
  /// Botanical partial-identification shorthands offered for every genus so a
  /// surveyor can record an unidentified plant (`Eucalyptus sp.`) consistently.
  static const _partialEpithets = ['sp.', 'spp.'];

  final _formKey = GlobalKey<CustomFieldFormState>();
  List<String> _genera = [];
  String? _selectedGenus;
  List<Map<String, dynamic>> _speciesOptions = [];
  Map<String, dynamic>? _selectedSpecies;
  bool _isSaving = false;
  String? _duplicateError;

  @override
  void initState() {
    super.initState();
    _loadGenera();
    // Consume a genus handed over by the name-recall sheet when this picker is
    // freshly mounted by the mode flip (the already-mounted case is handled by
    // the ref.listen in build).
    _maybeApplySeed();
  }

  /// Applies a pending [speciesEntrySeedProvider] genus (recall sheet → genus
  /// pick) into the genus box, then clears the seed so it never re-fires. Only
  /// the twoDropdown seed belongs to this widget.
  void _maybeApplySeed() {
    final seed = ref.read(speciesEntrySeedProvider);
    if (seed == null || seed.mode != SpeciesEntryMode.twoDropdown) return;
    ref.read(speciesEntrySeedProvider.notifier).state = null;
    _selectedGenus = seed.value;
    _selectedSpecies = null;
    _duplicateError = null;
    _loadSpeciesForGenus(seed.value);
  }

  Future<void> _loadGenera() async {
    final projectId = ref.read(currentProjectProvider) ?? 0;
    // Await the resolved id (see SpeciesAutocomplete._runSearch): a .valueOrNull
    // read can be null mid-load and silently hide all named-list species.
    final namedListId =
        await ref.read(currentProjectSpeciesListIdProvider.future);
    final genera = await SpeciesRepository.instance
        .getDistinctGenera(projectId, namedListId: namedListId);
    if (mounted) setState(() => _genera = genera);
  }

  Future<void> _loadSpeciesForGenus(String genus) async {
    final projectId = ref.read(currentProjectProvider) ?? 0;
    final namedListId =
        await ref.read(currentProjectSpeciesListIdProvider.future);
    final species = await SpeciesRepository.instance.getSpeciesForGenus(
      genus: genus,
      projectId: projectId,
      namedListId: namedListId,
    );
    if (mounted) {
      setState(() {
        _speciesOptions = List<Map<String, dynamic>>.from(species);
        _selectedSpecies = null;
      });
    }
  }

  Future<void> _addRecord() async {
    if (_selectedSpecies == null || _isSaving) return;
    if (_formKey.currentState?.validate() == false) return;

    setState(() => _isSaving = true);
    try {
      final projectId = ref.read(currentProjectProvider) ?? 0;
      final defs = ref.read(customFieldDefsForSiteProvider(widget.plotId)).valueOrNull ?? [];

      // Free-text species not yet in sc_species_list: insert it first so
      // insertPlantRecord's global_use_count UPDATE can find it.
      final speciesData = (_selectedSpecies!['id'] == null)
          ? await SpeciesRepository.instance.upsertSpeciesIfMissing(
              fullName: _selectedSpecies!['full_name'] as String,
              genus: _selectedSpecies!['genus'] as String,
              speciesEpithet: _selectedSpecies!['species_epithet'] as String?,
              projectId: projectId,
            )
          : _selectedSpecies!;

      final fullName = speciesData['full_name'] as String;

      // Read straight from the form so untouched defaults are saved even when a
      // selection change has reset the cached _customValues (see
      // CustomFieldFormState.values).
      final values =
          _formKey.currentState?.values ?? const <String, String>{};

      final isDuplicate = await PlantRecordRepository.instance
          .findDuplicateRecord(widget.plotId, fullName, values, defs,
              allowRepeats: ref
                      .read(fieldSetForSiteProvider(widget.plotId))
                      .valueOrNull
                      ?.allowRepeats ??
                  false);
      if (isDuplicate) {
        setState(() {
          _duplicateError = '"$fullName" is already recorded with these values';
          _isSaving = false;
        });
        return;
      }

      final customValuesJson = defs.isEmpty ? null : jsonEncode(values);

      await PlantRecordRepository.instance.insertPlantRecord(
        PlantRecord(
          plotId: widget.plotId,
          genus: speciesData['genus'] as String,
          speciesEpithet: speciesData['species_epithet'] as String?,
          fullName: fullName,
          customValuesJson: customValuesJson,
        ),
      );

      setState(() {
        _selectedGenus = null;
        _selectedSpecies = null;
        _speciesOptions = [];
        _duplicateError = null;
      });
      _loadGenera();
    } on DatabaseWriteException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: const Text('Could not save. Check device storage.'),
          action: SnackBarAction(
            label: 'Copy error details',
            onPressed: () =>
                Clipboard.setData(ClipboardData(text: e.toString())),
          ),
        ));
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  /// Compact popup row so more genera/species are visible at once (the default
  /// dropdown_search item is a roomy ListTile — only ~9 fit above the keyboard).
  Widget _denseTile(BuildContext context, String text, bool isSelected) =>
      ListTile(
        dense: true,
        visualDensity: VisualDensity.compact,
        selected: isSelected,
        title: Text(text),
      );

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<int?>>(currentProjectSpeciesListIdProvider, (prev, next) {
      if (prev?.valueOrNull != next.valueOrNull) {
        _loadGenera();
      }
    });
    // A genus arriving from the recall sheet while this picker is already shown
    // (mode was already twoDropdown, so no remount): fill the genus box now.
    ref.listen<SpeciesEntrySeed?>(speciesEntrySeedProvider, (_, next) {
      if (next != null && next.mode == SpeciesEntryMode.twoDropdown) {
        setState(_maybeApplySeed);
      }
    });

    final defs = ref.watch(customFieldDefsForSiteProvider(widget.plotId)).valueOrNull ?? [];
    final suspended = ref.watch(siteMandatorySuspendedProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        // Genus — free-text allowed: the filter text is injected as an option
        // when it doesn't match any existing genus.
        DropdownSearch<String>(
          items: (filter, _) {
            final trimmed = filter.trim();
            // Starts-with match: typing "R" lists every R genus to scroll, and
            // a contains search isn't useful for navigating a genus list.
            final filtered = _genera
                .where((g) =>
                    filter.isEmpty ||
                    g.toLowerCase().startsWith(filter.toLowerCase()))
                .toList();
            if (trimmed.isNotEmpty &&
                !_genera.any(
                    (g) => g.toLowerCase() == trimmed.toLowerCase())) {
              filtered.insert(0, trimmed);
            }
            return filtered;
          },
          selectedItem: _selectedGenus,
          decoratorProps: const DropDownDecoratorProps(
            decoration: InputDecoration(
              labelText: 'Genus',
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),
          // modalBottomSheet (not menu): a full route reliably raises the
          // keyboard via autofocus, and gives a tall scrollable list for
          // large genera with hundreds of species.
          popupProps: PopupProps.modalBottomSheet(
            showSearchBox: true,
            searchFieldProps: const TextFieldProps(autofocus: true),
            searchDelay: Duration.zero,
            constraints: const BoxConstraints(maxHeight: 600),
            itemBuilder: (context, item, isDisabled, isSelected) =>
                _denseTile(context, item, isSelected),
          ),
          onChanged: (v) {
            setState(() {
              _selectedGenus = v;
              _selectedSpecies = null;
              _speciesOptions = [];
              _duplicateError = null;
            });
            if (v != null) _loadSpeciesForGenus(v);
          },
        ),
        const SizedBox(height: 8),
        // Species epithet — free-text allowed: the filter text is injected as
        // a synthetic entry when it doesn't match any existing species for
        // the selected genus.
        DropdownSearch<Map<String, dynamic>>(
          selectedItem: _selectedSpecies,
          enabled: _selectedGenus != null,
          items: (filter, _) {
            final trimmed = filter.trim();
            final lower = filter.toLowerCase();
            final filtered = _speciesOptions
                .where((s) =>
                    filter.isEmpty ||
                    (s['species_epithet'] as String? ?? '')
                        .toLowerCase()
                        .contains(lower) ||
                    (s['full_name'] as String).toLowerCase().contains(lower))
                .toList();
            if (_selectedGenus != null) {
              final genus = _selectedGenus!;
              // Free-text typed entry — skip the reserved partial-ID
              // shorthands; those are offered as standard entries below.
              if (trimmed.isNotEmpty &&
                  !_partialEpithets.contains(trimmed.toLowerCase()) &&
                  !_speciesOptions.any((s) =>
                      (s['species_epithet'] as String? ?? '').toLowerCase() ==
                      trimmed.toLowerCase())) {
                filtered.insert(0, {
                  'full_name': '$genus $trimmed'.trim(),
                  'genus': genus,
                  'species_epithet': trimmed,
                  'id': null,
                  'global_use_count': 0,
                });
              }
              // Standard partial-identification shorthands, prepended (subject
              // to the filter) so `sp.` ends up first, then `spp.`.
              for (final epithet in _partialEpithets.reversed) {
                if (filter.isNotEmpty && !epithet.contains(lower)) continue;
                if (_speciesOptions.any((s) =>
                    (s['species_epithet'] as String? ?? '').toLowerCase() ==
                    epithet)) {
                  continue;
                }
                filtered.insert(0, {
                  'full_name': '$genus $epithet',
                  'genus': genus,
                  'species_epithet': epithet,
                  'id': null,
                  'global_use_count': 0,
                });
              }
            }
            return filtered;
          },
          itemAsString: (s) =>
              (s['species_epithet'] as String?)?.isNotEmpty == true
                  ? s['species_epithet'] as String
                  : s['full_name'] as String,
          compareFn: (a, b) => a['full_name'] == b['full_name'],
          decoratorProps: const DropDownDecoratorProps(
            decoration: InputDecoration(
              labelText: 'Species',
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),
          popupProps: PopupProps.modalBottomSheet(
            showSearchBox: true,
            searchFieldProps: const TextFieldProps(autofocus: true),
            searchDelay: Duration.zero,
            constraints: const BoxConstraints(maxHeight: 600),
            itemBuilder: (context, item, isDisabled, isSelected) => _denseTile(
              context,
              (item['species_epithet'] as String?)?.isNotEmpty == true
                  ? item['species_epithet'] as String
                  : item['full_name'] as String,
              isSelected,
            ),
          ),
          onChanged: (v) => setState(() {
            _selectedSpecies = v;
            _duplicateError = null;
          }),
        ),
        if (_selectedSpecies != null) ...[
          const SizedBox(height: 8),
          Text(
            _selectedSpecies!['full_name'] as String,
            style: const TextStyle(fontStyle: FontStyle.italic),
            textAlign: TextAlign.center,
          ),
          if (defs.isNotEmpty) ...[
            const SizedBox(height: 8),
            CustomFieldForm(
              key: _formKey,
              defs: defs,
              fieldsActive: !suspended,
              // Seeds carry-forward fields from the site's last record. The
              // form is disposed on every species selection, so it re-seeds
              // from a value this provider has already refreshed post-save.
              carryForwardValues: ref
                      .watch(lastRecordValuesProvider(widget.plotId))
                      .valueOrNull ??
                  const {},
              onChanged: (_) => setState(() => _duplicateError = null),
            ),
          ],
          if (_duplicateError != null) ...[
            const SizedBox(height: 4),
            Text(
              _duplicateError!,
              style: TextStyle(
                  color: Theme.of(context).colorScheme.error, fontSize: 12),
            ),
          ],
          const SizedBox(height: 8),
          FilledButton(
            onPressed: _isSaving ? null : _addRecord,
            child: _isSaving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white),
                  )
                : const Text('Add record'),
          ),
        ],
      ],
    );
  }
}
