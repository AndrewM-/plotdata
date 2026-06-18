import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class CrashLogService {
  CrashLogService._();
  static final CrashLogService instance = CrashLogService._();

  Future<String> getCrashLogPath() async {
    final dir = await getApplicationDocumentsDirectory();
    return p.join(dir.path, 'plotdata_crash.log');
  }

  Future<void> logError(
      String context, dynamic error, StackTrace? stackTrace) async {
    try {
      final path = await getCrashLogPath();
      final file = File(path);
      final timestamp = DateTime.now().toUtc().toIso8601String();
      final buf = StringBuffer();
      buf.writeln('[$timestamp] [$context] ${error.toString()}');
      if (stackTrace != null) {
        buf.writeln(stackTrace.toString());
      }
      buf.writeln('---');
      await file.writeAsString(buf.toString(), mode: FileMode.append);
    } catch (_) {
      // swallow errors in the logger itself to avoid recursion
    }
  }

  Future<void> logInfo(String context, String message) async {
    try {
      final path = await getCrashLogPath();
      final file = File(path);
      final timestamp = DateTime.now().toUtc().toIso8601String();
      await file.writeAsString(
        '[$timestamp] [INFO] [$context] $message\n---\n',
        mode: FileMode.append,
      );
    } catch (_) {}
  }
}
