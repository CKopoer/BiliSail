import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/network/api_requests.dart';
import '../../../shared/ui/app_dialog.dart';
import '../application/auth_controller.dart';

Future<void> confirmSignOut(BuildContext context, WidgetRef ref) async {
  final auth = ref.read(authControllerProvider);
  if (!auth.isSignedIn || ModalRoute.of(context)?.isCurrent == false) return;
  final epoch = ref.read(sessionEpochProvider)();
  final confirmed = await showAppDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      scrollable: true,
      title: const Text('退出当前账号？'),
      content: const Text('退出后将切换为游客模式。'),
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.pop(dialog, false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialog, true),
          child: const Text('确认退出'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;
  final current = ref.read(authControllerProvider);
  if (!current.isSignedIn ||
      current.mid != auth.mid ||
      ref.read(sessionEpochProvider)() != epoch) {
    return;
  }
  await ref.read(authControllerProvider.notifier).signOut();
}
