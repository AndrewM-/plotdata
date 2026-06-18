import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plotdata/models/plant_record.dart';
import 'package:plotdata/models/plot.dart';
import 'package:plotdata/models/project.dart';
import 'package:plotdata/providers/database_provider.dart';
import 'package:plotdata/repositories/plant_record_repository.dart';
import 'package:plotdata/repositories/plot_repository.dart';
import 'package:plotdata/repositories/project_repository.dart';
import 'package:plotdata/repositories/species_repository.dart';

import 'helpers/test_db.dart';

/// Mid-project species list switch (user scenario: 2026 list -> 2027 list
/// after records exist). The project's assigned list must be changeable at
/// any time, and the autocomplete source must follow it.
void main() {
  initTestDb();

  late TestDb testDb;
  late int listA;
  late int listB;
  late int projectId;
  late int plotId;

  List<Map<String, dynamic>> species(List<String> fullNames) => fullNames
      .map((n) => <String, dynamic>{
            'genus': n.split(' ').first,
            'species_epithet': n.split(' ').skip(1).join(' '),
            'full_name': n,
          })
      .toList();

  setUp(() async {
    testDb = TestDb();
    await testDb.create();

    listA = await SpeciesRepository.instance.importNamedList(
      name: '2026 list',
      species: species(['Acacia dealbata', 'Themeda triandra']),
    );
    listB = await SpeciesRepository.instance.importNamedList(
      name: '2027 list',
      // 'Acacia dealbata' renamed; Themeda survives the year.
      species: species(['Racosperma dealbatum', 'Themeda triandra']),
    );

    projectId = await ProjectRepository.instance.insertProject(const Project(
      projectName: 'P1',
      plotSourceSystem: 'SMASH',
    ));
    // Assign list A the way ProjectEntryScreen._save does (updateProject
    // with an empty createdAt).
    await ProjectRepository.instance.updateProject(Project(
      id: projectId,
      projectName: 'P1',
      plotSourceSystem: 'SMASH',
      createdAt: '',
      speciesListId: listA,
    ));

    // Enter a few species (the condition under which the user reports the
    // list can no longer be changed).
    plotId = await PlotRepository.instance
        .insertPlot(Plot(projectId: projectId, siteNumber: 'S1'));
    for (final name in ['Acacia dealbata', 'Themeda triandra']) {
      await PlantRecordRepository.instance.insertPlantRecord(PlantRecord(
        plotId: plotId,
        genus: name.split(' ').first,
        fullName: name,
      ));
    }
  });

  tearDown(() async {
    await testDb.dispose();
  });

  test('changing the assigned list after records exist persists and refreshes',
      () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(currentProjectProvider.notifier).state = projectId;

    expect(await container.read(currentProjectSpeciesListIdProvider.future),
        listA);
    expect(await container.read(currentProjectSpeciesListNameProvider.future),
        '2026 list');

    final createdAtBefore =
        (await ProjectRepository.instance.getProjectById(projectId))!
            .createdAt;

    // Simulate ProjectEntryScreen._save with a new list selected.
    await ProjectRepository.instance.updateProject(Project(
      id: projectId,
      projectName: 'P1',
      plotSourceSystem: 'SMASH',
      createdAt: '',
      speciesListId: listB,
    ));
    container.invalidate(currentProjectSpeciesListIdProvider);

    // The edit form's empty createdAt must not wipe the stored date.
    final after = await ProjectRepository.instance.getProjectById(projectId);
    expect(after!.createdAt, createdAtBefore);
    expect(after.createdAt, isNotEmpty);

    expect(await container.read(currentProjectSpeciesListIdProvider.future),
        listB, reason: 'provider must pick up the new assignment');
    expect(await container.read(currentProjectSpeciesListNameProvider.future),
        '2027 list');

    // The search source follows: new-list names only.
    final results = await SpeciesRepository.instance.searchSpecies(
      query: '',
      currentProjectId: projectId,
      namedListId: listB,
    );
    final combined = [...results.projectMatches, ...results.listMatches];
    final names = combined.map((r) => r['full_name']).toSet();
    expect(names, {'Racosperma dealbatum', 'Themeda triandra'},
        reason: 'renamed-away 2026 names must not appear');

    // Promotion carries over for names present in both lists: the recorded
    // 'Themeda triandra' (projectMatches) ranks above the never-recorded name.
    expect(combined.first['full_name'], 'Themeda triandra');
  });
}
