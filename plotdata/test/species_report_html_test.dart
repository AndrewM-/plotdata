import 'package:flutter_test/flutter_test.dart';
import 'package:plotdata/models/custom_field_def.dart';
import 'package:plotdata/models/field_set.dart';
import 'package:plotdata/services/backup_service.dart';

void main() {
  CustomFieldDef def(String name, String label, int order) => CustomFieldDef(
        fieldName: name,
        fieldLabel: label,
        fieldType: 'text',
        isMandatory: false,
        displayOrder: order,
      );

  String build() => BackupService.buildSpeciesReportHtml(
        projects: [
          {
            'id': 1,
            'project_name': 'Mount Ainslie',
            'field_set_id': 10,
            'deleted_at': null,
          },
          {
            'id': 2,
            'project_name': 'Old Project',
            'field_set_id': null,
            'deleted_at': '2026-01-01T00:00:00Z', // soft-deleted → excluded
          },
          {
            'id': 3,
            'project_name': 'No Field Set Project',
            'field_set_id': null,
            'deleted_at': null,
          },
        ],
        plotsByProject: {
          1: [
            {
              'id': 100,
              'site_number': '1',
              'surveyor': 'A. Mitchell',
              'survey_date': '2026-06-15',
              'latitude': -35.123456789,
              'longitude': 149.987654321,
              // Since v17 the site carries the field set, not the project.
              'field_set_id': 10,
              'deleted_at': null,
            },
            {
              'id': 101,
              'site_number': '2',
              'surveyor': null,
              'survey_date': null,
              'field_set_id': 10,
              'deleted_at': '2026-02-01T00:00:00Z', // deleted site → excluded
            },
          ],
          3: [
            {
              'id': 300,
              'site_number': 'A',
              'surveyor': null,
              'survey_date': null,
              'deleted_at': null,
            },
          ],
        },
        recordsByPlot: {
          100: [
            {
              'id': 1000,
              'full_name': 'Zieria glauca',
              'custom_values_json': '{"cover":"2"}',
              'notes': 'leaves skeletonised',
              'deleted_at': null,
            },
            {
              'id': 1001,
              'full_name': 'Acacia dealbata',
              'custom_values_json': '{"cover":"5"}',
              'notes': '',
              'deleted_at': null,
            },
            {
              'id': 1002,
              'full_name': 'Deleted Record',
              'custom_values_json': null,
              'notes': '',
              'deleted_at': '2026-03-01T00:00:00Z', // excluded
            },
          ],
          300: [
            {
              'id': 3000,
              'full_name': 'Bursaria & spinosa',
              'custom_values_json': null,
              'notes': 'roadside',
              'deleted_at': null,
            },
          ],
        },
        defsByFieldSet: {
          10: [def('cover', 'Cover %', 0)],
        },
        exportedAt: DateTime(2026, 6, 15),
      );

  test('headings: live projects as h1, sites as h2; deleted excluded', () {
    final html = build();
    expect(html, contains('<h1>Mount Ainslie</h1>'));
    expect(html, contains('<h1>No Field Set Project</h1>'));
    expect(html, isNot(contains('Old Project'))); // soft-deleted project
    expect(html, contains('<h2>Site 1</h2>'));
    expect(html, isNot(contains('<h2>Site 2</h2>'))); // soft-deleted site
    expect(html, contains('Surveyor: A. Mitchell'));
    expect(html, contains('Survey date: 2026-06-15'));
  });

  test('site coordinates: rounded to 6 dp; absent when no fix', () {
    final html = build();
    // Site 1 carries a fix → rounded, trimmed decimal degrees on the meta line.
    expect(html, contains('Lat/long: -35.123457, 149.987654'));
    // Sites without coordinates (e.g. site A) add no Lat/long line.
    expect('Lat/long:'.allMatches(html).length, 1);
  });

  test('field-set table: scientific name + field columns + Notes', () {
    final html = build();
    expect(html, contains('<th>Scientific name</th>'));
    expect(html, contains('<th>Cover %</th>'));
    expect(html, contains('<th>Notes</th>'));
    expect(html, contains('<td><i>Acacia dealbata</i></td>'));
    expect(html, contains('<td>5</td>')); // cover value on the same row
    expect(html, contains('leaves skeletonised')); // record notes kept
  });

  test('records are alphabetical by scientific name', () {
    final html = build();
    expect(html.indexOf('Acacia dealbata'),
        lessThan(html.indexOf('Zieria glauca')));
  });

  test('deleted records are excluded', () {
    expect(build(), isNot(contains('Deleted Record')));
  });

  test('no field set → scientific name + Notes only, no extra columns', () {
    final html = build();
    // The no-field-set project's site table has exactly two header cells.
    final marker = '<h1>No Field Set Project</h1>';
    final section = html.substring(html.indexOf(marker));
    final headerRow = section.substring(
        section.indexOf('<tr>'), section.indexOf('</tr>'));
    expect(headerRow, contains('<th>Scientific name</th>'));
    expect(headerRow, contains('<th>Notes</th>'));
    expect('<th>'.allMatches(headerRow).length, 2);
  });

  test('special characters are HTML-escaped; no CSS used', () {
    final html = build();
    expect(html, contains('Bursaria &amp; spinosa'));
    expect(html, isNot(contains('Bursaria & spinosa')));
    expect(html, isNot(contains('style=')));
    expect(html, isNot(contains('<style')));
  });

  // A Queensland secondary transect: four surveys share the site name "T1",
  // collected in any order and reported grouped, in the project's report order.
  group('several field sets in one project', () {
    String buildMixed() => BackupService.buildSpeciesReportHtml(
          projects: [
            {'id': 1, 'project_name': 'QLD', 'deleted_at': null}
          ],
          plotsByProject: {
            1: [
              // Source order is deliberately not report order.
              {'id': 202, 'site_number': 'T2', 'field_set_id': 20},
              {'id': 200, 'site_number': 'T1', 'field_set_id': 20},
              {'id': 201, 'site_number': 'T1', 'field_set_id': 10},
            ],
          },
          recordsByPlot: {
            200: [
              {
                'id': 1,
                'full_name': 'Eucalyptus crebra',
                'custom_values_json': '{"total":"2.5"}',
              }
            ],
            201: [
              {
                'id': 2,
                'full_name': 'Corymbia citriodora',
                'custom_values_json': '{"start":"4.2"}',
              }
            ],
            202: [
              {
                'id': 3,
                'full_name': 'Acacia aulacocarpa',
                'custom_values_json': '{"total":"1.0"}',
              }
            ],
          },
          defsByFieldSet: {
            10: [def('start', 'Start', 0)],
            20: [def('total', 'Total', 0)],
          },
          fieldSetsById: {
            10: const FieldSet(name: 'Canopy intersect', shortCode: 'Canopy'),
            20: const FieldSet(name: 'Basal area', shortCode: 'Basal'),
          },
          reportOrdersByProject: const {
            1: {10: 1, 20: 2}
          },
          exportedAt: DateTime(2026, 8, 28),
        );

    test('site headings carry the short code', () {
      final html = buildMixed();
      expect(html, contains('<h2>Site T1 — Canopy</h2>'));
      expect(html, contains('<h2>Site T1 — Basal</h2>'));
    });

    test('sites group by name, then run in report order', () {
      final html = buildMixed();
      final t1Canopy = html.indexOf('<h2>Site T1 — Canopy</h2>');
      final t1Basal = html.indexOf('<h2>Site T1 — Basal</h2>');
      final t2 = html.indexOf('<h2>Site T2 — Basal</h2>');
      // Both T1 surveys precede T2, and canopy (1) precedes basal (2).
      expect(t1Canopy, lessThan(t1Basal));
      expect(t1Basal, lessThan(t2));
    });

    test('each site\'s table uses its own field set\'s columns', () {
      final html = buildMixed();
      final canopy = html.substring(
          html.indexOf('<h2>Site T1 — Canopy</h2>'),
          html.indexOf('<h2>Site T1 — Basal</h2>'));
      expect(canopy, contains('<th>Start</th>'));
      expect(canopy, isNot(contains('<th>Total</th>')));
    });
  });
}
