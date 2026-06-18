import 'package:flutter_test/flutter_test.dart';
import 'package:plotdata/models/plant_record.dart';
import 'package:plotdata/models/plot.dart';
import 'package:plotdata/models/project.dart';
import 'package:plotdata/repositories/database_helper.dart';
import 'package:plotdata/repositories/plant_record_repository.dart';
import 'package:plotdata/repositories/plot_repository.dart';
import 'package:plotdata/repositories/project_repository.dart';
import 'package:plotdata/repositories/species_repository.dart';

import 'helpers/test_db.dart';

Set<Object?> _allNames(SpeciesSearchResult r) =>
    [...r.projectMatches, ...r.listMatches].map((m) => m['full_name']).toSet();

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

  List<Map<String, dynamic>> species(List<String> fullNames) => fullNames
      .map((n) {
        final parts = n.split(' ');
        return <String, dynamic>{
          'genus': parts.first,
          'species_epithet': parts.length > 1 ? parts.sublist(1).join(' ') : null,
          'full_name': n,
        };
      })
      .toList();

  group('importNamedList', () {
    test('creates list and species rows; re-import replaces species', () async {
      final id = await SpeciesRepository.instance.importNamedList(
        name: 'Grassland',
        species: species(['Acacia dealbata', 'Themeda triandra']),
      );

      final lists = await SpeciesRepository.instance.getAllNamedLists();
      expect(lists, hasLength(1));
      expect(lists.single['name'], 'Grassland');
      expect(lists.single['species_count'], 2);

      // Re-import with a different set replaces, not appends.
      final id2 = await SpeciesRepository.instance.importNamedList(
        name: 'Grassland',
        species: species(['Eucalyptus viminalis']),
      );
      expect(id2, id, reason: 're-import re-uses the live list');

      final lists2 = await SpeciesRepository.instance.getAllNamedLists();
      expect(lists2, hasLength(1));
      expect(lists2.single['species_count'], 1);
    });

    test(
        'import after soft-deleting a list of the same name creates a fresh '
        'live list and does not write into the deleted one', () async {
      final oldId = await SpeciesRepository.instance.importNamedList(
        name: 'Grassland',
        species: species(['Acacia dealbata']),
      );
      await SpeciesRepository.instance.deleteNamedList(oldId);

      final newId = await SpeciesRepository.instance.importNamedList(
        name: 'Grassland',
        species: species(['Themeda triandra', 'Eucalyptus viminalis']),
      );
      expect(newId, isNot(oldId));

      final lists = await SpeciesRepository.instance.getAllNamedLists();
      expect(lists, hasLength(1));
      expect(lists.single['id'], newId);
      expect(lists.single['species_count'], 2);

      // The soft-deleted list still holds only its original species —
      // nothing from the re-import was written into it.
      final db = await DatabaseHelper.instance.database;
      final oldListSpecies = await db.query('sc_species_list',
          where: 'list_id = ?', whereArgs: [oldId]);
      expect(oldListSpecies.map((r) => r['full_name']).toList(),
          ['Acacia dealbata']);
    });
  });

  group('getNamedListName', () {
    test('returns the live list name and null for soft-deleted or unknown ids',
        () async {
      final id = await SpeciesRepository.instance
          .importNamedList(name: 'Gove Species', species: species(['Acacia dealbata']));
      expect(await SpeciesRepository.instance.getNamedListName(id),
          'Gove Species');
      expect(await SpeciesRepository.instance.getNamedListName(9999), isNull);

      await SpeciesRepository.instance.deleteNamedList(id);
      expect(await SpeciesRepository.instance.getNamedListName(id), isNull);
    });
  });

  group('renameNamedList', () {
    test('refuses when a live list already has the target name', () async {
      await SpeciesRepository.instance
          .importNamedList(name: 'A', species: species(['Acacia dealbata']));
      final idB = await SpeciesRepository.instance
          .importNamedList(name: 'B', species: species(['Themeda triandra']));

      expect(
        () => SpeciesRepository.instance.renameNamedList(idB, 'A'),
        throwsA(isA<DatabaseWriteException>()),
      );
    });

    test('allows reusing a soft-deleted list name', () async {
      final idA = await SpeciesRepository.instance
          .importNamedList(name: 'A', species: species(['Acacia dealbata']));
      await SpeciesRepository.instance.deleteNamedList(idA);
      final idB = await SpeciesRepository.instance
          .importNamedList(name: 'B', species: species(['Themeda triandra']));

      await SpeciesRepository.instance.renameNamedList(idB, 'A');
      final lists = await SpeciesRepository.instance.getAllNamedLists();
      expect(lists.single['name'], 'A');
    });
  });

  group('species scoping', () {
    late int projectA;
    late int projectB;
    late int listX;
    late int listY;

    setUp(() async {
      projectA = await ProjectRepository.instance.insertProject(
          const Project(projectName: 'A', plotSourceSystem: 'SMASH'));
      projectB = await ProjectRepository.instance.insertProject(
          const Project(projectName: 'B', plotSourceSystem: 'SMASH'));
      listX = await SpeciesRepository.instance.importNamedList(
        name: 'X',
        species: species(['Acacia dealbata', 'Acacia mearnsii']),
      );
      listY = await SpeciesRepository.instance.importNamedList(
        name: 'Y',
        species: species(['Themeda triandra']),
      );
      // Project-overflow rows (typed in by hand, not on any list).
      await SpeciesRepository.instance.upsertSpeciesIfMissing(
        fullName: 'Banksia marginata',
        genus: 'Banksia',
        speciesEpithet: 'marginata',
        projectId: projectA,
      );
      await SpeciesRepository.instance.upsertSpeciesIfMissing(
        fullName: 'Poa labillardierei',
        genus: 'Poa',
        speciesEpithet: 'labillardierei',
        projectId: projectB,
      );
    });

    test('named-list rows and own project overflow are visible', () async {
      final r = await SpeciesRepository.instance.searchSpecies(
        query: '',
        currentProjectId: projectA,
        namedListId: listX,
      );
      final names = _allNames(r);
      expect(names, {'Acacia dealbata', 'Acacia mearnsii', 'Banksia marginata'});
    });

    test('other projects\' overflow and other lists are excluded', () async {
      final r = await SpeciesRepository.instance.searchSpecies(
        query: '',
        currentProjectId: projectA,
        namedListId: listX,
      );
      final names = _allNames(r);
      expect(names.contains('Themeda triandra'), isFalse,
          reason: 'list Y is not assigned');
      expect(names.contains('Poa labillardierei'), isFalse,
          reason: 'project B overflow must not leak');
    });

    test('namedListId = null shows only project overflow', () async {
      final r = await SpeciesRepository.instance.searchSpecies(
        query: '',
        currentProjectId: projectA,
        namedListId: null,
      );
      expect(_allNames(r), {'Banksia marginata'});
    });

    test('getDistinctGenera follows the same scoping', () async {
      final genera = await SpeciesRepository.instance
          .getDistinctGenera(projectA, namedListId: listX);
      expect(genera.toSet(), {'Acacia', 'Banksia'});

      final generaNoList = await SpeciesRepository.instance
          .getDistinctGenera(projectA, namedListId: null);
      expect(generaNoList.toSet(), {'Banksia'});

      // listY assigned to project B sees its own overflow + list Y genera.
      final generaB = await SpeciesRepository.instance
          .getDistinctGenera(projectB, namedListId: listY);
      expect(generaB.toSet(), {'Themeda', 'Poa'});
    });
  });

  group('listed threatened flagging', () {
    late int projectId;
    late int listId;

    setUp(() async {
      projectId = await ProjectRepository.instance.insertProject(
          const Project(projectName: 'P', plotSourceSystem: 'SMASH'));
      // A list where one species is nationally listed, one state listed, and
      // one not listed at all (blank status cells imported as null).
      listId = await SpeciesRepository.instance.importNamedList(
        name: 'Threatened',
        species: [
          {
            'genus': 'Pomaderris',
            'species_epithet': 'pallida',
            'full_name': 'Pomaderris pallida',
            'national_status': 'Vulnerable',
          },
          {
            'genus': 'Rutidosis',
            'species_epithet': 'leptorrhynchoides',
            'full_name': 'Rutidosis leptorrhynchoides',
            'state_status': 'Endangered',
          },
          {
            'genus': 'Themeda',
            'species_epithet': 'triandra',
            'full_name': 'Themeda triandra',
          },
        ],
      );
    });

    test('searchSpecies returns status columns; isListedThreatened reads them',
        () async {
      final r = await SpeciesRepository.instance.searchSpecies(
          query: '', currentProjectId: projectId, namedListId: listId);
      final byName = {
        for (final m in [...r.projectMatches, ...r.listMatches])
          m['full_name'] as String: m
      };
      expect(isListedThreatened(byName['Pomaderris pallida']!), isTrue);
      expect(isListedThreatened(byName['Rutidosis leptorrhynchoides']!), isTrue);
      expect(isListedThreatened(byName['Themeda triandra']!), isFalse);
    });

    test('getRecordsForPlot flags a recorded threatened species', () async {
      final plotId = await PlotRepository.instance
          .insertPlot(Plot(projectId: projectId, siteNumber: 's1'));
      await PlantRecordRepository.instance.insertPlantRecord(PlantRecord(
        plotId: plotId,
        genus: 'Themeda',
        speciesEpithet: 'triandra',
        fullName: 'Themeda triandra',
      ));
      await PlantRecordRepository.instance.insertPlantRecord(PlantRecord(
        plotId: plotId,
        genus: 'Pomaderris',
        speciesEpithet: 'pallida',
        fullName: 'Pomaderris pallida',
      ));
      final records =
          await PlantRecordRepository.instance.getRecordsForPlot(plotId);
      final flags = {for (final r in records) r.fullName: r.isThreatened};
      expect(flags['Pomaderris pallida'], isTrue);
      expect(flags['Themeda triandra'], isFalse);
    });
  });

  group('searchSpecies sections and match modes', () {
    late int projectId;
    late int listId;

    setUp(() async {
      projectId = await ProjectRepository.instance.insertProject(
          const Project(projectName: 'P', plotSourceSystem: 'SMASH'));
      listId = await SpeciesRepository.instance.importNamedList(
        name: 'L',
        species: species([
          'Eucalyptus saligna',
          'Eucalyptus tereticornis',
          'Eucalyptus albens',
          'Eucalyptus blakelyi',
          'Acacia dealbata',
          'Leucopogon ericoides',
          'Abutilon leucophyllum',
        ]),
      );
      await ProjectRepository.instance.updateProject(Project(
          id: projectId,
          projectName: 'P',
          plotSourceSystem: 'SMASH',
          createdAt: '',
          speciesListId: listId));
    });

    Future<void> recordSpecies(String fullName) async {
      final plotId = await PlotRepository.instance.insertPlot(
          Plot(projectId: projectId, siteNumber: 'site-$fullName'));
      final parts = fullName.split(' ');
      await PlantRecordRepository.instance.insertPlantRecord(PlantRecord(
        plotId: plotId,
        genus: parts.first,
        speciesEpithet: parts.length > 1 ? parts.sublist(1).join(' ') : null,
        fullName: fullName,
      ));
    }

    test('recorded species go to projectMatches, the rest to listMatches',
        () async {
      await recordSpecies('Eucalyptus saligna');
      final r = await SpeciesRepository.instance.searchSpecies(
          query: 'euc', currentProjectId: projectId, namedListId: listId);
      expect(r.projectMatches.map((m) => m['full_name']),
          ['Eucalyptus saligna']);
      expect(r.listMatches.map((m) => m['full_name']),
          isNot(contains('Eucalyptus saligna')));
      expect(
          r.listMatches.map((m) => m['full_name']),
          containsAll([
            'Eucalyptus albens',
            'Eucalyptus blakelyi',
            'Eucalyptus tereticornis',
          ]));
    });

    test('section cap reports the full total for "+N more"', () async {
      // startsWith anchors "euc" to the genus, so exactly the four Eucalyptus
      // match (contains mode would also catch "Leucopogon"/"leucophyllum").
      final r = await SpeciesRepository.instance.searchSpecies(
        query: 'euc',
        currentProjectId: projectId,
        namedListId: listId,
        mode: SpeciesMatchMode.startsWith,
        listCap: 2,
      );
      expect(r.listMatches, hasLength(2));
      expect(r.listTotal, 4, reason: 'four Eucalyptus in the list');
    });

    test('startsWith excludes mid-name matches that contains includes',
        () async {
      final containsR = await SpeciesRepository.instance.searchSpecies(
        query: 'leu',
        currentProjectId: projectId,
        namedListId: listId,
        mode: SpeciesMatchMode.contains,
      );
      final startsR = await SpeciesRepository.instance.searchSpecies(
        query: 'leu',
        currentProjectId: projectId,
        namedListId: listId,
        mode: SpeciesMatchMode.startsWith,
      );
      // 'Abutilon leucophyllum' contains "leu" mid-name but does not start
      // with it; 'Leucopogon ericoides' starts with it.
      expect(_allNames(containsR),
          containsAll({'Leucopogon ericoides', 'Abutilon leucophyllum'}));
      expect(_allNames(startsR), contains('Leucopogon ericoides'));
      expect(_allNames(startsR), isNot(contains('Abutilon leucophyllum')));
    });

    test('startsWith multi-term still finds "euc sal" → Eucalyptus saligna',
        () async {
      final r = await SpeciesRepository.instance.searchSpecies(
        query: 'euc sal',
        currentProjectId: projectId,
        namedListId: listId,
        mode: SpeciesMatchMode.startsWith,
      );
      expect(_allNames(r), contains('Eucalyptus saligna'));
    });
  });
}
