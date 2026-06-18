class PlantRecord {
  final int? id;
  final int plotId;
  final String genus;
  final String? speciesEpithet;
  final String fullName;
  final String? customValuesJson;
  final String? notes;
  final String nameConfidence;
  final bool specimenCollected;
  final String createdAt;

  /// True when this record's scientific name matches a listed threatened
  /// species (non-empty national/state status) in the species list. Read-only,
  /// derived from a join in [PlantRecordRepository] — never persisted (it is not
  /// in [toMap]) — so the list/detail can bold the name.
  final bool isThreatened;

  const PlantRecord({
    this.id,
    required this.plotId,
    required this.genus,
    this.speciesEpithet,
    required this.fullName,
    this.customValuesJson,
    this.notes,
    this.nameConfidence = 'Field ID',
    this.specimenCollected = false,
    this.createdAt = '',
    this.isThreatened = false,
  });

  factory PlantRecord.fromMap(Map<String, dynamic> map) => PlantRecord(
        id: map['id'] as int?,
        plotId: map['plot_id'] as int,
        genus: map['genus'] as String,
        speciesEpithet: map['species_epithet'] as String?,
        fullName: map['full_name'] as String,
        customValuesJson: map['custom_values_json'] as String?,
        notes: map['notes'] as String?,
        nameConfidence: (map['name_confidence'] as String?) ?? 'Field ID',
        specimenCollected: (map['specimen_collected'] as int? ?? 0) == 1,
        createdAt: map['created_at'] as String,
        isThreatened: (map['is_threatened'] as int? ?? 0) == 1,
      );

  Map<String, dynamic> toMap() => {
        if (id != null) 'id': id,
        'plot_id': plotId,
        'genus': genus,
        'species_epithet': speciesEpithet,
        'full_name': fullName,
        'custom_values_json': customValuesJson,
        'notes': notes,
        'name_confidence': nameConfidence,
        'specimen_collected': specimenCollected ? 1 : 0,
        'created_at': createdAt,
      };
}
