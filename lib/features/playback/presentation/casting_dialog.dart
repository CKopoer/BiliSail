import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../core/presentation/television_scope.dart';
import '../../../shared/ui/app_dialog.dart';
import '../../../shared/ui/television_text_field.dart';
import '../application/casting_controller.dart';
import '../domain/casting.dart';

Future<void> showCastingDialog(
  BuildContext context,
  CastingController controller,
) => showAppDialog<void>(
  context: context,
  builder: (context) => CastingDialog(
    controller: controller,
    onConnected: () {
      if (context.mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop();
      }
    },
  ),
);

class CastingDialog extends StatelessWidget {
  const CastingDialog({super.key, required this.controller, this.onConnected});
  final CastingController controller;
  final VoidCallback? onConnected;

  Future<void> _connect(CastDevice device) async {
    if (controller.busy || controller.invalidated) return;
    await controller.connect(device);
    if (!controller.invalidated && controller.selected?.id == device.id) {
      onConnected?.call();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final television = TelevisionScope.active(context);
      final colors = Theme.of(context).colorScheme;
      final devices = controller.devices;
      final selected = controller.selected;
      return Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480, maxHeight: 560),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 8, 8),
                child: Row(
                  children: [
                    Icon(Icons.cast_rounded, color: colors.primary),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        television ? '选择接收设备' : '投屏',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      tooltip: '重新搜索',
                      onPressed: controller.searching || controller.invalidated
                          ? null
                          : controller.search,
                      icon: const Icon(Icons.refresh_rounded),
                    ),
                    IconButton(
                      tooltip: '关闭',
                      autofocus: television,
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              if (controller.searching || controller.busy)
                const LinearProgressIndicator(minHeight: 2),
              if (television && controller.busy) const Text('正在等待接收设备确认…'),
              if (television && controller.message != null)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 4,
                  ),
                  child: Text(
                    controller.message ?? '',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: colors.error),
                  ),
                ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        television
                            ? '请选择同一局域网内已开启 DLNA 的另一台设备。连接成功后本机暂停，遥控指令将发送给该设备。'
                            : '请让电视与本机连接同一局域网，并打开电视的 DLNA 投屏功能。',
                        style: TextStyle(color: colors.onSurfaceVariant),
                      ),
                      const SizedBox(height: 16),
                      _CastAddressField(controller: controller),
                      const SizedBox(height: 16),
                      Text(
                        controller.searching ? '正在搜索设备…' : '可用设备',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 8),
                      if (devices.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 24),
                          child: Text(
                            controller.searching
                                ? '正在寻找附近的电视或播放器'
                                : '未发现设备，可检查电视投屏开关后重新搜索',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: colors.onSurfaceVariant),
                          ),
                        ),
                      for (final device in devices)
                        Card(
                          key: ValueKey(device.id),
                          margin: const EdgeInsets.only(bottom: 8),
                          child: ListTile(
                            leading: Icon(
                              Icons.tv_rounded,
                              color: selected?.id == device.id
                                  ? colors.primary
                                  : colors.onSurfaceVariant,
                            ),
                            title: Text(
                              device.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              television && selected?.id == device.id
                                  ? '已连接 · ${device.controlUri.host}'
                                  : device.controlUri.host,
                            ),
                            trailing: selected?.id == device.id
                                ? Icon(
                                    Icons.check_circle_rounded,
                                    color: colors.primary,
                                  )
                                : const Icon(Icons.chevron_right_rounded),
                            enabled:
                                (television || !controller.busy) &&
                                !controller.invalidated,
                            onTap: () => unawaited(_connect(device)),
                          ),
                        ),
                      if (controller.message case final message?
                          when !television)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Text(
                            message,
                            style: TextStyle(color: colors.error),
                          ),
                        ),
                      if (!television) const SizedBox(height: 8),
                      if (!television)
                        Text(
                          '连接成功后，本机暂停，可在播放器内控制电视。',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colors.onSurfaceVariant),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class _CastAddressField extends StatefulWidget {
  const _CastAddressField({required this.controller});
  final CastingController controller;

  @override
  State<_CastAddressField> createState() => _CastAddressFieldState();
}

class _CastAddressFieldState extends State<_CastAddressField> {
  final _address = TextEditingController();

  void _search() {
    if (!TelevisionScope.active(context)) FocusScope.of(context).unfocus();
    unawaited(widget.controller.search(address: _address.text.trim()));
  }

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = !widget.controller.busy && !widget.controller.invalidated;
    if (TelevisionScope.active(context)) {
      final controller = widget.controller;
      return Row(
        children: [
          Expanded(
            child: TelevisionTextField(
              controller: _address,
              enabled: enabled,
              label: '指定 IP 地址',
              keyboardType: TextInputType.url,
              maxLength: 64,
              stillCurrent: () =>
                  mounted &&
                  widget.controller == controller &&
                  !controller.invalidated,
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            onPressed: enabled ? _search : null,
            child: const Text('按 IP 查找'),
          ),
        ],
      );
    }
    return TextField(
      controller: _address,
      enabled: enabled,
      keyboardType: TextInputType.url,
      textInputAction: TextInputAction.search,
      autocorrect: false,
      enableSuggestions: false,
      onSubmitted: (_) => _search(),
      decoration: InputDecoration(
        labelText: '指定 IP 地址',
        suffixIcon: IconButton(
          tooltip: '按 IP 查找设备',
          onPressed: enabled ? _search : null,
          icon: const Icon(Icons.search_rounded),
        ),
      ),
    );
  }
}
