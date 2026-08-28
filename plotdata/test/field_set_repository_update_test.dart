import 'package:flutter_test/flutter_test.dart';
import 'package:plotdata/repositories/field_set_repository.dart';

import 'helpers/test_db.dart';

void main() {
  initTestDb();

  late TestDb testDb;
  late int setId;
  late int defId;

  setUp(() async {
    testDb = TestDb();
    await testDb.create();
    setId = await FieldSetRepository.instance.createFieldSet('NSW BAM');
    await FieldSetRepository.instance.addFieldDef(
      fieldSetId: setId,
      fieldName: 'abundance',
      fieldLabel: 'Abundance',
      fieldType: 'combo',
      comboItems: const ['1', '2', '3'],
      isMandatory: false,
      displayOrder: 0,
    );
    defId = (await FieldSetRepository.instance.getDefsForFieldSet(setId))
        .single
        .id!;
  });

  tearDown(() async {
    await testDb.dispose();
  });

  test('updateFieldDef changes attributes but preserves field_name', () async {
    await FieldSetRepository.instance.updateFieldDef(
      defId: defId,
      fieldLabel: 'Cover-abundance',
      fieldType: 'text',
      comboItems: null,
      isMandatory: true,
    );

    final def =
        (await FieldSetRepository.instance.getDefsForFieldSet(setId)).single;
    // The storage key is immutable, so existing record values keyed by it
    // ('abundance') still resolve after the edit.
    expect(def.fieldName, 'abundance');
    expect(def.fieldLabel, 'Cover-abundance');
    expect(def.fieldType, 'text');
    expect(def.isMandatory, isTrue);
    expect(def.comboItems, isNull);
  });

  test('updateFieldDef can rewrite combo items', () async {
    await FieldSetRepository.instance.updateFieldDef(
      defId: defId,
      fieldLabel: 'Abundance',
      fieldType: 'combo',
      comboItems: const ['r', '+', '1', '2', '3', '4', '5'],
      isMandatory: false,
    );

    final def =
        (await FieldSetRepository.instance.getDefsForFieldSet(setId)).single;
    expect(def.fieldName, 'abundance');
    expect(def.comboItems, ['r', '+', '1', '2', '3', '4', '5']);
  });

  test('addFieldDef and updateFieldDef persist a default value', () async {
    await FieldSetRepository.instance.addFieldDef(
      fieldSetId: setId,
      fieldName: 'cover',
      fieldLabel: 'Cover',
      fieldType: 'double',
      isMandatory: true,
      displayOrder: 1,
      defaultValue: '0.01',
    );
    var cover = (await FieldSetRepository.instance.getDefsForFieldSet(setId))
        .firstWhere((d) => d.fieldName == 'cover');
    expect(cover.defaultValue, '0.01');

    await FieldSetRepository.instance.updateFieldDef(
      defId: cover.id!,
      fieldLabel: 'Cover',
      fieldType: 'double',
      comboItems: null,
      isMandatory: true,
      defaultValue: '0.5',
    );
    cover = (await FieldSetRepository.instance.getDefsForFieldSet(setId))
        .firstWhere((d) => d.fieldName == 'cover');
    expect(cover.defaultValue, '0.5');

    // Clearing the default writes NULL.
    await FieldSetRepository.instance.updateFieldDef(
      defId: cover.id!,
      fieldLabel: 'Cover',
      fieldType: 'double',
      comboItems: null,
      isMandatory: true,
      defaultValue: null,
    );
    cover = (await FieldSetRepository.instance.getDefsForFieldSet(setId))
        .firstWhere((d) => d.fieldName == 'cover');
    expect(cover.defaultValue, isNull);
  });

  group('v17 set attributes', () {
    test('default to unset on a newly created set', () async {
      final set = (await FieldSetRepository.instance.getFieldSets())
          .firstWhere((s) => s.id == setId);
      expect(set.shortCode, isNull);
      expect(set.allowRepeats, isFalse);
      // With no short code, the label falls back to the full name.
      expect(set.label, 'NSW BAM');
    });

    test('updateFieldSetAttributes persists both, and blanks the code to null',
        () async {
      await FieldSetRepository.instance.updateFieldSetAttributes(
        setId,
        shortCode: '  Density  ',
        allowRepeats: true,
      );
      var set = (await FieldSetRepository.instance.getFieldSets())
          .firstWhere((s) => s.id == setId);
      expect(set.shortCode, 'Density');
      expect(set.allowRepeats, isTrue);
      expect(set.label, 'Density');

      // A whitespace-only code clears back to null rather than storing ''.
      await FieldSetRepository.instance.updateFieldSetAttributes(
        setId,
        shortCode: '   ',
        allowRepeats: false,
      );
      set = (await FieldSetRepository.instance.getFieldSets())
          .firstWhere((s) => s.id == setId);
      expect(set.shortCode, isNull);
      expect(set.allowRepeats, isFalse);
      expect(set.label, 'NSW BAM');
    });

    test('carry_forward persists through add and update', () async {
      await FieldSetRepository.instance.addFieldDef(
        fieldSetId: setId,
        fieldName: 'quadrat',
        fieldLabel: 'Quadrat',
        fieldType: 'integer',
        isMandatory: false,
        displayOrder: 1,
        carryForward: true,
      );
      var quadrat = (await FieldSetRepository.instance.getDefsForFieldSet(setId))
          .firstWhere((d) => d.fieldName == 'quadrat');
      expect(quadrat.carryForward, isTrue);

      await FieldSetRepository.instance.updateFieldDef(
        defId: quadrat.id!,
        fieldLabel: 'Quadrat',
        fieldType: 'integer',
        comboItems: null,
        isMandatory: false,
        carryForward: false,
      );
      quadrat = (await FieldSetRepository.instance.getDefsForFieldSet(setId))
          .firstWhere((d) => d.fieldName == 'quadrat');
      expect(quadrat.carryForward, isFalse);
    });
  });
}
