import 'package:material_ui/material_ui.dart';

import '../../../core/platform/android_playback_links.dart';
import '../../../shared/ui/app_notice.dart';

/// Android owns the user's default handlers. Never mirror them in preferences.
ListTile androidLinkSettings(
  BuildContext context,
  AndroidPlaybackLinks links,
) => ListTile(
  title: const Text('用哔帆打开 B 站链接'),
  subtitle: _AssociationStatus(links),
  trailing: const Icon(Icons.open_in_new),
  onTap: () async {
    final opened = await links.openSettings();
    if (context.mounted && !opened) {
      showAppNotice(context, '请在系统应用设置中打开哔帆的“默认打开”页面');
    }
  },
);

class _AssociationStatus extends StatefulWidget {
  const _AssociationStatus(this.links);
  final AndroidPlaybackLinks links;

  @override
  State<_AssociationStatus> createState() => _AssociationStatusState();
}

class _AssociationStatusState extends State<_AssociationStatus>
    with WidgetsBindingObserver {
  late Future<int?> _count = widget.links.associatedCount();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      setState(() {
        _count = widget.links.associatedCount();
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<int?>(
    future: _count,
    builder: (_, snapshot) => Text(switch (snapshot.data) {
      null => '前往系统设置，管理默认打开方式。',
      0 => '在系统中开启“打开支持的链接”并添加域名。若已关联其他应用，请先解除关联。',
      final count => '已关联 $count 个域名，前往系统设置管理。',
    }),
  );
}
