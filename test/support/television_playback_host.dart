import 'package:bilisail/core/presentation/page_back_scope.dart';
import 'package:bilisail/core/presentation/television_playback_scope.dart';
import 'package:flutter/widgets.dart';

import 'television_test_host.dart';

Widget televisionPlaybackHost(
  Widget child, {
  required ValueNotifier<bool> details,
  required PageBackController back,
}) => withTelevisionScope(
  enabled: true,
  PageBackScope(
    controller: back,
    child: ValueListenableBuilder(
      valueListenable: details,
      child: child,
      builder: (context, shown, page) => TelevisionPlaybackScope(
        showingDetails: shown,
        openPanel: () {},
        toggleDetails: () => details.value = !details.value,
        child: page!,
      ),
    ),
  ),
);
