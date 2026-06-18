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
      };
}
