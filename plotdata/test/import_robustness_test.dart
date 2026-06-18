import 'package:flutter_test/flutter_test.dart';
import 'package:plotdata/repositories/database_helper.dart';
import 'package:plotdata/repositories/species_repository.dart';
import 'package:plotdata/services/species_csv_parser.dart';

import 'helpers/test_db.dart';

/// "Illegal character" hardening: hostile or odd cell content must never break
/// the SQL or crash the import — values are stored verbatim via bound
/// parameters. Covers SQL-injection text, quotes/commas/semicolons, Unicode,
/// and an embedded NUL (stripped by the parser).
void main() {
  initTestDb();

  late TestDb testDb;

  setUp(() async {
    testDb = TestDb();
    await testDb.create();
  });

  tearDown(() async {
    await testDb.dispose();
  });

  test('a quoted field with commas, quotes and a semicolon parses intact', () {
    final rows = parseDelimitedRows(
      'scientificName,vernacularName\n'
      '"Acacia dealbata","a, b; ""c"" — náme"\n',
    );
    final species = mapDataRows(rows.sublist(1), defaultColumnMapping(rows.first));
    expect(species.single.fullName, 'Acacia dealbata');
    expect(species.single.commonName, 'a, b; "c" — náme');
  });

  test('an embedded NUL is stripped from a cell', () {
    final withNul = 'Acacia${String.fromCharCode(0)} dealbata';
    final species = mapDataRows([
      [withNul, 'Silver Wattle'],
    ], const ColumnMapping(scientific: 0, commonName: 1));
    expect(species.single.fullName, 'Acacia dealbata');
    expect(species.single.commonName, 'Silver Wattle');
  });

  test('SQL-injection-style content is stored verbatim, table survives',
      () async {
    const evil = "Robert'); DROP TABLE sc_species_list;--";
    await SpeciesRepository.instance.importNamedList(
      name: "List'); DROP TABLE sc_named_species_lists;--",
      species: [
        {
          'genus': 'Acacia',
          'species_epithet': 'dealbata',
          'full_name': 'Acacia dealbata',
          'common_name': evil,
          'family': 'Fabaceae',
        },
      ],
    );

    // The table still exists and the row round-tripped unchanged.
    final row =
        await SpeciesRepository.instance.getSpeciesByFullName('Acacia dealbata');
    expect(row, isNotNull);
    expect(row!['common_name'], evil);

    // The species count is intact (nothing was dropped).
    final db = await DatabaseHelper.instance.database;
    final count = (await db.rawQuery(
            'SELECT COUNT(*) AS c FROM sc_species_list'))
        .first['c'];
    expect(count, 1);
  });

  test('searching a term containing SQL metacharacters does not throw',
      () async {
    await SpeciesRepository.instance.importNamedList(
      name: 'L',
      species: [
        {
          'genus': 'Acacia',
          'species_epithet': 'dealbata',
          'full_name': 'Acacia dealbata',
          'common_name': '100% wattle_%',
        },
      ],
    );
    // % and _ are LIKE wildcards; the query must still run without error.
    final r = await SpeciesRepository.instance.searchSpecies(
      query: "100% _ ' \"",
      currentProjectId: 1,
      namedListId: -1,
    );
    expect(r.listTotal, greaterThanOrEqualTo(0));
  });
}
