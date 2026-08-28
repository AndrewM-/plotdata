/// One field set offered at site level within a project, and its position in
/// report order.
///
/// The row's *presence* is the switch: a field set with no row here is not
/// offered when creating a site in this project. That is what keeps a NSW
/// scheme out of a Queensland project — the device-wide list of field sets
/// stays shared, but each project draws from its own subset.
class ProjectFieldSet {
  final int? id;
  final int projectId;
  final int fieldSetId;

  /// Position in the report. Sites are grouped by this after their site name,
  /// so surveys collected in any order at a site still report consistently.
  final int reportOrder;

  final String createdAt;

  const ProjectFieldSet({
    this.id,
    required this.projectId,
    required this.fieldSetId,
    required this.reportOrder,
    this.createdAt = '',
  });

  factory ProjectFieldSet.fromMap(Map<String, dynamic> map) => ProjectFieldSet(
        id: map['id'] as int?,
        projectId: map['project_id'] as int,
        fieldSetId: map['field_set_id'] as int,
        reportOrder: map['report_order'] as int,
        createdAt: map['created_at'] as String? ?? '',
      );

  Map<String, dynamic> toMap() => {
        if (id != null) 'id': id,
        'project_id': projectId,
        'field_set_id': fieldSetId,
        'report_order': reportOrder,
        'created_at': createdAt,
      };
}
