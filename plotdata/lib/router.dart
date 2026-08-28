import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'providers/database_provider.dart';
import 'screens/about_screen.dart';
import 'screens/markdown_doc_screen.dart';
import 'screens/home_screen.dart';
import 'screens/project_list_screen.dart';
import 'screens/project_entry_screen.dart';
import 'screens/site_list_screen.dart';
import 'screens/site_entry_screen.dart';
import 'screens/site_detail_screen.dart';
import 'screens/site_display_screen.dart';
import 'screens/project_report_screen.dart';
import 'screens/plant_record_detail_screen.dart';
import 'screens/site_photos_screen.dart';
import 'screens/species_import_screen.dart';
import 'screens/field_set_management_screen.dart';
import 'screens/named_species_lists_screen.dart';
import 'screens/species_list_view_screen.dart';
import 'screens/name_confidence_options_screen.dart';

final GlobalKey<NavigatorState> rootNavigatorKey =
    GlobalKey<NavigatorState>(debugLabel: 'root');

/// Fires notifyListeners whenever currentFileProvider changes so GoRouter
/// re-evaluates its redirect without recreating the router instance.
class _RouterNotifier extends ChangeNotifier {
  _RouterNotifier(Ref ref) {
    ref.listen<String?>(currentFileProvider, (_, _) => notifyListeners());
  }
}

final routerProvider = Provider<GoRouter>((ref) {
  final notifier = _RouterNotifier(ref);

  final router = GoRouter(
    navigatorKey: rootNavigatorKey,
    refreshListenable: notifier,
    redirect: (context, state) {
      final currentFile = ref.read(currentFileProvider);
      // /about and the app-global name-confidence options work without a file.
      final allowedWithoutFile = state.matchedLocation == '/' ||
          state.matchedLocation == '/about' ||
          state.matchedLocation == '/manual' ||
          state.matchedLocation == '/quick-start' ||
          state.matchedLocation == '/name-confidence-options';
      if (currentFile == null && !allowedWithoutFile) return '/';
      return null;
    },
    routes: [
      GoRoute(
        path: '/',
        builder: (context, state) => const HomeScreen(),
      ),
      GoRoute(
        path: '/about',
        builder: (context, state) => const AboutScreen(),
      ),
      GoRoute(
        path: '/manual',
        builder: (context, state) => const MarkdownDocScreen(
          title: 'User Manual',
          assetPath: 'assets/docs/user_manual.md',
        ),
      ),
      GoRoute(
        path: '/quick-start',
        builder: (context, state) => const MarkdownDocScreen(
          title: 'Quick Start Guide',
          assetPath: 'assets/docs/quick_start.md',
        ),
      ),
      GoRoute(
        path: '/import-species',
        builder: (context, state) => const SpeciesImportScreen(),
      ),
      GoRoute(
        path: '/species-lists',
        builder: (context, state) => const NamedSpeciesListsScreen(),
      ),
      GoRoute(
        path: '/species-lists/:id',
        builder: (context, state) => SpeciesListViewScreen(
          listId: int.parse(state.pathParameters['id']!),
        ),
      ),
      GoRoute(
        path: '/field-sets',
        builder: (context, state) => const FieldSetManagementScreen(),
      ),
      GoRoute(
        path: '/name-confidence-options',
        builder: (context, state) => const NameConfidenceOptionsScreen(),
      ),
      GoRoute(
        path: '/field-sets/:id',
        builder: (context, state) => FieldSetDetailScreen(
          fieldSetId: int.parse(state.pathParameters['id']!),
        ),
      ),
      GoRoute(
        path: '/projects',
        builder: (context, state) => const ProjectListScreen(),
      ),
      // /projects/new must come before /projects/:id/* to avoid "new" matching :id
      GoRoute(
        path: '/projects/new',
        builder: (context, state) => const ProjectEntryScreen(),
      ),
      GoRoute(
        path: '/projects/:id/edit',
        builder: (context, state) => ProjectEntryScreen(
          projectId: int.tryParse(state.pathParameters['id']!),
        ),
      ),
      GoRoute(
        path: '/projects/:id/sites',
        builder: (context, state) => SiteListScreen(
          projectId: int.parse(state.pathParameters['id']!),
        ),
      ),
      GoRoute(
        path: '/projects/:id/report',
        builder: (context, state) => ProjectReportScreen(
          projectId: int.parse(state.pathParameters['id']!),
        ),
      ),
      // /projects/:id/sites/new before /projects/:id/sites/:siteId
      GoRoute(
        path: '/projects/:id/sites/new',
        builder: (context, state) => SiteEntryScreen(
          projectId: int.parse(state.pathParameters['id']!),
        ),
      ),
      GoRoute(
        path: '/projects/:id/sites/:siteId/edit',
        builder: (context, state) => SiteEntryScreen(
          projectId: int.parse(state.pathParameters['id']!),
          siteId: int.tryParse(state.pathParameters['siteId']!),
        ),
      ),
      GoRoute(
        path: '/projects/:id/sites/:siteId/display',
        builder: (context, state) => SiteDisplayScreen(
          projectId: int.parse(state.pathParameters['id']!),
          siteId: int.parse(state.pathParameters['siteId']!),
        ),
      ),
      GoRoute(
        path: '/projects/:id/sites/:siteId/photos',
        builder: (context, state) => SitePhotosScreen(
          projectId: int.parse(state.pathParameters['id']!),
          siteId: int.parse(state.pathParameters['siteId']!),
        ),
      ),
      GoRoute(
        path: '/projects/:id/sites/:siteId/records/:recordId',
        builder: (context, state) => PlantRecordDetailScreen(
          projectId: int.parse(state.pathParameters['id']!),
          siteId: int.parse(state.pathParameters['siteId']!),
          recordId: int.parse(state.pathParameters['recordId']!),
        ),
      ),
      // :siteId catch-all last, after all literal sub-paths
      GoRoute(
        path: '/projects/:id/sites/:siteId',
        builder: (context, state) => SiteDetailScreen(
          projectId: int.parse(state.pathParameters['id']!),
          siteId: int.parse(state.pathParameters['siteId']!),
        ),
      ),
    ],
  );

  ref.onDispose(() {
    notifier.dispose();
    router.dispose();
  });

  return router;
});
