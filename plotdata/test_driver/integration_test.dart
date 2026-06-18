import 'dart:io';

import 'package:integration_test/integration_test_driver_extended.dart';

/// Driver for the screenshot integration test.
///
/// Run with:
///   flutter drive \
///     --driver=test_driver/integration_test.dart \
///     --target=integration_test/screenshot_test.dart \
///     -d DEVICE_ID
///
/// Each `binding.takeScreenshot(name)` call in the target lands here and is
/// written to `screenshots/<name>.png` in the project root. Crop/annotate the
/// PNGs by hand afterwards (a red oval/arrow on the control), then copy the
/// final images into `assets/docs/images/`.
Future<void> main() async {
  await integrationDriver(
    onScreenshot: (String name, List<int> bytes,
        [Map<String, Object?>? args]) async {
      final dir = Directory('screenshots');
      if (!dir.existsSync()) dir.createSync(recursive: true);
      File('screenshots/$name.png').writeAsBytesSync(bytes);
      return true;
    },
  );
}
