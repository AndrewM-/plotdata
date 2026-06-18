import 'package:flutter_test/flutter_test.dart';
import 'package:plotdata/repositories/database_helper.dart';
import 'package:plotdata/repositories/species_repository.dart';

import 'helpers/test_db.dart';

/// DatabaseHelper.vacuum() — the About screen's "Compact database" action.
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

  test('vacuum runs and leaves the database usable with data intact', () async {
    // Churn the file: a re-import hard-deletes the first list's species rows,
    // leaving free pages — exactly what VACUUM reclaims.
    await SpeciesRepository.instance.importNamedList(
      name: 'L',
      species: [
        {
          'genus': 'Acacia',
          'species_epithet': 'dealbata',
          'full_name': 'Acacia dealbata',
        },
      ],
    );
    await SpeciesRepository.instance.importNamedList(
      name: 'L',
      species: [
        {
          'genus': 'Themeda',
          'species_epithet': 'triandra',
          'full_name': 'Themeda triandra',
        },
      ],
    );

    await DatabaseHelper.instance.vacuum();

    // Still usable; the live data and schema version survived.
    final lists = await SpeciesRepository.instance.getAllNamedLists();
    expect(lists.single['species_count'], 1);

    final db = await DatabaseHelper.instance.database;
    final version = await db.query('sc_metadata',
        where: "key = 'schema_version'", limit: 1);
    expect(version.single['value'], '$kSchemaVersion');
  });
}
