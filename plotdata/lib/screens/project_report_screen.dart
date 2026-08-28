import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/custom_field_def.dart';
import '../models/field_set.dart';
import '../models/photo_record.dart';
import '../models/plant_record.dart';
import '../models/plot.dart';
import '../providers/database_provider.dart';
import '../repositories/field_set_repository.dart';
import '../repositories/photo_repository.dart';
import '../repositories/plant_record_repository.dart';
import '../repositories/plot_repository.dart';
import '../repositories/project_field_set_repository.dart';
import '../repositories/project_repository.dart';
import '../screen_accents.dart';
import '../site_title.dart';
import '../widgets/photo_viewer_page.dart';

/// Sites whose field set is not in the project's roster sort after every
/// numbered one, rather than jumping to the front on a 0.
const int _unnumberedReportOrder = 1 << 30;

/// In-app, read-only "photo report": the same information as the exported HTML
/// report (sites → records with their photos shown in context), but rendered
/// natively so photos always display (the app reads them directly) and the list
/// can be filtered live. Reached from the Site List app bar.
class ProjectReportScreen extends ConsumerStatefulWidget {
  final int projectId;

  const ProjectReportScreen({super.key, required this.projectId});

  @override
  ConsumerState<ProjectReportScreen> createState() =>
      _ProjectReportScreenState();
}

/// A site plus its photos and records, loaded once for the report.
class _SiteData {
  final Plot plot;
  final List<PhotoRecord> photos;
  final List<_RecordData> records;

  /// This site's own field defs. Since v17 sites in one project can carry
  /// different field sets, so the custom-value labels are per site, not per
  /// project.
  final List<CustomFieldDef> defs;

  /// The site's field set, for the "site — Canopy" heading. Null when the
  /// project has no field set at all.
  final FieldSet? fieldSet;

  const _SiteData(
      this.plot, this.photos, this.records, this.defs, this.fieldSet);
}

class _RecordData {
  final PlantRecord record;
  final List<PhotoRecord> photos;
  const _RecordData(this.record, this.photos);
}

class _ProjectReportScreenState extends ConsumerState<ProjectReportScreen> {
  String _projectName = '';
  List<_SiteData> _sites = [];
  bool _loading = true;

  // Filters. Kept as independent toggles so more can be added later; the first
  // is "photo records only" (off = show everything).
  bool _photosOnly = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final project =
        await ProjectRepository.instance.getProjectById(widget.projectId);
    // Sites are grouped by name, then ordered by the project's report order, so
    // surveys collected in any order at a site still report consistently. Ties
    // on the number fall back to the set name.
    final reportOrders = await ProjectFieldSetRepository.instance
        .getReportOrders(widget.projectId);
    final fieldSets = {
      for (final s in await FieldSetRepository.instance.getFieldSets())
        s.id!: s,
    };
    int orderOf(Plot p) =>
        reportOrders[p.fieldSetId] ?? _unnumberedReportOrder;
    final plots =
        await PlotRepository.instance.getPlotsForProject(widget.projectId)
          ..sort((a, b) {
            final byName = a.siteNumber
                .toLowerCase()
                .compareTo(b.siteNumber.toLowerCase());
            if (byName != 0) return byName;
            final byOrder = orderOf(a).compareTo(orderOf(b));
            if (byOrder != 0) return byOrder;
            return (fieldSets[a.fieldSetId]?.name ?? '')
                .toLowerCase()
                .compareTo((fieldSets[b.fieldSetId]?.name ?? '').toLowerCase());
          });

    final sites = <_SiteData>[];
    for (final plot in plots) {
      final defs =
          await ref.read(customFieldDefsForSiteProvider(plot.id!).future);
      final records =
          await PlantRecordRepository.instance.getRecordsForPlot(plot.id!)
            ..sort((a, b) =>
                a.fullName.toLowerCase().compareTo(b.fullName.toLowerCase()));
      final sitePhotos =
          await PhotoRepository.instance.getPhotosForPlot(plot.id!);
      // Fetch each record's photos in parallel within the site.
      final recordPhotos = await Future.wait(
        records.map((r) => PhotoRepository.instance.getPhotosForRecord(r.id!)),
      );
      final recData = [
        for (var i = 0; i < records.length; i++)
          _RecordData(records[i], recordPhotos[i]),
      ];
      sites.add(_SiteData(
          plot, sitePhotos, recData, defs, fieldSets[plot.fieldSetId]));
    }

    if (!mounted) return;
    setState(() {
      _projectName = project?.projectName ?? '';
      _sites = sites;
      _loading = false;
    });
  }

  /// Sites to show under the current filter, each paired with the records to
  /// show for it. Under "photos only" a record is kept when it has photos, and a
  /// site is kept when it has any kept record or its own site photos.
  List<({_SiteData site, List<_RecordData> records})> get _visible {
    final out = <({_SiteData site, List<_RecordData> records})>[];
    for (final s in _sites) {
      final recs = _photosOnly
          ? s.records.where((r) => r.photos.isNotEmpty).toList()
          : s.records;
      if (_photosOnly && recs.isEmpty && s.photos.isEmpty) continue;
      out.add((site: s, records: recs));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kScaffoldCream,
      appBar: AppBar(
        backgroundColor: kSitesAccent,
        foregroundColor: Colors.white,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Photo report'),
            if (_projectName.isNotEmpty)
              Text(_projectName,
                  style:
                      const TextStyle(fontSize: 12, color: Colors.white70)),
          ],
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                _buildFilterBar(),
                const Divider(height: 1),
                Expanded(child: _buildList()),
              ],
            ),
    );
  }

  Widget _buildFilterBar() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Align(
        alignment: Alignment.centerLeft,
        // A row of independent filter toggles — more can be added here later.
        child: Wrap(
          spacing: 8,
          children: [
            FilterChip(
              label: const Text('Photo records only'),
              selected: _photosOnly,
              onSelected: (v) => setState(() => _photosOnly = v),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildList() {
    final visible = _visible;
    if (visible.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _photosOnly
                ? 'No records with photos yet.'
                : 'No sites recorded yet.',
            style: const TextStyle(color: Colors.grey),
          ),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
      itemCount: visible.length,
      itemBuilder: (context, i) => _buildSite(visible[i].site, visible[i].records),
    );
  }

  Widget _buildSite(_SiteData s, List<_RecordData> records) {
    final plot = s.plot;
    final meta = <String>[];
    if ((plot.surveyor ?? '').trim().isNotEmpty) {
      meta.add('Surveyor: ${plot.surveyor!.trim()}');
    }
    if ((plot.surveyDate ?? '').trim().isNotEmpty) {
      meta.add('Date: ${plot.surveyDate!.trim()}');
    }
    if (plot.latitude != null && plot.longitude != null) {
      meta.add(
          'Lat/long: ${plot.latitude!.toStringAsFixed(6)}, ${plot.longitude!.toStringAsFixed(6)}');
    }
    meta.add('${records.length} ${records.length == 1 ? 'record' : 'records'}');

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(siteTitle(plot.siteNumber, s.fieldSet),
                style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                    color: kSitesAccent)),
            Text(meta.join(' · '),
                style: const TextStyle(fontSize: 12, color: Colors.grey)),
            if ((plot.notes ?? '').trim().isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(plot.notes!.trim(),
                    style: const TextStyle(fontStyle: FontStyle.italic)),
              ),
            if (s.photos.isNotEmpty)
              _PhotoStrip(photos: s.photos, title: 'Site photos', thumb: 96),
            if (records.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('No records.',
                    style: TextStyle(color: Colors.grey)),
              )
            else
              ...records.map((r) => _buildRecord(r, s.defs)),
          ],
        ),
      ),
    );
  }

  Widget _buildRecord(_RecordData rd, List<CustomFieldDef> defs) {
    final r = rd.record;
    final badges = <Widget>[];
    if (r.nameConfidence.trim().isNotEmpty) {
      badges.add(_badge(r.nameConfidence.trim()));
    }
    if (r.specimenCollected) {
      badges.add(_badge('Specimen collected', accent: true));
    }

    final values = _parseValues(r.customValuesJson);
    final customLine = <String>[];
    for (final d in defs) {
      final v = values[d.fieldName];
      if (v != null && v.isNotEmpty) customLine.add('${d.fieldLabel}: $v');
    }

    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Divider(height: 1),
          const SizedBox(height: 8),
          Text(r.fullName,
              style: const TextStyle(
                  fontStyle: FontStyle.italic,
                  fontWeight: FontWeight.w600,
                  fontSize: 15)),
          if (badges.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Wrap(spacing: 6, runSpacing: 4, children: badges),
            ),
          if (customLine.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(customLine.join('   '),
                  style: const TextStyle(fontSize: 13)),
            ),
          if ((r.notes ?? '').trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(r.notes!.trim(),
                  style: const TextStyle(fontSize: 13)),
            ),
          if (rd.photos.isNotEmpty) _PhotoStrip(photos: rd.photos, thumb: 84),
        ],
      ),
    );
  }

  Widget _badge(String text, {bool accent = false}) {
    final bg = accent ? const Color(0xFFFFF3E0) : const Color(0xFFEEF3F0);
    final fg = accent ? const Color(0xFFA05A00) : kSitesAccent;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: fg.withValues(alpha: 0.3)),
      ),
      child: Text(text, style: TextStyle(fontSize: 11, color: fg)),
    );
  }

  static Map<String, String> _parseValues(String? json) {
    if (json == null || json.isEmpty) return const {};
    try {
      final decoded = jsonDecode(json);
      if (decoded is Map) {
        return decoded.map((k, v) => MapEntry(k.toString(), v?.toString() ?? ''));
      }
    } catch (_) {}
    return const {};
  }
}

/// A horizontal strip of tappable photo thumbnails. Tapping opens the shared
/// full-screen [PhotoViewerPage] at that photo.
class _PhotoStrip extends StatelessWidget {
  final List<PhotoRecord> photos;
  final String? title;
  final double thumb;

  const _PhotoStrip({required this.photos, this.title, this.thumb = 88});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title != null)
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 2),
            child: Text(title!,
                style: const TextStyle(fontSize: 12, color: Colors.grey)),
          ),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: SizedBox(
            height: thumb,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: photos.length,
              separatorBuilder: (_, _) => const SizedBox(width: 6),
              itemBuilder: (context, i) => GestureDetector(
                onTap: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) =>
                      PhotoViewerPage(photos: photos, initialIndex: i),
                )),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: Image.file(
                    File(photos[i].filePath),
                    width: thumb,
                    height: thumb,
                    fit: BoxFit.cover,
                    cacheWidth: (thumb * 2).round(),
                    errorBuilder: (_, _, _) => Container(
                      width: thumb,
                      height: thumb,
                      color: Colors.grey.shade200,
                      child: const Icon(Icons.broken_image, color: Colors.grey),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
