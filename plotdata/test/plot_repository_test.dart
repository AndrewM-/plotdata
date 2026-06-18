import 'package:flutter_test/flutter_test.dart';
import 'package:plotdata/models/plot.dart';
import 'package:plotdata/models/project.dart';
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
}
