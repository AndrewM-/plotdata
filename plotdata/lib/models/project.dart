class Project {
  final int? id;
  final String projectName;
  final String plotSourceSystem;
  final String? plotSourceFilename;
  final String? plotSourceCreated;
  final String? notes;
  final String createdAt;
  final int? fieldSetId;
  final int? speciesListId;

  const Project({
    this.id,
    required this.projectName,
    required this.plotSourceSystem,
    this.plotSourceFilename,
    this.plotSourceCreated,
    this.notes,
    this.createdAt = '',
    this.fieldSetId,
    this.speciesListId,
  });

  factory Project.fromMap(Map<String, dynamic> map) => Project(
        id: map['id'] as int?,
        projectName: map['project_name'] as String,
        plotSourceSystem: map['plot_source_system'] as String,
        plotSourceFilename: map['plot_source_filename'] as String?,
        plotSourceCreated: map['plot_source_created'] as String?,
        notes: map['notes'] as String?,
        createdAt: map['created_at'] as String,
        fieldSetId: map['field_set_id'] as int?,
        speciesListId: map['species_list_id'] as int?,
      );

  Map<String, dynamic> toMap() => {
        if (id != null) 'id': id,
        'project_name': projectName,
        'plot_source_system': plotSourceSystem,
        'plot_source_filename': plotSourceFilename,
        'plot_source_created': plotSourceCreated,
        'notes': notes,
        'created_at': createdAt,
        'field_set_id': fieldSetId,
        'species_list_id': speciesListId,
      };
}
