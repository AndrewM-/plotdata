import 'package:flutter_test/flutter_test.dart';
import 'package:plotdata/models/custom_field_def.dart';
import 'package:plotdata/models/plant_record.dart';
import 'package:plotdata/models/plot.dart';
import 'package:plotdata/models/project.dart';
import 'package:plotdata/repositories/plant_record_repository.dart';
import 'package:plotdata/repositories/plot_repository.dart';
import 'package:plotdata/repositories/project_repository.dart';

import 'helpers/test_db.dart';

void main() {
  initTestDb();

  late TestDb testDb;
  late int plotId;

  const defs = [
    CustomFieldDef(
      fieldName: 'cover',
      fieldLabel: 'Cover',
      fieldType: 'text',
      isMandatory: false,
      displayOrder: 0,
    ),
  ];

  setUp(() async {
    testDb = TestDb();
    await testDb.create();
    final projectId = await ProjectRepository.instance.insertProject(
      const Project(projectName: 'P1', plotSourceSystem: 'SMASH'),
    );
    plotId = await PlotRepository.instance
        .insertPlot(Plot(projectId: projectId, siteNumber: 'S1'));
  });

  tearDown(() async {
    await testDb.dispose();
  });

  Future<int> insertRecord({String cover = '5'}) {
    return PlantRecordRepository.instance.insertPlantRecord(PlantRecord(
      plotId: plotId,
      genus: 'Acacia',
      speciesEpithet: 'dealbata',
      fullName: 'Acacia dealbata',
      customValuesJson: '{"cover":"$cover"}',
    ));
  }

  test('same plot + full_name + identical custom values is a duplicate',
      () async {
    await insertRecord(cover: '5');
    final dup = await PlantRecordRepository.instance.findDuplicateRecord(
      plotId,
      'Acacia dealbata',
      {'cover': '5'},
      defs,
    );
    expect(dup, isTrue);
  });

  test('soft-deleted record does NOT block an identical re-insert', () async {
    final id = await insertRecord(cover: '5');
    await PlantRecordRepository.instance.deletePlantRecord(id);

    final dup = await PlantRecordRepository.instance.findDuplicateRecord(
      plotId,
      'Acacia dealbata',
      {'cover': '5'},
      defs,
    );
    expect(dup, isFalse,
        reason: 'only live rows may block duplicates');

    final newId = await insertRecord(cover: '5');
    expect(newId, greaterThan(0));
  });

  test('differing custom field values are not duplicates', () async {
    await insertRecord(cover: '5');
    final dup = await PlantRecordRepository.instance.findDuplicateRecord(
      plotId,
      'Acacia dealbata',
      {'cover': '10'},
      defs,
    );
    expect(dup, isFalse);
  });

  test('with no field defs any repeated full_name is a duplicate', () async {
    await insertRecord();
    final dup = await PlantRecordRepository.instance.findDuplicateRecord(
      plotId,
      'Acacia dealbata',
      {},
      const [],
    );
    expect(dup, isTrue);
  });

  // Session 27 / Task 4: the name-confidence field was removed from the
  // species-entry widgets, which now omit nameConfidence on insert. New
  // records must therefore default to "Field ID" (editable later in Record
  // Detail).
  test('records inserted without name confidence default to "Field ID"',
      () async {
    final id = await insertRecord();
    final record = await PlantRecordRepository.instance.getPlantRecordById(id);
    expect(record?.nameConfidence, 'Field ID');
  });
}
