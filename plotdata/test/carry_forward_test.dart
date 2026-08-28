import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plotdata/models/custom_field_def.dart';
import 'package:plotdata/models/plant_record.dart';
import 'package:plotdata/models/plot.dart';
import 'package:plotdata/models/project.dart';
import 'package:plotdata/providers/database_provider.dart';
import 'package:plotdata/repositories/field_set_repository.dart';
import 'package:plotdata/repositories/plant_record_repository.dart';
import 'package:plotdata/repositories/plot_repository.dart';
import 'package:plotdata/repositories/project_repository.dart';
import 'package:plotdata/widgets/custom_field_form.dart';

import 'helpers/test_db.dart';

/// Quadrat carries forward; cover does not.
const _defs = [
  CustomFieldDef(
    fieldName: 'quadrat',
    fieldLabel: 'Quadrat',
    fieldType: 'integer',
    isMandatory: false,
    displayOrder: 0,
    defaultValue: '1',
    carryForward: true,
  ),
  CustomFieldDef(
    fieldName: 'cover',
    fieldLabel: 'Cover',
    fieldType: 'double',
    isMandatory: false,
    displayOrder: 1,
  ),
];

Future<CustomFieldFormState> pumpForm(
  WidgetTester tester, {
  Map<String, String>? initialValues,
  Map<String, String> carryForwardValues = const {},
  bool fieldsActive = true,
}) async {
  final key = GlobalKey<CustomFieldFormState>();
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: CustomFieldForm(
        key: key,
        defs: _defs,
        initialValues: initialValues,
        carryForwardValues: carryForwardValues,
        fieldsActive: fieldsActive,
        onChanged: (_) {},
      ),
    ),
  ));
  await tester.pump();
  return key.currentState!;
}

void main() {
  initTestDb();

  group('seed precedence', () {
    testWidgets('carry-forward beats the configured default', (tester) async {
      final state =
          await pumpForm(tester, carryForwardValues: {'quadrat': '3'});
      expect(state.values['quadrat'], '3');
    });

    testWidgets('falls back to the default for a site\'s first record',
        (tester) async {
      final state = await pumpForm(tester);
      // No previous record, so the default seeds quadrat 1.
      expect(state.values['quadrat'], '1');
    });

    testWidgets('an existing record\'s own values win over everything',
        (tester) async {
      final state = await pumpForm(
        tester,
        initialValues: {'quadrat': '7', 'cover': '25'},
        carryForwardValues: {'quadrat': '3'},
      );
      expect(state.values['quadrat'], '7');
      expect(state.values['cover'], '25');
    });

    testWidgets('a non-carry-forward field is never seeded from history',
        (tester) async {
      final state = await pumpForm(
        tester,
        carryForwardValues: {'quadrat': '3', 'cover': '25'},
      );
      expect(state.values['cover'], '');
    });

    testWidgets('a suspended form seeds nothing at all', (tester) async {
      final state = await pumpForm(
        tester,
        carryForwardValues: {'quadrat': '3'},
        fieldsActive: false,
      );
      expect(state.values['quadrat'], '');
    });
  });

  group('late-arriving carry-forward values', () {
    testWidgets('fill an untouched field but never overwrite typed input',
        (tester) async {
      final key = GlobalKey<CustomFieldFormState>();
      Widget build(Map<String, String> carried) => MaterialApp(
            home: Scaffold(
              body: CustomFieldForm(
                key: key,
                defs: _defs,
                carryForwardValues: carried,
                onChanged: (_) {},
              ),
            ),
          );

      // The provider has not resolved yet: the default seeds the field.
      await tester.pumpWidget(build(const {}));
      await tester.pump();
      expect(key.currentState!.values['quadrat'], '1');

      // It resolves — the untouched field takes the carried value.
      await tester.pumpWidget(build(const {'quadrat': '3'}));
      await tester.pump();
      expect(key.currentState!.values['quadrat'], '3');

      // The surveyor overrides it, then a further refresh must not stomp it.
      await tester.enterText(find.byType(TextField).first, '9');
      await tester.pump();
      await tester.pumpWidget(build(const {'quadrat': '4'}));
      await tester.pump();
      expect(key.currentState!.values['quadrat'], '9');
    });
  });

  group('lastRecordValuesProvider', () {
    late TestDb testDb;
    late ProviderContainer container;
    late int plotId;

    setUp(() async {
      testDb = TestDb();
      await testDb.create();
      container = ProviderContainer();
      final projectId = await ProjectRepository.instance.insertProject(
          const Project(projectName: 'P', plotSourceSystem: 'SMASH'));
      plotId = await PlotRepository.instance
          .insertPlot(Plot(projectId: projectId, siteNumber: 'T1'));
    });

    tearDown(() async {
      container.dispose();
      await testDb.dispose();
    });

    test('is empty for a site with no records', () async {
      expect(await container.read(lastRecordValuesProvider(plotId).future),
          isEmpty);
    });

    test('returns the most recently created record\'s values', () async {
      for (final q in ['1', '2', '3']) {
        await PlantRecordRepository.instance.insertPlantRecord(PlantRecord(
          plotId: plotId,
          genus: 'Eucalyptus',
          speciesEpithet: 'crebra',
          fullName: 'Eucalyptus crebra',
          customValuesJson: '{"quadrat":"$q"}',
        ));
      }
      final values =
          await container.read(lastRecordValuesProvider(plotId).future);
      expect(values['quadrat'], '3');
    });

    test('a malformed value blob is treated as no history', () async {
      await PlantRecordRepository.instance.insertPlantRecord(PlantRecord(
        plotId: plotId,
        genus: 'Eucalyptus',
        speciesEpithet: 'crebra',
        fullName: 'Eucalyptus crebra',
        customValuesJson: 'not json',
      ));
      expect(await container.read(lastRecordValuesProvider(plotId).future),
          isEmpty);
    });
  });

  group('allowRepeats', () {
    late TestDb testDb;
    late int plotId;

    setUp(() async {
      testDb = TestDb();
      await testDb.create();
      final setId =
          await FieldSetRepository.instance.createFieldSet('Tree density');
      final projectId = await ProjectRepository.instance.insertProject(
          const Project(projectName: 'P', plotSourceSystem: 'SMASH'));
      plotId = await PlotRepository.instance.insertPlot(
          Plot(projectId: projectId, siteNumber: 'T1', fieldSetId: setId));
      await PlantRecordRepository.instance.insertPlantRecord(PlantRecord(
        plotId: plotId,
        genus: 'Eucalyptus',
        speciesEpithet: 'crebra',
        fullName: 'Eucalyptus crebra',
        customValuesJson: '{"quadrat":"1"}',
      ));
    });

    tearDown(() async {
      await testDb.dispose();
    });

    test('an identical row is a duplicate when repeats are off', () async {
      final isDup = await PlantRecordRepository.instance.findDuplicateRecord(
        plotId,
        'Eucalyptus crebra',
        {'quadrat': '1'},
        _defs,
      );
      expect(isDup, isTrue);
    });

    test('the same species in another quadrat is not a duplicate', () async {
      final isDup = await PlantRecordRepository.instance.findDuplicateRecord(
        plotId,
        'Eucalyptus crebra',
        {'quadrat': '2'},
        _defs,
      );
      expect(isDup, isFalse);
    });

    test('repeats allowed lets a second identical tree through', () async {
      final isDup = await PlantRecordRepository.instance.findDuplicateRecord(
        plotId,
        'Eucalyptus crebra',
        {'quadrat': '1'},
        _defs,
        allowRepeats: true,
      );
      expect(isDup, isFalse);
    });
  });
}
