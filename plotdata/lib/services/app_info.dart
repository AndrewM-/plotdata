import 'package:package_info_plus/package_info_plus.dart';

/// Cached access to the app's version/build info so pubspec.yaml is the
/// single source of truth (no hardcoded version strings).
class AppInfo {
  AppInfo._();
  static final AppInfo instance = AppInfo._();

  PackageInfo? _info;

  Future<PackageInfo?> _load() async {
    if (_info != null) return _info;
    try {
      _info = await PackageInfo.fromPlatform();
    } catch (_) {
      // Platform channel unavailable (e.g. unit tests) — fall back to null.
    }
    return _info;
  }

  /// e.g. "0.2.0"
  Future<String> get version async => (await _load())?.version ?? 'unknown';

  /// e.g. "25"
  Future<String> get buildNumber async => (await _load())?.buildNumber ?? '';

  Future<String> get appName async => (await _load())?.appName ?? 'PlotData';
}
