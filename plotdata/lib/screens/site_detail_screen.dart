import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../models/plot.dart';
import '../models/project.dart';
import '../providers/database_provider.dart';
import '../screen_accents.dart';
import '../site_title.dart';
import '../repositories/plot_repository.dart';
import '../repositories/project_repository.dart';
import '../services/file_service.dart';
import '../services/notification_service.dart';
import '../widgets/genus_species_picker.dart';
import '../widgets/name_recall_sheet.dart';
import '../widgets/plant_records_list.dart';
import '../widgets/species_autocomplete.dart';

class SiteDetailScreen extends ConsumerStatefulWidget {
  final int projectId;
  final int siteId;

  const SiteDetailScreen(
      {super.key, required this.projectId, required this.siteId});

  @override
  ConsumerState<SiteDetailScreen> createState() => _SiteDetailScreenState();
}

class _SiteDetailScreenState extends ConsumerState<SiteDetailScreen> {
  Project? _project;
  Plot? _plot;
  bool _entryCollapsed = false;

  @override
  void initState() {
    super.initState();
    ref.read(currentProjectProvider.notifier).state = widget.projectId;
    ref.read(currentPlotProvider.notifier).state = widget.siteId;
    _loadData();
  }

  Future<void> _loadData() async {
    final project =
        await ProjectRepository.instance.getProjectById(widget.projectId);
    final plot = await PlotRepository.instance.getPlotById(widget.siteId);
    if (mounted) {
      setState(() {
        _project = project;
        _plot = plot;
      });
      // Seed the live suspension flag from the saved plot so the greyed-out
      // state and skipped validation match what was set last time on this site.
      ref.read(siteMandatorySuspendedProvider.notifier).state =
          plot?.mandatorySuspended ?? false;
      if (project != null && plot != null) {
        await NotificationService.instance.showActiveSiteNotification(
          project.projectName,
          plot.siteNumber,
          projectId: widget.projectId,
          siteId: widget.siteId,
        );
      }
      // Viewing a site counts as using this project: bump it to the top of the
      // recent-files list even when nothing is edited or inserted, so the file
      // you are actually working in stays easy to find — and distinguishable
      // from a stale same-named copy. Skipped for the built-in default database
      // (no external path).
      final filePath = ref.read(currentFileProvider);
      if (filePath != null && project != null) {
        await FileService.instance.addRecentProject(
          filePath: filePath,
          projectId: widget.projectId,
          projectName: project.projectName,
        );
      }
    }
  }

  @override
  void dispose() {
    NotificationService.instance.clearNotification();
    super.dispose();
  }

  void _toggleMode() {
    final currentMode = ref.read(speciesEntryModeProvider);
    final newMode = currentMode == SpeciesEntryMode.twoDropdown
        ? SpeciesEntryMode.singleBox
        : SpeciesEntryMode.twoDropdown;
    ref.read(speciesEntryModeProvider.notifier).toggle();
    final label = newMode == SpeciesEntryMode.twoDropdown
        ? 'Two-dropdown mode'
        : 'Single-box mode';
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(label)));
  }

  /// Long-pressing the site name flips whether mandatory custom fields are
  /// enforced here, letting a site be recorded as a bare species list (plants
  /// seen between plots) or a photo-only herbarium run. Persisted per-site.
  Future<void> _toggleMandatorySuspended() async {
    final plotId = _plot?.id;
    if (plotId == null) return;
    final next = !ref.read(siteMandatorySuspendedProvider);
    ref.read(siteMandatorySuspendedProvider.notifier).state = next;
    try {
      await PlotRepository.instance.setMandatorySuspended(plotId, next);
    } on Exception {
      // Persisting failed: revert so the UI doesn't claim a state the DB lacks.
      if (mounted) {
        ref.read(siteMandatorySuspendedProvider.notifier).state = !next;
      }
      return;
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(next
            ? 'Mandatory fields suspended for this site'
            : 'Mandatory fields required for this site'),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final mode = ref.watch(speciesEntryModeProvider);
    final recordsAsync = ref.watch(plantRecordsProvider);
    final mandatorySuspended = ref.watch(siteMandatorySuspendedProvider);

    final plotId = _plot?.id;
    final fieldSet = plotId == null
        ? null
        : ref.watch(fieldSetForSiteProvider(plotId)).valueOrNull;
    final siteNumber = _plot == null
        ? '…'
        : siteTitle(_plot!.siteNumber, fieldSet);
    final projectName = _project?.projectName ?? '';

    return Scaffold(
      backgroundColor: kScaffoldCream,
      appBar: AppBar(
        backgroundColor: kSitesAccent,
        foregroundColor: Colors.white,
        leading: BackButton(onPressed: () => context.pop()),
        // Long-press the site name to suspend / restore this site's mandatory
        // fields; opaque hit area so the gesture works across the whole title.
        title: GestureDetector(
          onLongPress: _toggleMandatorySuspended,
          behavior: HitTestBehavior.opaque,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(siteNumber, overflow: TextOverflow.ellipsis),
                  ),
                  if (mandatorySuspended) ...[
                    const SizedBox(width: 6),
                    const Icon(Icons.rule, size: 18),
                  ],
                ],
              ),
              if (mandatorySuspended)
                const Text(
                  'Mandatory fields off · hold name to restore',
                  style: TextStyle(fontSize: 11, color: Colors.white70),
                )
              else if (projectName.isNotEmpty)
                Text(
                  projectName,
                  style: const TextStyle(fontSize: 12, color: Colors.white70),
                ),
            ],
          ),
        ),
        actions: [
          IconButton(
            icon: Icon(
              _entryCollapsed
                  ? Icons.keyboard_arrow_up
                  : Icons.keyboard_arrow_down,
              semanticLabel:
                  _entryCollapsed ? 'Show species entry' : 'Expand records',
            ),
            tooltip:
                _entryCollapsed ? 'Show species entry' : 'Expand records',
            onPressed: () =>
                setState(() => _entryCollapsed = !_entryCollapsed),
          ),
          IconButton(
            icon: const Icon(Icons.photo_camera_outlined,
                semanticLabel: 'Site photos'),
            tooltip: 'Site photos',
            onPressed: () => context.push(
              '/projects/${widget.projectId}/sites/${widget.siteId}/photos',
            ),
          ),
          IconButton(
            icon: const Icon(Icons.fullscreen,
                semanticLabel: 'Full screen site display'),
            tooltip: 'Full screen site display',
            onPressed: () => context.push(
              '/projects/${widget.projectId}/sites/${widget.siteId}/display',
            ),
          ),
          IconButton(
            icon: const Icon(Icons.manage_search,
                semanticLabel: 'Recall a name'),
            tooltip: 'Recall a name (family / common name)',
            onPressed: () => showNameRecallSheet(context),
          ),
          IconButton(
            icon: const Icon(Icons.settings,
                semanticLabel: 'Toggle species entry mode'),
            tooltip: 'Toggle species entry mode',
            onPressed: _toggleMode,
          ),
        ],
      ),
      body: Column(
        children: [
          if (recordsAsync.hasError)
            MaterialBanner(
              content: const Text('Database error — please restart the app'),
              actions: [
                TextButton(
                  onPressed: () => Clipboard.setData(
                      ClipboardData(text: recordsAsync.error.toString())),
                  child: const Text('Copy details'),
                ),
              ],
            ),
          if (!_entryCollapsed) ...[
            Padding(
              padding: const EdgeInsets.all(8),
              child: mode == SpeciesEntryMode.twoDropdown
                  ? GenusSpeciesPicker(plotId: widget.siteId)
                  : SpeciesAutocomplete(plotId: widget.siteId),
            ),
            const Divider(height: 1),
          ],
          Expanded(
            child: PlantRecordsList(
              projectId: widget.projectId,
              siteId: widget.siteId,
              // When the entry panel is collapsed the search box is hidden and
              // the list fills the screen — show each species' field set there.
              showCustomFields: _entryCollapsed,
            ),
          ),
        ],
      ),
    );
  }
}
