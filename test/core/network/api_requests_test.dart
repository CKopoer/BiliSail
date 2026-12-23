import 'dart:async';

import 'package:bili_api/bili_api.dart';
import 'package:bilisail/core/network/api_requests.dart';
import 'package:bilisail/domain/app_failure.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('risk guidance distinguishes verification from cooldown', () {
    final verification = mapApiFailure(
      const ApiFailure(
        ApiFailureCategory.rateLimited,
        'search',
        requiresVerification: true,
      ),
    );
    expect(verification.kind, AppFailureKind.rateLimited);
    expect(verification.message, contains('安全验证'));
    final cooldown = mapApiFailure(
      const ApiFailure(
        ApiFailureCategory.rateLimited,
        'weekly',
        retryAfter: Duration(seconds: 30),
      ),
    );
    expect(cooldown.message, allOf(contains('风控'), contains('31 秒')));
    final coin = mapApiFailure(
      const ApiFailure(
        ApiFailureCategory.rateLimited,
        'video_coin',
        businessCode: -401,
        requiresVerification: true,
      ),
    );
    expect(coin.message, '暂时无法完成投币安全验证，请稍后重试');
  });
  test('coin rejections show the business reason or numeric code', () {
    for (final (code, message) in [
      (-104, '硬币余额不足'),
      (34003, '所选硬币数量不符合稿件的投币限制'),
      (34005, '已达到该稿件的投币上限'),
      (90001, '投币失败（哔哩哔哩错误码 90001）'),
    ]) {
      final failure = mapApiFailure(
        ApiFailure(
          ApiFailureCategory.unavailable,
          'video_coin',
          businessCode: code,
        ),
      );
      expect(failure.message, message);
    }
    final playback = mapApiFailure(
      const ApiFailure(ApiFailureCategory.unavailable, 'playurl'),
    );
    expect(playback.kind, AppFailureKind.playback);
  });
  test('interaction failures keep the business code and the operation', () {
    for (final (endpoint, code, reason) in [
      ('video_like', 65004, '取消点赞失败'),
      ('video_like_app', 65006, '已点赞'),
      ('video_favorite_app', 11203, '收藏上限'),
      ('video_favorite', 11202, '已取消收藏'),
      ('video_favorite', 11201, '已收藏'),
      ('video_like', -400, '点赞请求参数有误'),
      ('favorite_folders', -403, '读取收藏夹'),
      ('video_action_state', -404, '读取互动状态'),
    ]) {
      final failure = mapApiFailure(
        ApiFailure(
          switch (code) {
            -400 => ApiFailureCategory.authentication,
            -403 || -404 => ApiFailureCategory.permission,
            _ => ApiFailureCategory.unavailable,
          },
          endpoint,
          businessCode: code,
        ),
      );
      expect(failure.message, allOf(contains(reason), contains('$code')));
    }
    expect(
      mapApiFailure(
        const ApiFailure(
          ApiFailureCategory.authentication,
          'video_like_app',
          businessCode: -101,
        ),
      ).kind,
      AppFailureKind.authentication,
    );
  });

  test('a rejected verification is distinct from a viewing restriction', () {
    AppFailure denied(String endpoint) => mapApiFailure(
      ApiFailure(ApiFailureCategory.permission, endpoint, businessCode: -403),
    );
    expect(denied('video_coin_verification').message, contains('安全验证'));
    expect(denied('playurl').message, contains('观看权限'));
    expect(denied('playurl').kind, AppFailureKind.permission);
  });
  test(
    'session advance cancels an old response even if transport errors',
    () async {
      final requests = ApiRequests();
      final pending = Completer<void>();
      final started = Completer<void>();
      final operation = requests.run((context) async {
        started.complete();
        await pending.future;
        throw const ApiFailure(ApiFailureCategory.network, 'fake');
      });
      await started.future;
      requests.advanceSession();
      pending.complete();
      await expectLater(
        operation,
        throwsA(
          isA<AppFailure>().having(
            (error) => error.kind,
            'kind',
            AppFailureKind.cancelled,
          ),
        ),
      );
    },
  );

  test('pre-cancelled request does not start operation', () async {
    final requests = ApiRequests();
    final cancellation = RequestCancellation()..cancel();
    var called = false;
    await expectLater(
      requests.run((_) async {
        called = true;
        return 1;
      }, cancellation: cancellation),
      throwsA(
        isA<AppFailure>().having(
          (error) => error.kind,
          'kind',
          AppFailureKind.cancelled,
        ),
      ),
    );
    expect(called, isFalse);
  });
}
