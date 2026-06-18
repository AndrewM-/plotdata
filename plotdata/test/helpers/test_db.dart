import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:plotdata/repositories/database_helper.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Call once in each test file's main() before any database use.
/// Routes all sqflite calls through the FFI implementation so repository
/// tests run on the desktop with `flutter test` — no device or emulator.
void initTestDb() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
}

/// A temp-dir .scdb file wired into DatabaseHelper.instance.
/// getApplicationDocumentsDirectory is never hit because a custom path is
/// always set.
class TestDb {
  late Directory _tempDir;
  late String path;

  /// Creates the temp file. With [withSchema] (default) the current schema is
  /// created first via DatabaseHelper.createSchema, mirroring
  /// FileService.createNewScdbFile; the helper's normal open path (including
  /// _migrate) then runs on first database access.
  Future<void> create({bool withSchema = true}) async {
    _tempDir = await Directory.systemTemp.createTemp('plotdata_test_');
    path = p.join(_tempDir.path, 'test.scdb');
    if (withSchema) {
      final db = await databaseFactory.openDatabase(path);
      await DatabaseHelper.createSchema(db);
      await db.close();
    }
    DatabaseHelper.instance.setPath(path);
  }

  Future<void> dispose() async {
    await DatabaseHelper.instance.close();
    DatabaseHelper.instance.setPath(null);
    try {
      _tempDir.deleteSync(recursive: true);
    } catch (_) {
      // Windows may briefly hold a handle on the db file; retry once.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      try {
        _tempDir.deleteSync(recursive: true);
      } catch (_) {}
    }
  }
}
