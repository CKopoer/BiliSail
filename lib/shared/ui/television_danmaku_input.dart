import 'package:material_ui/material_ui.dart';

import 'television_text_field.dart';

/// IME completion only updates the draft. Sending always requires activating
/// the adjacent action, which also owns busy and uncertain delivery states.
class TelevisionDanmakuInput extends StatelessWidget {
  const TelevisionDanmakuInput({
    super.key,
    required this.controller,
    required this.signedIn,
    required this.busy,
    required this.stillCurrent,
  });

  final TextEditingController controller;
  final bool signedIn, busy;
  final bool Function() stillCurrent;

  @override
  Widget build(BuildContext context) => busy
      ? const Text('正在发送…', maxLines: 1)
      : TelevisionTextField(
          autofocus: true,
          label: signedIn ? '编辑弹幕（最多 100 字）' : '登录后发送弹幕',
          controller: controller,
          stillCurrent: stillCurrent,
        );
}
