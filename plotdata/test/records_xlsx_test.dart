import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plotdata/models/custom_field_def.dart';
import 'package:plotdata/models/field_set.dart';
import 'package:plotdata/services/backup_service.dart';

/// The final-export spreadsheet (`records.xlsx`) is hand-built OOXML zipped with
/// the `archive` package. These tests decode the bytes and assert the worksheet
/// XML so the flat layout, typed cells and live-only filtering stay correct.
void main() {
  CustomFieldDef def(String name, String label, int order) => CustomFieldDef(
        fieldName: name,
        fieldLabel: label,
        fieldType: 'text',
        isMandatory: false,
        displayOrder: order,
      );

  Archive build() {
    final bytes = BackupService.buildRecordsXlsx(
      projects: [
        {
          'id': 1,
          'project_name': 'Lake George',
          'field_set_id': 10,
          'deleted_at': null,
        },
      ],
      plotsByProject: {
        1: [
          {
            'id': 100,
            'site_number': '001', // leading zero must survive as text
            'surveyor': 'A. Mitchell',
            'survey_date': '2026-06-15',
            'latitude': -35.123456789,
            'longitude': 149.987654321,
            // Since v17 the *site* carries the field set, not the project.
            'field_set_id': 10,
            'deleted_at': null,
          },
          {
            'id': 101,
            'site_number': '002',
            'field_set_id': 10,
            'deleted_at': '2026-02-01T00:00:00Z', // deleted site → excluded
          },
        ],
      },
      fieldSetsById: {10: const FieldSet(name: 'Groundcover')},
      reportOrdersByProject: const {
        1: {10: 1}
      },
      recordsByPlot: {
        100: [
          {
            'id': 1000,
            'genus': 'Phragmites',
            'species_epithet': 'australis',
            'full_name': 'Phragmites australis',
            'custom_values_json': '{"cover":"3"}',
            'notes': 'edge of lake',
            'name_confidence': 'Field ID',
            'specimen_collected': 0,
            'created_at': '2026-06-15T08:00:00Z',
            'deleted_at': null,
          },
          {
            'id': 1001,
            'genus': 'Deleted',
            'full_name': 'Deleted record',
            'custom_values_json': null,
            'specimen_collected': 1,
            'deleted_at': '2026-03-01T00:00:00Z', // excluded
          },
        ],
      },
      defsByFieldSet: {
        10: [def('cover', 'Cover %', 0)],
      },
      speciesByFullName: {
        'Phragmites australis': {
          'common_name': 'Common Reed',
          'family': 'Poaceae',
          'national_status': null,
          'state_status': null,
          'weed_category': null,
        },
      },
    );
    return ZipDecoder().decodeBytes(bytes);
  }

  String sheet(Archive a) =>
      utf8.decode(a.findFile('xl/worksheets/sheet1.xml')!.content as List<int>);

  test('workbook has the required OOXML parts', () {
    final a = build();
    expect(a.findFile('[Content_Types].xml'), isNotNull);
    expect(a.findFile('xl/workbook.xml'), isNotNull);
    expect(a.findFile('xl/_rels/workbook.xml.rels'), isNotNull);
    expect(a.findFile('xl/worksheets/sheet1.xml'), isNotNull);
  });

  test('header row carries fixed columns plus the field-set field label', () {
    final s = sheet(build());
    for (final h in [
      'Project',
      'Site',
      'Scientific name',
      'Common name',
      'Family',
      'Specimen collected',
      'Recorded at',
      'Cover %', // the custom field becomes its own column
    ]) {
      expect(s, contains('<t xml:space="preserve">$h</t>'));
    }
  });

  test('a record row carries taxon, taxonomy extras and the custom value', () {
    final s = sheet(build());
    expect(s, contains('Phragmites australis'));
    expect(s, contains('Common Reed'));
    expect(s, contains('Poaceae'));
    expect(s, contains('edge of lake'));
    expect(s, contains('<t xml:space="preserve">3</t>')); // cover value, as text
    expect(s, contains('<t xml:space="preserve">No</t>')); // specimen collected
  });

  test('site code keeps leading zeros (typed as text, not a number)', () {
    final s = sheet(build());
    expect(s, contains('<t xml:space="preserve">001</t>'));
  });

  test('coordinates are numeric cells, rounded to 6 dp', () {
    final s = sheet(build());
    expect(s, contains('<v>-35.123457</v>'));
    expect(s, contains('<v>149.987654</v>'));
  });

  test('soft-deleted site and record are excluded', () {
    final s = sheet(build());
    expect(s, isNot(contains('Deleted record')));
    expect(s, isNot(contains('<t xml:space="preserve">002</t>')));
  });

  test('the site\'s field set gets its own column', () {
    final s = sheet(build());
    expect(s, contains('<t xml:space="preserve">Field set</t>'));
    expect(s, contains('<t xml:space="preserve">Groundcover</t>'));
  });

  // A Queensland secondary transect: several sites share a site name, each
  // recording a different survey with its own field list.
  group('several field sets in one project', () {
    Archive buildMixed() {
      final bytes = BackupService.buildRecordsXlsx(
        projects: [
          {'id': 1, 'project_name': 'QLD', 'deleted_at': null}
        ],
        plotsByProject: {
          1: [
            // Deliberately out of report order in the source data.
            {
              'id': 200,
              'site_number': 'T1',
              'field_set_id': 20, // Basal, report order 2
              'deleted_at': null
            },
            {
              'id': 201,
              'site_number': 'T1',
              'field_set_id': 10, // Canopy, report order 1
              'deleted_at': null
            },
          ],
        },
        recordsByPlot: {
          200: [
            {
              'id': 1,
              'genus': 'Eucalyptus',
              'full_name': 'Eucalyptus crebra',
              'custom_values_json': '{"total":"2.5","scan":"1"}',
              'specimen_collected': 0,
              'deleted_at': null,
            }
          ],
          201: [
            {
              'id': 2,
              'genus': 'Corymbia',
              'full_name': 'Corymbia citriodora',
              'custom_values_json': '{"start":"4.2","scan":"1"}',
              'specimen_collected': 0,
              'deleted_at': null,
            }
          ],
        },
        defsByFieldSet: {
          // "scan" is shared by both sets and must collapse to one column.
          10: [def('scan', 'Scan', 0), def('start', 'Start', 1)],
          20: [def('scan', 'Scan', 0), def('total', 'Total', 1)],
        },
        speciesByFullName: const {},
        fieldSetsById: {
          10: const FieldSet(name: 'Canopy intersect', shortCode: 'Canopy'),
          20: const FieldSet(name: 'Basal area', shortCode: 'Basal'),
        },
        reportOrdersByProject: const {
          1: {10: 1, 20: 2}
        },
      );
      return ZipDecoder().decodeBytes(bytes);
    }

    test('columns are the union of every set in use, shared names collapsing',
        () {
      final s = sheet(buildMixed());
      for (final h in ['Scan', 'Start', 'Total']) {
        expect(s, contains('<t xml:space="preserve">$h</t>'));
      }
      // One "Scan" column, not two.
      expect('<t xml:space="preserve">Scan</t>'.allMatches(s).length, 1);
    });

    test('custom columns follow report order, not insertion order', () {
      final s = sheet(buildMixed());
      // Canopy is report order 1, so Start precedes Total in the header.
      expect(s.indexOf('<t xml:space="preserve">Start</t>'),
          lessThan(s.indexOf('<t xml:space="preserve">Total</t>')));
    });

    test('each row fills only its own set\'s columns', () {
      final s = sheet(buildMixed());
      // Both records are present and carry their own values.
      expect(s, contains('<t xml:space="preserve">4.2</t>'));
      expect(s, contains('<t xml:space="preserve">2.5</t>'));
      expect(s, contains('<t xml:space="preserve">Canopy intersect</t>'));
      expect(s, contains('<t xml:space="preserve">Basal area</t>'));
    });
  });
}
