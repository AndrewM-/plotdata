import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plotdata/providers/database_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Session 31: SpeciesEntryModeNotifier.set (used by the recall sheet to flip
/// the entry mode) updates state and persists like toggle().
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('set updates state and persists the preference', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    // Default mode is singleBox; let the async prefs load settle first.
    await Future<void>.delayed(Duration.zero);
    expect(container.read(speciesEntryModeProvider), SpeciesEntryMode.singleBox);

    await container
        .read(speciesEntryModeProvider.notifier)
        .set(SpeciesEntryMode.twoDropdown);

    expect(
        container.read(speciesEntryModeProvider), SpeciesEntryMode.twoDropdown);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('species_entry_mode'), 'twoDropdown');
  });

  test('set to the current mode is a no-op', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await Future<void>.delayed(Duration.zero);

    await container
        .read(speciesEntryModeProvider.notifier)
        .set(SpeciesEntryMode.singleBox);
    expect(container.read(speciesEntryModeProvider), SpeciesEntryMode.singleBox);
  });

  test('a persisted twoDropdown preference is restored on build', () async {
    SharedPreferences.setMockInitialValues(
        {'species_entry_mode': 'twoDropdown'});
    final container = ProviderContainer();
    addTearDown(container.dispose);

    // First read returns the synchronous default; the prefs load then applies.
    container.read(speciesEntryModeProvider);
    await Future<void>.delayed(Duration.zero);
    expect(
        container.read(speciesEntryModeProvider), SpeciesEntryMode.twoDropdown);
  });
}
