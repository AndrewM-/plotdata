import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:plotdata/models/project.dart';
import 'package:plotdata/repositories/project_repository.dart';
import 'package:plotdata/repositories/species_repository.dart';

import 'helpers/test_db.dart';

/// Reproduces the on-device report: import qry_NSW_Plants.txt as a named list,
/// assign it to a project, type "Euc sal" — expect Eucalyptus saligna.
/// Parsing mirrors SpeciesImportScreen._parseSpecies exactly.
List<Map<String, dynamic>> parse(String content) {
  final out = <Map<String, dynamic>>[];
  for (final raw in content.split(RegExp(r'\r?\n'))) {
    var line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    if (line.length >= 2 && line.startsWith('"') && line.endsWith('"')) {
      line = line.substring(1, line.length - 1).trim();
    }
    if (line.isEmpty) continue;
    final i = line.indexOf(' ');
    out.add({
      'genus': i == -1 ? line : line.substring(0, i),
      'species_epithet': i == -1 ? null : line.substring(i + 1).trim(),
      'full_name': line,
    });
  }
  return out;
}

void main() {
  initTestDb();

  // The file lives in the repo root; flutter test runs from plotdata/.
  final nswFile = File('../qry_NSW_Plants.txt');

  late TestDb testDb;

  setUp(() async {
    testDb = TestDb();
    await testDb.create();
  });

  tearDown(() async {
    await testDb.dispose();
  });

  test('import NSW list then "Euc sal" returns Eucalyptus saligna', () async {
    if (!nswFile.existsSync()) {
      markTestSkipped('qry_NSW_Plants.txt not found at ${nswFile.path}');
      return;
    }
    final bytes = await nswFile.readAsBytes();
    String content;
    try {
      content = utf8.decode(bytes);
    } catch (_) {
      content = latin1.decode(bytes);
    }
    final parsed = parse(content);
    expect(parsed.length, greaterThan(9000));
    expect(parsed.any((s) => s['full_name'] == 'Eucalyptus saligna'), isTrue,
        reason: 'sanity: the file contains Eucalyptus saligna');

    final listId = await SpeciesRepository.instance.importNamedList(
      name: 'qry_NSW_Plants',
      species: parsed,
      sourceFile: 'qry_NSW_Plants.txt',
    );

    final projectId = await ProjectRepository.instance.insertProject(
      const Project(projectName: 'NSW', plotSourceSystem: 'SMASH'),
    );
    await ProjectRepository.instance.updateProject(Project(
      id: projectId,
      projectName: 'NSW',
      plotSourceSystem: 'SMASH',
      createdAt: '',
      speciesListId: listId,
    ));

    final results = await SpeciesRepository.instance.searchSpecies(
      query: 'Euc sal',
      currentProjectId: projectId,
      namedListId: listId,
    );
    final names = [
      ...results.projectMatches,
      ...results.listMatches,
    ].map((r) => r['full_name']).toList();
    expect(names, contains('Eucalyptus saligna'),
        reason: 'got: $names');

    // Match mode: "leu" — contains finds mid-word matches; startsWith only
    // finds species whose name begins with the term.
    Future<List<Object?>> namesFor(SpeciesMatchMode mode, {int cap = 50}) async {
      final r = await SpeciesRepository.instance.searchSpecies(
        query: 'leu',
        currentProjectId: projectId,
        namedListId: listId,
        mode: mode,
        listCap: cap,
      );
      return [...r.projectMatches, ...r.listMatches]
          .map((m) => m['full_name'])
          .toList();
    }

    final containsNames = await namesFor(SpeciesMatchMode.contains);
    final startsWithNames = await namesFor(SpeciesMatchMode.startsWith);
    expect(containsNames.any((n) => (n as String).startsWith('Abutilon leuco')),
        isTrue,
        reason: 'contains should find mid-word "leu"');
    expect(
        startsWithNames.any((n) => (n as String).startsWith('Abutilon leuco')),
        isFalse,
        reason: 'startsWith must not match mid-word "leu"');
    expect(startsWithNames.any((n) => (n as String).startsWith('Leuco')), isTrue,
        reason: 'startsWith should find genus beginning with "Leu"');
  });
}
