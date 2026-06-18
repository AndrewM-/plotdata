import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models/custom_field_def.dart';
import '../repositories/database_helper.dart';
import '../repositories/metadata_repository.dart';
import 'app_info.dart';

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
    final sourceFile = sourcePath != null ? p.basename(sourcePath) : '';
    final exportedAt = DateTime.now().toUtc().toIso8601String();

    final doc = <String, dynamic>{
      'export_format': 'plotdata-backup',
      'schema_version': 1,
      'exported_at': exportedAt,
      'exported_by': 'PlotData ${await AppInfo.instance.version}',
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
              where: 'deleted_at IS NULL AND (list_id = ? OR project_id = ?)',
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

    return zipPath;
  }

  /// Builds a CSS-free, image-free HTML species report for import into a word
  /// processor (paste/open, then save as .docx/.odt). Layout: each project is
  /// an `<h1>`, each of its sites an `<h2>` with a surveyor/date line, and one
  /// bordered table per site whose columns are the scientific name, the
  /// project's field-set fields (in display order), and the record notes. Rows
  /// are alphabetical by scientific name. Only live (non-deleted)
  /// projects/sites/records appear. Uses plain HTML tags only — no CSS, no
  /// images — because word processors ignore CSS on import.
  static String buildSpeciesReportHtml({
    required List<Map<String, dynamic>> projects,
    required Map<int, List<Map<String, dynamic>>> plotsByProject,
    required Map<int, List<Map<String, dynamic>>> recordsByPlot,
    required Map<int, List<CustomFieldDef>> defsByFieldSet,
    required DateTime exportedAt,
  }) {
    final dateLabel = DateFormat('yyyy-MM-dd').format(exportedAt);
    final b = StringBuffer()
      ..writeln('<!DOCTYPE html>')
      ..writeln('<html>')
      ..writeln('<head>')
      ..writeln('<meta charset="utf-8">')
      ..writeln('<title>PlotData species report $dateLabel</title>')
      ..writeln('</head>')
      ..writeln('<body>')
      ..writeln('<p>Exported $dateLabel</p>');

    final liveProjects =
        projects.where((proj) => proj['deleted_at'] == null).toList();
    for (final proj in liveProjects) {
      final projectId = proj['id'] as int;
      b.writeln(
          '<h1>${_escapeHtml(proj['project_name'] as String? ?? '')}</h1>');

      final fieldSetId = proj['field_set_id'] as int?;
      final defs = fieldSetId == null
          ? const <CustomFieldDef>[]
          : (defsByFieldSet[fieldSetId] ?? const <CustomFieldDef>[]);

      final sites = (plotsByProject[projectId] ?? const [])
          .where((s) => s['deleted_at'] == null)
          .toList()
        ..sort((a, c) => (a['site_number'] as String? ?? '')
            .toLowerCase()
            .compareTo((c['site_number'] as String? ?? '').toLowerCase()));

      for (final site in sites) {
        final plotId = site['id'] as int;
        b.writeln(
            '<h2>Site ${_escapeHtml(site['site_number'] as String? ?? '')}</h2>');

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
  /// spreadsheet to pivot. Each row repeats its project/site context; the
  /// project's field-set fields become their own columns. Cells are typed — text
  /// stays text (so site codes like "001" keep their leading zeros) and the
  /// coordinates are numbers. Live (non-deleted) records only, ordered by site
  /// then scientific name. The file is assembled as raw OOXML zipped with the
  /// `archive` package (an xlsx is just a zip of XML), so no spreadsheet
  /// dependency is needed.
  static List<int> buildRecordsXlsx({
    required List<Map<String, dynamic>> projects,
    required Map<int, List<Map<String, dynamic>>> plotsByProject,
    required Map<int, List<Map<String, dynamic>>> recordsByPlot,
    required Map<int, List<CustomFieldDef>> defsByFieldSet,
    required Map<String, Map<String, dynamic>> speciesByFullName,
  }) {
    final liveProjects =
        projects.where((proj) => proj['deleted_at'] == null).toList();

    // The field set comes from the (single) exported project, so the custom
    // columns are stable for the whole sheet.
    final fieldSetId = liveProjects.isNotEmpty
        ? liveProjects.first['field_set_id'] as int?
        : null;
    final defs = fieldSetId == null
        ? const <CustomFieldDef>[]
        : (defsByFieldSet[fieldSetId] ?? const <CustomFieldDef>[]);

    final header = <Object?>[
      'Project', 'Site', 'Surveyor', 'Survey date', 'Latitude', 'Longitude',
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
      final sites = (plotsByProject[projectId] ?? const [])
          .where((s) => s['deleted_at'] == null)
          .toList()
        ..sort((a, b) => (a['site_number'] as String? ?? '')
            .toLowerCase()
            .compareTo((b['site_number'] as String? ?? '').toLowerCase()));
      for (final site in sites) {
        final plotId = site['id'] as int;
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
            site['site_number'] as String? ?? '',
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
