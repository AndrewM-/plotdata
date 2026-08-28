import 'models/field_set.dart';

/// How a site is labelled once a project records several survey types under one
/// site name.
///
/// A Queensland Secondary Regional Ecosystem transect produces four sites
/// called "T1" — canopy intersect, tree density, basal area and groundcover —
/// so the site number alone no longer identifies which survey you are looking
/// at. The field set's short code disambiguates it.
///
/// This is derived at render time and deliberately never written into
/// `site_number`: the stored value stays clean for export, and renaming a field
/// set cannot strand old sites with a stale title.
String siteTitle(String siteNumber, FieldSet? fieldSet) {
  final suffix = fieldSet?.label.trim() ?? '';
  if (suffix.isEmpty) return siteNumber;
  return '$siteNumber — $suffix';
}
