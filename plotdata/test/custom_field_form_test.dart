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

  CustomFieldDef doubleDef({String? defaultValue, bool mandatory = false}) =>
      CustomFieldDef(
        fieldName: 'cover',
        fieldLabel: 'Cover',
        fieldType: 'double',
        isMandatory: mandatory,
        displayOrder: 0,
        defaultValue: defaultValue,
      );

  testWidgets('new record pre-fills the default and emits it via onChanged',
      (tester) async {
    final key = GlobalKey<CustomFieldFormState>();
    Map<String, String>? emitted;

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: CustomFieldForm(
          key: key,
          // No initialValues => new record, so the default applies.
          defs: [doubleDef(defaultValue: '0.01', mandatory: true)],
          onChanged: (v) => emitted = v,
        ),
      ),
    ));
    await tester.pump(); // run the post-frame seed callback

    expect(find.text('0.01'), findsOneWidget);
    // The unedited default is pushed up so it is saved / duplicate-checked, and
    // it satisfies the mandatory requirement without any typing.
    expect(emitted?['cover'], '0.01');
    expect(key.currentState!.validate(), isTrue);
  });

  testWidgets('editing an existing record ignores the field default',
      (tester) async {
    final key = GlobalKey<CustomFieldFormState>();

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: CustomFieldForm(
          key: key,
          defs: [doubleDef(defaultValue: '0.01')],
          // An existing record whose value for this field is blank stays blank:
          // a default must never rewrite saved data.
          initialValues: const {'cover': ''},
          onChanged: (_) {},
        ),
      ),
    ));
    await tester.pump();

    expect(find.text('0.01'), findsNothing);
  });
}
