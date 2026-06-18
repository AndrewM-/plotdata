import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/database_provider.dart';
import '../repositories/species_repository.dart';

/// Opens the scientific-name recall sheet over Site Detail. A surveyor who has
/// gone blank on a scientific name browses the assigned list by **family**
/// (heading → genera) or searches by **common name**, then taps a result; the
/// chosen value is seeded into the live entry widget and the entry mode flips
/// to match (genus → twoDropdown, scientific name → singleBox).
///
/// A bottom sheet (not a dialog) so it slides up for one-handed field use and
/// dismisses with the existing swipe / back gesture.
Future<void> showNameRecallSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => const _NameRecallSheet(),
  );
}

enum _RecallMode { family, commonName, status }

/// Sub-filter within Status mode: show everything, only threatened (national /
/// state listed), or only weeds. Offered only when the list carries both kinds.
enum _StatusFilter { all, threatened, weed }

class _NameRecallSheet extends ConsumerStatefulWidget {
  const _NameRecallSheet();

  @override
  ConsumerState<_NameRecallSheet> createState() => _NameRecallSheetState();
}

class _NameRecallSheetState extends ConsumerState<_NameRecallSheet> {
  _RecallMode _mode = _RecallMode.family;

  // Family mode.
  List<({String family, List<String> genera})> _families = [];
  final _familyFilterController = TextEditingController();
  String _familyFilter = '';
  bool _loading = true;

  // Whether the assigned list carries any common-name data; a single-column
  // (scientific-name-only) list has neither this nor any families.
  bool _hasCommonName = false;
  bool get _hasFamily => _families.isNotEmpty;

  // Status mode: threatened (national/state listed) and weed species, loaded
  // eagerly — the set is small (such species are uncommon) so a probe isn't
  // worth it; the toggle hides Status when this is empty.
  List<Map<String, dynamic>> _statusSpecies = [];
  bool get _hasStatus => _statusSpecies.isNotEmpty;
  _StatusFilter _statusFilter = _StatusFilter.all;

  // Common-name mode.
  final _commonController = TextEditingController();
  Timer? _debounce;
  List<Map<String, dynamic>> _commonResults = [];
  bool _commonSearched = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _commonController.dispose();
    _familyFilterController.dispose();
    super.dispose();
  }

  Future<({int projectId, int? namedListId})> _scope() async {
    final projectId = ref.read(currentProjectProvider) ?? 0;
    // Await the resolved id (mirrors the entry widgets): a .valueOrNull read can
    // be null mid-load and silently scope to project-overflow only.
    final namedListId =
        await ref.read(currentProjectSpeciesListIdProvider.future);
    return (projectId: projectId, namedListId: namedListId);
  }

  Future<void> _load() async {
    final scope = await _scope();
    final repo = SpeciesRepository.instance;
    final results = await Future.wait([
      repo.getFamiliesWithGenera(
          projectId: scope.projectId, namedListId: scope.namedListId),
      repo.hasCommonNameData(
          projectId: scope.projectId, namedListId: scope.namedListId),
      repo.getNotableSpecies(
          projectId: scope.projectId, namedListId: scope.namedListId),
    ]);
    if (mounted) {
      setState(() {
        _families =
            results[0] as List<({String family, List<String> genera})>;
        _hasCommonName = results[1] as bool;
        _statusSpecies = results[2] as List<Map<String, dynamic>>;
        _loading = false;
      });
    }
  }

  void _onCommonChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 150), () {
      _runCommonSearch(value);
    });
  }

  Future<void> _runCommonSearch(String term) async {
    if (term.trim().isEmpty) {
      if (mounted) {
        setState(() {
          _commonResults = [];
          _commonSearched = false;
        });
      }
      return;
    }
    final scope = await _scope();
    final results = await SpeciesRepository.instance.searchByCommonName(
      projectId: scope.projectId,
      namedListId: scope.namedListId,
      term: term,
    );
    if (mounted) {
      setState(() {
        _commonResults = results;
        _commonSearched = true;
      });
    }
  }

  /// Genus pick: flip to twoDropdown, seed the genus, close. Seed is set before
  /// the mode change so a freshly mounted GenusSpeciesPicker reads it on build.
  Future<void> _pickGenus(String genus) async {
    ref.read(speciesEntrySeedProvider.notifier).state =
        (mode: SpeciesEntryMode.twoDropdown, value: genus);
    await ref
        .read(speciesEntryModeProvider.notifier)
        .set(SpeciesEntryMode.twoDropdown);
    if (mounted) Navigator.of(context).pop();
  }

  /// Scientific-name pick: flip to singleBox, seed the full name, close.
  Future<void> _pickScientific(String fullName) async {
    ref.read(speciesEntrySeedProvider.notifier).state =
        (mode: SpeciesEntryMode.singleBox, value: fullName);
    await ref
        .read(speciesEntryModeProvider.notifier)
        .set(SpeciesEntryMode.singleBox);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    // Take most of the screen so a long family list is browsable; leave room
    // above for the drag handle and below for the keyboard in common-name mode.
    final viewInsets = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: viewInsets),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.85,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Recall a name',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  // The mode toggle is hidden when the list is scientific-name
                  // only (no families, common names or status) — there is
                  // nothing to switch between; the body explains why instead.
                  if (!_loading &&
                      (_hasFamily || _hasCommonName || _hasStatus)) ...[
                    const SizedBox(height: 8),
                    SegmentedButton<_RecallMode>(
                      // Labels are deliberately short ("Common", not "Common
                      // name") so all three segments fit a phone width.
                      segments: const [
                        ButtonSegment(
                          value: _RecallMode.family,
                          icon: Icon(Icons.account_tree_outlined),
                          label: Text('Family'),
                        ),
                        ButtonSegment(
                          value: _RecallMode.commonName,
                          icon: Icon(Icons.translate),
                          label: Text('Common'),
                        ),
                        ButtonSegment(
                          value: _RecallMode.status,
                          icon: Icon(Icons.flag_outlined),
                          label: Text('Status'),
                        ),
                      ],
                      selected: {_mode},
                      onSelectionChanged: (s) =>
                          setState(() => _mode = s.first),
                    ),
                  ],
                ],
              ),
            ),
            Expanded(child: _buildBody(context)),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    // Scientific-name-only list: no families, common names or status to recall
    // from. Show one clear explanation instead of empty tabs.
    if (!_hasFamily && !_hasCommonName && !_hasStatus) {
      return const _EmptyHint(
        'This species list is scientific names only — there is no family, '
        'common-name or status data to recall from.\n\n'
        'Import a multi-column list (with family / common name / conservation '
        'status) to use this.',
      );
    }
    switch (_mode) {
      case _RecallMode.family:
        return _buildFamilyMode(context);
      case _RecallMode.commonName:
        return _buildCommonMode(context);
      case _RecallMode.status:
        return _buildStatusMode(context);
    }
  }

  // ── Family mode ───────────────────────────────────────────────────────────

  Widget _buildFamilyMode(BuildContext context) {
    if (_families.isEmpty) {
      return const _EmptyHint(
        'No families in the assigned list.\n'
        'Family data comes from the imported source list.',
      );
    }

    final filter = _familyFilter.trim().toLowerCase();
    final shown = filter.isEmpty
        ? _families
        : _families
            .where((f) => f.family.toLowerCase().contains(filter))
            .toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: TextField(
            controller: _familyFilterController,
            decoration: InputDecoration(
              hintText: 'Jump to a family…',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _familyFilter.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.clear),
                      tooltip: 'Clear',
                      onPressed: () {
                        _familyFilterController.clear();
                        setState(() => _familyFilter = '');
                      },
                    ),
              border: const OutlineInputBorder(),
              isDense: true,
            ),
            onChanged: (v) => setState(() => _familyFilter = v),
          ),
        ),
        Expanded(
          child: shown.isEmpty
              ? const _EmptyHint('No family matches that filter.')
              : ListView.builder(
                  // A heading row then one row per genus, flattened so the whole
                  // list scrolls as one (the requirement's "family headings then
                  // genera").
                  itemCount: _familyRowCount(shown),
                  itemBuilder: (context, index) =>
                      _familyRow(context, shown, index),
                ),
        ),
      ],
    );
  }

  int _familyRowCount(List<({String family, List<String> genera})> shown) {
    var n = 0;
    for (final f in shown) {
      n += 1 + f.genera.length; // heading + its genera
    }
    return n;
  }

  Widget _familyRow(
    BuildContext context,
    List<({String family, List<String> genera})> shown,
    int index,
  ) {
    var i = index;
    for (final f in shown) {
      if (i == 0) {
        return Container(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: Text(
            f.family,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
          ),
        );
      }
      i -= 1;
      if (i < f.genera.length) {
        final genus = f.genera[i];
        return ListTile(
          contentPadding: const EdgeInsets.fromLTRB(32, 0, 16, 0),
          title: Text(
            genus,
            style: const TextStyle(fontSize: 18, fontStyle: FontStyle.italic),
          ),
          onTap: () => _pickGenus(genus),
        );
      }
      i -= f.genera.length;
    }
    return const SizedBox.shrink();
  }

  // ── Common-name mode ──────────────────────────────────────────────────────

  Widget _buildCommonMode(BuildContext context) {
    // The list may carry families but no common names (so this mode is still
    // reachable via the toggle) — drop the search field and be honest rather
    // than offering a box that can never match.
    if (!_hasCommonName) {
      return const _EmptyHint(
        'This list has no common-name data.\n'
        'Try Family mode, or import a list with common names.',
      );
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: TextField(
            controller: _commonController,
            autofocus: true,
            decoration: InputDecoration(
              hintText: 'Search common name…',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _commonController.text.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.clear),
                      tooltip: 'Clear',
                      onPressed: () {
                        _commonController.clear();
                        _runCommonSearch('');
                      },
                    ),
              border: const OutlineInputBorder(),
              isDense: true,
            ),
            // Rebuild on each keystroke so the clear icon appears/disappears
            // immediately, then run the debounced search.
            onChanged: (v) {
              setState(() {});
              _onCommonChanged(v);
            },
          ),
        ),
        Expanded(
          child: _buildCommonResults(context),
        ),
      ],
    );
  }

  Widget _buildCommonResults(BuildContext context) {
    if (!_commonSearched) {
      return const _EmptyHint('Type part of a common name.');
    }
    if (_commonResults.isEmpty) {
      return const _EmptyHint('No common-name matches.');
    }
    return ListView.separated(
      itemCount: _commonResults.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final row = _commonResults[index];
        final common = row['common_name'] as String? ?? '';
        final fullName = row['full_name'] as String? ?? '';
        // Two columns: common name (left) ↔ scientific name (right). Tapping
        // copies the scientific name into the species box.
        return InkWell(
          onTap: () => _pickScientific(fullName),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    common,
                    style: const TextStyle(fontSize: 18),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    fullName,
                    textAlign: TextAlign.right,
                    style: const TextStyle(
                      fontSize: 18,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // ── Status mode ───────────────────────────────────────────────────────────

  Widget _buildStatusMode(BuildContext context) {
    if (_statusSpecies.isEmpty) {
      return const _EmptyHint(
        'No threatened or weed species in the assigned list.\n\n'
        'Status comes from the national / state conservation and weed '
        'columns when you import a list.',
      );
    }
    // Split into threatened / weed so the filter chips can show counts and the
    // toggle only appears when the list actually carries both kinds (otherwise
    // it would be a no-op). A species can be both — it counts in each.
    final threatened = _statusSpecies.where(isListedThreatened).toList();
    final weeds = _statusSpecies
        .where((r) => (r['weed_category'] as String?)?.trim().isNotEmpty ?? false)
        .toList();
    final canFilter = threatened.isNotEmpty && weeds.isNotEmpty;

    final shown = !canFilter
        ? _statusSpecies
        : switch (_statusFilter) {
            _StatusFilter.all => _statusSpecies,
            _StatusFilter.threatened => threatened,
            _StatusFilter.weed => weeds,
          };

    // A short intro frames the list as an awareness aid: threatened species are
    // uncommon, so a listed plant is easily recorded as a common congener. The
    // list is sorted by scientific name, so congeners sit together.
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(
            'Listed and weed species present — be alert for these among '
            'similar common species.',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
          ),
        ),
        if (canFilter)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  label: Text('All (${_statusSpecies.length})'),
                  selected: _statusFilter == _StatusFilter.all,
                  onSelected: (_) =>
                      setState(() => _statusFilter = _StatusFilter.all),
                ),
                ChoiceChip(
                  label: Text('Threatened (${threatened.length})'),
                  selected: _statusFilter == _StatusFilter.threatened,
                  onSelected: (_) =>
                      setState(() => _statusFilter = _StatusFilter.threatened),
                ),
                ChoiceChip(
                  label: Text('Weeds (${weeds.length})'),
                  selected: _statusFilter == _StatusFilter.weed,
                  onSelected: (_) =>
                      setState(() => _statusFilter = _StatusFilter.weed),
                ),
              ],
            ),
          ),
        Expanded(
          child: ListView.separated(
            itemCount: shown.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (context, index) {
              final row = shown[index];
              final fullName = row['full_name'] as String? ?? '';
              final common = (row['common_name'] as String?)?.trim() ?? '';
              // Bold reserved for threatened (national/state), matching the rest
              // of the app; a weed-only row stays regular weight.
              final threatened = isListedThreatened(row);
              return ListTile(
                onTap: () => _pickScientific(fullName),
                title: Text(
                  fullName,
                  style: TextStyle(
                    fontSize: 18,
                    fontStyle: FontStyle.italic,
                    fontWeight:
                        threatened ? FontWeight.bold : FontWeight.normal,
                  ),
                ),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (common.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text(
                          common,
                          style: TextStyle(
                            fontSize: 14,
                            color:
                                Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    _statusPills(context, row),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  /// The status pills for a row: National / State (threat colour) and Weed
  /// (a distinct colour), each shown only when its column has a value.
  Widget _statusPills(BuildContext context, Map<String, dynamic> row) {
    final scheme = Theme.of(context).colorScheme;
    final national = (row['national_status'] as String?)?.trim() ?? '';
    final state = (row['state_status'] as String?)?.trim() ?? '';
    final weed = (row['weed_category'] as String?)?.trim() ?? '';
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        if (national.isNotEmpty)
          _StatusPill(
            label: 'National: $national',
            background: scheme.errorContainer,
            foreground: scheme.onErrorContainer,
          ),
        if (state.isNotEmpty)
          _StatusPill(
            label: 'State: $state',
            background: scheme.errorContainer,
            foreground: scheme.onErrorContainer,
          ),
        if (weed.isNotEmpty)
          _StatusPill(
            label: 'Weed: $weed',
            background: scheme.tertiaryContainer,
            foreground: scheme.onTertiaryContainer,
          ),
      ],
    );
  }
}

class _StatusPill extends StatelessWidget {
  final String label;
  final Color background;
  final Color foreground;

  const _StatusPill({
    required this.label,
    required this.background,
    required this.foreground,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: foreground,
        ),
      ),
    );
  }
}

class _EmptyHint extends StatelessWidget {
  final String text;
  const _EmptyHint(this.text);

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
        ),
      ),
    );
  }
}
