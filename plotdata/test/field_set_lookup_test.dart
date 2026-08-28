import 'package:flutter_test/flutter_test.dart';
import 'package:plotdata/models/custom_field_def.dart';
import 'package:plotdata/services/field_set_lookup_service.dart';

void main() {
  const sample = '''
{
  "name": "Braun-Blanquet",
  "fields": [
    {"label": "Cover-abundance", "type": "combo", "mandatory": true,
     "items": ["r","+","1","2","3","4","5"]},
    {"label": "Stratum", "type": "combo",
     "items": ["Tree","Shrub","Ground"]},
    {"label": "Height (m)", "type": "double"},
    {"label": "Notes", "type": "text", "mandatory": false}
  ]
}
''';

  group('parseFieldSetJson', () {
    test('parses a well-formed set with correct defs and order', () {
      final set = FieldSetLookupService.parseFieldSetJson(sample);
      expect(set.name, 'Braun-Blanquet');
      expect(set.fields.length, 4);

      final cover = set.fields[0];
      expect(cover.label, 'Cover-abundance');
      expect(cover.type, 'combo');
      expect(cover.mandatory, isTrue);
      expect(cover.items, ['r', '+', '1', '2', '3', '4', '5']);
      expect(cover.fieldName, 'cover-abundance'.replaceAll('-', ''));

      // mandatory defaults to false when omitted.
      expect(set.fields[1].mandatory, isFalse);
      expect(set.fields[1].fieldName, 'stratum');

      // non-combo fields have no items.
      expect(set.fields[2].type, 'double');
      expect(set.fields[2].items, isNull);
      expect(set.fields[2].fieldName, 'height_m');

      expect(set.fields[3].type, 'text');
      expect(set.fields[3].mandatory, isFalse);
    });

    test('malformed JSON throws FormatException', () {
      expect(() => FieldSetLookupService.parseFieldSetJson('{not json'),
          throwsFormatException);
    });

    test('missing name throws', () {
      expect(
          () => FieldSetLookupService.parseFieldSetJson(
              '{"fields":[{"label":"A","type":"text"}]}'),
          throwsFormatException);
    });

    test('empty fields array throws', () {
      expect(
          () => FieldSetLookupService.parseFieldSetJson(
              '{"name":"X","fields":[]}'),
          throwsFormatException);
    });

    test('invalid type throws', () {
      expect(
          () => FieldSetLookupService.parseFieldSetJson(
              '{"name":"X","fields":[{"label":"A","type":"colour"}]}'),
          throwsFormatException);
    });

    test('combo without items throws', () {
      expect(
          () => FieldSetLookupService.parseFieldSetJson(
              '{"name":"X","fields":[{"label":"A","type":"combo"}]}'),
          throwsFormatException);
    });

    test('duplicate derived field names throw', () {
      // "Cover" and "cover!" both slug to "cover".
      expect(
          () => FieldSetLookupService.parseFieldSetJson(
              '{"name":"X","fields":['
              '{"label":"Cover","type":"text"},'
              '{"label":"cover!","type":"text"}]}'),
          throwsFormatException);
    });
  });

  group('buildFieldSetJson round-trips', () {
    test('build then parse preserves labels, types, items, mandatory', () {
      final defs = [
        const CustomFieldDef(
          fieldName: 'cover',
          fieldLabel: 'Cover',
          fieldType: 'combo',
          comboItems: ['1', '2', '3'],
          isMandatory: true,
          displayOrder: 0,
        ),
        const CustomFieldDef(
          fieldName: 'notes',
          fieldLabel: 'Notes',
          fieldType: 'text',
          isMandatory: false,
          displayOrder: 1,
        ),
      ];
      final json = FieldSetLookupService.buildFieldSetJson('My Set', defs);
      final parsed = FieldSetLookupService.parseFieldSetJson(json);

      expect(parsed.name, 'My Set');
      expect(parsed.fields.length, 2);
      expect(parsed.fields[0].label, 'Cover');
      expect(parsed.fields[0].type, 'combo');
      expect(parsed.fields[0].items, ['1', '2', '3']);
      expect(parsed.fields[0].mandatory, isTrue);
      expect(parsed.fields[1].type, 'text');
      expect(parsed.fields[1].mandatory, isFalse);
    });

    test('preserves a field default value through build then parse', () {
      final defs = [
        const CustomFieldDef(
          fieldName: 'cover',
          fieldLabel: 'Cover',
          fieldType: 'double',
          isMandatory: true,
          displayOrder: 0,
          defaultValue: '0.01',
        ),
        const CustomFieldDef(
          fieldName: 'notes',
          fieldLabel: 'Notes',
          fieldType: 'text',
          isMandatory: false,
          displayOrder: 1,
        ),
      ];
      final json = FieldSetLookupService.buildFieldSetJson('My Set', defs);
      final parsed = FieldSetLookupService.parseFieldSetJson(json);

      expect(parsed.fields[0].defaultValue, '0.01');
      // A field with no default omits the key and parses back as null.
      expect(parsed.fields[1].defaultValue, isNull);
    });

    test('rejects a non-string default', () {
      const json = '{"name":"S","fields":[{"label":"Cover","type":"double",'
          '"default":3}]}';
      expect(() => FieldSetLookupService.parseFieldSetJson(json),
          throwsFormatException);
    });
  });

  group('v17 attributes', () {
    test('parses shortCode, allowRepeats and carryForward', () {
      const json = '''
{
  "name": "Tree density",
  "shortCode": "Density",
  "allowRepeats": true,
  "fields": [
    {"label": "Quadrat", "type": "integer", "carryForward": true},
    {"label": "DBH", "type": "double"}
  ]
}
''';
      final set = FieldSetLookupService.parseFieldSetJson(json);
      expect(set.shortCode, 'Density');
      expect(set.allowRepeats, isTrue);
      expect(set.fields[0].carryForward, isTrue);
      expect(set.fields[1].carryForward, isFalse);
    });

    test('a pre-v17 lookup file still parses, with the attributes defaulted',
        () {
      final set = FieldSetLookupService.parseFieldSetJson(sample);
      expect(set.shortCode, isNull);
      expect(set.allowRepeats, isFalse);
      expect(set.fields.every((f) => !f.carryForward), isTrue);
    });

    test('blank shortCode parses as null rather than an empty string', () {
      const json = '{"name":"S","shortCode":"  ","fields":'
          '[{"label":"Cover","type":"double"}]}';
      expect(FieldSetLookupService.parseFieldSetJson(json).shortCode, isNull);
    });

    test('round-trips through buildFieldSetJson', () {
      const defs = [
        CustomFieldDef(
          fieldName: 'quadrat',
          fieldLabel: 'Quadrat',
          fieldType: 'integer',
          isMandatory: false,
          displayOrder: 0,
          carryForward: true,
        ),
        CustomFieldDef(
          fieldName: 'dbh',
          fieldLabel: 'DBH',
          fieldType: 'double',
          isMandatory: false,
          displayOrder: 1,
        ),
      ];
      final json = FieldSetLookupService.buildFieldSetJson(
        'Tree density',
        defs,
        shortCode: 'Density',
        allowRepeats: true,
      );
      final parsed = FieldSetLookupService.parseFieldSetJson(json);
      expect(parsed.shortCode, 'Density');
      expect(parsed.allowRepeats, isTrue);
      expect(parsed.fields[0].carryForward, isTrue);
      expect(parsed.fields[1].carryForward, isFalse);
    });

    test('a set using none of them exports the pre-v17 shape', () {
      const defs = [
        CustomFieldDef(
          fieldName: 'cover',
          fieldLabel: 'Cover',
          fieldType: 'double',
          isMandatory: false,
          displayOrder: 0,
        ),
      ];
      final json = FieldSetLookupService.buildFieldSetJson('Plain', defs);
      expect(json, isNot(contains('shortCode')));
      expect(json, isNot(contains('allowRepeats')));
      expect(json, isNot(contains('carryForward')));
    });

    test('rejects non-boolean allowRepeats and carryForward', () {
      expect(
        () => FieldSetLookupService.parseFieldSetJson(
            '{"name":"S","allowRepeats":"yes","fields":'
            '[{"label":"Cover","type":"double"}]}'),
        throwsFormatException,
      );
      expect(
        () => FieldSetLookupService.parseFieldSetJson(
            '{"name":"S","fields":[{"label":"Cover","type":"double",'
            '"carryForward":1}]}'),
        throwsFormatException,
      );
    });
  });

  group('slugifyFieldName', () {
    test('lowercases, underscores spaces, strips punctuation', () {
      expect(FieldSetLookupService.slugifyFieldName('Cover-abundance'),
          'coverabundance');
      expect(FieldSetLookupService.slugifyFieldName('Height (m)'), 'height_m');
      expect(FieldSetLookupService.slugifyFieldName('  Foo  Bar '), 'foo_bar');
    });
  });
}
