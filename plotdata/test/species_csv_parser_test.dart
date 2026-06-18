import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:plotdata/services/species_csv_parser.dart';

void main() {
  group('parseDelimitedRows', () {
    test('splits a simple comma file into rows of fields', () {
      final rows = parseDelimitedRows('a,b,c\n1,2,3\n');
      expect(rows, [
        ['a', 'b', 'c'],
        ['1', '2', '3'],
      ]);
    });

    test('honours quoted fields with embedded commas and "" escapes', () {
      final rows = parseDelimitedRows('name,note\n"a, b","he said ""hi"""\n');
      expect(rows, [
        ['name', 'note'],
        ['a, b', 'he said "hi"'],
      ]);
    });

    test('handles \\r\\n line endings and a missing trailing newline', () {
      final rows = parseDelimitedRows('a,b\r\n1,2');
      expect(rows, [
        ['a', 'b'],
        ['1', '2'],
      ]);
    });

    test('drops fully blank lines but keeps empty trailing fields', () {
      final rows = parseDelimitedRows('a,b\n\n1,\n');
      expect(rows, [
        ['a', 'b'],
        ['1', ''],
      ]);
    });

    test('auto-detects a tab delimiter', () {
      final rows = parseDelimitedRows('a\tb\n1\t2\n');
      expect(rows, [
        ['a', 'b'],
        ['1', '2'],
      ]);
    });
  });

  group('header detection', () {
    test('hasHeaderRow is true for 2+ columns, false for one column', () {
      expect(
          hasHeaderRow([
            ['scientificName', 'family']
          ]),
          isTrue);
      expect(
          hasHeaderRow([
            ['Eucalyptus blakelyi']
          ]),
          isFalse);
      expect(hasHeaderRow([]), isFalse);
    });
  });

  group('defaultColumnMapping', () {
    test('maps Darwin Core headers to the right columns', () {
      final m = defaultColumnMapping(
          ['scientificName', 'family', 'vernacularName', 'establishmentMeans']);
      expect(m.scientific, 0);
      expect(m.family, 1);
      expect(m.commonName, 2);
      expect(m.establishmentMeans, 3);
      expect(m.weedCategory, isNull);
    });

    test('falls back to column 0 for scientific name when unrecognised', () {
      final m = defaultColumnMapping(['col1', 'col2']);
      expect(m.scientific, 0);
      expect(m.commonName, isNull);
    });

    test('ALA species-list headers: "Species Name" beats the "Species" URL', () {
      // ALA puts a taxon URL in "Species" (col 0) and the binomial in
      // "Species Name" (col 1); the bare "species" must not win.
      final headers = [
        'Species',
        'Species Name',
        'Taxon Rank',
        'Kingdom',
        'Family',
        'Genus',
        'Vernacular Name',
      ];
      final m = defaultColumnMapping(headers);
      expect(headers[m.scientific], 'Species Name');
      expect(headers[m.commonName!], 'Vernacular Name');
      expect(headers[m.family!], 'Family');
      // Kingdom present ⇒ the safety filter pre-fills Plantae.
      final f = defaultRowFilter(headers);
      expect(headers[f.column!], 'Kingdom');
      expect(f.value, 'Plantae');
    });
  });

  group('conservation status mapping', () {
    test('auto-detects the EPBC national-status column', () {
      final headers = [
        'scientificName',
        'family',
        'EPBC Act Threatened Species',
      ];
      final m = defaultColumnMapping(headers);
      expect(headers[m.nationalStatus!], 'EPBC Act Threatened Species');
      // A multi-state source format is not auto-mapped — the surveyor picks the
      // column for the jurisdiction they are working in.
      expect(m.stateStatus, isNull);
    });

    test('auto-detects generic national/state status headers', () {
      final m = defaultColumnMapping([
        'scientificName',
        'National conservation status',
        'State conservation status',
      ]);
      expect(m.nationalStatus, 1);
      expect(m.stateStatus, 2);
    });

    test('maps status cells through to the parsed row', () {
      final species = mapDataRows([
        ['Pomaderris pallida', 'Vulnerable', 'Endangered'],
        ['Themeda triandra', '', ''],
      ], const ColumnMapping(scientific: 0, nationalStatus: 1, stateStatus: 2));
      final listed =
          species.firstWhere((s) => s.fullName == 'Pomaderris pallida');
      expect(listed.nationalStatus, 'Vulnerable');
      expect(listed.stateStatus, 'Endangered');
      // Empty cells become null, not '' — so the species reads as not listed.
      final common =
          species.firstWhere((s) => s.fullName == 'Themeda triandra');
      expect(common.nationalStatus, isNull);
      expect(common.stateStatus, isNull);
    });

    test('toMap carries the status fields', () {
      const row = ParsedSpeciesRow(
        genus: 'Pomaderris',
        speciesEpithet: 'pallida',
        fullName: 'Pomaderris pallida',
        nationalStatus: 'Vulnerable',
      );
      final map = row.toMap();
      expect(map['national_status'], 'Vulnerable');
      expect(map['state_status'], isNull);
    });
  });

  group('mapDataRows', () {
    test('Darwin Core sample → genus/epithet/full_name + family/common/means',
        () {
      final file = File('test/data/darwin_core_sample.csv');
      expect(file.existsSync(), isTrue, reason: 'sample CSV present');
      final rows = parseDelimitedRows(file.readAsStringSync());
      expect(hasHeaderRow(rows), isTrue);
      final mapping = defaultColumnMapping(rows.first);
      final species = mapDataRows(rows.sublist(1), mapping);

      final blakelyi =
          species.firstWhere((s) => s.fullName == 'Eucalyptus blakelyi');
      expect(blakelyi.genus, 'Eucalyptus');
      expect(blakelyi.speciesEpithet, 'blakelyi');
      expect(blakelyi.family, 'Myrtaceae');
      expect(blakelyi.commonName, "Blakely's Red Gum");
      // establishmentMeans stored verbatim — categories survive, not a binary.
      expect(blakelyi.establishmentMeans, 'native');

      final tussock =
          species.firstWhere((s) => s.fullName == 'Nassella trichotoma');
      expect(tussock.commonName, 'Serrated Tussock');
      expect(tussock.establishmentMeans, 'introduced');

      // A quoted scientific name with an embedded comma in the common name.
      final olive = species.firstWhere(
          (s) => s.fullName == 'Olea europaea subsp. cuspidata');
      expect(olive.genus, 'Olea');
      expect(olive.speciesEpithet, 'europaea subsp. cuspidata');
      expect(olive.commonName, 'African Olive, Wild Olive');
      expect(olive.establishmentMeans, 'naturalised');

      // A genus-only row with no common name keeps a null epithet/common name.
      final acacia = species.firstWhere((s) => s.fullName == 'Acacia');
      expect(acacia.genus, 'Acacia');
      expect(acacia.speciesEpithet, isNull);
      expect(acacia.commonName, isNull);
      expect(acacia.family, 'Fabaceae');
    });

    test('a row with an empty scientific-name cell is dropped', () {
      final species = mapDataRows([
        ['', 'Poaceae'],
        ['Themeda triandra', 'Poaceae'],
      ], const ColumnMapping(scientific: 0, family: 1));
      expect(species.map((s) => s.fullName), ['Themeda triandra']);
    });

    test('unmapped optional columns leave the fields null', () {
      final species = mapDataRows([
        ['Themeda triandra', 'Poaceae', 'Kangaroo Grass'],
      ], const ColumnMapping(scientific: 0));
      expect(species.single.family, isNull);
      expect(species.single.commonName, isNull);
    });
  });

  group('RowFilter (ALA kingdom/phylum include-filter)', () {
    const headers = ['kingdom', 'scientificName'];
    final rows = [
      ['Plantae', 'Eucalyptus blakelyi'],
      ['Animalia', 'Macropus giganteus'],
      ['Fungi', 'Amanita muscaria'],
      ['plantae', 'Themeda triandra'], // case-insensitive match
    ];

    test('defaultRowFilter pre-fills kingdom = Plantae when present', () {
      final f = defaultRowFilter(headers);
      expect(f.column, 0);
      expect(f.value, 'Plantae');
      expect(f.isActive, isTrue);
    });

    test('defaultRowFilter is inactive when there is no kingdom column', () {
      final f = defaultRowFilter(['scientificName', 'family']);
      expect(f.isActive, isFalse);
    });

    test('mapDataRows with the filter keeps only matching rows', () {
      final species = mapDataRows(
        rows,
        const ColumnMapping(scientific: 1),
        filter: const RowFilter(column: 0, value: 'Plantae'),
      );
      expect(species.map((s) => s.fullName),
          ['Eucalyptus blakelyi', 'Themeda triandra']);
    });

    test('an inactive filter keeps every row', () {
      final species = mapDataRows(rows, const ColumnMapping(scientific: 1));
      expect(species, hasLength(4));
    });

    test('a blank filter value is treated as inactive', () {
      expect(const RowFilter(column: 0, value: '   ').isActive, isFalse);
      expect(const RowFilter(column: 0, value: null).isActive, isFalse);
      expect(const RowFilter(column: null, value: 'Plantae').isActive, isFalse);
    });
  });

  group('parseScientificNameLines (single-column fallback)', () {
    test('one name per line; strips quotes and # comments', () {
      final species = parseScientificNameLines(
          '# header comment\n"Eucalyptus saligna"\nThemeda triandra\n\nAcacia\n');
      expect(species.map((s) => s.fullName),
          ['Eucalyptus saligna', 'Themeda triandra', 'Acacia']);
      final euc = species.first;
      expect(euc.genus, 'Eucalyptus');
      expect(euc.speciesEpithet, 'saligna');
      expect(species.last.speciesEpithet, isNull);
    });
  });
}
