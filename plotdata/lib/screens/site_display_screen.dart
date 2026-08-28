import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:screen_brightness/screen_brightness.dart';
import '../models/plot.dart';
import '../models/project.dart';
import '../providers/database_provider.dart';
import '../repositories/plot_repository.dart';
import '../repositories/project_repository.dart';

class SiteDisplayScreen extends ConsumerStatefulWidget {
  final int projectId;
  final int siteId;

  const SiteDisplayScreen(
      {super.key, required this.projectId, required this.siteId});

  @override
  ConsumerState<SiteDisplayScreen> createState() => _SiteDisplayScreenState();
}

class _SiteDisplayScreenState extends ConsumerState<SiteDisplayScreen>
    with WidgetsBindingObserver {
  Project? _project;
  Plot? _plot;

  // Tracks whether the immersive/brightness/orientation state is active.
  // _exit() is idempotent: only runs cleanup when _entered is true.
  bool _entered = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _enter();
    _loadData();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _exit();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _exit();
    } else if (state == AppLifecycleState.resumed) {
      _enter();
    }
  }

  Future<void> _enter() async {
    _entered = true;
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    try {
      await ScreenBrightness().setScreenBrightness(1.0);
    } catch (_) {}
  }

  Future<void> _exit() async {
    if (!_entered) return;
    _entered = false;
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    try {
      await ScreenBrightness().resetScreenBrightness();
    } catch (_) {}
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
      if (plot != null) {
        final view = View.of(context);
        SemanticsService.sendAnnouncement(
            view, plot.siteNumber, TextDirection.ltr);
      }
    }
  }

  void _dismiss() {
    context.pop();
  }

  @override
  Widget build(BuildContext context) {
    final siteNumber = _plot?.siteNumber ?? '…';
    // This screen exists to make the site number readable across a plot, so the
    // survey type rides on the small header line rather than shrinking the
    // number it is there to display.
    final plotId = _plot?.id;
    final fieldSet = plotId == null
        ? null
        : ref.watch(fieldSetForSiteProvider(plotId)).valueOrNull;
    final header = [
      if ((_project?.projectName ?? '').isNotEmpty) _project!.projectName,
      if ((fieldSet?.label ?? '').isNotEmpty) fieldSet!.label,
    ].join('  ·  ');

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _dismiss,
      child: Scaffold(
        backgroundColor: const Color(0xFF1A1A1A),
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 8),
              Text(
                header,
                style: const TextStyle(
                  fontSize: 14,
                  color: Color(0xFFAAAAAA),
                ),
                textAlign: TextAlign.center,
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: FittedBox(
                    fit: BoxFit.contain,
                    child: Text(
                      siteNumber,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
