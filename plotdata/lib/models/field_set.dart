class FieldSet {
  final int? id;
  final String name;
  final String createdAt;
  final String? deletedAt;

  const FieldSet({
    this.id,
    required this.name,
    this.createdAt = '',
    this.deletedAt,
  });

  factory FieldSet.fromMap(Map<String, dynamic> map) => FieldSet(
        id: map['id'] as int?,
        name: map['name'] as String,
        createdAt: map['created_at'] as String,
        deletedAt: map['deleted_at'] as String?,
      );

  Map<String, dynamic> toMap() => {
        if (id != null) 'id': id,
        'name': name,
        'created_at': createdAt,
        if (deletedAt != null) 'deleted_at': deletedAt,
      };
}
