import 'package:flutter_test/flutter_test.dart';
import 'package:plotdata/models/project.dart';
import 'package:plotdata/repositories/field_set_repository.dart';
import 'package:plotdata/repositories/project_field_set_repository.dart';
import 'package:plotdata/repositories/project_repository.dart';

import 'helpers/test_db.dart';

void main() {
  initTestDb();

  late TestDb testDb;
  late int projectId;
  late int otherProjectId;
  late int canopyId;
  late int densityId;
  late int basalId;

  setUp(() async {
    testDb = TestDb();
    await testDb.create();

    projectId = await ProjectRepository.instance.insertProject(const Project(
      projectName: 'QLD transect',
      plotSourceSystem: 'SMASH',
    ));
    otherProjectId = await ProjectRepository.instance.insertProject(
        const Project(projectName: 'NSW job', plotSourceSystem: 'SMASH'));

    canopyId =
        await FieldSetRepository.instance.createFieldSet('Canopy intersect');
    densityId = await FieldSetRepository.instance.createFieldSet('Tree density');
    basalId = await FieldSetRepository.instance.createFieldSet('Basal area');
  });

  tearDown(() async {
    await testDb.dispose();
  });

  test('a project starts with an empty roster', () async {
    expect(
        await ProjectFieldSetRepository.instance.getRoster(projectId), isEmpty);
    expect(await ProjectFieldSetRepository.instance.getRosterFieldSets(projectId),
        isEmpty);
  });

  test('saveRoster stores numbers and reads back in report order', () async {
    await ProjectFieldSetRepository.instance.saveRoster(projectId, {
      basalId: 3,
      canopyId: 1,
      densityId: 2,
    });

    final sets = await ProjectFieldSetRepository.instance
        .getRosterFieldSets(projectId);
    expect(sets.map((s) => s.name),
        ['Canopy intersect', 'Tree density', 'Basal area']);

    final orders =
        await ProjectFieldSetRepository.instance.getReportOrders(projectId);
    expect(orders, {canopyId: 1, densityId: 2, basalId: 3});
  });

  test('rosters are per project — one project cannot see another\'s', () async {
    await ProjectFieldSetRepository.instance
        .saveRoster(projectId, {canopyId: 1});
    await ProjectFieldSetRepository.instance
        .saveRoster(otherProjectId, {basalId: 1});

    final qld = await ProjectFieldSetRepository.instance
        .getRosterFieldSets(projectId);
    final nsw = await ProjectFieldSetRepository.instance
        .getRosterFieldSets(otherProjectId);
    expect(qld.single.name, 'Canopy intersect');
    expect(nsw.single.name, 'Basal area');
  });

  test('saving replaces the roster wholesale, so clearing a number removes it',
      () async {
    await ProjectFieldSetRepository.instance
        .saveRoster(projectId, {canopyId: 1, densityId: 2});
    await ProjectFieldSetRepository.instance
        .saveRoster(projectId, {canopyId: 1});

    final sets = await ProjectFieldSetRepository.instance
        .getRosterFieldSets(projectId);
    expect(sets.map((s) => s.name), ['Canopy intersect']);
  });

  test('tied numbers fall back to alphabetical rather than arbitrary order',
      () async {
    // Deliberately allowed: report_order carries no uniqueness constraint.
    await ProjectFieldSetRepository.instance.saveRoster(projectId, {
      densityId: 2,
      basalId: 2,
      canopyId: 1,
    });

    final sets = await ProjectFieldSetRepository.instance
        .getRosterFieldSets(projectId);
    expect(sets.map((s) => s.name),
        ['Canopy intersect', 'Basal area', 'Tree density']);
  });

  test('a soft-deleted field set drops out of the roster listing', () async {
    await ProjectFieldSetRepository.instance
        .saveRoster(projectId, {canopyId: 1, densityId: 2});
    await FieldSetRepository.instance.deleteFieldSet(densityId);

    final sets = await ProjectFieldSetRepository.instance
        .getRosterFieldSets(projectId);
    expect(sets.map((s) => s.name), ['Canopy intersect']);

    // The raw row survives — deleting a set does not rewrite every project.
    expect(await ProjectFieldSetRepository.instance.getRoster(projectId),
        hasLength(2));
  });

  test('the same field set can hold different numbers in different projects',
      () async {
    await ProjectFieldSetRepository.instance
        .saveRoster(projectId, {canopyId: 1});
    await ProjectFieldSetRepository.instance
        .saveRoster(otherProjectId, {canopyId: 4});

    expect(
        (await ProjectFieldSetRepository.instance.getReportOrders(projectId))[
            canopyId],
        1);
    expect(
        (await ProjectFieldSetRepository.instance
            .getReportOrders(otherProjectId))[canopyId],
        4);
  });

  group('lowestFreeOrder', () {
    test('starts at 1 and fills the first gap', () {
      expect(ProjectFieldSetRepository.lowestFreeOrder([]), 1);
      expect(ProjectFieldSetRepository.lowestFreeOrder([1, 2, 3]), 4);
      expect(ProjectFieldSetRepository.lowestFreeOrder([1, 3]), 2);
      expect(ProjectFieldSetRepository.lowestFreeOrder([2, 3]), 1);
      // Duplicates do not confuse it.
      expect(ProjectFieldSetRepository.lowestFreeOrder([1, 1, 2]), 3);
    });
  });
}
