import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plotdata/models/field_set.dart';
import 'package:plotdata/models/plot.dart';
import 'package:plotdata/models/project.dart';
import 'package:plotdata/providers/database_provider.dart';
import 'package:plotdata/repositories/field_set_repository.dart';
import 'package:plotdata/repositories/plot_repository.dart';
import 'package:plotdata/repositories/project_repository.dart';
import 'package:plotdata/site_title.dart';

import 'helpers/test_db.dart';

void main() {
  initTestDb();

  late TestDb testDb;
  late ProviderContainer container;
  late int projectId;
  late int canopyId;
  late int basalId;

  setUp(() async {
    testDb = TestDb();
    await testDb.create();
    container = ProviderContainer();

    projectId = await ProjectRepository.instance.insertProject(const Project(
      projectName: 'QLD transect',
      plotSourceSystem: 'SMASH',
    ));
    canopyId =
        await FieldSetRepository.instance.createFieldSet('Canopy intersect');
    basalId = await FieldSetRepository.instance.createFieldSet('Basal area');

    await FieldSetRepository.instance.updateFieldSetAttributes(canopyId,
        shortCode: 'Canopy', allowRepeats: true);

    await FieldSetRepository.instance.addFieldDef(
      fieldSetId: canopyId,
      fieldName: 'start',
      fieldLabel: 'Start',
      fieldType: 'double',
      isMandatory: false,
      displayOrder: 0,
    );
    await FieldSetRepository.instance.addFieldDef(
      fieldSetId: basalId,
      fieldName: 'total',
      fieldLabel: 'Total',
      fieldType: 'double',
      isMandatory: false,
      displayOrder: 0,
    );
  });

  tearDown(() async {
    container.dispose();
    await testDb.dispose();
  });

  test('each site resolves the defs of its own field set', () async {
    final canopySite = await PlotRepository.instance.insertPlot(
        Plot(projectId: projectId, siteNumber: 'T1', fieldSetId: canopyId));
    final basalSite = await PlotRepository.instance.insertPlot(
        Plot(projectId: projectId, siteNumber: 'T1', fieldSetId: basalId));

    final canopyDefs = await container
        .read(customFieldDefsForSiteProvider(canopySite).future);
    final basalDefs =
        await container.read(customFieldDefsForSiteProvider(basalSite).future);

    expect(canopyDefs.map((d) => d.fieldName), ['start']);
    expect(basalDefs.map((d) => d.fieldName), ['total']);
  });

  test('a site with no field set has no defs', () async {
    final siteId = await PlotRepository.instance
        .insertPlot(Plot(projectId: projectId, siteNumber: 'B1'));
    expect(
        await container.read(customFieldDefsForSiteProvider(siteId).future),
        isEmpty);
  });

  test('changing the project default leaves a recorded site alone', () async {
    final siteId = await PlotRepository.instance.insertPlot(
        Plot(projectId: projectId, siteNumber: 'T1', fieldSetId: canopyId));

    // The project's default moves on; the site keeps what it was recorded with.
    await ProjectRepository.instance.updateProject(Project(
      id: projectId,
      projectName: 'QLD transect',
      plotSourceSystem: 'SMASH',
      fieldSetId: basalId,
    ));

    final defs =
        await container.read(customFieldDefsForSiteProvider(siteId).future);
    expect(defs.map((d) => d.fieldName), ['start']);
  });

  test('fieldSetForSiteProvider returns the set, with its attributes',
      () async {
    final siteId = await PlotRepository.instance.insertPlot(
        Plot(projectId: projectId, siteNumber: 'T1', fieldSetId: canopyId));
    final set = await container.read(fieldSetForSiteProvider(siteId).future);
    expect(set?.name, 'Canopy intersect');
    expect(set?.shortCode, 'Canopy');
    expect(set?.allowRepeats, isTrue);
  });

  test('a soft-deleted field set yields no set for the site', () async {
    final siteId = await PlotRepository.instance.insertPlot(
        Plot(projectId: projectId, siteNumber: 'T1', fieldSetId: canopyId));
    await FieldSetRepository.instance.deleteFieldSet(canopyId);
    expect(await container.read(fieldSetForSiteProvider(siteId).future), isNull);
  });

  group('siteTitle', () {
    test('appends the short code, falling back to the full name', () {
      const withCode =
          FieldSet(name: 'Canopy intersect', shortCode: 'Canopy');
      const noCode = FieldSet(name: 'Basal area');
      expect(siteTitle('T1', withCode), 'T1 — Canopy');
      expect(siteTitle('T1', noCode), 'T1 — Basal area');
    });

    test('is just the site number when there is no field set', () {
      expect(siteTitle('T1', null), 'T1');
    });

    test('a blank short code does not leave a dangling dash', () {
      const blank = FieldSet(name: 'Basal area', shortCode: '   ');
      expect(siteTitle('T1', blank), 'T1 — Basal area');
    });
  });
}
