import 'package:dropdown_search/dropdown_search.dart';
import 'package:flutter/material.dart';
import '../models/custom_field_def.dart';

class CustomFieldForm extends StatefulWidget {
  final List<CustomFieldDef> defs;
  final Map<String, String>? initialValues;
  final void Function(Map<String, String>) onChanged;

  /// When false the fields are greyed out and inactive: defaults are not seeded,
  /// mandatory validation is skipped, and [values] is empty — used when a site
  /// has its mandatory fields suspended. Only affects new-record entry; editing
  /// an existing record (initialValues != null) leaves the saved values visible.
  final bool fieldsActive;

  const CustomFieldForm({
    super.key,
    required this.defs,
    this.initialValues,
    required this.onChanged,
    this.fieldsActive = true,
  });

  @override
  CustomFieldFormState createState() => CustomFieldFormState();
}

class CustomFieldFormState extends State<CustomFieldForm> {
  late final Map<String, TextEditingController> _controllers;
  late final Map<String, String> _dropdownValues;

  @override
  void initState() {
    super.initState();
    _controllers = {};
    _dropdownValues = {};
    for (final def in widget.defs) {
      if (def.fieldType == 'combo') {
        _dropdownValues[def.fieldName] = _seedValue(def);
      } else {
        _controllers[def.fieldName] =
            TextEditingController(text: _seedValue(def));
        _controllers[def.fieldName]!.addListener(_notify);
      }
    }
    // New record (no initial values supplied): the form may have pre-filled
    // defaults the user hasn't touched, so push them up once after the first
    // frame — otherwise an unedited default wouldn't be saved or duplicate-
    // checked. Editing an existing record (initialValues != null) is untouched.
    if (widget.initialValues == null &&
        widget.defs.any((d) => (d.defaultValue ?? '').isNotEmpty)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _notify();
      });
    }
  }

  /// The value a field starts with: for an existing record (initialValues
  /// supplied) exactly what was saved; for a new record the field's configured
  /// default, so defaults apply only to new records and never overwrite data.
  /// A suspended (inactive) new-record form seeds blank — a bare record stores
  /// no custom values.
  String _seedValue(CustomFieldDef def) {
    if (widget.initialValues != null) {
      return widget.initialValues![def.fieldName] ?? '';
    }
    if (!widget.fieldsActive) return '';
    return def.defaultValue ?? '';
  }

  @override
  void didUpdateWidget(CustomFieldForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Toggling suspension on the live site re-seeds every field: defaults return
    // when reactivated, and blank out when suspended. (The fields are also
    // disabled in build, so a suspended form can't be edited regardless.)
    if (oldWidget.fieldsActive != widget.fieldsActive) {
      for (final def in widget.defs) {
        if (def.fieldType == 'combo') {
          _dropdownValues[def.fieldName] = _seedValue(def);
        } else {
          _controllers[def.fieldName]?.text = _seedValue(def);
        }
      }
      setState(_notify);
    }
  }

  void _notify() => widget.onChanged(_currentValues());

  Map<String, String> _currentValues() {
    final values = <String, String>{};
    for (final def in widget.defs) {
      if (def.fieldType == 'combo') {
        values[def.fieldName] = _dropdownValues[def.fieldName] ?? '';
      } else {
        values[def.fieldName] = _controllers[def.fieldName]?.text ?? '';
      }
    }
    return values;
  }

  /// The form's current field values, including pre-filled defaults the user
  /// hasn't touched. Read this at save time rather than relying on onChanged
  /// having fired: defaults are seeded into the controllers immediately, but a
  /// parent that resets its cached copy on a selection change (and reuses this
  /// state via a GlobalKey) would otherwise save an empty map.
  Map<String, String> get values => _currentValues();

  bool validate() {
    // Suspended site: mandatory fields are not enforced.
    if (!widget.fieldsActive) return true;
    for (final def in widget.defs) {
      if (def.isMandatory) {
        if ((_currentValues()[def.fieldName] ?? '').isEmpty) return false;
      }
    }
    return true;
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.removeListener(_notify);
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.defs.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: widget.defs.map(_buildField).toList(),
    );
  }

  /// Combo suggestions for [filter]: the configured [items] matching the filter,
  /// plus the trimmed filter text injected as the first entry when it doesn't
  /// match an existing item — so a surveyor can pick an ad-hoc value (`5+`,
  /// `~30`) the scheme's list doesn't anticipate.
  static List<String> comboSuggestions(List<String> items, String filter) {
    final trimmed = filter.trim();
    final lower = filter.toLowerCase();
    final filtered = items
        .where((i) => filter.isEmpty || i.toLowerCase().contains(lower))
        .toList();
    if (trimmed.isNotEmpty &&
        !items.any((i) => i.toLowerCase() == trimmed.toLowerCase())) {
      filtered.insert(0, trimmed);
    }
    return filtered;
  }

  /// Compact popup row so more options are visible at once (matches the
  /// genus/species picker treatment added in Session 28).
  Widget _denseTile(BuildContext context, String text, bool isSelected) =>
      ListTile(
        dense: true,
        visualDensity: VisualDensity.compact,
        selected: isSelected,
        title: Text(text),
      );

  Widget _buildField(CustomFieldDef def) {
    final labelWidget = RichText(
      text: TextSpan(
        style: DefaultTextStyle.of(context).style,
        children: [
          TextSpan(text: def.fieldLabel),
          if (def.isMandatory)
            const TextSpan(
              text: ' *',
              style: TextStyle(color: Colors.red),
            ),
        ],
      ),
    );

    if (def.fieldType == 'combo') {
      final items = def.comboItems ?? [];
      final current = _dropdownValues[def.fieldName] ?? '';
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        // Free-text allowed: suggests comboItems but the filter text is injected
        // as an option when it doesn't match, so a surveyor can record an ad-hoc
        // value (e.g. `5+`, `~30`) the scheme's list doesn't anticipate.
        child: DropdownSearch<String>(
          enabled: widget.fieldsActive,
          selectedItem: current.isEmpty ? null : current,
          items: (filter, _) => comboSuggestions(items, filter),
          decoratorProps: DropDownDecoratorProps(
            decoration: InputDecoration(
              label: labelWidget,
              border: const OutlineInputBorder(),
              isDense: true,
            ),
          ),
          popupProps: PopupProps.menu(
            showSearchBox: true,
            searchFieldProps: const TextFieldProps(autofocus: true),
            searchDelay: Duration.zero,
            constraints: const BoxConstraints(maxHeight: 600),
            itemBuilder: (context, item, isDisabled, isSelected) =>
                _denseTile(context, item, isSelected),
          ),
          onChanged: (v) {
            setState(() => _dropdownValues[def.fieldName] = v ?? '');
            widget.onChanged(_currentValues());
          },
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: TextField(
        controller: _controllers[def.fieldName],
        enabled: widget.fieldsActive,
        decoration: InputDecoration(
          label: labelWidget,
          border: const OutlineInputBorder(),
          isDense: true,
        ),
        keyboardType: def.fieldType == 'integer'
            ? TextInputType.number
            : def.fieldType == 'double'
                ? const TextInputType.numberWithOptions(decimal: true)
                : TextInputType.text,
      ),
    );
  }
}
