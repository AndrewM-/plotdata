// App-wide constants that must be referenced from multiple layers
// (repositories, widgets, screens) without pulling in Flutter.

/// The single "magic" name-confidence value. A *name* (full_name) counts as a
/// working name when **any** non-deleted record using it is flagged with this
/// value (relational, project-scoped) — it is never stored as a species
/// property. Drives the red dropdown tint and the photo-summon action. All
/// other confidence values are plain free text with no special meaning.
const String kWorkingNameConfidence = 'Working name';
