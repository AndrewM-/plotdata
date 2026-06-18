import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/crash_log_service.dart';

/// Shows the last 50 crash-log lines in a copyable dialog.
/// Shared by the home screen and the About screen.
Future<void> showCrashLogDialog(BuildContext context) async {
  final path = await CrashLogService.instance.getCrashLogPath();
  final file = File(path);
  final String content;
  if (!file.existsSync()) {
    content = 'No errors recorded.';
  } else {
    final lines = await file.readAsLines();
    final last50 = lines.length > 50 ? lines.sublist(lines.length - 50) : lines;
    content = last50.join('\n');
  }
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Crash Log'),
      content: SingleChildScrollView(
        child: SelectableText(
          content,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Clipboard.setData(ClipboardData(text: content)),
          child: const Text('Copy all'),
        ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}
