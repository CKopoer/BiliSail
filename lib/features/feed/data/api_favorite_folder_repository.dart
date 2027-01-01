import 'package:bili_api/bili_api.dart';

import '../../../core/network/api_requests.dart';
import '../../../domain/app_failure.dart';
import '../../../domain/request_cancellation.dart';
import '../domain/favorite_folder_repository.dart';

final class ApiFavoriteFolderRepository implements FavoriteFolderRepository {
  ApiFavoriteFolderRepository(
    this.client,
    this.requests, {
    required String Function() accountScope,
    // ignore: prefer_initializing_formals
  }) : _accountScope = accountScope;
  final FavoriteFolderClient client;
  final ApiRequests requests;
  final String Function() _accountScope;
  @override
  String get accountScope => _accountScope();
  @override
  int get sessionEpoch => requests.sessionEpoch;

  void _check(String scope) {
    if (!scope.startsWith('user:')) {
      throw const AppFailure(AppFailureKind.authentication, '请先登录');
    }
    if (scope != accountScope) {
      throw const AppFailure(AppFailureKind.cancelled, '请求已取消');
    }
  }

  @override
  Future<FavoriteFolderInfo> load(
    FavoriteFolderTarget target,
    RequestCancellation cancellation,
  ) => requests.run((context) async {
    _check(target.scope);
    final info = await client.load(target.id, context: context);
    _check(target.scope);
    if (target.scope != 'user:${info.ownerMid}') {
      throw const AppFailure(AppFailureKind.permission, '只能修改自己创建的收藏夹');
    }
    return _folder(info);
  }, cancellation: cancellation);

  static FavoriteFolderInfo _folder(ApiFavoriteFolderInfo info) =>
      FavoriteFolderInfo(
        id: info.id,
        title: info.title,
        intro: info.intro,
        isPrivate: info.isPrivate,
      );

  @override
  Future<FavoriteFolderInfo> create(
    String scope,
    FavoriteFolderEdit edit,
    RequestCancellation cancellation,
  ) => _write(scope, cancellation, (context) async {
    final info = await client.create(
      title: edit.title,
      intro: edit.intro,
      isPrivate: edit.isPrivate,
      context: context,
    );
    if (scope != 'user:${info.ownerMid}') {
      throw const FavoriteFolderWriteUncertain();
    }
    return _folder(info);
  }, denied: '当前账号无法新建收藏夹');

  @override
  Future<void> update(
    FavoriteFolderTarget target,
    FavoriteFolderEdit edit,
    RequestCancellation cancellation,
  ) => _write(
    target.scope,
    cancellation,
    (context) => client.update(
      target.id,
      title: edit.title,
      intro: edit.intro,
      isPrivate: edit.isPrivate,
      context: context,
    ),
    denied: '当前账号无法修改这个收藏夹',
  );

  Future<T> _write<T>(
    String scope,
    RequestCancellation cancellation,
    Future<T> Function(ApiRequestContext) send, {
    required String denied,
  }) => requests.run((context) async {
    _check(scope);
    try {
      final result = await send(context);
      _check(scope);
      return result;
    } on ApiFailure catch (error) {
      if (context.cancellation?.isCancelled == true) rethrow;
      if (const {
        ApiFailureCategory.network,
        ApiFailureCategory.timeout,
        ApiFailureCategory.http,
        ApiFailureCategory.protocol,
      }.contains(error.category)) {
        throw const FavoriteFolderWriteUncertain();
      }
      if (error.category == ApiFailureCategory.permission) {
        throw AppFailure(AppFailureKind.permission, denied);
      }
      rethrow;
    }
  }, cancellation: cancellation);
}
