import 'package:geolocator/geolocator.dart';

/// Single source of truth for a one-shot GPS fix in decimal degrees.
///
/// Used both when attaching coordinates to a photo and when stamping a new
/// site with its location. Returns `(null, null)` whenever location is
/// unavailable or permission is denied — callers treat that as "no fix" and
/// carry on, since coordinates are never mandatory.
class LocationService {
  const LocationService._();

  /// Attempts a high-accuracy current position, falling back to the last known
  /// position, then to `(null, null)`. Never throws.
  static Future<(double?, double?)> currentCoordinates() async {
    try {
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied ||
            permission == LocationPermission.deniedForever) {
          return (null, null);
        }
      }
      if (permission == LocationPermission.deniedForever) return (null, null);

      try {
        final pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            timeLimit: Duration(seconds: 5),
          ),
        );
        return (pos.latitude, pos.longitude);
      } catch (_) {
        final last = await Geolocator.getLastKnownPosition();
        if (last != null) return (last.latitude, last.longitude);
        return (null, null);
      }
    } catch (_) {
      return (null, null);
    }
  }
}
