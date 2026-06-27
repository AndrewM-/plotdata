import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';
import 'repositories/database_helper.dart';
import 'router.dart';
import 'services/crash_log_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  FlutterError.onError = (details) {
    CrashLogService.instance.logError(
        'FlutterError', details.exception, details.stack);
  };
  await Permission.notification.request();
  runApp(const ProviderScope(child: PlotDataApp()));
}

class PlotDataApp extends ConsumerStatefulWidget {
  const PlotDataApp({super.key});

  @override
  ConsumerState<PlotDataApp> createState() => _PlotDataAppState();
}

class _PlotDataAppState extends ConsumerState<PlotDataApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Whenever the app leaves the foreground — including a swipe off the recent-
    // apps list, which surfaces as paused/hidden/detached — fold the WAL back
    // into the .scdb so the file on disk is complete and self-contained.
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      DatabaseHelper.instance.checkpoint();
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'PlotData',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF5298ED),
          brightness: Brightness.light,
        ),
        useMaterial3: true,
      ),
      debugShowCheckedModeBanner: false,
      routerConfig: ref.watch(routerProvider),
    );
  }
}
