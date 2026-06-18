import 'package:flutter_test/flutter_test.dart';
import 'package:plotdata/models/project.dart';
import 'package:plotdata/repositories/database_helper.dart';
import 'package:plotdata/repositories/project_repository.dart';
import 'package:plotdata/repositories/species_repository.dart';

import 'helpers/test_db.dart';

/// Phase A: a forgotten scientific name can be recalled by typing its common
/// name or family — the serrated-tussock → Nassella trichotoma case.
void main() {
  initTestDb();

  late TestDb testDb;
  late int projectId;
  late int listId;

  setUp(() async {
    testDb = TestDb();
    await testDb.create();

    projectId = await ProjectRepository.instance.insertProject(
        const Project(projectName: 'P', plotSourceSystem: 'SMASH'));
    listId = await SpeciesRepository.instance.importNamedList(
      name: 'L',
      species: [
        {
          'genus': 'Nassella',
          'species_epithet': 'trichotoma',
          'full_name': 'Nassella trichotoma',
          'common_name': 'Serrated Tussock',
          'family': 'Poaceae',
          'establishment_means': 'introduced',
          'weed_category': 'HTW',
        },
        {
          'genus': 'Themeda',
          'species_epithet': 'triandra',
          'full_name': 'Themeda triandra',
          'common_name': 'Kangaroo Grass',
          'family': 'Poaceae',
          'establishment_means': 'native',
        },
        {
          'genus': 'Eucalyptus',
          'species_epithet': 'blakelyi',
          'full_name': 'Eucalyptus blakelyi',
          'common_name': "Blakely's Red Gum",
          'family': 'Myrtaceae',
          'establishment_means': 'native',
        },
      ],
    );
    await ProjectRepository.instance.updateProject(Project(
        id: projectId,
        projectName: 'P',
        plotSourceSystem: 'SMASH',
        createdAt: '',
        speciesListId: listId));
  });

  tearDown(() async {
    await testDb.dispose();
  });

  Future<Set<Object?>> search(String query,
      {SpeciesMatchMode mode = SpeciesMatchMode.contains}) async {
    final r = await SpeciesRepository.instance.searchSpecies(
      query: query,
      currentProjectId: projectId,
      namedListId: listId,
      mode: mode,
    );
    return [...r.projectMatches, ...r.listMatches]
        .map((m) => m['full_name'])
        .toSet();
  }

  test('typing a common name finds the scientific name', () async {
    expect(await search('serrated'), contains('Nassella trichotoma'));
    expect(await search('tussock'), contains('Nassella trichotoma'));
    expect(await search('kangaroo'), contains('Themeda triandra'));
  });

  test('typing a family finds its species', () async {
    final poaceae = await search('Poaceae');
    expect(poaceae, containsAll({'Nassella trichotoma', 'Themeda triandra'}));
    expect(poaceae, isNot(contains('Eucalyptus blakelyi')));
  });

  test('scientific-name search still works', () async {
    expect(await search('Nassella'), contains('Nassella trichotoma'));
  });

  test('startsWith mode anchors a common-name term to its start', () async {
    expect(await search('serr', mode: SpeciesMatchMode.startsWith),
        contains('Nassella trichotoma'));
  });

  test('the new columns are returned on result rows', () async {
    final r = await SpeciesRepository.instance.searchSpecies(
      query: 'Nassella',
      currentProjectId: projectId,
      namedListId: listId,
    );
    final row = [...r.projectMatches, ...r.listMatches]
        .firstWhere((m) => m['full_name'] == 'Nassella trichotoma');
    expect(row['common_name'], 'Serrated Tussock');
    expect(row['family'], 'Poaceae');
    expect(row['establishment_means'], 'introduced');
    expect(row['weed_category'], 'HTW');
  });

  test('getSpeciesByFullName returns the row or null', () async {
    final row = await SpeciesRepository.instance
        .getSpeciesByFullName('Nassella trichotoma');
    expect(row, isNotNull);
    expect(row!['common_name'], 'Serrated Tussock');
    expect(row['family'], 'Poaceae');

    expect(await SpeciesRepository.instance.getSpeciesByFullName('Nope spp.'),
        isNull);
  });

  test(
      'getSpeciesByFullName prefers the metadata-bearing row when the same '
      'name exists on an older (family-less) list', () async {
    // Mirrors lake_George.scdb: an older single-column import left a row with
    // no common name / family, and a newer multi-column import added one.
    final db = await DatabaseHelper.instance.database;
    await db.insert('sc_species_list', {
      'genus': 'Eucalyptus',
      'species_epithet': 'viminalis',
      'full_name': 'Eucalyptus viminalis',
      'global_use_count': 0,
      'list_id': null, // older/overflow row, inserted first, no metadata
    });
    await db.insert('sc_species_list', {
      'genus': 'Eucalyptus',
      'species_epithet': 'viminalis',
      'full_name': 'Eucalyptus viminalis',
      'common_name': 'Ribbon Gum',
      'family': 'Myrtaceae',
      'global_use_count': 0,
      'list_id': listId,
    });

    final row = await SpeciesRepository.instance
        .getSpeciesByFullName('Eucalyptus viminalis');
    expect(row!['common_name'], 'Ribbon Gum');
    expect(row['family'], 'Myrtaceae');
  });
}
