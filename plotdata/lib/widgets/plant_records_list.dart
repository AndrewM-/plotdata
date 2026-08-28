import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../models/custom_field_def.dart';
import '../models/plant_record.dart';
import '../providers/database_provider.dart';

class PlantRecordsList extends ConsumerStatefulWidget {
  final int projectId;
  final int siteId;

  /// When true, each row's subtitle includes the custom-field ("field set")
  /// values. Hidden during normal entry (Session 27) to keep the list compact;
  /// the Site Detail screen passes true when the entry panel is collapsed so
  /// the expanded list doubles as a read-friendly full-screen species view.
  final bool showCustomFields;

  const PlantRecordsList({
    super.key,
    required this.projectId,
    required this.siteId,
    this.showCustomFields = false,
  });

  @override
  ConsumerState<PlantRecordsList> createState() => _PlantRecordsListState();
}

class _PlantRecordsListState extends ConsumerState<PlantRecordsList> {
  bool _sortAlpha = false;

  @override
  Widget build(BuildContext context) {
    final recordsAsync = ref.watch(plantRecordsProvider);

    final defs = ref
        .watch(customFieldDefsForSiteProvider(widget.siteId))
        .valueOrNull ?? [];

    return recordsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('Error: $e')),
      data: (records) {
        final sorted = _sortAlpha
            ? ([...records]..sort((a, b) => a.fullName.compareTo(b.fullName)))
            : records; // already DESC by created_at from the repository

        return Column(
          children: [
            _ListHeader(
              count: records.length,
              sortAlpha: _sortAlpha,
              onToggleSort: () => setState(() => _sortAlpha = !_sortAlpha),
            ),
            Expanded(
              child: records.isEmpty
                  ? const Center(
                      child: Text(
                        'No species recorded yet',
                        style: TextStyle(color: Colors.grey),
                      ),
                    )
                  : ListView.builder(
                      itemCount: sorted.length,
                      itemBuilder: (context, index) => _RecordTile(
                            record: sorted[index],
                            projectId: widget.projectId,
                            siteId: widget.siteId,
                            defs: defs,
                            showCustomFields: widget.showCustomFields,
                          ),
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _ListHeader extends StatelessWidget {
  final int count;
  final bool sortAlpha;
  final VoidCallback onToggleSort;

  const _ListHeader({
    required this.count,
    required this.sortAlpha,
    required this.onToggleSort,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      child: Row(
        children: [
          Text(
            '$count ${count == 1 ? 'record' : 'records'}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const Spacer(),
          TextButton.icon(
            onPressed: onToggleSort,
            icon: Icon(
              sortAlpha ? Icons.access_time : Icons.sort_by_alpha,
              size: 16,
            ),
            label: Text(
              sortAlpha ? 'Time order' : 'A–Z',
              style: const TextStyle(fontSize: 12),
            ),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 0),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
        ],
      ),
    );
  }
}

class _RecordTile extends StatelessWidget {
  final PlantRecord record;
  final int projectId;
  final int siteId;
  final List<CustomFieldDef> defs;
  final bool showCustomFields;

  const _RecordTile({
    required this.record,
    required this.projectId,
    required this.siteId,
    required this.defs,
    required this.showCustomFields,
  });

  String _formatTime(String isoString) {
    try {
      final dt = DateTime.parse(isoString).toLocal();
      return '${dt.hour.toString().padLeft(2, '0')}:'
          '${dt.minute.toString().padLeft(2, '0')}';
    } catch (_) {
      return '';
    }
  }

  Widget? _buildSubtitle() {
    final parts = <String>[];
    if (record.nameConfidence != 'Field ID') parts.add(record.nameConfidence);
    if (record.notes?.isNotEmpty == true) parts.add(record.notes!);

    // Append abbreviated custom field values in def display order — only when
    // the field set is meant to be shown (entry panel collapsed).
    //
    // Carry-forward fields are the exception and always show: a set that allows
    // repeats produces runs of rows with the same species name, and the scan or
    // quadrat number is the only thing distinguishing them.
    if (defs.isNotEmpty && record.customValuesJson != null) {
      try {
        final values =
            jsonDecode(record.customValuesJson!) as Map<String, dynamic>;
        for (final def in defs) {
          if (!showCustomFields && !def.carryForward) continue;
          final value = values[def.fieldName];
          if (value != null && value.toString().isNotEmpty) {
            final abbrev = def.fieldLabel.length > 4
                ? def.fieldLabel.substring(0, 4)
                : def.fieldLabel;
            parts.add('$abbrev: $value');
          }
        }
      } catch (_) {}
    }

    if (parts.isEmpty) return null;
    return Text(
      parts.join(' · '),
      style: const TextStyle(fontSize: 11),
      overflow: TextOverflow.ellipsis,
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListTile(
      dense: true,
      visualDensity: const VisualDensity(vertical: -4),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
      onTap: record.id != null
          ? () => context.push('/projects/$projectId/sites/$siteId/records/${record.id}')
          : null,
      title: Text(
        record.fullName,
        // A listed threatened species (national/state status) is bolded as a
        // visual trigger to collect a sample or photograph it comprehensively.
        style: TextStyle(
          fontStyle: FontStyle.italic,
          fontWeight:
              record.isThreatened ? FontWeight.bold : FontWeight.normal,
        ),
      ),
      subtitle: _buildSubtitle(),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (record.specimenCollected) ...[
            const Icon(Icons.science, size: 14, color: Colors.grey,
                semanticLabel: 'Specimen collected'),
            const SizedBox(width: 4),
          ],
          Text(
            _formatTime(record.createdAt),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}
