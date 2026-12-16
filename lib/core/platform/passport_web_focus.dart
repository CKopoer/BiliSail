import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_all/webview_all.dart';
import 'package:webview_all_android/webview_all_android.dart';

/// Keep the page, form contents and authentication state in the native view.
/// Only an explicit action in the topmost dialog may transfer focus to it.
class PassportWebFocus extends StatefulWidget {
  const PassportWebFocus({
    super.key,
    required this.controller,
    this.messagePage = false,
  });
  final bool messagePage;

  final WebViewController controller;

  @override
  State<PassportWebFocus> createState() => _PassportWebFocusState();
}

class _PassportWebFocusState extends State<PassportWebFocus> {
  static const _channel = MethodChannel('bilisail/passport_web_focus');
  bool _pending = false;
  bool _failed = false;

  Future<void> _focusPage() async {
    if (_pending || ModalRoute.isCurrentOf(context) != true) return;
    _pending = true;
    final controller = widget.controller.platform;
    var focused = false;
    try {
      if (controller is AndroidWebViewController) {
        focused =
            await _channel
                .invokeMethod<bool>('focus', controller.webViewIdentifier)
                .timeout(const Duration(seconds: 2)) ==
            true;
      }
    } on MissingPluginException {
      // Versions without native focus support still allow returning to QR.
    } on PlatformException {
      // Do not print native errors or the web view's identity.
    } on TimeoutException {
      // Leave retry under user control.
    } finally {
      _pending = false;
    }
    if (!mounted ||
        ModalRoute.isCurrentOf(context) != true ||
        !identical(controller, widget.controller.platform)) {
      return;
    }
    setState(() => _failed = !focused);
  }

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Text(
          widget.messagePage
              ? (_failed ? '网页未获得焦点，请重试' : '使用方向键浏览，按返回键退出。')
              : _failed
              ? '网页未获得焦点。可重试或按返回键改用扫码。'
              : '进入网页后使用方向键，按返回键退出。若网页需要触摸，可改用扫码。',
        ),
      ),
      const SizedBox(width: 8),
      OutlinedButton(
        onPressed: _focusPage,
        child: Text(_failed ? '重试' : '进入网页'),
      ),
    ],
  );
}
