import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plotdata/models/custom_field_def.dart';
import 'package:plotdata/widgets/custom_field_form.dart';

void main() {
  CustomFieldDef comboDef({required bool mandatory}) => CustomFieldDef(
        fieldName: 'cover',
        fieldLabel: 'Cover',
        fieldType: 'combo',
        comboItems: const ['1', '2', '3'],
        isMandatory: mandatory,
        displayOrder: 0,
      );

  group('comboSuggestions', () {
    test('injects a typed value not in the list as the first option', () {
      // '5+' matches none of the items, so the list filters to just the
      // injected typed value.
      final out = CustomFieldFormState.comboSuggestions(['1', '2', '3'], '5+');
      expect(out.first, '5+');
      expect(out, ['5+']);
    });

    test('keeps matching items alongside an injected partial value', () {
      // 'r' matches 'Tree' (contains) and is itself injected since no item
      // equals 'r'.
      final out =
          CustomFieldFormState.comboSuggestions(['Tree', 'Shrub'], 'r');
      expect(out.first, 'r');
      expect(out, contains('Tree'));
    });

    test('does not duplicate an existing item (case-insensitive)', () {
      final out =
          CustomFieldFormState.comboSuggestions(['Tree', 'Shrub'], 'tree');
      expect(out.where((e) => e.toLowerCase() == 'tree').length, 1);
    });

    test('empty filter returns all items unchanged', () {
      expect(CustomFieldFormState.comboSuggestions(['a', 'b'], ''), ['a', 'b']);
    });
  });

  testWidgets('a combo seeded with an off-list value retains it and validates',
      (tester) async {
    final key = GlobalKey<CustomFieldFormState>();

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: CustomFieldForm(
          key: key,
          defs: [comboDef(mandatory: true)],
          initialValues: const {'cover': '~30'},
          onChanged: (_) {},
        ),
      ),
    ));

    expect(find.text('~30'), findsOneWidget);
    expect(key.currentState!.validate(), isTrue);
  });
}
