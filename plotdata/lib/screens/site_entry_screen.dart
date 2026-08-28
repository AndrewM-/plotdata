import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:intl/intl.dart';
import '../providers/database_provider.dart';
import '../screen_accents.dart';
import '../repositories/database_helper.dart';
import '../repositories/plot_repository.dart';
import '../repositories/project_field_set_repository.dart';
import '../repositories/project_repository.dart';
import '../services/location_service.dart';
import '../models/field_set.dart';
import '../models/plot.dart';

class SiteEntryScreen extends ConsumerStatefulWidget {
  final int projectId;
  final int? siteId;

  const SiteEntryScreen({super.key, required this.projectId, this.siteId});

  @override
  ConsumerState<SiteEntryScreen> createState() => _SiteEntryScreenState();
}

class _SiteEntryScreenState extends ConsumerState<SiteEntryScreen> {
  final _siteNumberController = TextEditingController();
  final _surveyorController = TextEditingController();
  final _notesController = TextEditingController();
  DateTime _surveyDate = DateTime.now();
  String? _siteNumberError;
  bool _isSaving = false;

  // Site location, stamped once at creation. On edit it is loaded and carried
  // through unchanged, since coordinates are only ever set when the site is new.
  double? _latitude;
  double? _longitude;

  // The site's field set, resolved from the project's default when the site is
  // created, or picked from the project's roster.
  int? _fieldSetId;

  /// The field sets this project offers at site level, in report order. Empty
  /// means the project was never opted in, so no picker is shown and the site
  /// simply inherits the project's field set — the pre-v17 behaviour.
  List<FieldSet> _roster = [];

  /// Live record count, used to warn before changing the set under existing
  /// records. Zero for a new site.
  int _recordCount = 0;

  // Owned by Site Detail's suspend toggle, never edited here — but updatePlot
  // writes the whole row, so it has to be carried through or an ordinary detail
  // edit would silently un-suspend the site.
  bool _mandatorySuspended = false;

  static final _dateFormat = DateFormat('yyyy-MM-dd');

  bool get _canSave =>
      _siteNumberController.text.trim().isNotEmpty && !_isSaving;

  @override
  void initState() {
    super.initState();
    _siteNumberController.addListener(() => setState(() {
          _siteNumberError = null;
        }));
    _loadInitialData();
  }

  Future<void> _loadInitialData() async {
    final prefs = await SharedPreferences.getInstance();
    final lastSurveyor = prefs.getString('last_surveyor') ?? '';

    final roster = await ProjectFieldSetRepository.instance
        .getRosterFieldSets(widget.projectId);
    if (mounted) setState(() => _roster = roster);

    if (widget.siteId != null) {
      _recordCount =
          await PlotRepository.instance.getPlantRecordCount(widget.siteId!);
      final plot = await PlotRepository.instance.getPlotById(widget.siteId!);
      if (plot != null && mounted) {
        _latitude = plot.latitude;
        _longitude = plot.longitude;
        _fieldSetId = plot.fieldSetId;
        _mandatorySuspended = plot.mandatorySuspended;
        setState(() {
          _siteNumberController.text = plot.siteNumber;
          _surveyorController.text =
              plot.surveyor?.isNotEmpty == true ? plot.surveyor! : lastSurveyor;
          _notesController.text = plot.notes ?? '';
          if (plot.surveyDate != null) {
            _surveyDate =
                DateTime.tryParse(plot.surveyDate!) ?? DateTime.now();
          }
        });
      }
    } else if (mounted) {
      setState(() {
        _surveyorController.text = lastSurveyor;
      });
    }
  }

  /// Changes the site's field set, warning first when records already exist.
  ///
  /// Nothing is destroyed by the change: values live in each record's
  /// `custom_values_json` keyed by field name, so fields absent from the new set
  /// simply stop being displayed and reappear if the set is changed back.
  Future<void> _changeFieldSet(int? newId) async {
    if (newId == _fieldSetId) return;
    if (_recordCount > 0) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Change field set?'),
          content: Text(
            'This site already has $_recordCount '
            '${_recordCount == 1 ? 'record' : 'records'}. Changing its field '
            'set means those records are shown and exported under the new '
            "set's fields.\n\n"
            'Values recorded against fields that are not in the new set are '
            'hidden, not deleted — changing back restores them.',
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel')),
            TextButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Change')),
          ],
        ),
      );
      if (confirmed != true) return;
    }
    setState(() => _fieldSetId = newId);
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _surveyDate,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null && mounted) {
      setState(() => _surveyDate = picked);
    }
  }

  Future<void> _save() async {
    if (!_canSave) return;
    setState(() {
      _isSaving = true;
      _siteNumberError = null;
    });

    try {
      // A new site is stamped with the current location as a fail-safe; an edit
      // keeps whatever was captured at creation. A missing fix leaves it null.
      if (widget.siteId == null) {
        final (lat, lng) = await LocationService.currentCoordinates();
        _latitude = lat;
        _longitude = lng;
        // Resolve the project's field set onto the site now, so a later change
        // to the project default leaves this site's schema alone.
        _fieldSetId ??=
            (await ProjectRepository.instance.getProjectById(widget.projectId))
                ?.fieldSetId;
      }

      final plot = Plot(
        id: widget.siteId,
        projectId: widget.projectId,
        siteNumber: _siteNumberController.text.trim(),
        surveyor: _surveyorController.text.trim().isEmpty
            ? null
            : _surveyorController.text.trim(),
        surveyDate: _dateFormat.format(_surveyDate),
        notes: _notesController.text.trim().isEmpty
            ? null
            : _notesController.text.trim(),
        createdAt: '',
        latitude: _latitude,
        longitude: _longitude,
        fieldSetId: _fieldSetId,
        mandatorySuspended: _mandatorySuspended,
      );

      int savedId;
      if (widget.siteId == null) {
        savedId = await PlotRepository.instance.insertPlot(plot);
      } else {
        await PlotRepository.instance.updatePlot(plot);
        savedId = widget.siteId!;
      }

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('last_surveyor', _surveyorController.text.trim());

      final siteNumber = _siteNumberController.text.trim();
      final currentSessions = ref.read(sessionSiteNumbersProvider);
      if (!currentSessions.contains(siteNumber)) {
        ref.read(sessionSiteNumbersProvider.notifier).state = [
          ...currentSessions,
          siteNumber,
        ];
      }

      ref.read(currentPlotProvider.notifier).state = savedId;

      if (mounted) {
        context.replace('/projects/${widget.projectId}/sites/$savedId');
      }
    } on DuplicateSiteException {
      setState(() {
        _siteNumberError = 'This site number already exists in this project';
        _isSaving = false;
      });
    } on DatabaseWriteException catch (e) {
      if (mounted) {
        setState(() => _isSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: const Text('Could not save. Check device storage.'),
          action: SnackBarAction(
            label: 'Copy error details',
            onPressed: () =>
                Clipboard.setData(ClipboardData(text: e.toString())),
          ),
        ));
      }
    } catch (_) {
      if (mounted) setState(() => _isSaving = false);
      rethrow;
    }
  }

  @override
  void dispose() {
    _siteNumberController.dispose();
    _surveyorController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.siteId == null ? 'New Site' : 'Edit Site';
    final sessionSites = ref.watch(sessionSiteNumbersProvider);

    return Scaffold(
      backgroundColor: kScaffoldCream,
      appBar: AppBar(
        backgroundColor: kSitesAccent,
        foregroundColor: Colors.white,
        title: Text(title),
        leading: BackButton(onPressed: () => context.pop()),
        actions: [
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Colors.white),
            onPressed: _canSave ? _save : null,
            child: _isSaving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Save'),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (sessionSites.isNotEmpty) ...[
              const Text('Recent sites this session:',
                  style: TextStyle(fontSize: 12, color: Colors.grey)),
              const SizedBox(height: 4),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: sessionSites
                      .map((sn) => Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ActionChip(
                              label: Text(sn),
                              onPressed: () {
                                _siteNumberController.text = sn;
                                setState(() => _siteNumberError = null);
                              },
                            ),
                          ))
                      .toList(),
                ),
              ),
              const SizedBox(height: 16),
            ],
            TextField(
              controller: _siteNumberController,
              decoration: InputDecoration(
                labelText: 'Site number *',
                border: const OutlineInputBorder(),
                errorText: _siteNumberError,
              ),
              textCapitalization: TextCapitalization.characters,
              autofocus: widget.siteId == null,
            ),
            // Only shown once a project has numbered the sets it offers. With
            // no roster the site silently inherits the project's field set,
            // exactly as before v17.
            if (_roster.isNotEmpty) ...[
              const SizedBox(height: 16),
              DropdownButtonFormField<int?>(
                initialValue:
                    _roster.any((s) => s.id == _fieldSetId) ? _fieldSetId : null,
                decoration: const InputDecoration(
                  labelText: 'Survey type',
                  helperText: 'Which field list this site records',
                  border: OutlineInputBorder(),
                ),
                items: [
                  const DropdownMenuItem<int?>(
                    value: null,
                    child: Text('None'),
                  ),
                  ..._roster.map((s) => DropdownMenuItem<int?>(
                        value: s.id,
                        child: Text(s.label),
                      )),
                ],
                onChanged: _changeFieldSet,
              ),
            ],
            const SizedBox(height: 16),
            TextField(
              controller: _surveyorController,
              decoration: const InputDecoration(
                labelText: 'Surveyor',
                border: OutlineInputBorder(),
              ),
              textCapitalization: TextCapitalization.words,
            ),
            const SizedBox(height: 16),
            InkWell(
              onTap: _pickDate,
              borderRadius: BorderRadius.circular(4),
              child: InputDecorator(
                decoration: const InputDecoration(
                  labelText: 'Survey date',
                  border: OutlineInputBorder(),
                  suffixIcon: Icon(Icons.calendar_today),
                ),
                child: Text(_dateFormat.format(_surveyDate)),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _notesController,
              decoration: const InputDecoration(
                labelText: 'Notes',
                border: OutlineInputBorder(),
              ),
              maxLines: 3,
            ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: _canSave ? _save : null,
              child: _isSaving
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white),
                    )
                  : const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }
}
