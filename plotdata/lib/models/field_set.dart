class FieldSet {
  final int? id;
  final String name;
  final String createdAt;
  final String? deletedAt;

  /// Short label — a word such as "Canopy" or "Basal" — used where the full set
  /// name will not fit: site titles and report headings. Optional; [label]
  /// falls back to [name] when it is blank.
  final String? shortCode;

  /// When true, the same species may be recorded more than once in a site with
  /// identical values. Needed by surveys that record *individual trees* (canopy
  /// intersect, tree density), where two trees of one species in one quadrat
  /// are a legitimately identical row rather than a double entry.
  final bool allowRepeats;

  const FieldSet({
    this.id,
    required this.name,
    this.createdAt = '',
    this.deletedAt,
    this.shortCode,
    this.allowRepeats = false,
  });

  /// What to show when space is tight: the short code if one is set, else the
  /// full name.
  String get label =>
      (shortCode?.trim().isNotEmpty ?? false) ? shortCode!.trim() : name;

  factory FieldSet.fromMap(Map<String, dynamic> map) => FieldSet(
        id: map['id'] as int?,
        name: map['name'] as String,
        createdAt: map['created_at'] as String,
        deletedAt: map['deleted_at'] as String?,
        shortCode: map['short_code'] as String?,
        allowRepeats: (map['allow_repeats'] as int? ?? 0) == 1,
      );

  Map<String, dynamic> toMap() => {
        if (id != null) 'id': id,
        'name': name,
        'created_at': createdAt,
        if (deletedAt != null) 'deleted_at': deletedAt,
        'short_code': shortCode,
        'allow_repeats': allowRepeats ? 1 : 0,
      };
}
