import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../core/platform/android_device.dart';
import '../core/logging/core_diagnostic_log.dart';
import '../core/presentation/app_image_provider.dart';
import '../core/presentation/television_focus_outline.dart';
import '../core/presentation/television_scope.dart';
import '../features/settings/domain/app_settings.dart';
import '../shared/ui/app_dialog.dart';
import '../shared/ui/app_notice.dart';
import '../shared/ui/app_network_image.dart';

enum AndroidLayout { standard, television, ask }

AndroidLayout resolveAndroidLayout(
  AndroidInterfaceMode preference,
  AndroidCapabilities? device,
) {
  if (preference == AndroidInterfaceMode.television) {
    return AndroidLayout.television;
  }
  if (preference == AndroidInterfaceMode.standard || device == null) {
    return AndroidLayout.standard;
  }
  if (device.leanback || device.television) return AndroidLayout.television;
  return device.touchscreen ? AndroidLayout.standard : AndroidLayout.ask;
}

class AndroidInterfaceHost extends StatefulWidget {
  const AndroidInterfaceHost({
    super.key,
    required this.device,
    this.diagnostics,
    this.onEconomyChanged,
    this.ready = true,
    required this.navigatorKey,
    required this.settings,
    required this.save,
    required this.isRoot,
    required this.child,
  });

  final ValueListenable<AndroidCapabilities?>? device;
  final CoreDiagnosticLog? diagnostics;
  final ValueChanged<bool>? onEconomyChanged;
  final bool ready;
  final GlobalKey<NavigatorState> navigatorKey;
  final AppSettings settings;
  final Future<void> Function(AndroidInterfaceMode) save;
  final bool Function() isRoot;
  final Widget child;

  @override
  State<AndroidInterfaceHost> createState() => _AndroidInterfaceHostState();
}

class _AndroidInterfaceHostState extends State<AndroidInterfaceHost>
    with WidgetsBindingObserver {
  AppImageCache? _images;
  bool _economy = false;
  Timer? _pressure;
  int _revision = 0;

  @override
  void didHaveMemoryPressure() {
    // This host also wraps the standard UI on non-Android platforms, where
    // there is no device profile or TV display budget to maintain.
    context
        .getInheritedWidgetOfExactType<AppImageCacheScope>()
        ?.notifier
        ?.trimInactiveImages();
    if (widget.device == null || _layout != AndroidLayout.television) return;
    _pressure?.cancel();
    // Keep the response local to this session and avoid repeated mode changes
    // during a burst of platform memory pressure notifications.
    _pressure = Timer(const Duration(minutes: 2), () {
      if (mounted) setState(() => _pressure = null);
    });
    setState(() {});
  }

  void _updateResources(bool television, bool economy) {
    final cache = AppImageCacheScope.maybeOf(context);
    final revision = ++_revision;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || revision != _revision) return;
      if (!identical(cache, _images)) {
        _images?.setDisplayBudget(television: false, economy: false);
        _images = cache;
      }
      cache?.setDisplayBudget(television: television, economy: economy);
      if (_economy != economy) {
        _economy = economy;
        widget.onEconomyChanged?.call(economy);
      }
      final profile = widget.device?.value;
      if (widget.device == null) return;
      widget.diagnostics?.interfaceProfile(
        origin: _preview != null
            ? InterfaceOrigin.preview
            : widget.settings.androidInterfaceMode ==
                  AndroidInterfaceMode.automatic
            ? InterfaceOrigin.automatic
            : InterfaceOrigin.manual,
        television: television,
        economy: economy,
        memoryPressure: television && _pressure != null,
        api: profile?.api,
        abis: profile?.abis ?? const [],
        lowRam: profile?.lowRam,
      );
    });
  }

  AndroidInterfaceMode? _preview;
  bool _choosing = false;
  bool _offered = false;

  AndroidLayout get _layout => resolveAndroidLayout(
    _preview ?? widget.settings.androidInterfaceMode,
    widget.device?.value,
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.device?.addListener(_changed);
  }

  @override
  void didUpdateWidget(AndroidInterfaceHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_economy && widget.onEconomyChanged != oldWidget.onEconomyChanged) {
      oldWidget.onEconomyChanged?.call(false);
      _economy = false;
    }
    if (widget.device != oldWidget.device) {
      oldWidget.device?.removeListener(_changed);
      widget.device?.addListener(_changed);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pressure?.cancel();
    _images?.setDisplayBudget(television: false, economy: false);
    if (_economy) widget.onEconomyChanged?.call(false);
    widget.device?.removeListener(_changed);
    super.dispose();
  }

  void _changed() => setState(() {});

  bool _offer() {
    if (!widget.ready ||
        _offered ||
        _choosing ||
        !widget.isRoot() ||
        widget.settings.androidInterfaceMode !=
            AndroidInterfaceMode.automatic) {
      return false;
    }
    _offered = true;
    unawaited(_choose(suggestTelevision: true));
    return true;
  }

  Future<void> _choose({bool suggestTelevision = false}) async {
    final overlay = widget.navigatorKey.currentState?.overlay?.context;
    if (overlay == null || _choosing) return;
    setState(() => _choosing = true);
    final original = widget.settings.androidInterfaceMode;
    final focus = FocusManager.instance.primaryFocus;
    try {
      final choice = await showAppDialog<AndroidInterfaceMode>(
        context: overlay,
        requestFocus: true,
        builder: (context) => AlertDialog(
          title: Text(suggestTelevision ? '切换电视模式' : '界面模式'),
          scrollable: true,
          content: SizedBox(
            width: 340,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (mode, icon, title) in const [
                  (AndroidInterfaceMode.television, Icons.tv, '电视模式'),
                  (AndroidInterfaceMode.standard, Icons.smartphone, '普通模式'),
                  (AndroidInterfaceMode.automatic, Icons.devices, '恢复自动识别'),
                ])
                  ListTile(
                    autofocus:
                        mode ==
                        (suggestTelevision
                            ? AndroidInterfaceMode.television
                            : original),
                    leading: Icon(icon),
                    title: Text(title),
                    trailing: mode == original ? const Icon(Icons.check) : null,
                    onTap: () => Navigator.pop(context, mode),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
          ],
        ),
      );
      if (!mounted ||
          !overlay.mounted ||
          choice == null ||
          choice == original ||
          original != widget.settings.androidInterfaceMode) {
        return;
      }
      setState(() => _preview = choice);
      final confirmed = await showAppDialog<bool>(
        context: overlay,
        requestFocus: true,
        builder: (_) => const _ConfirmLayout(),
      );
      if (!mounted ||
          confirmed != true ||
          original != widget.settings.androidInterfaceMode) {
        return;
      }
      try {
        await widget.save(choice);
      } on Object {
        if (mounted && overlay.mounted) {
          showAppNotice(overlay, '界面模式保存失败，已恢复原设置');
        }
      }
    } finally {
      _choosing = false;
      if (mounted) {
        setState(() => _preview = null);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final target = focus?.context;
          if (mounted &&
              !_choosing &&
              focus != null &&
              target != null &&
              target.mounted &&
              focus.canRequestFocus &&
              ModalRoute.of(target)?.isCurrent == true) {
            focus.requestFocus();
          }
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.device == null) {
      if (_images != null || _economy) _updateResources(false, false);
      return widget.child;
    }
    final layout = _layout;
    final television = layout == AndroidLayout.television;
    // A TV running the ordinary layout still needs a way out when the
    // sidebar is hidden or the Android navigation preferences use touch.
    final profile = widget.device?.value;
    final showModeShortcut =
        television ||
        (profile != null &&
            (profile.leanback || profile.television || !profile.touchscreen));
    if (widget.ready &&
        layout == AndroidLayout.ask &&
        !_offered &&
        !_choosing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _layout == AndroidLayout.ask) _offer();
      });
    }
    final economy =
        television &&
        switch (widget.settings.tvResourceMode) {
          TvResourceMode.automatic =>
            profile?.lowRam == true || _pressure != null,
          TvResourceMode.standard => false,
          TvResourceMode.economy => true,
        };
    _updateResources(television, economy);
    return TelevisionScope(
      diagnostics: widget.diagnostics,
      enabled: television,
      showModeShortcut: showModeShortcut,
      abis: profile?.abis ?? const [],
      televisionDisplay:
          profile != null && (profile.television || profile.leanback),
      economy: economy,
      safeInsetPercent: widget.settings.tvSafeInsetPercent,
      chooseMode: _choose,
      offerMode: television ? null : _offer,
      child: Shortcuts(
        shortcuts: showModeShortcut || _choosing
            ? const <ShortcutActivator, Intent>{
                SingleActivator(
                  LogicalKeyboardKey.select,
                  includeRepeats: false,
                ): ActivateIntent(),
                SingleActivator(
                  LogicalKeyboardKey.gameButtonA,
                  includeRepeats: false,
                ): ActivateIntent(),
                SingleActivator(
                  LogicalKeyboardKey.numpadEnter,
                  includeRepeats: false,
                ): ActivateIntent(),
              }
            : const <ShortcutActivator, Intent>{},
        child: TelevisionFocusOutline(
          enabled: showModeShortcut || _choosing,
          child: widget.child,
        ),
      ),
    );
  }
}

class _ConfirmLayout extends StatefulWidget {
  const _ConfirmLayout();

  @override
  State<_ConfirmLayout> createState() => _ConfirmLayoutState();
}

class _ConfirmLayoutState extends State<_ConfirmLayout> {
  int _remaining = 15;
  late final Timer _timer;
  final _keep = FocusNode();

  @override
  void initState() {
    super.initState();
    // A switch can remount the header under the dialog. Wait for its
    // autofocus requests to settle before placing focus on the confirmation.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ModalRoute.isCurrentOf(context) == true) {
        _keep.requestFocus();
      }
    });
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return;
      if (timer.tick >= 15) {
        timer.cancel();
        final route = ModalRoute.of(context);
        if (route != null && route.isActive) {
          Navigator.of(context).removeRoute(route);
        }
      } else {
        setState(() => _remaining = 15 - timer.tick);
      }
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    _keep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('保留新的界面模式？'),
    content: Text('$_remaining 秒后自动恢复原设置'),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, false),
        child: const Text('恢复原设置'),
      ),
      FilledButton(
        focusNode: _keep,
        autofocus: true,
        onPressed: () => Navigator.pop(context, true),
        child: const Text('保留'),
      ),
    ],
  );
}
