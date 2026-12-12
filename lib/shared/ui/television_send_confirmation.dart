import 'package:material_ui/material_ui.dart';

import 'app_dialog.dart';

/// A saved edit is a draft. Only a second, deliberate action can send it.
Future<bool> confirmTelevisionSend(
  BuildContext context, {
  required String title,
  required String summary,
}) async =>
    await showAppDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(title),
        scrollable: true,
        content: Text(summary),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(dialog),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('确认发送'),
          ),
        ],
      ),
    ) ==
    true;
