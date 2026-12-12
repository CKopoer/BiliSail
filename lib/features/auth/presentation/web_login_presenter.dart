import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/passport_web_login.dart';
import '../domain/auth_repository.dart';

typedef WebLoginPresenter = Future<List<LoginCookie>?> Function(BuildContext);

// Keep the ordinary interface unchanged. TV uses the same private browser
// profile and checks all required cookie attributes before loading a page.
final webLoginSupportedProvider = Provider<bool>((ref) => false);
final televisionWebLoginSupportedProvider = Provider<bool>(
  (ref) =>
      defaultTargetPlatform == TargetPlatform.android &&
      passportWebLoginSupportedForPlatform(defaultTargetPlatform),
);

final webLoginPresenterProvider = Provider<WebLoginPresenter>(
  (ref) => (context) async {
    final cookies = await showPassportWebLogin(context);
    return cookies == null
        ? null
        : List<LoginCookie>.unmodifiable([
            for (final cookie in cookies)
              LoginCookie(
                name: cookie.name,
                value: cookie.value,
                domain: cookie.domain,
                path: cookie.path,
                hostOnly: cookie.hostOnly,
                secure: cookie.secure,
                expires: cookie.expires,
              ),
          ]);
  },
);
