import 'dart:convert';

class CustomFieldDef {
  final int? id;
  final String fieldName;
  final String fieldLabel;
  final String fieldType;
  final List<String>? comboItems;
  final bool isMandatory;
  final int displayOrder;

  /// Optional value pre-filled into this field when a *new* record is created
  /// (e.g. a trace cover-abundance for negligible seedlings). Never applied to
  /// existing records. Null or empty means no default.
  final String? defaultValue;

  const CustomFieldDef({
    this.id,
    required this.fieldName,
    required this.fieldLabel,
    required this.fieldType,
    this.comboItems,
    required this.isMandatory,
    required this.displayOrder,
    this.defaultValue,
  });

  factory CustomFieldDef.fromMap(Map<String, dynamic> map) {
    List<String>? comboItems;
    if (map['combo_items'] != null) {
      comboItems =
          (jsonDecode(map['combo_items'] as String) as List).cast<String>();
    }
    return CustomFieldDef(
      id: map['id'] as int?,
      fieldName: map['field_name'] as String,
      fieldLabel: map['field_label'] as String,
      fieldType: map['field_type'] as String,
      comboItems: comboItems,
      isMandatory: (map['is_mandatory'] as int) == 1,
      displayOrder: map['display_order'] as int,
      defaultValue: map['default_value'] as String?,
    );
  }
}
