import 'package:dropdown_search/dropdown_search.dart';
import 'package:flutter/foundation.dart' show mapEquals;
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

  /// Values from the site's most recent record, used to seed fields marked
  /// [CustomFieldDef.carryForward] — a scan or quadrat number entered once and
  /// repeated down the rest of the sweep. Empty for the first record in a site,
  /// which is what makes such a field fall back to its configured default.
  final Map<String, String> carryForwardValues;

  const CustomFieldForm({
    super.key,
    required this.defs,
    this.initialValues,
    required this.onChanged,
    this.fieldsActive = true,
    this.carryForwardValues = const {},
  });

  @override
  CustomFieldFormState createState() => CustomFieldFormState();
}

class CustomFieldFormState extends State<CustomFieldForm> {
  late final Map<String, TextEditingController> _controllers;
  late final Map<String, String> _dropdownValues;

  /// What each field was last seeded with. Used to tell an untouched field from
  /// one the surveyor has typed into, so a late-arriving carry-forward value can
  /// fill the former without overwriting the latter.
  final Map<String, String> _seeded = {};

  /// Focus nodes for carry-forward text fields. `skipTraversal` keeps them out
  /// of the keyboard's Next chain — the value is already correct, so stopping on
  /// it every record would be pure friction — while a tap still focuses them.
  final Map<String, FocusNode> _carryFocusNodes = {};

  @override
  void initState() {
    super.initState();
    _controllers = {};
    _dropdownValues = {};
    for (final def in widget.defs) {
      final seed = _seedValue(def);
      _seeded[def.fieldName] = seed;
      if (def.fieldType == 'combo') {
        _dropdownValues[def.fieldName] = seed;
      } else {
        _controllers[def.fieldName] = TextEditingController(text: seed);
        _controllers[def.fieldName]!.addListener(_notify);
      }
      if (def.carryForward) {
        _carryFocusNodes[def.fieldName] = FocusNode(skipTraversal: true);
      }
    }
    // New record (no initial values supplied): the form may have pre-filled
    // values the user hasn't touched — a default or a carried-forward value —
    // so push them up once after the first frame, otherwise an unedited seed
    // wouldn't be saved or duplicate-checked. Editing an existing record
    // (initialValues != null) is untouched.
    if (widget.initialValues == null &&
        _seeded.values.any((v) => v.isNotEmpty)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _notify();
      });
    }
  }

  /// The value a field starts with, in precedence order:
  ///
  /// 1. an existing record's saved value (editing never re-seeds anything);
  /// 2. the previous record's value, for a carry-forward field — so a quadrat
  ///    number is typed once and then repeats;
  /// 3. the field's configured default, which is therefore what seeds the
  ///    *first* record in a site, before there is a previous one to copy;
  /// 4. blank.
  ///
  /// A suspended (inactive) new-record form seeds blank throughout — a bare
  /// record stores no custom values.
  String _seedValue(CustomFieldDef def) {
    if (widget.initialValues != null) {
      return widget.initialValues![def.fieldName] ?? '';
    }
    if (!widget.fieldsActive) return '';
    if (def.carryForward) {
      final carried = widget.carryForwardValues[def.fieldName];
      if (carried != null && carried.isNotEmpty) return carried;
    }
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
        final seed = _seedValue(def);
        _seeded[def.fieldName] = seed;
        if (def.fieldType == 'combo') {
          _dropdownValues[def.fieldName] = seed;
        } else {
          _controllers[def.fieldName]?.text = seed;
        }
      }
      setState(_notify);
      return;
    }

    // The carry-forward values arrive from an async provider, so the form can
    // build before they are known. Fill them in when they land — but only into
    // fields still holding exactly what they were seeded with, so anything the
    // surveyor has already typed is never overwritten.
    if (widget.initialValues == null &&
        !mapEquals(oldWidget.carryForwardValues, widget.carryForwardValues)) {
      var changed = false;
      for (final def in widget.defs.where((d) => d.carryForward)) {
        final seed = _seedValue(def);
        final previousSeed = _seeded[def.fieldName] ?? '';
        if (seed == previousSeed) continue;
        final current = def.fieldType == 'combo'
            ? _dropdownValues[def.fieldName] ?? ''
            : _controllers[def.fieldName]?.text ?? '';
        if (current != previousSeed) continue; // touched — leave it alone
        _seeded[def.fieldName] = seed;
        if (def.fieldType == 'combo') {
          _dropdownValues[def.fieldName] = seed;
        } else {
          _controllers[def.fieldName]?.text = seed;
        }
        changed = true;
      }
      if (changed) setState(_notify);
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
    for (final n in _carryFocusNodes.values) {
      n.dispose();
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

    // A carry-forward field is already answered by the previous record, so it
    // reads as filled-in rather than pending: tinted fill and a pin, and out of
    // the keyboard's Next chain.
    final carry = def.carryForward;
    final carryFill =
        Theme.of(context).colorScheme.surfaceContainerHighest.withValues(
              alpha: 0.55,
            );
    final carrySuffix = carry
        ? const Icon(Icons.push_pin_outlined, size: 16, color: Colors.grey)
        : null;

    if (def.fieldType == 'combo') {
      final items = def.comboItems ?? [];
      final current = _dropdownValues[def.fieldName] ?? '';
      final dropdown = Padding(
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
              filled: carry,
              fillColor: carry ? carryFill : null,
              suffixIcon: carrySuffix,
              helperText: carry ? 'Carries forward' : null,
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
      // DropdownSearch exposes no focus node, so the wrapper is what keeps a
      // carry-forward combo out of the traversal chain.
      return carry ? Focus(skipTraversal: true, child: dropdown) : dropdown;
    }

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: TextField(
        controller: _controllers[def.fieldName],
        focusNode: _carryFocusNodes[def.fieldName],
        enabled: widget.fieldsActive,
        decoration: InputDecoration(
          label: labelWidget,
          border: const OutlineInputBorder(),
          isDense: true,
          filled: carry,
          fillColor: carry ? carryFill : null,
          suffixIcon: carrySuffix,
          helperText: carry ? 'Carries forward' : null,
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
