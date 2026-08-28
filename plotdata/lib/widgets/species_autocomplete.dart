import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/plant_record.dart';
import '../providers/database_provider.dart';
import '../repositories/database_helper.dart';
import '../repositories/photo_repository.dart';
import '../repositories/plant_record_repository.dart';
import '../repositories/species_repository.dart';
import 'custom_field_form.dart';
import 'photo_viewer_page.dart';

class SpeciesAutocomplete extends ConsumerStatefulWidget {
  final int plotId;

  const SpeciesAutocomplete({super.key, required this.plotId});

  @override
  ConsumerState<SpeciesAutocomplete> createState() =>
      _SpeciesAutocompleteState();
}

class _SpeciesAutocompleteState extends ConsumerState<SpeciesAutocomplete> {
  final _controller = TextEditingController();
  final _formKey = GlobalKey<CustomFieldFormState>();
  Timer? _debounce;
  SpeciesSearchResult? _results;
  Map<String, dynamic>? _selectedSpecies;
  bool _showResults = false;
  bool _isSaving = false;
  String? _duplicateError;

  @override
  void initState() {
    super.initState();
    // A scientific name handed over by the recall sheet (mode flip mounted this
    // widget) seeds the search box; otherwise start with the full list.
    if (!_maybeApplySeed()) _runSearch('');
  }

  /// Consumes a pending [speciesEntrySeedProvider] scientific name (recall sheet
  /// → common-name pick) into the search box, clears the seed so it never
  /// re-fires, and returns true when a seed was applied. Only the singleBox seed
  /// belongs to this widget.
  bool _maybeApplySeed() {
    final seed = ref.read(speciesEntrySeedProvider);
    if (seed == null || seed.mode != SpeciesEntryMode.singleBox) return false;
    ref.read(speciesEntrySeedProvider.notifier).state = null;
    _applyScientificSeed(seed.value);
    return true;
  }

  /// Fills the box with [fullName] and runs the search, then pre-selects the
  /// row only on an exact name match — an unambiguous, deliberate pick from the
  /// recall sheet — so the entry form is ready without an extra tap. A
  /// non-exact seed just fills the box and shows the matches.
  Future<void> _applyScientificSeed(String fullName) async {
    _controller.text = fullName;
    await _runSearch(fullName);
    final r = _results;
    if (r == null) return;
    for (final s in [...r.projectMatches, ...r.listMatches]) {
      if (s['full_name'] == fullName) {
        _selectSpecies(s);
        return;
      }
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _runSearch(String query) async {
    final projectId = ref.read(currentProjectProvider) ?? 0;
    // Await the resolved id — a plain .valueOrNull read returns null while the
    // FutureProvider is still loading, which silently scopes the search to
    // project-overflow only and shows no named-list species.
    final namedListId = await ref.read(
      currentProjectSpeciesListIdProvider.future,
    );
    final mode = ref.read(speciesMatchModeProvider);
    final results = await SpeciesRepository.instance.searchSpecies(
      query: query,
      currentProjectId: projectId,
      namedListId: namedListId,
      mode: mode,
    );
    if (mounted) {
      setState(() {
        _results = results;
        final hasAny =
            results.projectMatches.isNotEmpty || results.listMatches.isNotEmpty;
        _showResults = _selectedSpecies == null && hasAny;
      });
    }
  }

  void _onTextChanged(String value) {
    if (_selectedSpecies != null) {
      setState(() => _selectedSpecies = null);
    }
    _debounce?.cancel();
    _debounce = Timer(
      const Duration(milliseconds: 150),
      () => _runSearch(value),
    );
  }

  void _selectSpecies(Map<String, dynamic> species) {
    setState(() {
      _selectedSpecies = species;
      _controller.text = species['full_name'] as String;
      _showResults = false;
      _duplicateError = null;
    });
  }

  /// Opens a read-only viewer with every photo of [fullName] in the current
  /// project (across all its records). Pushes the viewer even when there are
  /// no photos yet — it shows its own "no photos" state.
  Future<void> _summonPhotos(String fullName) async {
    final projectId = ref.read(currentProjectProvider) ?? 0;
    final photos = await PhotoRepository.instance.getPhotosForFullNameInProject(
      projectId,
      fullName,
    );
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PhotoViewerPage(
          photos: photos,
          title: fullName,
          emptyMessage: 'No photos for this working name yet.',
        ),
      ),
    );
  }

  void _clearSelection() {
    setState(() {
      _selectedSpecies = null;
      _controller.clear();
      _showResults = false;
      _duplicateError = null;
    });
    _runSearch('');
  }

  Future<void> _addRecord() async {
    if (_isSaving) return;

    // Resolve species: either a list selection or free-text typed value.
    final Map<String, dynamic> speciesData;
    if (_selectedSpecies != null) {
      speciesData = _selectedSpecies!;
    } else {
      final typed = _controller.text.trim();
      if (typed.isEmpty) return;
      if (_formKey.currentState?.validate() == false) return;
      setState(() => _isSaving = true);
      try {
        final spaceIdx = typed.indexOf(' ');
        final genus = spaceIdx == -1 ? typed : typed.substring(0, spaceIdx);
        final epithet = spaceIdx == -1 ? null : typed.substring(spaceIdx + 1);
        final projectId = ref.read(currentProjectProvider) ?? 0;
        speciesData = await SpeciesRepository.instance.upsertSpeciesIfMissing(
          fullName: typed,
          genus: genus,
          speciesEpithet: epithet,
          projectId: projectId,
        );
      } on Exception {
        if (mounted) setState(() => _isSaving = false);
        return;
      }
    }

    if (!_isSaving) {
      if (_formKey.currentState?.validate() == false) return;
      setState(() => _isSaving = true);
    }

    try {
      final defs =
          ref.read(customFieldDefsForSiteProvider(widget.plotId)).valueOrNull ??
          [];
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
        _selectedSpecies = null;
        _controller.clear();
        _showResults = false;
        _duplicateError = null;
      });
      _runSearch('');
    } on DatabaseWriteException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Could not save. Check device storage.'),
            action: SnackBarAction(
              label: 'Copy error details',
              onPressed: () =>
                  Clipboard.setData(ClipboardData(text: e.toString())),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  /// Builds the two-section results list: species already recorded in this
  /// project (subtly tinted) above the rest of the assigned list, each capped
  /// with a "+N more" line when there are further matches off-screen.
  List<Widget> _buildResultRows(
    BuildContext context,
    SpeciesSearchResult r,
    String? listName,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final tint = scheme.primaryContainer.withValues(alpha: 0.4);
    final workingTint = scheme.errorContainer.withValues(alpha: 0.4);
    final headerStyle = Theme.of(context).textTheme.labelSmall?.copyWith(
      color: scheme.primary,
      fontWeight: FontWeight.bold,
      letterSpacing: 0.5,
    );
    final moreStyle = Theme.of(context).textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
      fontStyle: FontStyle.italic,
    );

    Widget header(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Text(text.toUpperCase(), style: headerStyle),
    );

    // Recorded species keep the subtle tint to distinguish them, but no
    // leading icon — the rows are search-only, not a doorway to another form.
    // A working name (any record of this full_name flagged 'Working name' in
    // the project) takes precedence with a red tint; long-press summons all
    // its photos. Precedence: working (red) > recorded (primary) > none.
    // Rows show the scientific name only (the dropdown is for fast field
    // entry). Common name / family are still matched by searchSpecies — typing
    // a common name finds the species — they are just not displayed here.
    Widget tile(Map<String, dynamic> s, {bool recorded = false}) {
      final isWorking = (s['is_working_name'] as int? ?? 0) == 1;
      // A listed threatened species (any national/state status) is bolded so it
      // visually triggers sample collection / photography during fast entry.
      final isThreatened = isListedThreatened(s);
      return ListTile(
        dense: true,
        // Compact, but with a slightly taller target than the minimum so the
        // surveyor doesn't mis-tap the row above/below, and a larger font for
        // readability with field glasses.
        visualDensity: const VisualDensity(vertical: -1),
        minVerticalPadding: 0,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12),
        tileColor: isWorking
            ? workingTint
            : recorded
            ? tint
            : null,
        title: Text(
          s['full_name'] as String,
          style: TextStyle(
            fontSize: 17,
            fontWeight: isThreatened ? FontWeight.bold : FontWeight.normal,
          ),
        ),
        onTap: () => _selectSpecies(s),
        onLongPress: isWorking
            ? () => _summonPhotos(s['full_name'] as String)
            : null,
      );
    }

    Widget more(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: Text(text, style: moreStyle),
    );

    final rows = <Widget>[];

    if (r.projectMatches.isNotEmpty) {
      rows.add(header('In this project'));
      rows.addAll(r.projectMatches.map((s) => tile(s, recorded: true)));
      final hidden = r.projectTotal - r.projectMatches.length;
      if (hidden > 0) rows.add(more('+ $hidden more in project'));
    }

    if (r.listMatches.isNotEmpty) {
      if (rows.isNotEmpty) rows.add(const Divider(height: 1));
      rows.add(header(listName ?? 'Species'));
      rows.addAll(r.listMatches.map((s) => tile(s)));
      final hidden = r.listTotal - r.listMatches.length;
      if (hidden > 0) rows.add(more('+ $hidden more — keep typing to narrow'));
    }

    return rows;
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<int?>>(currentProjectSpeciesListIdProvider, (
      prev,
      next,
    ) {
      if (prev?.valueOrNull != next.valueOrNull) {
        _runSearch(_controller.text);
      }
    });
    // Re-run the search whenever the match mode is toggled.
    ref.listen<SpeciesMatchMode>(speciesMatchModeProvider, (prev, next) {
      if (prev != next) _runSearch(_controller.text);
    });
    // Re-run when the plot's records change — e.g. a record's name confidence
    // set to 'Working name' in Record Detail — so the red working-name tint
    // (and the recorded-in-project tint) refresh without retyping.
    ref.listen<AsyncValue<List<PlantRecord>>>(plantRecordsProvider, (_, _) {
      _runSearch(_controller.text);
    });
    // A scientific name arriving from the recall sheet while this box is already
    // shown (mode was already singleBox, so no remount): fill it now.
    ref.listen<SpeciesEntrySeed?>(speciesEntrySeedProvider, (_, next) {
      if (next != null && next.mode == SpeciesEntryMode.singleBox) {
        _maybeApplySeed();
      }
    });

    final defs =
        ref.watch(customFieldDefsForSiteProvider(widget.plotId)).valueOrNull ??
        [];
    final suspended = ref.watch(siteMandatorySuspendedProvider);
    final hasText = _controller.text.trim().isNotEmpty;
    final listName = ref
        .watch(currentProjectSpeciesListNameProvider)
        .valueOrNull;
    final matchMode = ref.watch(speciesMatchModeProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: _controller,
          decoration: InputDecoration(
            hintText: listName == null
                ? 'Search species…'
                : 'Search species… · $listName',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_selectedSpecies != null || _controller.text.isNotEmpty)
                  IconButton(
                    icon: const Icon(Icons.clear),
                    tooltip: 'Clear',
                    onPressed: _clearSelection,
                  ),
                PopupMenuButton<SpeciesMatchMode>(
                  icon: const Icon(Icons.tune),
                  tooltip: matchMode == SpeciesMatchMode.startsWith
                      ? 'Matching: Starts with'
                      : 'Matching: Contains',
                  initialValue: matchMode,
                  onSelected: (m) =>
                      ref.read(speciesMatchModeProvider.notifier).set(m),
                  itemBuilder: (context) => const [
                    PopupMenuItem(
                      value: SpeciesMatchMode.startsWith,
                      child: Text('Starts with'),
                    ),
                    PopupMenuItem(
                      value: SpeciesMatchMode.contains,
                      child: Text('Contains'),
                    ),
                  ],
                ),
              ],
            ),
            border: const OutlineInputBorder(),
            isDense: true,
          ),
          onChanged: _onTextChanged,
        ),
        if (_showResults && _results != null)
          ConstrainedBox(
            // Tall results list — give it most of the entry panel so ~10–12
            // matches are visible at once during fast field entry.
            constraints: const BoxConstraints(maxHeight: 480),
            child: Card(
              margin: EdgeInsets.zero,
              child: ListView(
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                children: _buildResultRows(context, _results!, listName),
              ),
            ),
          ),
        // Show the entry form when a list item is selected OR when the user
        // has typed text (free-text entry path).
        if (_selectedSpecies != null || hasText) ...[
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
                color: Theme.of(context).colorScheme.error,
                fontSize: 12,
              ),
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
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Text('Add record'),
          ),
        ],
      ],
    );
  }
}
