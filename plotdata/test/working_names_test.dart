import 'package:flutter_test/flutter_test.dart';
import 'package:plotdata/constants.dart';
import 'package:plotdata/models/plant_record.dart';
import 'package:plotdata/models/plot.dart';
import 'package:plotdata/models/project.dart';
import 'package:plotdata/repositories/photo_repository.dart';
import 'package:plotdata/repositories/plant_record_repository.dart';
import 'package:plotdata/repositories/plot_repository.dart';
import 'package:plotdata/repositories/project_repository.dart';
import 'package:plotdata/repositories/species_repository.dart';

import 'helpers/test_db.dart';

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
          'species_epithet':
              parts.length > 1 ? parts.sublist(1).join(' ') : null,
          'full_name': n,
        };
      })
      .toList();

  Future<int> recordIn(
    int projectId,
    String fullName, {
    String confidence = 'Field ID',
  }) async {
    final plotId = await PlotRepository.instance.insertPlot(Plot(
        projectId: projectId, siteNumber: 'site-$projectId-$fullName-$confidence'));
    final parts = fullName.split(' ');
    return PlantRecordRepository.instance.insertPlantRecord(PlantRecord(
      plotId: plotId,
      genus: parts.first,
      speciesEpithet: parts.length > 1 ? parts.sublist(1).join(' ') : null,
      fullName: fullName,
      nameConfidence: confidence,
    ));
  }

  Map<String, dynamic>? rowFor(SpeciesSearchResult r, String fullName) {
    for (final m in [...r.projectMatches, ...r.listMatches]) {
      if (m['full_name'] == fullName) return m;
    }
    return null;
  }

  group('searchSpecies is_working_name', () {
    late int projectA;
    late int projectB;
    late int listId;

    setUp(() async {
      projectA = await ProjectRepository.instance.insertProject(
          const Project(projectName: 'A', plotSourceSystem: 'SMASH'));
      projectB = await ProjectRepository.instance.insertProject(
          const Project(projectName: 'B', plotSourceSystem: 'SMASH'));
      listId = await SpeciesRepository.instance.importNamedList(
        name: 'L',
        species: species(['Eucalyptus pauciflora', 'Acacia dealbata']),
      );
      await ProjectRepository.instance.updateProject(Project(
          id: projectA,
          projectName: 'A',
          plotSourceSystem: 'SMASH',
          createdAt: '',
          speciesListId: listId));
    });

    Future<SpeciesSearchResult> search() =>
        SpeciesRepository.instance.searchSpecies(
            query: '', currentProjectId: projectA, namedListId: listId);

    test('flag is 1 for a name with a Working name record, 0 otherwise',
        () async {
      await recordIn(projectA, 'Eucalyptus pauciflora',
          confidence: kWorkingNameConfidence);

      final r = await search();
      expect(rowFor(r, 'Eucalyptus pauciflora')!['is_working_name'], 1);
      expect(rowFor(r, 'Acacia dealbata')!['is_working_name'], 0);
    });

    test('a non-working record does not set the flag', () async {
      await recordIn(projectA, 'Eucalyptus pauciflora', confidence: 'Field ID');
      final r = await search();
      expect(rowFor(r, 'Eucalyptus pauciflora')!['is_working_name'], 0);
    });

    test('a soft-deleted Working name record does not trip the flag', () async {
      final id = await recordIn(projectA, 'Eucalyptus pauciflora',
          confidence: kWorkingNameConfidence);
      await PlantRecordRepository.instance.deletePlantRecord(id);

      final r = await search();
      expect(rowFor(r, 'Eucalyptus pauciflora')!['is_working_name'], 0);
    });

    test('a Working name record in another project does not trip the flag',
        () async {
      await recordIn(projectB, 'Eucalyptus pauciflora',
          confidence: kWorkingNameConfidence);

      final r = await search();
      expect(rowFor(r, 'Eucalyptus pauciflora')!['is_working_name'], 0);
    });
  });

  group('photo summon queries', () {
    late int projectA;
    late int projectB;

    setUp(() async {
      projectA = await ProjectRepository.instance.insertProject(
          const Project(projectName: 'A', plotSourceSystem: 'SMASH'));
      projectB = await ProjectRepository.instance.insertProject(
          const Project(projectName: 'B', plotSourceSystem: 'SMASH'));
    });

    test(
        'getPhotosForFullNameInProject returns all photos of one name across '
        'records, excluding other names / projects / deleted', () async {
      // Two records of the same name in project A, one flagged working.
      final rec1 = await recordIn(projectA, 'Eucalyptus pauciflora',
          confidence: kWorkingNameConfidence);
      final rec2 =
          await recordIn(projectA, 'Eucalyptus pauciflora', confidence: 'Field ID');
      await PhotoRepository.instance.insertRecordPhoto(rec1, '/p/a1.jpg', null, null);
      await PhotoRepository.instance.insertRecordPhoto(rec2, '/p/a2.jpg', null, null);

      // A different name in project A — excluded.
      final recOther = await recordIn(projectA, 'Acacia dealbata');
      await PhotoRepository.instance
          .insertRecordPhoto(recOther, '/p/other.jpg', null, null);

      // Same name in project B — excluded.
      final recB = await recordIn(projectB, 'Eucalyptus pauciflora');
      await PhotoRepository.instance.insertRecordPhoto(recB, '/p/b.jpg', null, null);

      // A deleted photo on a matching record — excluded.
      final delPhoto = await PhotoRepository.instance
          .insertRecordPhoto(rec1, '/p/deleted.jpg', null, null);
      await PhotoRepository.instance.deleteRecordPhoto(delPhoto);

      final photos = await PhotoRepository.instance
          .getPhotosForFullNameInProject(projectA, 'Eucalyptus pauciflora');
      expect(photos.map((p) => p.filePath).toSet(), {'/p/a1.jpg', '/p/a2.jpg'});
    });

    test('photos on a soft-deleted record are excluded', () async {
      final rec = await recordIn(projectA, 'Eucalyptus pauciflora',
          confidence: kWorkingNameConfidence);
      await PhotoRepository.instance.insertRecordPhoto(rec, '/p/x.jpg', null, null);
      await PlantRecordRepository.instance.deletePlantRecord(rec);

      final photos = await PhotoRepository.instance
          .getPhotosForFullNameInProject(projectA, 'Eucalyptus pauciflora');
      expect(photos, isEmpty);
    });

    test('getWorkingNamesForProject lists only working names with totals',
        () async {
      // Working name with photos on two records.
      final rec1 = await recordIn(projectA, 'Eucalyptus pauciflora',
          confidence: kWorkingNameConfidence);
      final rec2 =
          await recordIn(projectA, 'Eucalyptus pauciflora', confidence: 'Field ID');
      await PhotoRepository.instance.insertRecordPhoto(rec1, '/p/a1.jpg', null, null);
      await PhotoRepository.instance.insertRecordPhoto(rec2, '/p/a2.jpg', null, null);

      // Working name with no photos yet.
      await recordIn(projectA, 'Banksia marginata',
          confidence: kWorkingNameConfidence);

      // Non-working name — excluded.
      final recOther = await recordIn(projectA, 'Acacia dealbata');
      await PhotoRepository.instance
          .insertRecordPhoto(recOther, '/p/other.jpg', null, null);

      // Working name in another project — excluded.
      await recordIn(projectB, 'Themeda triandra',
          confidence: kWorkingNameConfidence);

      final names =
          await PhotoRepository.instance.getWorkingNamesForProject(projectA);
      final byName = {for (final r in names) r['full_name'] as String: r};

      expect(byName.keys, {'Eucalyptus pauciflora', 'Banksia marginata'});
      expect(byName['Eucalyptus pauciflora']!['photo_count'], 2);
      expect(byName['Eucalyptus pauciflora']!['thumb_path'], isNotNull);
      expect(byName['Banksia marginata']!['photo_count'], 0);
      expect(byName['Banksia marginata']!['thumb_path'], isNull);
    });
  });
}
