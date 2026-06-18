class PhotoRecord {
  final int? id;
  final int parentId;
  final String filePath;
  final String createdAt;
  final String? deletedAt;
  final double? latitude;
  final double? longitude;

  const PhotoRecord({
    this.id,
    required this.parentId,
    required this.filePath,
    required this.createdAt,
    this.deletedAt,
    this.latitude,
    this.longitude,
  });

  factory PhotoRecord.fromMap(
    Map<String, dynamic> map, {
    required String parentKey,
  }) =>
      PhotoRecord(
        id: map['id'] as int?,
        parentId: map[parentKey] as int,
        filePath: map['file_path'] as String,
        createdAt: map['created_at'] as String,
        deletedAt: map['deleted_at'] as String?,
        latitude: map['latitude'] as double?,
        longitude: map['longitude'] as double?,
      );
}
