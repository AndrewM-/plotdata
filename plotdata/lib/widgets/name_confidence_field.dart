import 'package:flutter/material.dart';
import '../repositories/plant_record_repository.dart';
import '../services/name_confidence_lookup_service.dart';
import '../services/name_confidence_options_store.dart';

class NameConfidenceField extends StatefulWidget {
  final String initialValue;
  final ValueChanged<String> onChanged;

  const NameConfidenceField({
    super.key,
    this.initialValue = 'Field ID',
    required this.onChanged,
  });

  @override
  State<NameConfidenceField> createState() => _NameConfidenceFieldState();
}

class _NameConfidenceFieldState extends State<NameConfidenceField> {
  late final TextEditingController _controller;
  late final FocusNode _focusNode;
  // Managed (user-curated) options and DB-present ad-hoc values, merged into the
  // offered list by NameConfidenceLookupService.buildOfferedOptions.
  List<String> _managed = const [];
  List<String> _dbExtras = const [];

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
    _focusNode = FocusNode();
    _controller.addListener(() {
      if (mounted) widget.onChanged(_controller.text);
    });
    _loadOptions();
  }

  Future<void> _loadOptions() async {
    final managed = await NameConfidenceOptionsStore.instance.load();
    final db = await PlantRecordRepository.instance
        .getDistinctNameConfidenceValues();
    if (mounted) {
      setState(() {
        _managed = managed;
        _dbExtras = db;
      });
    }
  }

  Iterable<String> _buildOptions(TextEditingValue textEditingValue) {
    final text = textEditingValue.text.trim();
    final all = NameConfidenceLookupService.buildOfferedOptions(
      managed: _managed,
      dbValues: _dbExtras,
    );
    if (text.isEmpty) return all;
    // When the box already holds a complete value (a selection, not a partial
    // search term), show the whole list so the user can switch options without
    // first clearing the field — matching MS-Access combo-box behaviour.
    if (all.any((v) => v.toLowerCase() == text.toLowerCase())) return all;
    return all
        .where((v) => v.toLowerCase().contains(text.toLowerCase()))
        .toList();
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RawAutocomplete<String>(
      textEditingController: _controller,
      focusNode: _focusNode,
      displayStringForOption: (s) => s,
      optionsBuilder: _buildOptions,
      onSelected: (value) {
        _controller.text = value;
        _focusNode.unfocus();
      },
      fieldViewBuilder: (context, controller, focusNode, onFieldSubmitted) =>
          TextFormField(
            controller: controller,
            focusNode: focusNode,
            decoration: const InputDecoration(
              labelText: 'Name confidence',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            onFieldSubmitted: (_) => onFieldSubmitted(),
          ),
      optionsViewBuilder: (context, onSelected, options) => Align(
        alignment: Alignment.topLeft,
        child: Material(
          elevation: 4,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 200, maxWidth: 320),
            child: ListView.builder(
              padding: EdgeInsets.zero,
              shrinkWrap: true,
              itemCount: options.length,
              itemBuilder: (context, index) {
                final option = options.elementAt(index);
                return ListTile(
                  dense: true,
                  title: Text(option),
                  onTap: () => onSelected(option),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
