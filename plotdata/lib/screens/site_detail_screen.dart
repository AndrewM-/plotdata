import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../models/plot.dart';
import '../models/project.dart';
import '../providers/database_provider.dart';
import '../screen_accents.dart';
import '../repositories/plot_repository.dart';
import '../repositories/project_repository.dart';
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
      if (project != null && plot != null) {
        await NotificationService.instance.showActiveSiteNotification(
          project.projectName,
          plot.siteNumber,
          projectId: widget.projectId,
          siteId: widget.siteId,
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

  @override
  Widget build(BuildContext context) {
    final mode = ref.watch(speciesEntryModeProvider);
    final recordsAsync = ref.watch(plantRecordsProvider);
    final recordCount = recordsAsync.valueOrNull?.length ?? 0;

    final siteNumber = _plot?.siteNumber ?? '…';
    final projectName = _project?.projectName ?? '';

    return Scaffold(
      backgroundColor: kScaffoldCream,
      appBar: AppBar(
        backgroundColor: kSitesAccent,
        foregroundColor: Colors.white,
        leading: BackButton(onPressed: () => context.pop()),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(siteNumber),
            if (projectName.isNotEmpty)
              Text(
                projectName,
                style: const TextStyle(fontSize: 12, color: Colors.white70),
              ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Center(
              child: Text(
                '$recordCount record${recordCount == 1 ? '' : 's'}',
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: Colors.white),
              ),
            ),
          ),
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
