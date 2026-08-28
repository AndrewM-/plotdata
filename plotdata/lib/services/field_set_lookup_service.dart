import 'dart:convert';

import '../models/custom_field_def.dart';

/// One field within a parsed lookup JSON (see [FieldSetLookupService]).
class ParsedFieldDef {
  final String label;
  final String type;
  final bool mandatory;
  final List<String>? items;
  final String? defaultValue;

  /// Seeds from the previous record in the same site rather than from
  /// [defaultValue] — see [CustomFieldDef.carryForward].
  final bool carryForward;

  const ParsedFieldDef({
    required this.label,
    required this.type,
    required this.mandatory,
    this.items,
    this.defaultValue,
    this.carryForward = false,
  });

  /// The slug used as the storage key (`field_name`) for this field.
  String get fieldName => FieldSetLookupService.slugifyFieldName(label);
}

/// A field set parsed from a lookup JSON file.
class ParsedFieldSet {
  final String name;
  final List<ParsedFieldDef> fields;

  /// Short label for site titles and report headings — see [FieldSet.shortCode].
  final String? shortCode;

  /// Lets one species be recorded repeatedly in a site — see
  /// [FieldSet.allowRepeats].
  final bool allowRepeats;

  const ParsedFieldSet({
    required this.name,
    required this.fields,
    this.shortCode,
    this.allowRepeats = false,
  });
}

/// Pure (device-independent) parsing/building of the field-set lookup JSON
/// format used to share reusable schemes (Braun-Blanquet, BAM, …) between
/// `.scdb` files. Modelled on `BackupService.buildSpeciesReportHtml`: no I/O,
/// so it is unit-testable without a device.
///
/// JSON shape:
/// ```json
/// {
///   "name": "Braun-Blanquet",
///   "fields": [
///     {"label": "Cover-abundance", "type": "combo", "mandatory": false,
///      "items": ["r","+","1","2","3","4","5"]}
///   ]
/// }
/// ```
class FieldSetLookupService {
  FieldSetLookupService._();

  static const _validTypes = {'text', 'integer', 'double', 'combo'};

  /// Derives the storage `field_name` from a label. Shared with the manual
  /// add-field dialog so the dialog and the importer agree on the slug rule.
  static String slugifyFieldName(String label) => label
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'\s+'), '_')
      .replaceAll(RegExp(r'[^a-z0-9_]'), '');

  /// Parses a lookup JSON string into a [ParsedFieldSet]. Throws
  /// [FormatException] with a human-readable message on any malformed input so
  /// the caller can surface it in a snackbar.
  static ParsedFieldSet parseFieldSetJson(String jsonStr) {
    final dynamic decoded;
    try {
      decoded = jsonDecode(jsonStr);
    } catch (e) {
      throw const FormatException('File is not valid JSON.');
    }
    if (decoded is! Map) {
      throw const FormatException('Expected a JSON object at the top level.');
    }

    final name = decoded['name'];
    if (name is! String || name.trim().isEmpty) {
      throw const FormatException('Missing or empty "name".');
    }

    final rawFields = decoded['fields'];
    if (rawFields is! List || rawFields.isEmpty) {
      throw const FormatException('"fields" must be a non-empty array.');
    }

    final fields = <ParsedFieldDef>[];
    final seenNames = <String>{};
    for (var i = 0; i < rawFields.length; i++) {
      final raw = rawFields[i];
      if (raw is! Map) {
        throw FormatException('Field ${i + 1} is not an object.');
      }
      final label = raw['label'];
      if (label is! String || label.trim().isEmpty) {
        throw FormatException('Field ${i + 1} has a missing or empty "label".');
      }
      final type = raw['type'];
      if (type is! String || !_validTypes.contains(type)) {
        throw FormatException(
            'Field "$label" has an invalid "type" (expected one of '
            '${_validTypes.join(', ')}).');
      }

      final rawMandatory = raw['mandatory'];
      if (rawMandatory != null && rawMandatory is! bool) {
        throw FormatException('Field "$label" has a non-boolean "mandatory".');
      }
      final mandatory = rawMandatory as bool? ?? false;

      final rawDefault = raw['default'];
      if (rawDefault != null && rawDefault is! String) {
        throw FormatException('Field "$label" has a non-string "default".');
      }
      final defaultValue = (rawDefault as String?)?.trim();

      final rawCarry = raw['carryForward'];
      if (rawCarry != null && rawCarry is! bool) {
        throw FormatException(
            'Field "$label" has a non-boolean "carryForward".');
      }
      final carryForward = rawCarry as bool? ?? false;

      List<String>? items;
      if (type == 'combo') {
        final rawItems = raw['items'];
        if (rawItems is! List || rawItems.isEmpty) {
          throw FormatException(
              'Combo field "$label" must have a non-empty "items" array.');
        }
        items = rawItems.map((e) => e.toString()).toList();
      }

      final slug = slugifyFieldName(label);
      if (slug.isEmpty) {
        throw FormatException(
            'Field "$label" produces an empty field name; use letters or '
            'digits in the label.');
      }
      if (!seenNames.add(slug)) {
        throw FormatException(
            'Two fields map to the same field name "$slug"; rename one.');
      }

      fields.add(ParsedFieldDef(
        label: label.trim(),
        type: type,
        mandatory: mandatory,
        items: items,
        defaultValue: (defaultValue?.isEmpty ?? true) ? null : defaultValue,
        carryForward: carryForward,
      ));
    }

    // Set-level attributes, both optional so lookup files written before v17
    // still import unchanged.
    final rawShortCode = decoded['shortCode'];
    if (rawShortCode != null && rawShortCode is! String) {
      throw const FormatException('"shortCode" must be a string.');
    }
    final shortCode = (rawShortCode as String?)?.trim();

    final rawAllowRepeats = decoded['allowRepeats'];
    if (rawAllowRepeats != null && rawAllowRepeats is! bool) {
      throw const FormatException('"allowRepeats" must be true or false.');
    }

    return ParsedFieldSet(
      name: name.trim(),
      fields: fields,
      shortCode: (shortCode?.isEmpty ?? true) ? null : shortCode,
      allowRepeats: rawAllowRepeats as bool? ?? false,
    );
  }

  /// Builds the lookup JSON (pretty-printed) for an existing set's defs, so a
  /// set built in one `.scdb` can be exported and re-imported elsewhere.
  static String buildFieldSetJson(
    String name,
    List<CustomFieldDef> defs, {
    String? shortCode,
    bool allowRepeats = false,
  }) {
    final fields = defs
        .map((d) => {
              'label': d.fieldLabel,
              'type': d.fieldType,
              'mandatory': d.isMandatory,
              if (d.fieldType == 'combo')
                'items': d.comboItems ?? const <String>[],
              if ((d.defaultValue ?? '').isNotEmpty) 'default': d.defaultValue,
              if (d.carryForward) 'carryForward': true,
            })
        .toList();
    // Defaults are omitted rather than written as null/false, so a set that
    // uses none of the v17 attributes still exports the pre-v17 shape.
    return const JsonEncoder.withIndent('  ').convert({
      'name': name,
      if ((shortCode ?? '').trim().isNotEmpty) 'shortCode': shortCode!.trim(),
      if (allowRepeats) 'allowRepeats': true,
      'fields': fields,
    });
  }
}
