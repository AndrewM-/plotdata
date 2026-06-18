// Screenshot automation for the User Manual.
//
// Boots the real app against a copy of a populated .scdb on the device, walks
// the screens, and saves a full-screen PNG per screen (written to disk by
// test_driver/integration_test.dart). Re-run this whenever the UI changes to
// regenerate the raw screenshots; crop tightly and add a red oval/arrow by hand
// before copying the finals into assets/docs/images/.
//
// Prereqs (see README / getting-started):
//   1. Push a throwaway copy of the data file to the device — NEVER the original:
//        adb shell "cp /storage/emulated/0/plotdata/projects/lake_George.scdb \
//                      /storage/emulated/0/plotdata/projects/lake_George_shots.scdb"
//   2. The test build needs "All files access" to read that shared folder. The
//      reliable recipe (a fresh `flutter drive` installs a debug-signed build and
//      the grant does not survive the signature-changing reinstall):
//        a. flutter run -d DEVICE_ID         # installs the debug build, once
//        b. in the app: About → Storage access → grant   (or:
//           adb shell appops set au.id.andrew.plotdata MANAGE_EXTERNAL_STORAGE allow)
//        c. stop the app, then run the drive below. The reinstall is now
//           incremental (same debug signature) so the grant persists.
//      If the DB can't be opened the test still captures the no-file screens.
//
// Run:
//   flutter drive \
//     --driver=test_driver/integration_test.dart \
//     --target=integration_test/screenshot_test.dart \
//     -d DEVICE_ID
//
// PNGs land in plotdata/screenshots/. A few screens that need multi-step typing
// or a file pick (the column-mapping import, the recall-sheet modes, the
// match-mode menu, the working-name red tint) are listed at the bottom and are
// captured by hand.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:integration_test/integration_test.dart';

import 'package:plotdata/main.dart';
import 'package:plotdata/router.dart';
import 'package:plotdata/providers/database_provider.dart';
import 'package:plotdata/repositories/database_helper.dart';

/// Copy of the populated data file, pushed to the device before the run.
const String kShotsDbPath =
    '/storage/emulated/0/plotdata/projects/lake_George_shots.scdb';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('capture manual screenshots', (tester) async {
    await tester.pumpWidget(const ProviderScope(child: PlotDataApp()));
    await tester.pumpAndSettle();

    // Required once on a real Android device before takeScreenshot works.
    try {
      await binding.convertFlutterSurfaceToImage();
    } catch (_) {
      // Not a real device (or already converted) — screenshots may be blank.
    }
    await tester.pumpAndSettle();

    Future<void> shot(String name) async {
      await tester.pumpAndSettle(const Duration(milliseconds: 400));
      await binding.takeScreenshot(name);
    }

    final container = ProviderScope.containerOf(
      tester.element(find.byType(PlotDataApp)),
      listen: false,
    );

    BuildContext ctx() => rootNavigatorKey.currentContext!;
    Future<void> goTo(String location) async {
      ctx().go(location);
      await tester.pumpAndSettle(const Duration(milliseconds: 600));
    }

    // ── File Hub ──────────────────────────────────────────────────────────────
    await shot('home_screen');

    // ── Open the pushed copy the same way the app does (minus the picker) ──────
    await DatabaseHelper.instance.close();
    DatabaseHelper.instance.setPath(kShotsDbPath);
    container.invalidate(databaseProvider);
    container.read(currentFileProvider.notifier).state = kShotsDbPath;
    await tester.pumpAndSettle(const Duration(milliseconds: 600));

    // Pick a project that actually has a site with records, so the recording
    // screens are not empty. If the DB can't be opened (e.g. the test build
    // lacks all-files access to read the shared folder), skip the data screens
    // but still capture the file-less screens further down.
    int? projectId;
    int? siteId;
    int? recordId;
    try {
      final db = await DatabaseHelper.instance.database;
      final target = await db.rawQuery('''
        SELECT p.project_id AS project_id, p.id AS site_id, r.id AS record_id
        FROM sc_plant_records r
        JOIN sc_plots p ON r.plot_id = p.id
        JOIN sc_projects pr ON p.project_id = pr.id
        WHERE r.deleted_at IS NULL AND p.deleted_at IS NULL AND pr.deleted_at IS NULL
        ORDER BY p.project_id, p.id, r.id
        LIMIT 1
      ''');
      final firstProject = await db.rawQuery(
          'SELECT id FROM sc_projects WHERE deleted_at IS NULL ORDER BY id LIMIT 1');
      projectId = (target.isNotEmpty
          ? target.first['project_id']
          : firstProject.isNotEmpty
              ? firstProject.first['id']
              : null) as int?;
      siteId = target.isNotEmpty ? target.first['site_id'] as int? : null;
      recordId = target.isNotEmpty ? target.first['record_id'] as int? : null;
    } catch (e) {
      debugPrint('Could not open the data file — skipping data screens: $e');
    }

    // ── Projects ───────────────────────────────────────────────────────────────
    await goTo('/projects');
    await shot('project_list');

    if (projectId != null) {
      container.read(currentProjectProvider.notifier).state = projectId;

      // Edit Project — shows the Species-list + Field-set pickers populated.
      await goTo('/projects/$projectId/edit');
      await shot('project_entry');

      // Sites list.
      await goTo('/projects/$projectId/sites');
      await shot('site_list');

      // Export / Report sheet (simple icon tap).
      try {
        await tester.tap(find.byTooltip('Export / Report'));
        await tester.pumpAndSettle(const Duration(milliseconds: 600));
        await shot('site_list_export');
        ctx().pop(); // close the sheet
        await tester.pumpAndSettle();
      } catch (e) {
        debugPrint('site_list_export skipped: $e');
      }

      if (siteId != null) {
        container.read(currentPlotProvider.notifier).state = siteId;

        // New/Edit Site — session chips + voice button.
        await goTo('/projects/$projectId/sites/$siteId/edit');
        await shot('site_entry');

        // Site Detail (single-box entry is the default mode).
        await goTo('/projects/$projectId/sites/$siteId');
        await shot('site_detail_modeb');

        // Populate the Mode B search to show the sectioned results.
        try {
          final box = find.byType(TextField).first;
          await tester.tap(box);
          await tester.enterText(box, 'a');
          await tester.pumpAndSettle(const Duration(milliseconds: 600));
          await shot('species_search_sections');
          await tester.enterText(box, '');
          await tester.pumpAndSettle();
        } catch (e) {
          debugPrint('species_search_sections skipped: $e');
        }

        // Full-screen site number display.
        await goTo('/projects/$projectId/sites/$siteId/display');
        await shot('site_display');
        ctx().go('/projects/$projectId/sites/$siteId');
        await tester.pumpAndSettle(const Duration(milliseconds: 600));

        // Site photo gallery.
        await goTo('/projects/$projectId/sites/$siteId/photos');
        await shot('site_photos');

        // Record Detail.
        if (recordId != null) {
          await goTo('/projects/$projectId/sites/$siteId/records/$recordId');
          await shot('record_detail');
        }
      }
    }

    // ── File-level / global screens ────────────────────────────────────────────
    await goTo('/species-lists');
    await shot('species_lists');

    await goTo('/field-sets');
    await shot('field_sets');

    await goTo('/import-species');
    await shot('species_import_single');

    await goTo('/name-confidence-options');
    await shot('name_confidence_options');

    await goTo('/about');
    await shot('about');
  });
}

// Captured by hand (need multi-step typing, a menu, or a multi-column file pick):
//   home_menu                — File Hub ⋮ overflow open
//   site_detail_modea        — Site Detail after switching to two-dropdown (⚙)
//   match_mode_menu          — the ⚙ Contains/Starts-with menu in the search box
//   working_name_tint        — a red working-name row (needs a working-name record)
//   name_recall_family       — recall sheet (🔍) → Family
//   name_recall_common       — recall sheet → Common name (with a search term)
//   name_recall_status       — recall sheet → Status (threatened/weed list)
//   species_import_mapping    — column-mapping panel after picking a multi-column CSV
