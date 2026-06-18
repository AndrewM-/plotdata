import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plotdata/models/project.dart';
import 'package:plotdata/providers/database_provider.dart';
import 'package:plotdata/repositories/database_helper.dart';
import 'package:plotdata/repositories/project_repository.dart';
import 'package:plotdata/repositories/species_repository.dart';

import 'helpers/test_db.dart';

/// Regression test for Session 27 / Task 3: re-opening a file from the File
/// Hub left databaseProvider caching the just-closed connection, so
/// currentProjectSpeciesListIdProvider (which queries through it) resolved to
/// null and the species search dropdown came up empty. FileService.openFromPath
/// and createNewScdbFile now invalidate databaseProvider; this verifies the
/// dependent provider recovers against a fresh connection.
void main() {
  initTestDb();

  late TestDb testDb;
  late int listId;
  late int projectId;

  setUp(() async {
    testDb = TestDb();
    await testDb.create();

    listId = await SpeciesRepository.instance.importNamedList(
      name: 'List A',
      species: [
        {
          'genus': 'Acacia',
          'species_epithet': 'dealbata',
          'full_name': 'Acacia dealbata',
        },
      ],
    );
    projectId = await ProjectRepository.instance.insertProject(Project(
      projectName: 'P1',
      plotSourceSystem: 'SMASH',
      createdAt: '',
      speciesListId: listId,
    ));
  });

  tearDown(() async {
    await testDb.dispose();
  });

  test('re-opening a file recovers the project species-list id', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(currentProjectProvider.notifier).state = projectId;

    // First resolution caches the open Database handle in databaseProvider.
    expect(await container.read(currentProjectSpeciesListIdProvider.future),
        listId);

    // Simulate FileService.openFromPath re-opening the same file: the helper
    // closes its connection and re-points to the path. The Database object
    // cached by databaseProvider is now closed.
    await DatabaseHelper.instance.close();
    DatabaseHelper.instance.setPath(testDb.path);

    // Without invalidation the cached handle is closed — querying it fails,
    // which is exactly why the dependent provider used to resolve to null.
    final stale = await container.read(databaseProvider.future);
    expect(
      () => stale.query('sc_projects'),
      throwsA(anything),
      reason: 'the previously cached connection is closed after re-open',
    );

    // The fix: openFromPath invalidates databaseProvider (and its dependent),
    // which recomputes against a fresh connection.
    container.invalidate(databaseProvider);
    container.invalidate(currentProjectSpeciesListIdProvider);

    expect(await container.read(currentProjectSpeciesListIdProvider.future),
        listId,
        reason: 'species list id must resolve again after re-open');
  });
}
