import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models/custom_field_def.dart';
import '../models/field_set.dart';
import '../repositories/database_helper.dart';
import '../repositories/metadata_repository.dart';
import 'app_info.dart';
import 'file_service.dart';

/// Sites whose field set is not in the project's roster sort after every
/// numbered one, rather than jumping to the front on a 0.
const int _unnumberedReportOrder = 1 << 30;

class BackupStats {
  final int projectCount;
  final int siteCount;
  final int recordCount;
  final int photoCount;
  final int estimatedBytes;

  const BackupStats({
    required this.projectCount,
    required this.siteCount,
    required this.recordCount,
    required this.photoCount,
    required this.estimatedBytes,
  });
}

class BackupService {
  BackupService._();
  static final BackupService instance = BackupService._();

  static const int largeSizeWarningBytes = 25 * 1024 * 1024;

  /// Counts and size estimate for a **single project's** export. All queries are
  /// scoped to [projectId] by joining sites → records → photos back to the
  /// project, so the figures the user sees match exactly what the ZIP will hold.
  Future<BackupStats> computeStats(int projectId) async {
    final db = await DatabaseHelper.instance.database;

    int oneCount(List<Map<String, dynamic>> rows) =>
        (rows.first['cnt'] as int?) ?? 0;

    final siteCount = oneCount(await db.rawQuery(
        'SELECT COUNT(*) AS cnt FROM sc_plots '
        'WHERE deleted_at IS NULL AND project_id = ?',
        [projectId]));
    final recordCount = oneCount(await db.rawQuery(
        'SELECT COUNT(*) AS cnt FROM sc_plant_records r '
        'JOIN sc_plots p ON r.plot_id = p.id '
        'WHERE r.deleted_at IS NULL AND p.project_id = ?',
        [projectId]));
    final recPhotos = oneCount(await db.rawQuery(
        'SELECT COUNT(*) AS cnt FROM sc_record_photos ph '
        'JOIN sc_plant_records r ON ph.record_id = r.id '
        'JOIN sc_plots p ON r.plot_id = p.id '
        'WHERE ph.deleted_at IS NULL AND p.project_id = ?',
        [projectId]));
    final sitePhotos = oneCount(await db.rawQuery(
        'SELECT COUNT(*) AS cnt FROM sc_plot_photos ph '
        'JOIN sc_plots p ON ph.plot_id = p.id '
        'WHERE ph.deleted_at IS NULL AND p.project_id = ?',
        [projectId]));
    final photoCount = recPhotos + sitePhotos;

    // Estimate: sum actual file sizes of all of the project's photos (including
    // soft-deleted, since the ZIP carries them) plus ~512 bytes per DB row for
    // the JSON overhead.
    int photoBytes = 0;
    final paths = [
      ...(await db.rawQuery(
              'SELECT ph.file_path AS file_path FROM sc_record_photos ph '
              'JOIN sc_plant_records r ON ph.record_id = r.id '
              'JOIN sc_plots p ON r.plot_id = p.id '
              'WHERE p.project_id = ?',
              [projectId]))
          .map((r) => r['file_path'] as String),
      ...(await db.rawQuery(
              'SELECT ph.file_path AS file_path FROM sc_plot_photos ph '
              'JOIN sc_plots p ON ph.plot_id = p.id '
              'WHERE p.project_id = ?',
              [projectId]))
          .map((r) => r['file_path'] as String),
    ];
    for (final path in paths) {
      try {
        photoBytes += await File(path).length();
      } catch (_) {}
    }
    final estimatedBytes = photoBytes + (1 + siteCount + recordCount) * 512;

    return BackupStats(
      projectCount: 1,
      siteCount: siteCount,
      recordCount: recordCount,
      photoCount: photoCount,
      estimatedBytes: estimatedBytes,
    );
  }

  /// Builds a ZIP for a **single project** ([projectId]) and returns its path.
  /// The JSON, the bundled photos and (on final exports) the species report all
  /// cover only that project, so the user can share one project's data without
  /// dragging the whole file along. [projectName] is used only to label the
  /// output filename.
  Future<String> createBackupZip({
    required int projectId,
    required String projectName,
    bool isFinal = false,
  }) async {
    final tempDir = await getTemporaryDirectory();

    // Remove any previous backup ZIPs (all known prefixes).
    for (final f in tempDir.listSync().whereType<File>()) {
      final name = p.basename(f.path);
      if (name.endsWith('.zip') &&
          (name.startsWith('progress_') ||
              name.startsWith('final_') ||
              name.startsWith('plotdata_backup_'))) {
        await f.delete();
      }
    }

    final db = await DatabaseHelper.instance.database;

    // Full archive — no deleted_at filter on any table.
    final projects = await db.query('sc_projects', orderBy: 'id ASC');
    final plots = await db.query('sc_plots', orderBy: 'id ASC');
    final records = await db.query('sc_plant_records', orderBy: 'id ASC');
    final recordPhotos = await db.query('sc_record_photos', orderBy: 'id ASC');
    final plotPhotos = await db.query('sc_plot_photos', orderBy: 'id ASC');

    // Index by parent id for O(n) nesting instead of O(n²) queries.
    final plotsByProject = <int, List<Map<String, dynamic>>>{};
    for (final row in plots) {
      (plotsByProject[row['project_id'] as int] ??= []).add(row);
    }
    final recordsByPlot = <int, List<Map<String, dynamic>>>{};
    for (final row in records) {
      (recordsByPlot[row['plot_id'] as int] ??= []).add(row);
    }
    final recPhotosByRecord = <int, List<Map<String, dynamic>>>{};
    for (final row in recordPhotos) {
      (recPhotosByRecord[row['record_id'] as int] ??= []).add(row);
    }
    final plotPhotosByPlot = <int, List<Map<String, dynamic>>>{};
    for (final row in plotPhotos) {
      (plotPhotosByPlot[row['plot_id'] as int] ??= []).add(row);
    }

    // Field-set definitions, grouped by field set id, so the species report
    // can render a column per field with its proper label.
    final fieldDefRows = await db.query('sc_custom_field_defs',
        where: 'deleted_at IS NULL', orderBy: 'display_order ASC');
    final defsByFieldSet = <int, List<CustomFieldDef>>{};
    for (final row in fieldDefRows) {
      final fieldSetId = row['field_set_id'] as int?;
      if (fieldSetId == null) continue;
      (defsByFieldSet[fieldSetId] ??= []).add(CustomFieldDef.fromMap(row));
    }

    // Field sets themselves (for short codes in site headings) and each
    // project's roster (for report order). Since v17 the sites of one project
    // can carry different field sets, so both are needed to group and order the
    // report the way the surveys are meant to be read.
    final fieldSetsById = {
      for (final row in await db.query('sc_field_sets'))
        row['id'] as int: FieldSet.fromMap(row),
    };
    final reportOrdersByProject = <int, Map<int, int>>{};
    for (final row in await db.query('sc_project_field_sets')) {
      (reportOrdersByProject[row['project_id'] as int] ??=
          {})[row['field_set_id'] as int] = row['report_order'] as int;
    }

    // Scope everything to the one project being exported. The selected project
    // is always live, but soft-deleted sites/records below it are still carried
    // (the backup is a complete archive of that project).
    final exportProjects =
        projects.where((proj) => proj['id'] == projectId).toList();
    final projectPlotIds = {
      for (final plot in plotsByProject[projectId] ?? const [])
        plot['id'] as int
    };
    final projectRecordIds = {
      for (final plotId in projectPlotIds)
        for (final rec in recordsByPlot[plotId] ?? const []) rec['id'] as int
    };

    final dbSchemaVersion =
        await MetadataRepository.instance.getMetadataValue('schema_version') ??
            '7';
    final sourcePath = DatabaseHelper.instance.openPath;
    // Never blank: a null openPath means the internal default database, whose
    // file is named plotdata.scdb. Recording it keeps the backup's origin clear
    // even if the .zip/.json is later renamed.
    final sourceFile =
        sourcePath != null ? p.basename(sourcePath) : 'plotdata.scdb';
    final appVersion = await AppInfo.instance.version;
    final exportedAt = DateTime.now().toUtc().toIso8601String();

    final doc = <String, dynamic>{
      'export_format': 'plotdata-backup',
      'purpose': 'PlotData project backup — a complete archive of one project '
          '(sites, plant records and photos) for re-import or reporting. '
          'See source_file for the originating database; generated by PlotData.',
      'schema_version': 1,
      'exported_at': exportedAt,
      'exported_by': 'PlotData $appVersion',
      'db_schema_version': int.tryParse(dbSchemaVersion) ?? 8,
      'source_file': sourceFile,
      'projects': exportProjects.map((proj) {
        final projectId = proj['id'] as int;
        return <String, dynamic>{
          'id': proj['id'],
          'project_name': proj['project_name'],
          'plot_source_system': proj['plot_source_system'],
          'plot_source_filename': proj['plot_source_filename'],
          'plot_source_created': proj['plot_source_created'],
          'notes': proj['notes'],
          'created_at': proj['created_at'],
          'deleted_at': proj['deleted_at'],
          'sites': (plotsByProject[projectId] ?? []).map((plot) {
            final plotId = plot['id'] as int;
            return <String, dynamic>{
              'id': plot['id'],
              'site_number': plot['site_number'],
              'surveyor': plot['surveyor'],
              'survey_date': plot['survey_date'],
              'notes': plot['notes'],
              'created_at': plot['created_at'],
              'deleted_at': plot['deleted_at'],
              'latitude': _round6(plot['latitude'] as num?),
              'longitude': _round6(plot['longitude'] as num?),
              'photos': (plotPhotosByPlot[plotId] ?? [])
                  .map((ph) => <String, dynamic>{
                        'id': ph['id'],
                        'zip_path': 'photos/sites/${p.basename(ph['file_path'] as String)}',
                        'created_at': ph['created_at'],
                        'deleted_at': ph['deleted_at'],
                        'latitude': ph['latitude'],
                        'longitude': ph['longitude'],
                      })
                  .toList(),
              'plant_records': (recordsByPlot[plotId] ?? []).map((rec) {
                final recordId = rec['id'] as int;
                return <String, dynamic>{
                  'id': rec['id'],
                  'genus': rec['genus'],
                  'species_epithet': rec['species_epithet'],
                  'full_name': rec['full_name'],
                  'custom_values_json': rec['custom_values_json'],
                  'notes': rec['notes'],
                  'name_confidence': rec['name_confidence'],
                  'specimen_collected': (rec['specimen_collected'] as int?) == 1,
                  'created_at': rec['created_at'],
                  'deleted_at': rec['deleted_at'],
                  'photos': (recPhotosByRecord[recordId] ?? [])
                      .map((ph) => <String, dynamic>{
                            'id': ph['id'],
                            'zip_path': 'photos/records/${p.basename(ph['file_path'] as String)}',
                            'created_at': ph['created_at'],
                            'deleted_at': ph['deleted_at'],
                            'latitude': ph['latitude'],
                            'longitude': ph['longitude'],
                          })
                      .toList(),
                };
              }).toList(),
            };
          }).toList(),
        };
      }).toList(),
    };

    final jsonString = const JsonEncoder.withIndent('  ').convert(doc);

    final now = DateTime.now();
    final stamp = DateFormat('yyyyMMdd_HHmm').format(now);
    final prefix = isFinal ? 'final' : 'progress';
    final slug = _slugifyProjectName(projectName);
    final zipPath = p.join(tempDir.path, '${prefix}_${slug}_$stamp.zip');
    final tempJson =
        File(p.join(tempDir.path, '_plotdata_export_tmp.json'));
    await tempJson.writeAsString(jsonString);

    // Final exports also carry, scoped to the one project being exported:
    //   * a CSS-free, image-free HTML species report for a word processor, and
    //   * a flat, one-row-per-record CSV for a spreadsheet (Excel) to pivot.
    File? tempHtml;
    File? tempXlsx;
    if (isFinal) {
      final html = buildSpeciesReportHtml(
        projects: exportProjects,
        plotsByProject: plotsByProject,
        recordsByPlot: recordsByPlot,
        defsByFieldSet: defsByFieldSet,
        exportedAt: now,
        fieldSetsById: fieldSetsById,
        reportOrdersByProject: reportOrdersByProject,
        appVersion: appVersion,
        sourceFile: sourceFile,
      );
      tempHtml =
          File(p.join(tempDir.path, '_plotdata_species_report_tmp.html'));
      await tempHtml.writeAsString(html);

      // The taxonomy extras (common name, family, status, weed) live on
      // sc_species_list, not on the record, so load the project's species rows
      // (assigned list + its overflow) keyed by full_name for the spreadsheet
      // columns.
      final proj = exportProjects.isNotEmpty ? exportProjects.first : null;
      final speciesRows = proj == null
          ? const <Map<String, dynamic>>[]
          : await db.query('sc_species_list',
              where: '(list_id = ? OR project_id = ?)',
              whereArgs: [proj['species_list_id'], proj['id']]);
      final speciesByFullName = <String, Map<String, dynamic>>{};
      for (final r in speciesRows) {
        final fn = r['full_name'] as String?;
        if (fn != null) speciesByFullName.putIfAbsent(fn, () => r);
      }

      final xlsxBytes = buildRecordsXlsx(
        projects: exportProjects,
        plotsByProject: plotsByProject,
        recordsByPlot: recordsByPlot,
        defsByFieldSet: defsByFieldSet,
        speciesByFullName: speciesByFullName,
        fieldSetsById: fieldSetsById,
        reportOrdersByProject: reportOrdersByProject,
      );
      tempXlsx = File(p.join(tempDir.path, '_plotdata_records_tmp.xlsx'));
      await tempXlsx.writeAsBytes(xlsxBytes);
    }

    final encoder = ZipFileEncoder();
    encoder.create(zipPath);
    try {
      await encoder.addFile(tempJson, 'backup.json');
      if (tempHtml != null) {
        await encoder.addFile(tempHtml, 'species_report.html');
      }
      if (tempXlsx != null) {
        await encoder.addFile(tempXlsx, 'records.xlsx');
      }
      for (final ph in recordPhotos) {
        if (!projectRecordIds.contains(ph['record_id'] as int)) continue;
        final filePath = ph['file_path'] as String;
        final f = File(filePath);
        if (await f.exists()) {
          await encoder.addFile(f, 'photos/records/${p.basename(filePath)}');
        }
      }
      for (final ph in plotPhotos) {
        if (!projectPlotIds.contains(ph['plot_id'] as int)) continue;
        final filePath = ph['file_path'] as String;
        final f = File(filePath);
        if (await f.exists()) {
          await encoder.addFile(f, 'photos/sites/${p.basename(filePath)}');
        }
      }
    } finally {
      encoder.close();
      try { await tempJson.delete(); } catch (_) {}
      if (tempHtml != null) {
        try { await tempHtml.delete(); } catch (_) {}
      }
      if (tempXlsx != null) {
        try { await tempXlsx.delete(); } catch (_) {}
      }
    }

    // Keep the single mobile-readable report in accessible storage in step with
    // the export. Best-effort: a failure (e.g. no "All files access") must never
    // sink the export the user actually asked for.
    try {
      await writeAccessibleReport(
          projectId: projectId, projectName: projectName);
    } catch (_) {}

    return zipPath;
  }

  /// Writes (overwriting) a single mobile-readable HTML report for [projectId]
  /// into shared storage at
  /// `/storage/emulated/0/plotdata/photos/<project>/<slug>_report.html`.
  ///
  /// The report links its photos relatively (`sites/<file>`, `records/<file>`),
  /// so each referenced live photo is first copied into the sibling `sites/` and
  /// `records/` folders (where new photos are already saved), making the report
  /// self-contained. Returns the report's path, or null when "All files access"
  /// is not granted (so shared storage can't be reached) or the project is gone.
  Future<String?> writeAccessibleReport({
    required int projectId,
    required String projectName,
  }) async {
    final baseDir =
        await FileService.instance.resolveProjectPhotoDir(projectName);
    if (baseDir == null) return null;

    final db = await DatabaseHelper.instance.database;

    final projectRows = await db.query('sc_projects',
        where: 'id = ?', whereArgs: [projectId], limit: 1);
    if (projectRows.isEmpty) return null;
    final project = projectRows.first;

    // Live sites. Sorted below, once the roster is known, so the several survey
    // types recorded under one site name group together in report order.
    final plotRows = await db.query('sc_plots',
        where: 'project_id = ? AND deleted_at IS NULL',
        whereArgs: [projectId],
        orderBy: 'site_number ASC');

    // Live records for the project, indexed by plot, ordered by name.
    final recordRows = await db.rawQuery(
      'SELECT r.* FROM sc_plant_records r '
      'JOIN sc_plots p ON r.plot_id = p.id '
      'WHERE r.deleted_at IS NULL AND p.deleted_at IS NULL AND p.project_id = ? '
      'ORDER BY r.full_name ASC',
      [projectId],
    );
    final recordsByPlot = <int, List<Map<String, dynamic>>>{};
    for (final r in recordRows) {
      (recordsByPlot[r['plot_id'] as int] ??= []).add(r);
    }

    // Live photos for the project, indexed by parent.
    final plotPhotoRows = await db.rawQuery(
      'SELECT ph.* FROM sc_plot_photos ph '
      'JOIN sc_plots p ON ph.plot_id = p.id '
      'WHERE ph.deleted_at IS NULL AND p.deleted_at IS NULL AND p.project_id = ? '
      'ORDER BY ph.id ASC',
      [projectId],
    );
    final plotPhotosByPlot = <int, List<Map<String, dynamic>>>{};
    for (final ph in plotPhotoRows) {
      (plotPhotosByPlot[ph['plot_id'] as int] ??= []).add(ph);
    }
    final recPhotoRows = await db.rawQuery(
      'SELECT ph.* FROM sc_record_photos ph '
      'JOIN sc_plant_records r ON ph.record_id = r.id '
      'JOIN sc_plots p ON r.plot_id = p.id '
      'WHERE ph.deleted_at IS NULL AND r.deleted_at IS NULL '
      'AND p.deleted_at IS NULL AND p.project_id = ? '
      'ORDER BY ph.id ASC',
      [projectId],
    );
    final recPhotosByRecord = <int, List<Map<String, dynamic>>>{};
    for (final ph in recPhotoRows) {
      (recPhotosByRecord[ph['record_id'] as int] ??= []).add(ph);
    }

    // Field-set definitions, keyed by set: since v17 each *site* carries its own
    // field set, so the labels for a record's custom values depend on which site
    // it belongs to, not on the project.
    final defRows = await db.query('sc_custom_field_defs',
        where: 'deleted_at IS NULL', orderBy: 'display_order ASC');
    final defsByFieldSet = <int, List<CustomFieldDef>>{};
    for (final row in defRows) {
      final setId = row['field_set_id'] as int?;
      if (setId == null) continue;
      (defsByFieldSet[setId] ??= []).add(CustomFieldDef.fromMap(row));
    }
    final fieldSetsById = {
      for (final row in await db.query('sc_field_sets'))
        row['id'] as int: FieldSet.fromMap(row),
    };
    final reportOrders = <int, int>{
      for (final row in await db.query('sc_project_field_sets',
          where: 'project_id = ?', whereArgs: [projectId]))
        row['field_set_id'] as int: row['report_order'] as int,
    };
    final plots = sortSitesForReport(plotRows, reportOrders, fieldSetsById);

    // Copy each referenced live photo into sites/ or records/ (skip if already
    // there or its source file is gone), tracking which basenames ended up
    // present so the report only links photos that actually exist beside it.
    final sitesDir = Directory(p.join(baseDir, 'sites'));
    final recordsDir = Directory(p.join(baseDir, 'records'));
    await sitesDir.create(recursive: true);
    await recordsDir.create(recursive: true);

    Future<void> ensureCopied(
        Directory dir, String srcPath, Set<String> present) async {
      final base = p.basename(srcPath);
      final dest = File(p.join(dir.path, base));
      if (await dest.exists()) {
        present.add(base);
        return;
      }
      final src = File(srcPath);
      if (await src.exists()) {
        try {
          await src.copy(dest.path);
          present.add(base);
        } catch (_) {}
      }
    }

    final sitePhotosPresent = <String>{};
    final recordPhotosPresent = <String>{};
    for (final list in plotPhotosByPlot.values) {
      for (final ph in list) {
        await ensureCopied(
            sitesDir, ph['file_path'] as String, sitePhotosPresent);
      }
    }
    for (final list in recPhotosByRecord.values) {
      for (final ph in list) {
        await ensureCopied(
            recordsDir, ph['file_path'] as String, recordPhotosPresent);
      }
    }

    final sourcePath = DatabaseHelper.instance.openPath;
    final sourceFile =
        sourcePath != null ? p.basename(sourcePath) : 'plotdata.scdb';

    final html = buildMobileReportHtml(
      project: project,
      plots: plots,
      recordsByPlot: recordsByPlot,
      plotPhotosByPlot: plotPhotosByPlot,
      recPhotosByRecord: recPhotosByRecord,
      defsByFieldSet: defsByFieldSet,
      fieldSetsById: fieldSetsById,
      sitePhotosPresent: sitePhotosPresent,
      recordPhotosPresent: recordPhotosPresent,
      generatedAt: DateTime.now(),
      appVersion: await AppInfo.instance.version,
      sourceFile: sourceFile,
    );

    final reportPath =
        p.join(baseDir, '${_slugifyProjectName(projectName)}_report.html');
    await File(reportPath).writeAsString(html);
    return reportPath;
  }

  /// Builds a single, mobile-readable HTML report for one project in the legacy
  /// "Plant Plot Report" style: a responsive page (viewport meta, max-width
  /// column, flex-wrapped thumbnails) with a project header, one card per site,
  /// and each site's records with name-confidence/specimen badges, custom-field
  /// values, notes and linked photos. Photos are LINKED relatively
  /// (`sites/<file>`, `records/<file>`), never embedded; only basenames present
  /// in [sitePhotosPresent]/[recordPhotosPresent] are linked. Provenance lives
  /// in `<meta>` tags and a visible header/footer so a rename can't lose origin.
  static String buildMobileReportHtml({
    required Map<String, dynamic> project,
    required List<Map<String, dynamic>> plots,
    required Map<int, List<Map<String, dynamic>>> recordsByPlot,
    required Map<int, List<Map<String, dynamic>>> plotPhotosByPlot,
    required Map<int, List<Map<String, dynamic>>> recPhotosByRecord,
    required Map<int, List<CustomFieldDef>> defsByFieldSet,
    required Map<int, FieldSet> fieldSetsById,
    required Set<String> sitePhotosPresent,
    required Set<String> recordPhotosPresent,
    required DateTime generatedAt,
    required String appVersion,
    required String sourceFile,
  }) {
    final projectName = project['project_name'] as String? ?? '';
    final generatedLabel =
        DateFormat('yyyy-MM-dd HH:mm').format(generatedAt.toUtc());
    final generatedIso = generatedAt.toUtc().toIso8601String();
    var recordCount = 0;
    for (final plot in plots) {
      recordCount += (recordsByPlot[plot['id'] as int] ?? const []).length;
    }
    final photoCount = sitePhotosPresent.length + recordPhotosPresent.length;

    final b = StringBuffer()
      ..writeln('<!DOCTYPE html>')
      ..writeln('<html lang="en">')
      ..writeln('<head>')
      ..writeln('<meta charset="utf-8">')
      ..writeln('<meta name="viewport" content="width=device-width, initial-scale=1">')
      ..writeln('<meta name="generator" content="PlotData ${_escapeHtml(appVersion)}">')
      ..writeln('<meta name="plotdata:purpose" content="PlotData plant plot report — species recorded per site, with photos.">')
      ..writeln('<meta name="plotdata:project" content="${_escapeHtml(projectName)}">')
      ..writeln('<meta name="plotdata:source-file" content="${_escapeHtml(sourceFile)}">')
      ..writeln('<meta name="plotdata:generated" content="$generatedIso">')
      ..writeln('<title>${_escapeHtml(projectName)} — PlotData report</title>')
      ..writeln('<style>')
      ..writeln(_mobileReportCss)
      ..writeln('</style>')
      ..writeln('</head>')
      ..writeln('<body>')
      ..writeln('<header class="report-header">')
      ..writeln('<h1>${_escapeHtml(projectName)}</h1>')
      ..writeln('<div class="report-summary">${plots.length} ${plots.length == 1 ? 'site' : 'sites'} &middot; '
          '$recordCount species ${recordCount == 1 ? 'record' : 'records'} &middot; '
          '$photoCount ${photoCount == 1 ? 'photo' : 'photos'}</div>')
      ..writeln('<div class="report-meta">Generated by PlotData ${_escapeHtml(appVersion)} &middot; '
          '$generatedLabel UTC &middot; Source: ${_escapeHtml(sourceFile)}</div>')
      ..writeln('</header>')
      ..writeln('<main>');

    if (plots.isEmpty) {
      b.writeln('<p class="empty">No sites recorded yet.</p>');
    }

    for (final site in plots) {
      final plotId = site['id'] as int;
      // Each site renders under its own field set's labels.
      final siteSetId = site['field_set_id'] as int?;
      final defs = siteSetId == null
          ? const <CustomFieldDef>[]
          : (defsByFieldSet[siteSetId] ?? const <CustomFieldDef>[]);
      final defNames = {for (final d in defs) d.fieldName};
      b.writeln('<section class="site">');
      b.writeln('<h2 class="site-title">'
          '${_escapeHtml(siteHeading(site, fieldSetsById))}</h2>');

      final meta = <String>[];
      final surveyor = (site['surveyor'] as String?)?.trim() ?? '';
      final surveyDate = (site['survey_date'] as String?)?.trim() ?? '';
      if (surveyor.isNotEmpty) meta.add('Surveyor: ${_escapeHtml(surveyor)}');
      if (surveyDate.isNotEmpty) meta.add('Date: ${_escapeHtml(surveyDate)}');
      final coords = _formatCoordinates(
          site['latitude'] as num?, site['longitude'] as num?);
      if (coords != null) meta.add('Lat/long: $coords');
      final recs = recordsByPlot[plotId] ?? const [];
      meta.add('${recs.length} ${recs.length == 1 ? 'record' : 'records'}');
      b.writeln('<div class="site-meta">${meta.join(' &middot; ')}</div>');

      final siteNotes = (site['notes'] as String?)?.trim() ?? '';
      if (siteNotes.isNotEmpty) {
        b.writeln('<div class="site-notes">${_escapeHtml(siteNotes)}</div>');
      }

      _writePhotoStrip(b, plotPhotosByPlot[plotId] ?? const [], 'sites',
          sitePhotosPresent, 'site-photos');

      if (recs.isEmpty) {
        b.writeln('<div class="empty">No records.</div>');
      } else {
        b.writeln('<ol class="records">');
        for (final rec in recs) {
          b.writeln('<li class="record">');
          b.writeln('<div class="record-name">'
              '${_escapeHtml(rec['full_name'] as String? ?? '')}</div>');

          final badges = StringBuffer();
          final conf = (rec['name_confidence'] as String?)?.trim() ?? '';
          if (conf.isNotEmpty) {
            badges.write('<span class="badge">${_escapeHtml(conf)}</span>');
          }
          if ((rec['specimen_collected'] as int?) == 1) {
            badges.write(
                '<span class="badge badge-specimen">Specimen collected</span>');
          }
          if (badges.isNotEmpty) b.writeln('<div class="badges">$badges</div>');

          final values =
              _parseCustomValues(rec['custom_values_json'] as String?);
          if (values.isNotEmpty) {
            final cv = StringBuffer();
            for (final d in defs) {
              final v = values[d.fieldName];
              if (v == null || v.isEmpty) continue;
              cv.write('<span class="cv"><span class="cv-k">'
                  '${_escapeHtml(d.fieldLabel)}:</span> ${_escapeHtml(v)}</span>');
            }
            // Defensive: values whose definition is gone, shown by key.
            for (final entry in values.entries) {
              if (defNames.contains(entry.key) || entry.value.isEmpty) continue;
              cv.write('<span class="cv"><span class="cv-k">'
                  '${_escapeHtml(entry.key)}:</span> '
                  '${_escapeHtml(entry.value)}</span>');
            }
            if (cv.isNotEmpty) b.writeln('<div class="customs">$cv</div>');
          }

          final notes = (rec['notes'] as String?)?.trim() ?? '';
          if (notes.isNotEmpty) {
            b.writeln('<div class="notes">${_escapeHtml(notes)}</div>');
          }

          _writePhotoStrip(b, recPhotosByRecord[rec['id'] as int] ?? const [],
              'records', recordPhotosPresent, 'record-photos');

          b.writeln('</li>');
        }
        b.writeln('</ol>');
      }

      b.writeln('</section>');
    }

    b
      ..writeln('</main>')
      ..writeln('<footer class="report-footer">PlotData plant plot report for '
          'project &ldquo;${_escapeHtml(projectName)}&rdquo; — generated '
          '$generatedLabel UTC from ${_escapeHtml(sourceFile)}.</footer>')
      ..writeln('</body>')
      ..writeln('</html>');
    return b.toString();
  }

  /// Appends a `<div class="photos …">` of linked thumbnails for the [photos]
  /// whose basenames are in [present], under sub-folder [subDir]
  /// ('sites' or 'records'). Emits nothing when none are present.
  static void _writePhotoStrip(
      StringBuffer b,
      List<Map<String, dynamic>> photos,
      String subDir,
      Set<String> present,
      String extraClass) {
    final links = StringBuffer();
    for (final ph in photos) {
      final base = p.basename(ph['file_path'] as String);
      if (!present.contains(base)) continue;
      final rel = '$subDir/${Uri.encodeComponent(base)}';
      links.write('<a class="thumb" href="$rel" target="_blank">'
          '<img src="$rel" loading="lazy" alt=""></a>');
    }
    if (links.isNotEmpty) {
      b.writeln('<div class="photos $extraClass">$links</div>');
    }
  }

  /// Styling for [buildMobileReportHtml] — responsive, readable on a phone, and
  /// degrading cleanly for print. Mirrors the legacy plot_report.html.
  static const _mobileReportCss = '''
:root { --fg:#1a1a1a; --muted:#666; --line:#ddd; --accent:#2c6e49; }
* { box-sizing: border-box; }
body { font-family: -apple-system, Segoe UI, Roboto, Helvetica, Arial, sans-serif;
       color: var(--fg); margin: 0; padding: 0 0 4rem; line-height: 1.45;
       background: #fafafa; }
main { max-width: 980px; margin: 0 auto; padding: 0 1.25rem; }
.report-header { background: var(--accent); color: #fff; padding: 1.5rem 1.25rem;
                 margin-bottom: 1.5rem; }
.report-header h1 { margin: 0 0 .35rem; font-size: 1.6rem; }
.report-summary { font-size: 1rem; font-weight: 600; }
.report-meta { font-size: .85rem; opacity: .85; margin-top: .25rem; }
.site { background: #fff; border: 1px solid var(--line); border-radius: 8px;
        padding: 1rem 1.25rem; margin: 1rem 0; }
.site-title { margin: 0; font-size: 1.15rem; color: var(--accent); }
.site-meta { color: var(--muted); font-size: .9rem; margin: .15rem 0 .5rem; }
.site-notes { font-style: italic; margin-bottom: .5rem; }
.records { list-style: none; margin: .5rem 0 0; padding: 0; }
.record { border-top: 1px solid var(--line); padding: .6rem 0; }
.record-name { font-style: italic; font-weight: 600; font-size: 1.02rem; }
.badges { margin: .25rem 0; }
.badge { display: inline-block; background: #eef3f0; color: var(--accent);
         border: 1px solid #cfe0d7; border-radius: 10px; padding: .05rem .5rem;
         font-size: .78rem; margin-right: .35rem; }
.badge-specimen { background: #fff3e0; color: #a05a00; border-color: #f0d6ad; }
.customs { font-size: .9rem; color: #333; margin: .2rem 0; }
.cv { margin-right: .9rem; }
.cv-k { color: var(--muted); }
.notes { font-size: .9rem; margin: .2rem 0; }
.photos { display: flex; flex-wrap: wrap; gap: .4rem; margin: .5rem 0 .2rem; }
.thumb img { height: 130px; width: auto; border-radius: 6px; border: 1px solid var(--line);
             display: block; object-fit: cover; }
.site-photos .thumb img { height: 160px; }
.empty { color: var(--muted); font-style: italic; padding: .4rem 0; }
.report-footer { max-width: 980px; margin: 2rem auto 0; padding: 1rem 1.25rem;
                 color: var(--muted); font-size: .8rem; border-top: 1px solid var(--line); }
@media print {
  body { background: #fff; }
  .site { break-inside: avoid; }
  .report-header { background: #fff; color: #000; border-bottom: 2px solid #000; }
}
''';

  /// Builds a CSS-free, image-free HTML species report for import into a word
  /// processor (paste/open, then save as .docx/.odt). Layout: each project is
  /// an `<h1>`, each of its sites an `<h2>` with a surveyor/date line, and one
  /// bordered table per site whose columns are the scientific name, the
  /// project's field-set fields (in display order), and the record notes. Rows
  /// are alphabetical by scientific name. Only live (non-deleted)
  /// projects/sites/records appear. Uses plain HTML tags only — no CSS, no
  /// images — because word processors ignore CSS on import.
  /// Sites grouped by name, then in the project's report order, then by field
  /// set name so a tied number degrades to alphabetical rather than to whatever
  /// order the rows happen to arrive in.
  ///
  /// A site whose field set is not in the project's roster sorts after every
  /// numbered one, rather than jumping to the front on a 0.
  static List<Map<String, dynamic>> sortSitesForReport(
    List<Map<String, dynamic>> sites,
    Map<int, int> reportOrders,
    Map<int, FieldSet> fieldSetsById,
  ) {
    int orderOf(Map<String, dynamic> s) =>
        reportOrders[s['field_set_id'] as int?] ?? _unnumberedReportOrder;
    String setNameOf(Map<String, dynamic> s) =>
        (fieldSetsById[s['field_set_id'] as int?]?.name ?? '').toLowerCase();
    return [...sites]..sort((a, b) {
        final byName = (a['site_number'] as String? ?? '')
            .toLowerCase()
            .compareTo((b['site_number'] as String? ?? '').toLowerCase());
        if (byName != 0) return byName;
        final byOrder = orderOf(a).compareTo(orderOf(b));
        if (byOrder != 0) return byOrder;
        return setNameOf(a).compareTo(setNameOf(b));
      });
  }

  /// "T1" or "T1 — Canopy": the short code disambiguates the several survey
  /// types recorded under one site name.
  static String siteHeading(
      Map<String, dynamic> site, Map<int, FieldSet> fieldSetsById) {
    final number = site['site_number'] as String? ?? '';
    final label = fieldSetsById[site['field_set_id'] as int?]?.label.trim();
    return (label == null || label.isEmpty) ? number : '$number — $label';
  }

  static String buildSpeciesReportHtml({
    required List<Map<String, dynamic>> projects,
    required Map<int, List<Map<String, dynamic>>> plotsByProject,
    required Map<int, List<Map<String, dynamic>>> recordsByPlot,
    required Map<int, List<CustomFieldDef>> defsByFieldSet,
    required DateTime exportedAt,
    Map<int, FieldSet> fieldSetsById = const {},
    Map<int, Map<int, int>> reportOrdersByProject = const {},
    String appVersion = '',
    String sourceFile = '',
  }) {
    final dateLabel = DateFormat('yyyy-MM-dd').format(exportedAt);
    final generatedIso = exportedAt.toUtc().toIso8601String();
    // Provenance so the file's origin/purpose survives a rename (machine-
    // readable meta tags plus a visible line).
    final b = StringBuffer()
      ..writeln('<!DOCTYPE html>')
      ..writeln('<html>')
      ..writeln('<head>')
      ..writeln('<meta charset="utf-8">')
      ..writeln('<meta name="generator" content="PlotData ${_escapeHtml(appVersion)}">')
      ..writeln('<meta name="plotdata:purpose" content="PlotData species report for import into a word processor.">')
      ..writeln('<meta name="plotdata:source-file" content="${_escapeHtml(sourceFile)}">')
      ..writeln('<meta name="plotdata:generated" content="$generatedIso">')
      ..writeln('<title>PlotData species report $dateLabel</title>')
      ..writeln('</head>')
      ..writeln('<body>')
      ..writeln('<p>PlotData species report &middot; Exported $dateLabel'
          '${appVersion.isEmpty ? '' : ' by PlotData ${_escapeHtml(appVersion)}'}'
          '${sourceFile.isEmpty ? '' : ' &middot; Source: ${_escapeHtml(sourceFile)}'}</p>');

    final liveProjects =
        projects.where((proj) => proj['deleted_at'] == null).toList();
    for (final proj in liveProjects) {
      final projectId = proj['id'] as int;
      b.writeln(
          '<h1>${_escapeHtml(proj['project_name'] as String? ?? '')}</h1>');

      final sites = sortSitesForReport(
        (plotsByProject[projectId] ?? const [])
            .where((s) => s['deleted_at'] == null)
            .toList(),
        reportOrdersByProject[projectId] ?? const {},
        fieldSetsById,
      );

      for (final site in sites) {
        final plotId = site['id'] as int;
        // Columns come from *this site's* field set: the four surveys of one
        // transect each have their own field list.
        final siteFieldSetId = site['field_set_id'] as int?;
        final defs = siteFieldSetId == null
            ? const <CustomFieldDef>[]
            : (defsByFieldSet[siteFieldSetId] ?? const <CustomFieldDef>[]);
        b.writeln(
            '<h2>Site ${_escapeHtml(siteHeading(site, fieldSetsById))}</h2>');

        final meta = <String>[];
        final surveyor = (site['surveyor'] as String?)?.trim() ?? '';
        final surveyDate = (site['survey_date'] as String?)?.trim() ?? '';
        if (surveyor.isNotEmpty) {
          meta.add('Surveyor: ${_escapeHtml(surveyor)}');
        }
        if (surveyDate.isNotEmpty) {
          meta.add('Survey date: ${_escapeHtml(surveyDate)}');
        }
        final coords = _formatCoordinates(
            site['latitude'] as num?, site['longitude'] as num?);
        if (coords != null) meta.add('Lat/long: $coords');
        if (meta.isNotEmpty) b.writeln('<p>${meta.join(' &middot; ')}</p>');

        final records = (recordsByPlot[plotId] ?? const [])
            .where((r) => r['deleted_at'] == null)
            .toList()
          ..sort((a, c) => (a['full_name'] as String? ?? '')
              .toLowerCase()
              .compareTo((c['full_name'] as String? ?? '').toLowerCase()));

        if (records.isEmpty) {
          b.writeln('<p>(No records)</p>');
          continue;
        }

        b.writeln('<table border="1">');
        b.write('<tr><th>Scientific name</th>');
        for (final d in defs) {
          b.write('<th>${_escapeHtml(d.fieldLabel)}</th>');
        }
        b.writeln('<th>Notes</th></tr>');

        for (final rec in records) {
          final values =
              _parseCustomValues(rec['custom_values_json'] as String?);
          b.write('<tr>');
          b.write(
              '<td><i>${_escapeHtml(rec['full_name'] as String? ?? '')}</i></td>');
          for (final d in defs) {
            b.write('<td>${_escapeHtml(values[d.fieldName] ?? '')}</td>');
          }
          b.write('<td>${_escapeHtml((rec['notes'] as String?) ?? '')}</td>');
          b.writeln('</tr>');
        }
        b.writeln('</table>');
      }
    }

    b
      ..writeln('</body>')
      ..writeln('</html>');
    return b.toString();
  }

  /// Builds a flat, one-row-per-record `.xlsx` workbook (sheet "Records") for a
  /// spreadsheet to pivot. Each row repeats its project/site context. Cells are
  /// typed — text stays text (so site codes like "001" keep their leading
  /// zeros) and the coordinates are numbers. Live (non-deleted) records only,
  /// ordered by site then scientific name. The file is assembled as raw OOXML
  /// zipped with the `archive` package (an xlsx is just a zip of XML), so no
  /// spreadsheet dependency is needed.
  ///
  /// Since v17 the sites of one project can carry different field sets, so the
  /// custom columns are the **union** of every set in use, deduplicated by field
  /// name and ordered by the project's report order then the field's own
  /// display order. A row leaves blank any column belonging to a set it was not
  /// recorded under. One flat sheet is deliberate: it keeps the whole transect
  /// pivotable in one go — including deriving a cumulative species list for a
  /// site across all four surveys — which separate sheets per set would break.
  static List<int> buildRecordsXlsx({
    required List<Map<String, dynamic>> projects,
    required Map<int, List<Map<String, dynamic>>> plotsByProject,
    required Map<int, List<Map<String, dynamic>>> recordsByPlot,
    required Map<int, List<CustomFieldDef>> defsByFieldSet,
    required Map<String, Map<String, dynamic>> speciesByFullName,
    Map<int, FieldSet> fieldSetsById = const {},
    Map<int, Map<int, int>> reportOrdersByProject = const {},
  }) {
    final liveProjects =
        projects.where((proj) => proj['deleted_at'] == null).toList();

    // Every field set actually used by a live site, in report order, so the
    // union's columns arrive grouped by survey rather than interleaved.
    final usedSetIds = <int>[];
    for (final proj in liveProjects) {
      final projectId = proj['id'] as int;
      final orders = reportOrdersByProject[projectId] ?? const {};
      final ids = <int>{
        for (final s in plotsByProject[projectId] ?? const [])
          if (s['deleted_at'] == null && s['field_set_id'] != null)
            s['field_set_id'] as int,
      }.toList()
        ..sort((a, b) {
          final byOrder = (orders[a] ?? _unnumberedReportOrder)
              .compareTo(orders[b] ?? _unnumberedReportOrder);
          if (byOrder != 0) return byOrder;
          return (fieldSetsById[a]?.name ?? '')
              .toLowerCase()
              .compareTo((fieldSetsById[b]?.name ?? '').toLowerCase());
        });
      for (final id in ids) {
        if (!usedSetIds.contains(id)) usedSetIds.add(id);
      }
    }

    // Union of the defs, deduplicated by field name: two sets sharing a
    // "Quadrat" share one column, which is what makes the sheet pivotable.
    final defs = <CustomFieldDef>[];
    final seenFieldNames = <String>{};
    for (final setId in usedSetIds) {
      for (final d in defsByFieldSet[setId] ?? const <CustomFieldDef>[]) {
        if (seenFieldNames.add(d.fieldName)) defs.add(d);
      }
    }

    final header = <Object?>[
      'Project', 'Site', 'Field set', 'Surveyor', 'Survey date',
      'Latitude', 'Longitude',
      'Genus', 'Species', 'Scientific name', 'Common name', 'Family',
      'National status', 'State status', 'Weed category',
      'Name confidence', 'Specimen collected', 'Notes', 'Recorded at',
      ...defs.map((d) => d.fieldLabel),
    ];

    final rowsXml = StringBuffer();
    var rowNum = 1;
    rowsXml.write(_xlsxRow(rowNum++, header));

    for (final proj in liveProjects) {
      final projectId = proj['id'] as int;
      final projectName = proj['project_name'] as String? ?? '';
      final sites = sortSitesForReport(
        (plotsByProject[projectId] ?? const [])
            .where((s) => s['deleted_at'] == null)
            .toList(),
        reportOrdersByProject[projectId] ?? const {},
        fieldSetsById,
      );
      for (final site in sites) {
        final plotId = site['id'] as int;
        final siteSet = fieldSetsById[site['field_set_id'] as int?];
        final records = (recordsByPlot[plotId] ?? const [])
            .where((r) => r['deleted_at'] == null)
            .toList()
          ..sort((a, b) => (a['full_name'] as String? ?? '')
              .toLowerCase()
              .compareTo((b['full_name'] as String? ?? '').toLowerCase()));
        for (final rec in records) {
          final fullName = rec['full_name'] as String? ?? '';
          final sp = speciesByFullName[fullName];
          final values =
              _parseCustomValues(rec['custom_values_json'] as String?);
          final cells = <Object?>[
            projectName,
            // Site stays the plain recorded value — the survey type is its own
            // column, so the sheet can group by either.
            site['site_number'] as String? ?? '',
            siteSet?.name ?? '',
            site['surveyor'] as String? ?? '',
            site['survey_date'] as String? ?? '',
            _round6(site['latitude'] as num?),
            _round6(site['longitude'] as num?),
            rec['genus'] as String? ?? '',
            rec['species_epithet'] as String? ?? '',
            fullName,
            sp?['common_name'] as String? ?? '',
            sp?['family'] as String? ?? '',
            sp?['national_status'] as String? ?? '',
            sp?['state_status'] as String? ?? '',
            sp?['weed_category'] as String? ?? '',
            rec['name_confidence'] as String? ?? '',
            (rec['specimen_collected'] as int?) == 1 ? 'Yes' : 'No',
            rec['notes'] as String? ?? '',
            rec['created_at'] as String? ?? '',
            ...defs.map((d) => values[d.fieldName] ?? ''),
          ];
          rowsXml.write(_xlsxRow(rowNum++, cells));
        }
      }
    }

    final sheetXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
        '<sheetData>$rowsXml</sheetData></worksheet>';

    final archive = Archive()
      ..addFile(ArchiveFile.string('[Content_Types].xml',
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
          '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
          '<Default Extension="xml" ContentType="application/xml"/>'
          '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
          '<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
          '</Types>'))
      ..addFile(ArchiveFile.string('_rels/.rels',
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
          '</Relationships>'))
      ..addFile(ArchiveFile.string('xl/workbook.xml',
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
          'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
          '<sheets><sheet name="Records" sheetId="1" r:id="rId1"/></sheets></workbook>'))
      ..addFile(ArchiveFile.string('xl/_rels/workbook.xml.rels',
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>'
          '</Relationships>'))
      ..addFile(ArchiveFile.string('xl/worksheets/sheet1.xml', sheetXml));

    return ZipEncoder().encode(archive);
  }

  /// One `<row>` of typed cells. String → inline text (kept as text so codes
  /// like "001" don't become numbers); num → numeric; null/empty → skipped.
  static String _xlsxRow(int rowNum, List<Object?> cells) {
    final b = StringBuffer('<row r="$rowNum">');
    for (var c = 0; c < cells.length; c++) {
      final v = cells[c];
      final ref = '${_colLetter(c)}$rowNum';
      if (v is num) {
        b.write('<c r="$ref"><v>$v</v></c>');
      } else if (v is String && v.isNotEmpty) {
        b.write('<c r="$ref" t="inlineStr"><is><t xml:space="preserve">'
            '${_xmlEscape(v)}</t></is></c>');
      }
    }
    b.write('</row>');
    return b.toString();
  }

  /// 0-based column index → spreadsheet column letters (0→A, 25→Z, 26→AA).
  static String _colLetter(int index) {
    var n = index + 1;
    var s = '';
    while (n > 0) {
      final rem = (n - 1) % 26;
      s = '${String.fromCharCode(65 + rem)}$s';
      n = (n - 1) ~/ 26;
    }
    return s;
  }

  /// XML-escapes text and strips characters illegal in XML 1.0 (so a stray
  /// control byte in a note can never corrupt the workbook).
  static String _xmlEscape(String s) => s
      .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '')
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;');

  static String _escapeHtml(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;');

  /// Rounds a coordinate to 6 decimal places (~0.1 m) on export, trimming
  /// trailing zeros so decimal-degree values stay short. Null passes through.
  static double? _round6(num? v) =>
      v == null ? null : (v * 1000000).round() / 1000000;

  /// Formats a lat/long pair as "lat, long" in trimmed 6-dp decimal degrees,
  /// or null if either value is missing.
  static String? _formatCoordinates(num? lat, num? lng) {
    final rlat = _round6(lat);
    final rlng = _round6(lng);
    if (rlat == null || rlng == null) return null;
    return '$rlat, $rlng';
  }

  static Map<String, String> _parseCustomValues(String? json) {
    if (json == null || json.isEmpty) return const {};
    try {
      final decoded = jsonDecode(json);
      if (decoded is Map) {
        return decoded
            .map((k, v) => MapEntry(k.toString(), v?.toString() ?? ''));
      }
    } catch (_) {}
    return const {};
  }

  /// Turns a project name into a filename-safe slug for the export filename:
  /// lowercased, non-word runs collapsed to single underscores, trimmed, and
  /// capped at 30 chars so the timestamped name stays readable. Falls back to
  /// "project" if the name has no usable characters.
  static String _slugifyProjectName(String name) {
    var slug = name
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    if (slug.length > 30) slug = slug.substring(0, 30).replaceAll(RegExp(r'_+$'), '');
    return slug.isEmpty ? 'project' : slug;
  }

  Future<void> shareBackupViaEmail(
    String zipPath, {
    required String projectName,
    bool isFinal = false,
  }) async {
    // Extract date from filename regardless of prefix/slug (e.g.
    // progress_lake_george_20260609_1030).
    final name = p.basenameWithoutExtension(zipPath);
    final match = RegExp(r'(\d{4})(\d{2})(\d{2})_\d{4}').firstMatch(name);
    final dateLabel = match != null
        ? '${match.group(1)}-${match.group(2)}-${match.group(3)}'
        : DateTime.now().toIso8601String().substring(0, 10);

    final kind = isFinal ? 'Final Export' : 'Export';
    final subject = 'PlotData $kind — $projectName — $dateLabel';

    await Share.shareXFiles(
      [XFile(zipPath, mimeType: 'application/zip')],
      subject: subject,
    );
  }
}
