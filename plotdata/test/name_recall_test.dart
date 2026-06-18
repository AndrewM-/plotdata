import 'package:flutter_test/flutter_test.dart';
import 'package:plotdata/models/project.dart';
import 'package:plotdata/repositories/database_helper.dart';
import 'package:plotdata/repositories/project_repository.dart';
import 'package:plotdata/repositories/species_repository.dart';

import 'helpers/test_db.dart';

/// Session 31: the scientific-name recall screen's repository queries —
/// family → genera browse and common-name contains search, both scoped to the
/// assigned list + project overflow exactly like searchSpecies.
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
          'genus': 'Acacia',
          'species_epithet': 'dealbata',
          'full_name': 'Acacia dealbata',
          'common_name': 'Silver Wattle',
          'family': 'Fabaceae',
        },
        {
          'genus': 'Acacia',
          'species_epithet': 'mearnsii',
          'full_name': 'Acacia mearnsii',
          'common_name': 'Black Wattle',
          'family': 'Fabaceae',
        },
        {
          'genus': 'Eucalyptus',
          'species_epithet': 'blakelyi',
          'full_name': 'Eucalyptus blakelyi',
          'common_name': "Blakely's Red Gum",
          'family': 'Myrtaceae',
        },
        {
          'genus': 'Themeda',
          'species_epithet': 'triandra',
          'full_name': 'Themeda triandra',
          'common_name': 'Kangaroo Grass',
          'family': 'Poaceae',
        },
        {
          'genus': 'Nassella',
          'species_epithet': 'trichotoma',
          'full_name': 'Nassella trichotoma',
          'common_name': 'Serrated Tussock',
          'family': 'Poaceae',
        },
        {
          // A scientific-name-only row (no family / common name) — must be
          // excluded from family mode and common-name search.
          'genus': 'Unknownia',
          'species_epithet': 'mysteria',
          'full_name': 'Unknownia mysteria',
        },
      ],
    );
    await ProjectRepository.instance.updateProject(Project(
        id: projectId,
        projectName: 'P',
        plotSourceSystem: 'SMASH',
        createdAt: '',
        speciesListId: listId));

    final db = await DatabaseHelper.instance.database;
    // Project-overflow row (project_id set, no list) — in scope.
    await db.insert('sc_species_list', {
      'genus': 'Banksia',
      'species_epithet': 'serrata',
      'full_name': 'Banksia serrata',
      'common_name': 'Old Man Banksia',
      'family': 'Proteaceae',
      'global_use_count': 0,
      'project_id': projectId,
    });
    // A row on a different, unassigned list — out of scope; must never appear.
    final otherListId = await SpeciesRepository.instance.importNamedList(
      name: 'Other',
      species: [
        {
          'genus': 'Pinus',
          'species_epithet': 'radiata',
          'full_name': 'Pinus radiata',
          'common_name': 'Radiata Wattle Pine',
          'family': 'Pinaceae',
        },
      ],
    );
    expect(otherListId, isNot(listId));
  });

  tearDown(() async {
    await testDb.dispose();
  });

  group('getFamiliesWithGenera', () {
    test('groups by family, family/genus sorted, excludes null families',
        () async {
      final result = await SpeciesRepository.instance.getFamiliesWithGenera(
        projectId: projectId,
        namedListId: listId,
      );
      // Families A→Z; Pinaceae (other list) excluded by scope; the null-family
      // row (Unknownia) excluded entirely.
      expect(result.map((f) => f.family).toList(),
          ['Fabaceae', 'Myrtaceae', 'Poaceae', 'Proteaceae']);
      // Distinct genera, A→Z, within each family.
      final fabaceae = result.firstWhere((f) => f.family == 'Fabaceae');
      expect(fabaceae.genera, ['Acacia']); // both Acacia rows collapse to one
      final poaceae = result.firstWhere((f) => f.family == 'Poaceae');
      expect(poaceae.genera, ['Nassella', 'Themeda']);
    });

    test('includes project-overflow rows', () async {
      final result = await SpeciesRepository.instance.getFamiliesWithGenera(
        projectId: projectId,
        namedListId: listId,
      );
      final proteaceae = result.firstWhere((f) => f.family == 'Proteaceae');
      expect(proteaceae.genera, ['Banksia']);
    });
  });

  group('getNotableSpecies', () {
    Future<void> addNotable(Map<String, dynamic> extra) async {
      final db = await DatabaseHelper.instance.database;
      await db.insert('sc_species_list', {
        'global_use_count': 0,
        'project_id': projectId,
        ...extra,
      });
    }

    test('returns weed / national / state listed species, sorted by name, '
        'scoped, excluding unlisted rows', () async {
      // National listed, state listed, weed, and one with all three — plus an
      // out-of-scope listed row that must never appear.
      await addNotable({
        'genus': 'Dendrobium',
        'species_epithet': 'nindii',
        'full_name': 'Dendrobium nindii',
        'common_name': 'Blue Antelope Orchid',
        'national_status': 'Endangered',
      });
      await addNotable({
        'genus': 'Prostanthera',
        'species_epithet': 'sp. Bundjalung',
        'full_name': 'Prostanthera sp. Bundjalung',
        'state_status': 'Vulnerable',
      });
      await addNotable({
        'genus': 'Lantana',
        'species_epithet': 'camara',
        'full_name': 'Lantana camara',
        'weed_category': 'Class 3',
      });
      // Out-of-scope: a listed row on a different project's overflow.
      final db = await DatabaseHelper.instance.database;
      final otherProject = await ProjectRepository.instance.insertProject(
          const Project(projectName: 'Z', plotSourceSystem: 'SMASH'));
      await db.insert('sc_species_list', {
        'genus': 'Grevillea',
        'species_epithet': 'rara',
        'full_name': 'Grevillea rara',
        'national_status': 'Critically Endangered',
        'global_use_count': 0,
        'project_id': otherProject,
      });

      final rows = await SpeciesRepository.instance.getNotableSpecies(
        projectId: projectId,
        namedListId: listId,
      );
      // Sorted by scientific name; the unlisted list rows (Acacia etc.) and the
      // other project's row are excluded.
      expect(rows.map((r) => r['full_name']),
          ['Dendrobium nindii', 'Lantana camara', 'Prostanthera sp. Bundjalung']);
      final dendrobium = rows.first;
      expect(dendrobium['national_status'], 'Endangered');
      expect(dendrobium['common_name'], 'Blue Antelope Orchid');
      expect(
          isListedThreatened(rows.firstWhere(
              (r) => r['full_name'] == 'Lantana camara')),
          isFalse,
          reason: 'a weed-only row is notable but not threatened');
    });

    test('is empty when nothing in scope is listed or a weed', () async {
      final rows = await SpeciesRepository.instance.getNotableSpecies(
        projectId: projectId,
        namedListId: listId,
      );
      expect(rows, isEmpty);
    });
  });

  group('searchByCommonName', () {
    Future<List<String>> names(String term) async {
      final rows = await SpeciesRepository.instance.searchByCommonName(
        projectId: projectId,
        namedListId: listId,
        term: term,
      );
      return rows.map((r) => r['full_name'] as String).toList();
    }

    test('is a case-insensitive contains match, ordered by common name',
        () async {
      // "wattle" is mid-string in both Acacia common names; ordered by common
      // name → Black Wattle before Silver Wattle.
      expect(await names('WATTLE'),
          ['Acacia mearnsii', 'Acacia dealbata']);
      expect(await names('attl'), ['Acacia mearnsii', 'Acacia dealbata']);
    });

    test('scopes to the assigned list + overflow, excludes other lists',
        () async {
      // The out-of-scope list also has "Wattle" in its common name.
      expect(await names('wattle'), isNot(contains('Pinus radiata')));
      // Overflow row is reachable.
      expect(await names('banksia'), ['Banksia serrata']);
    });

    test('hasCommonNameData reflects whether the scoped list has any', () async {
      // The assigned list carries common names.
      expect(
        await SpeciesRepository.instance.hasCommonNameData(
            projectId: projectId, namedListId: listId),
        isTrue,
      );
      // A project with no assigned list and no overflow has none.
      final emptyProject = await ProjectRepository.instance.insertProject(
          const Project(projectName: 'Q', plotSourceSystem: 'SMASH'));
      expect(
        await SpeciesRepository.instance
            .hasCommonNameData(projectId: emptyProject, namedListId: null),
        isFalse,
      );
    });

    test('returns common_name, full_name and genus', () async {
      final rows = await SpeciesRepository.instance.searchByCommonName(
        projectId: projectId,
        namedListId: listId,
        term: 'serrated',
      );
      expect(rows, hasLength(1));
      expect(rows.first['common_name'], 'Serrated Tussock');
      expect(rows.first['full_name'], 'Nassella trichotoma');
      expect(rows.first['genus'], 'Nassella');
    });
  });
}
