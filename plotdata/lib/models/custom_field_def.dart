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

  /// When true this field seeds from the *previous record in the same site*
  /// rather than from [defaultValue] — a scan or quadrat number, entered once
  /// and repeated down the rest of the sweep. Such fields are skipped in the
  /// keyboard tab order and drawn distinctly, so they read as already-answered.
  final bool carryForward;

  const CustomFieldDef({
    this.id,
    required this.fieldName,
    required this.fieldLabel,
    required this.fieldType,
    this.comboItems,
    required this.isMandatory,
    required this.displayOrder,
    this.defaultValue,
    this.carryForward = false,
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
      carryForward: (map['carry_forward'] as int? ?? 0) == 1,
    );
  }
}
