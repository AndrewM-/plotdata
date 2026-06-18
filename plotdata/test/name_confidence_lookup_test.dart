import 'package:flutter_test/flutter_test.dart';
import 'package:plotdata/constants.dart';
import 'package:plotdata/services/name_confidence_lookup_service.dart';

void main() {
  group('parseJson', () {
    test('parses a well-formed list preserving order', () {
      const json =
          '{"name_confidence_options":["Field ID","Genus","Family","Uncertain"]}';
      final options = NameConfidenceLookupService.parseJson(json);
      expect(options, ['Field ID', 'Genus', 'Family', 'Uncertain']);
    });

    test('trims blanks and de-dupes', () {
      const json =
          '{"name_confidence_options":[" Genus "," ","Genus","Family"]}';
      final options = NameConfidenceLookupService.parseJson(json);
      expect(options, ['Genus', 'Family']);
    });

    test('an empty array is valid', () {
      final options =
          NameConfidenceLookupService.parseJson('{"name_confidence_options":[]}');
      expect(options, isEmpty);
    });

    test('round-trips through buildJson', () {
      const original = ['Field ID', 'Genus', 'Uncertain'];
      final json = NameConfidenceLookupService.buildJson(original);
      expect(NameConfidenceLookupService.parseJson(json), original);
    });

    test('throws FormatException on invalid JSON', () {
      expect(() => NameConfidenceLookupService.parseJson('not json'),
          throwsFormatException);
    });

    test('throws FormatException when top level is not an object', () {
      expect(() => NameConfidenceLookupService.parseJson('[1,2,3]'),
          throwsFormatException);
    });

    test('throws FormatException when the options key is missing', () {
      expect(() => NameConfidenceLookupService.parseJson('{"other":[]}'),
          throwsFormatException);
    });

    test('throws FormatException when an option is not a string', () {
      expect(
          () => NameConfidenceLookupService
              .parseJson('{"name_confidence_options":["Genus",7]}'),
          throwsFormatException);
    });
  });

  group('buildOfferedOptions', () {
    test('always includes Working name even when managed omits it', () {
      final offered = NameConfidenceLookupService.buildOfferedOptions(
        managed: const ['Field ID', 'Genus'],
        dbValues: const [],
      );
      expect(offered, contains(kWorkingNameConfidence));
      // managed first, then Working name appended.
      expect(offered, ['Field ID', 'Genus', kWorkingNameConfidence]);
    });

    test('de-dupes managed, Working name and DB values, first-seen order', () {
      final offered = NameConfidenceLookupService.buildOfferedOptions(
        managed: const ['Field ID', 'Genus', kWorkingNameConfidence],
        dbValues: const ['Genus', 'Uncertain', 'Field ID'],
      );
      expect(offered,
          ['Field ID', 'Genus', kWorkingNameConfidence, 'Uncertain']);
    });

    test('keeps Working name when managed is empty', () {
      final offered = NameConfidenceLookupService.buildOfferedOptions(
        managed: const [],
        dbValues: const ['Uncertain'],
      );
      expect(offered, [kWorkingNameConfidence, 'Uncertain']);
    });
  });
}
