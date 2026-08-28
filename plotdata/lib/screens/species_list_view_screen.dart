import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../repositories/species_repository.dart';
import '../screen_accents.dart';

/// Read-only view of one imported species list.
///
/// The app could import, rename, delete and assign a list but never show what
/// was inside it, so a mis-imported or mis-named list looked identical to a
/// correct one — the only symptom being species that "aren't there" during
/// entry. This is the check: open the list and read it.
class SpeciesListViewScreen extends StatefulWidget {
  final int listId;

  const SpeciesListViewScreen({super.key, required this.listId});

  @override
  State<SpeciesListViewScreen> createState() => _SpeciesListViewScreenState();
}

class _SpeciesListViewScreenState extends State<SpeciesListViewScreen> {
  final _searchController = TextEditingController();
  List<Map<String, dynamic>> _all = [];
  String _query = '';
  String _listName = 'Species List';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(
        () => setState(() => _query = _searchController.text.trim().toLowerCase()));
    _load();
  }

  Future<void> _load() async {
    final name =
        await SpeciesRepository.instance.getNamedListName(widget.listId);
    final rows =
        await SpeciesRepository.instance.getSpeciesForList(widget.listId);
    if (!mounted) return;
    setState(() {
      _listName = name ?? 'Species List';
      _all = rows;
      _loading = false;
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  /// Matches scientific name, common name or family — the same three fields
  /// species entry searches, so what you find here is what you can record.
  List<Map<String, dynamic>> get _visible {
    if (_query.isEmpty) return _all;
    return _all.where((r) {
      final name = (r['full_name'] as String? ?? '').toLowerCase();
      final common = (r['common_name'] as String? ?? '').toLowerCase();
      final family = (r['family'] as String? ?? '').toLowerCase();
      return name.contains(_query) ||
          common.contains(_query) ||
          family.contains(_query);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visible;
    return Scaffold(
      backgroundColor: kScaffoldCream,
      appBar: AppBar(
        backgroundColor: kProjectsAccent,
        foregroundColor: Colors.white,
        leading: BackButton(onPressed: () => context.pop()),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_listName, overflow: TextOverflow.ellipsis),
            if (!_loading)
              Text(
                _query.isEmpty
                    ? '${_all.length} species'
                    : '${visible.length} of ${_all.length} species',
                style: const TextStyle(fontSize: 12, color: Colors.white70),
              ),
          ],
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: TextField(
                    controller: _searchController,
                    decoration: InputDecoration(
                      hintText: 'Search name, common name or family…',
                      prefixIcon: const Icon(Icons.search),
                      isDense: true,
                      border: const OutlineInputBorder(),
                      suffixIcon: _query.isEmpty
                          ? null
                          : IconButton(
                              icon: const Icon(Icons.clear),
                              onPressed: _searchController.clear,
                            ),
                    ),
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: _all.isEmpty
                      ? const Center(
                          child: Padding(
                            padding: EdgeInsets.all(24),
                            child: Text(
                              'This list has no species.\n'
                              'It may have failed to import.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: Colors.grey),
                            ),
                          ),
                        )
                      : visible.isEmpty
                          ? const Center(
                              child: Text('No matches',
                                  style: TextStyle(color: Colors.grey)),
                            )
                          : ListView.builder(
                              itemCount: visible.length,
                              itemBuilder: (context, i) =>
                                  _SpeciesRow(row: visible[i]),
                            ),
                ),
              ],
            ),
    );
  }
}

class _SpeciesRow extends StatelessWidget {
  final Map<String, dynamic> row;

  const _SpeciesRow({required this.row});

  @override
  Widget build(BuildContext context) {
    final common = (row['common_name'] as String? ?? '').trim();
    final family = (row['family'] as String? ?? '').trim();
    final weed = (row['weed_category'] as String? ?? '').trim();
    final national = (row['national_status'] as String? ?? '').trim();
    final state = (row['state_status'] as String? ?? '').trim();
    // Same rule the entry screens use: any conservation status makes it listed.
    final listed = national.isNotEmpty || state.isNotEmpty;

    final meta = [
      if (common.isNotEmpty) common,
      if (family.isNotEmpty) family,
    ].join(' · ');

    final pills = <String>[
      if (national.isNotEmpty) 'National: $national',
      if (state.isNotEmpty) 'State: $state',
      if (weed.isNotEmpty) 'Weed: $weed',
    ];

    return ListTile(
      dense: true,
      visualDensity: const VisualDensity(vertical: -3),
      title: Text(
        row['full_name'] as String? ?? '',
        style: TextStyle(
          fontStyle: FontStyle.italic,
          fontWeight: listed ? FontWeight.bold : FontWeight.normal,
        ),
      ),
      subtitle: (meta.isEmpty && pills.isEmpty)
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (meta.isNotEmpty)
                  Text(meta, style: const TextStyle(fontSize: 12)),
                if (pills.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      pills.join(' · '),
                      style: TextStyle(
                        fontSize: 11,
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}
