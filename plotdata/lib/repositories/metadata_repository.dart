import 'package:sqflite/sqflite.dart';
import 'database_helper.dart';

class MetadataRepository {
  static final MetadataRepository instance = MetadataRepository._();
  MetadataRepository._();

  Future<String?> getSchemaVersion() => getMetadataValue('schema_version');

  Future<String?> getMetadataValue(String key) async {
    final db = await DatabaseHelper.instance.database;
    final rows =
        await db.query('sc_metadata', where: 'key = ?', whereArgs: [key]);
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  Future<void> setMetadataValue(String key, String value) async {
    final db = await DatabaseHelper.instance.database;
    await db.insert(
      'sc_metadata',
      {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }
}
