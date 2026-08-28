import 'package:flutter_test/flutter_test.dart';
import 'package:plotdata/models/plot.dart';
import 'package:plotdata/models/project.dart';
import 'package:plotdata/repositories/field_set_repository.dart';
import 'package:plotdata/repositories/plot_repository.dart';
import 'package:plotdata/repositories/project_repository.dart';

import 'helpers/test_db.dart';

void main() {
  initTestDb();

  late TestDb testDb;
  late int projectId;

  setUp(() async {
    testDb = TestDb();
    await testDb.create();
    projectId = await ProjectRepository.instance.insertProject(
      const Project(projectName: 'P1', plotSourceSystem: 'SMASH'),
    );
  });

  tearDown(() async {
    await testDb.dispose();
  });

  test('duplicate live site number in same project throws DuplicateSiteException',
      () async {
    await PlotRepository.instance
        .insertPlot(Plot(projectId: projectId, siteNumber: 'S1'));
    expect(
      () => PlotRepository.instance
          .insertPlot(Plot(projectId: projectId, siteNumber: 'S1')),
      throwsA(isA<DuplicateSiteException>()),
    );
  });

  test('recreating a soft-deleted site number succeeds', () async {
    final id = await PlotRepository.instance
        .insertPlot(Plot(projectId: projectId, siteNumber: 'S1'));
    await PlotRepository.instance.deletePlot(id);

    final newId = await PlotRepository.instance
        .insertPlot(Plot(projectId: projectId, siteNumber: 'S1'));
    expect(newId, greaterThan(0));

    final plots = await PlotRepository.instance.getPlotsForProject(projectId);
    expect(plots, hasLength(1));
    expect(plots.single.siteNumber, 'S1');
  });

  test('same site number in a different project succeeds', () async {
    final otherProjectId = await ProjectRepository.instance.insertProject(
      const Project(projectName: 'P2', plotSourceSystem: 'SMASH'),
    );
    await PlotRepository.instance
        .insertPlot(Plot(projectId: projectId, siteNumber: 'S1'));
    final id = await PlotRepository.instance
        .insertPlot(Plot(projectId: otherProjectId, siteNumber: 'S1'));
    expect(id, greaterThan(0));
  });

  test('site latitude/longitude round-trip through the database', () async {
    final id = await PlotRepository.instance.insertPlot(Plot(
      projectId: projectId,
      siteNumber: 'S1',
      latitude: -35.123456,
      longitude: 149.987654,
    ));
    final plot = await PlotRepository.instance.getPlotById(id);
    expect(plot, isNotNull);
    expect(plot!.latitude, -35.123456);
    expect(plot.longitude, 149.987654);
  });

  test('site coordinates default to null when none captured', () async {
    final id = await PlotRepository.instance
        .insertPlot(Plot(projectId: projectId, siteNumber: 'S2'));
    final plot = await PlotRepository.instance.getPlotById(id);
    expect(plot!.latitude, isNull);
    expect(plot.longitude, isNull);
  });

  // The same behaviour migration_v17_test proves on an upgraded file, checked
  // here on a schema built fresh by createSchema — the two are separate code
  // paths and only this one runs on a new install.
  group('field set per site', () {
    late int canopyId;
    late int basalId;

    setUp(() async {
      canopyId =
          await FieldSetRepository.instance.createFieldSet('Canopy intersect');
      basalId = await FieldSetRepository.instance.createFieldSet('Basal area');
    });

    test('one site name may repeat, once per field set', () async {
      final a = await PlotRepository.instance.insertPlot(
          Plot(projectId: projectId, siteNumber: 'T1', fieldSetId: canopyId));
      final b = await PlotRepository.instance.insertPlot(
          Plot(projectId: projectId, siteNumber: 'T1', fieldSetId: basalId));
      expect(a, isNot(b));
      expect(await PlotRepository.instance.getPlotsForProject(projectId),
          hasLength(2));
    });

    test('the same name under the same set is still a duplicate', () async {
      await PlotRepository.instance.insertPlot(
          Plot(projectId: projectId, siteNumber: 'T1', fieldSetId: canopyId));
      expect(
        () => PlotRepository.instance.insertPlot(
            Plot(projectId: projectId, siteNumber: 'T1', fieldSetId: canopyId)),
        throwsA(isA<DuplicateSiteException>()),
      );
    });

    test('a named site still collides with a field-set-less one of that name',
        () async {
      // COALESCE(field_set_id, -1) is what stops the null side being treated as
      // distinct from every other null.
      await PlotRepository.instance
          .insertPlot(Plot(projectId: projectId, siteNumber: 'T1'));
      expect(
        () => PlotRepository.instance
            .insertPlot(Plot(projectId: projectId, siteNumber: 'T1')),
        throwsA(isA<DuplicateSiteException>()),
      );
      // But one carrying a set is a different site.
      final id = await PlotRepository.instance.insertPlot(
          Plot(projectId: projectId, siteNumber: 'T1', fieldSetId: canopyId));
      expect(id, greaterThan(0));
    });

    test('field set round-trips, and updatePlot preserves it', () async {
      final id = await PlotRepository.instance.insertPlot(Plot(
        projectId: projectId,
        siteNumber: 'T1',
        fieldSetId: canopyId,
        mandatorySuspended: true,
      ));
      var plot = await PlotRepository.instance.getPlotById(id);
      expect(plot!.fieldSetId, canopyId);
      expect(plot.mandatorySuspended, isTrue);

      // An ordinary details edit must not silently drop either.
      await PlotRepository.instance.updatePlot(Plot(
        id: id,
        projectId: projectId,
        siteNumber: 'T1',
        surveyor: 'A. Mitchell',
        fieldSetId: plot.fieldSetId,
        mandatorySuspended: plot.mandatorySuspended,
      ));
      plot = await PlotRepository.instance.getPlotById(id);
      expect(plot!.surveyor, 'A. Mitchell');
      expect(plot.fieldSetId, canopyId);
      expect(plot.mandatorySuspended, isTrue);
    });
  });
}
