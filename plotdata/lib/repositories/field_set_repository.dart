import 'dart:convert';

import 'package:sqflite/sqflite.dart';
import '../models/custom_field_def.dart';
import '../models/field_set.dart';
import '../services/crash_log_service.dart';
import '../services/field_set_lookup_service.dart';
import 'database_helper.dart';
import 'database_change_notifier.dart';

class FieldSetRepository {
  FieldSetRepository._();
  static final FieldSetRepository instance = FieldSetRepository._();

  Future<List<FieldSet>> getFieldSets() async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query('sc_field_sets',
        where: 'deleted_at IS NULL', orderBy: 'name ASC');
    return rows.map(FieldSet.fromMap).toList();
  }

  Future<int> createFieldSet(String name) async {
    final db = await DatabaseHelper.instance.database;
    final now = DateTime.now().toUtc().toIso8601String();
    final int id;
    try {
      id = await db.insert('sc_field_sets', {'name': name, 'created_at': now});
    } on DatabaseException catch (e, st) {
      await CrashLogService.instance.logError('createFieldSet', e, st);
      throw DatabaseWriteException(e.toString());
    }
    DatabaseChangeNotifier.instance.notify();
    return id;
  }

  Future<void> renameFieldSet(int id, String name) async {
    final db = await DatabaseHelper.instance.database;
    try {
      await db.update('sc_field_sets', {'name': name},
          where: 'id = ? AND deleted_at IS NULL', whereArgs: [id]);
    } on DatabaseException catch (e, st) {
      await CrashLogService.instance.logError('renameFieldSet', e, st);
      throw DatabaseWriteException(e.toString());
    }
    DatabaseChangeNotifier.instance.notify();
  }

  /// Updates the v17 set-level attributes. [shortCode] is stored null when
  /// blank, so [FieldSet.label] falls back to the full name.
  Future<void> updateFieldSetAttributes(
    int id, {
    required String? shortCode,
    required bool allowRepeats,
  }) async {
    final db = await DatabaseHelper.instance.database;
    final trimmed = shortCode?.trim();
    try {
      await db.update(
        'sc_field_sets',
        {
          'short_code': (trimmed?.isEmpty ?? true) ? null : trimmed,
          'allow_repeats': allowRepeats ? 1 : 0,
        },
        where: 'id = ? AND deleted_at IS NULL',
        whereArgs: [id],
      );
    } on DatabaseException catch (e, st) {
      await CrashLogService.instance
          .logError('updateFieldSetAttributes', e, st);
      throw DatabaseWriteException(e.toString());
    }
    DatabaseChangeNotifier.instance.notify();
  }

  Future<void> deleteFieldSet(int id) async {
    final db = await DatabaseHelper.instance.database;
    final now = DateTime.now().toUtc().toIso8601String();
    try {
      await db.update('sc_field_sets', {'deleted_at': now},
          where: 'id = ? AND deleted_at IS NULL', whereArgs: [id]);
    } on DatabaseException catch (e, st) {
      await CrashLogService.instance.logError('deleteFieldSet', e, st);
      throw DatabaseWriteException(e.toString());
    }
    DatabaseChangeNotifier.instance.notify();
  }

  Future<List<CustomFieldDef>> getDefsForFieldSet(int fieldSetId) async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query(
      'sc_custom_field_defs',
      where: 'field_set_id = ? AND deleted_at IS NULL',
      whereArgs: [fieldSetId],
      orderBy: 'display_order ASC',
    );
    return rows.map(CustomFieldDef.fromMap).toList();
  }

  Future<void> addFieldDef({
    required int fieldSetId,
    required String fieldName,
    required String fieldLabel,
    required String fieldType,
    List<String>? comboItems,
    required bool isMandatory,
    required int displayOrder,
    String? defaultValue,
    bool carryForward = false,
  }) async {
    final db = await DatabaseHelper.instance.database;
    try {
      await db.insert('sc_custom_field_defs', {
        'field_set_id': fieldSetId,
        'field_name': fieldName,
        'field_label': fieldLabel,
        'field_type': fieldType,
        'combo_items': comboItems != null ? jsonEncode(comboItems) : null,
        'is_mandatory': isMandatory ? 1 : 0,
        'display_order': displayOrder,
        'default_value': defaultValue,
        'carry_forward': carryForward ? 1 : 0,
      });
    } on DatabaseException catch (e, st) {
      await CrashLogService.instance.logError('addFieldDef', e, st);
      throw DatabaseWriteException(e.toString());
    }
    DatabaseChangeNotifier.instance.notify();
  }

  /// Replaces a set's fields in place: soft-deletes its current live defs and
  /// inserts [fields] under the *same* set id (so projects assigned to the set
  /// stay linked — no surrogate-key orphaning). Existing record values survive
  /// because they're keyed by `field_name` in `custom_values_json`.
  Future<void> replaceFieldSetDefs(
      int fieldSetId, List<ParsedFieldDef> fields) async {
    final db = await DatabaseHelper.instance.database;
    final now = DateTime.now().toUtc().toIso8601String();
    try {
      await db.transaction((txn) async {
        await txn.update(
          'sc_custom_field_defs',
          {'deleted_at': now},
          where: 'field_set_id = ? AND deleted_at IS NULL',
          whereArgs: [fieldSetId],
        );
        for (var i = 0; i < fields.length; i++) {
          final f = fields[i];
          await txn.insert('sc_custom_field_defs', {
            'field_set_id': fieldSetId,
            'field_name': f.fieldName,
            'field_label': f.label,
            'field_type': f.type,
            'combo_items': f.items != null ? jsonEncode(f.items) : null,
            'is_mandatory': f.mandatory ? 1 : 0,
            'display_order': i,
            'default_value': f.defaultValue,
            'carry_forward': f.carryForward ? 1 : 0,
          });
        }
      });
    } on DatabaseException catch (e, st) {
      await CrashLogService.instance.logError('replaceFieldSetDefs', e, st);
      throw DatabaseWriteException(e.toString());
    }
    DatabaseChangeNotifier.instance.notify();
  }

  /// Updates an existing field def's editable attributes. The `field_name`
  /// (slug) is intentionally *not* changed: record values live in each plant
  /// record's `custom_values_json` keyed by `field_name`, so re-keying would
  /// orphan existing data. Label/type/combo-items/mandatory are all UI-only
  /// concerns (the stored value is always a string), so editing them leaves
  /// existing values untouched.
  Future<void> updateFieldDef({
    required int defId,
    required String fieldLabel,
    required String fieldType,
    List<String>? comboItems,
    required bool isMandatory,
    String? defaultValue,
    bool carryForward = false,
  }) async {
    final db = await DatabaseHelper.instance.database;
    try {
      await db.update(
        'sc_custom_field_defs',
        {
          'field_label': fieldLabel,
          'field_type': fieldType,
          'combo_items': comboItems != null ? jsonEncode(comboItems) : null,
          'is_mandatory': isMandatory ? 1 : 0,
          'default_value': defaultValue,
          'carry_forward': carryForward ? 1 : 0,
        },
        where: 'id = ? AND deleted_at IS NULL',
        whereArgs: [defId],
      );
    } on DatabaseException catch (e, st) {
      await CrashLogService.instance.logError('updateFieldDef', e, st);
      throw DatabaseWriteException(e.toString());
    }
    DatabaseChangeNotifier.instance.notify();
  }

  Future<void> removeFieldDef(int defId) async {
    final db = await DatabaseHelper.instance.database;
    final now = DateTime.now().toUtc().toIso8601String();
    try {
      await db.update('sc_custom_field_defs', {'deleted_at': now},
          where: 'id = ? AND deleted_at IS NULL', whereArgs: [defId]);
    } on DatabaseException catch (e, st) {
      await CrashLogService.instance.logError('removeFieldDef', e, st);
      throw DatabaseWriteException(e.toString());
    }
    DatabaseChangeNotifier.instance.notify();
  }

  Stream<List<FieldSet>> getFieldSetsStream() async* {
    yield await getFieldSets();
    await for (final _ in DatabaseChangeNotifier.instance.changes) {
      yield await getFieldSets();
    }
  }

  Stream<List<CustomFieldDef>> getDefsForFieldSetStream(int fieldSetId) async* {
    yield await getDefsForFieldSet(fieldSetId);
    await for (final _ in DatabaseChangeNotifier.instance.changes) {
      yield await getDefsForFieldSet(fieldSetId);
    }
  }
}
