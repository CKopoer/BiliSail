import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/network/api_requests.dart';
import '../../core/platform/external_links.dart';
import '../../core/presentation/workspace_activity.dart';
import '../../domain/app_failure.dart';
import '../../domain/content_link.dart';
import '../../domain/request_cancellation.dart';
import '../application/bilibili_link_resolver.dart';
import 'app_notice.dart';

/// Supplied by the workspace so dialogs and detached views share its router.
final workspaceContentLinksProvider = Provider<WorkspaceContentLinks?>(
  (ref) => null,
);

final class WorkspaceContentLinks {
  WorkspaceContentLinks(this.navigate);
  final ValueChanged<String> navigate;
  RequestCancellation? _pending;

  void cancelPending() {
    _pending?.cancel();
    _pending = null;
  }
}

class WorkspaceLinkScope extends InheritedWidget {
  const WorkspaceLinkScope({
    super.key,
    required this.openBackground,
    required super.child,
  });

  final ValueChanged<Uri>? openBackground;
  static final _backgroundKey = Object();

  static ValueChanged<Uri>? _backgroundOpener(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<WorkspaceLinkScope>()
      ?.openBackground;

  static bool get openingInBackground => Zone.current[_backgroundKey] != null;

  static VoidCallback? backgroundOpen(
    BuildContext context,
    VoidCallback? open,
  ) {
    final background = _backgroundOpener(context);
    if (background == null || open == null) return null;
    // Reuse the link's route builder, including asynchronous queue capture.
    return () => runZoned(open, zoneValues: {_backgroundKey: background});
  }

  static GestureTapUpCallback? middleClick(
    BuildContext context,
    VoidCallback? open,
  ) {
    final background = backgroundOpen(context, open);
    if (background == null) return null;
    return (details) {
      if (details.kind == PointerDeviceKind.mouse) background();
    };
  }

  @override
  bool updateShouldNotify(WorkspaceLinkScope oldWidget) =>
      openBackground != oldWidget.openBackground;
}

extension WorkspaceLinkNavigation on BuildContext {
  Future<void> openBilibiliLink(
    Uri target, {
    Future<bool> Function(Uri)? openExternal,
    RequestCancellation? cancellation,
    bool Function()? isCurrent,
    bool dismissPopup = false,
    String failureMessage = '无法打开链接，请稍后重试',
  }) async {
    if (!mounted || !WorkspaceActivity.isActive(this)) return;
    final container = ProviderScope.containerOf(this, listen: false);
    final links = container.read(workspaceContentLinksProvider);
    final router = GoRouter.maybeOf(this);
    final navigate =
        links?.navigate ?? (router == null ? null : openWorkspaceLink);
    final pending = cancellation ?? RequestCancellation();
    links?.cancelPending();
    links?._pending = pending;
    final route = ModalRoute.of(this);
    final routerChanges = router?.routeInformationProvider;
    final sessionEpoch = container.read(sessionEpochProvider);
    final epoch = sessionEpoch();
    bool current() =>
        mounted &&
        !pending.isCancelled &&
        WorkspaceActivity.isActive(this) &&
        (route?.isCurrent ?? true) &&
        sessionEpoch() == epoch &&
        (isCurrent?.call() ?? true);

    var opened = false;
    try {
      if (navigate != null && current()) {
        routerChanges?.addListener(pending.cancel);
        final String? location;
        try {
          location = await container
              .read(bilibiliLinkResolverProvider)
              .resolve(target, pending);
        } finally {
          routerChanges?.removeListener(pending.cancel);
        }
        if (!current()) return;
        if (location != null) {
          if (dismissPopup &&
              !WorkspaceLinkScope.openingInBackground &&
              route is PopupRoute) {
            route.navigator?.pop();
          }
          navigate(_refreshContentLink(location));
          return;
        }
      }
      if (!current() ||
          WorkspaceLinkScope.openingInBackground ||
          !isAllowedWebLink(target)) {
        return;
      }
      final fallback = container.read(webLinkOpenerProvider);
      opened = await (openExternal ?? fallback)(target);
    } on AppFailure catch (error) {
      if (current() && error.kind != AppFailureKind.cancelled) {
        showAppNotice(this, error.message);
      }
      return;
    } on PlatformException {
      opened = false;
    } finally {
      if (identical(links?._pending, pending)) links?._pending = null;
    }
    if (current() && !opened) showAppNotice(this, failureMessage);
  }

  void openWorkspaceLink(String location) {
    final background =
        Zone.current[WorkspaceLinkScope._backgroundKey] as ValueChanged<Uri>?;
    if (background != null) {
      background(Uri.parse(location));
    } else {
      go(location);
    }
  }
}

/// Repeated clicks on a retained page must reapply a comment or seek intent.
String _refreshContentLink(String location) {
  final uri = Uri.parse(location);
  final link = ContentLink.fromUri(uri);
  if (link.comment == null && link.position == null && link.page == null) {
    return location;
  }
  return uri
      .replace(
        queryParameters: {
          ...uri.queryParameters,
          'message_request': '${DateTime.now().microsecondsSinceEpoch}',
        },
      )
      .toString();
}
