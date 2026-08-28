import 'package:flutter_test/flutter_test.dart';
import 'package:plotdata/repositories/species_repository.dart';

import 'helpers/test_db.dart';

void main() {
  initTestDb();

  late TestDb testDb;
  late int listId;
  late int otherListId;

  Map<String, dynamic> sp(String full, {String? common, String? family}) {
    final parts = full.split(' ');
    return {
      'genus': parts.first,
      'species_epithet': parts.length > 1 ? parts[1] : null,
      'full_name': full,
      'common_name': common,
      'family': family,
      'establishment_means': null,
      'weed_category': null,
      'national_status': null,
      'state_status': null,
    };
  }

  setUp(() async {
    testDb = TestDb();
    await testDb.create();
    listId = await SpeciesRepository.instance.importNamedList(
      name: 'Townsville',
      sourceFile: 'townsville.csv',
      species: [
        sp('Corymbia clarksoniana', common: 'Clarkson\'s Bloodwood',
            family: 'Myrtaceae'),
        sp('Alphitonia excelsa', common: 'Red Ash', family: 'Rhamnaceae'),
        sp('Melaleuca viridiflora', family: 'Myrtaceae'),
      ],
    );
    otherListId = await SpeciesRepository.instance.importNamedList(
      name: 'NSW Plants',
      species: [sp('Banksia serrata', family: 'Proteaceae')],
    );
  });

  tearDown(() async {
    await testDb.dispose();
  });

  test('returns every row of the list, A to Z by scientific name', () async {
    final rows = await SpeciesRepository.instance.getSpeciesForList(listId);
    expect(rows.map((r) => r['full_name']), [
      'Alphitonia excelsa',
      'Corymbia clarksoniana',
      'Melaleuca viridiflora',
    ]);
  });

  test('carries the columns the viewer shows', () async {
    final rows = await SpeciesRepository.instance.getSpeciesForList(listId);
    final alphitonia =
        rows.firstWhere((r) => r['full_name'] == 'Alphitonia excelsa');
    expect(alphitonia['common_name'], 'Red Ash');
    expect(alphitonia['family'], 'Rhamnaceae');
    // A row with no common name is still returned, just with a null.
    final melaleuca =
        rows.firstWhere((r) => r['full_name'] == 'Melaleuca viridiflora');
    expect(melaleuca['common_name'], isNull);
  });

  test('does not leak rows from another list', () async {
    final rows = await SpeciesRepository.instance.getSpeciesForList(listId);
    expect(rows.map((r) => r['full_name']), isNot(contains('Banksia serrata')));
    final other =
        await SpeciesRepository.instance.getSpeciesForList(otherListId);
    expect(other.single['full_name'], 'Banksia serrata');
  });

  test('an empty or unknown list yields no rows rather than throwing',
      () async {
    expect(await SpeciesRepository.instance.getSpeciesForList(999999), isEmpty);
  });
}
