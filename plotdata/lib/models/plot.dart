class Plot {
  final int? id;
  final int projectId;
  final String siteNumber;
  final String? surveyor;
  final String? surveyDate;
  final String? notes;
  final String createdAt;

  /// Site location in decimal degrees, stamped once at creation as a safeguard
  /// against forgetting to record a point. Null when no GPS fix was available.
  final double? latitude;
  final double? longitude;

  /// When true, the field set's mandatory custom fields are not enforced for
  /// this site, so it can be recorded as a bare species list or photo-only run.
  final bool mandatorySuspended;

  /// The custom field set this site's records use, resolved at creation from
  /// the project's default (or picked from the project's roster). Stored rather
  /// than inherited at read time, so editing the project's default can never
  /// retroactively change the schema an already-recorded site was captured
  /// under. Null only when the project itself has no field set.
  final int? fieldSetId;

  const Plot({
    this.id,
    required this.projectId,
    required this.siteNumber,
    this.surveyor,
    this.surveyDate,
    this.notes,
    this.createdAt = '',
    this.latitude,
    this.longitude,
    this.mandatorySuspended = false,
    this.fieldSetId,
  });

  factory Plot.fromMap(Map<String, dynamic> map) => Plot(
        id: map['id'] as int?,
        projectId: map['project_id'] as int,
        siteNumber: map['site_number'] as String,
        surveyor: map['surveyor'] as String?,
        surveyDate: map['survey_date'] as String?,
        notes: map['notes'] as String?,
        createdAt: map['created_at'] as String,
        latitude: map['latitude'] as double?,
        longitude: map['longitude'] as double?,
        mandatorySuspended: (map['mandatory_suspended'] as int? ?? 0) == 1,
        fieldSetId: map['field_set_id'] as int?,
      );

  Map<String, dynamic> toMap() => {
        if (id != null) 'id': id,
        'project_id': projectId,
        'site_number': siteNumber,
        'surveyor': surveyor,
        'survey_date': surveyDate,
        'notes': notes,
        'created_at': createdAt,
        'latitude': latitude,
        'longitude': longitude,
        'mandatory_suspended': mandatorySuspended ? 1 : 0,
        'field_set_id': fieldSetId,
      };
}
