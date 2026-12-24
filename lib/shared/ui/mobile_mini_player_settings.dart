import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/platform/picture_in_picture_service.dart';
import '../../core/presentation/television_scope.dart';
import '../../features/settings/domain/app_settings.dart';

class MobileMiniPlayerSettings extends StatefulWidget {
  const MobileMiniPlayerSettings({
    super.key,
    required this.settings,
    required this.onUpdate,
    this.service,
  });

  final AppSettings settings;
  final PictureInPictureService? service;
  final Future<void> Function(AppSettings Function(AppSettings)) onUpdate;

  @override
  State<MobileMiniPlayerSettings> createState() =>
      _MobileMiniPlayerSettingsState();
}

class _MobileMiniPlayerSettingsState extends State<MobileMiniPlayerSettings> {
  late final _support = (widget.service ?? PictureInPictureService.instance)
      .isSupported();

  @override
  Widget build(BuildContext context) {
    if (TelevisionScope.active(context) ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      return const SizedBox.shrink();
    }
    return FutureBuilder<bool>(
      future: _support,
      builder: (context, snapshot) {
        final supported = snapshot.data != false;
        final mode = supported
            ? widget.settings.mobileMiniPlayerMode
            : MobileMiniPlayerMode.inApp;
        return Column(
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('小窗播放方式'),
              subtitle: Text(supported ? '再次打开小窗时生效' : '设备不支持画中画，当前使用应用内小窗'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [Text(mode.label), const Icon(Icons.chevron_right)],
              ),
              onTap: () => _choose(mode, supported),
            ),
            if (mode == MobileMiniPlayerMode.inApp)
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('返回时自动小窗'),
                subtitle: const Text('正在播放时，返回浏览页继续观看'),
                value: widget.settings.autoMiniPlayerOnBack,
                onChanged: (enabled) => widget.onUpdate(
                  (s) => s.copyWith(autoMiniPlayerOnBack: enabled),
                ),
              ),
          ],
        );
      },
    );
  }

  Future<void> _choose(MobileMiniPlayerMode mode, bool supported) async {
    final choice = await showModalBottomSheet<MobileMiniPlayerMode>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('小窗播放方式', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 12),
              for (final option in MobileMiniPlayerMode.values)
                ListTile(
                  selected: mode == option,
                  selectedTileColor: Theme.of(context).colorScheme.primary
                      .withValues(alpha: .09),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  enabled: option == MobileMiniPlayerMode.inApp || supported,
                  leading: Icon(
                    option == MobileMiniPlayerMode.inApp
                        ? Icons.picture_in_picture_alt
                        : Icons.picture_in_picture,
                  ),
                  title: Text(option.label),
                  subtitle: Text(
                    option == MobileMiniPlayerMode.inApp
                        ? '在哔帆内边看边浏览'
                        : supported
                        ? '切到其他应用后，用系统画中画观看'
                        : '当前设备不支持系统画中画',
                  ),
                  trailing: mode == option ? const Icon(Icons.check) : null,
                  onTap: () => Navigator.pop(context, option),
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted ||
        choice == null ||
        choice == widget.settings.mobileMiniPlayerMode) {
      return;
    }
    await widget.onUpdate((s) => s.copyWith(mobileMiniPlayerMode: choice));
  }
}
