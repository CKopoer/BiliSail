import '../../../core/storage/app_database.dart';
import '../../../domain/app_failure.dart';
import '../../../domain/request_cancellation.dart';
import '../domain/app_update.dart';

final class SqliteUpdateCheckStore implements UpdateCheckStore {
  const SqliteUpdateCheckStore(this.database);
  final AppDatabase database;
  // Legacy attempts and displayed prompts imply neither success nor a skip.
  static const _successfulDayKey = 'app_update.last_successful_day.v1';
  static String _skipKey(AppVersion version) =>
      'app_update.skipped_version.v1.${version.label}';

  @override
  Future<bool> hasSuccessfulCheck(String day) async {
    try {
      return await database.readSetting(_successfulDayKey) == day;
    } on Exception {
      throw const AppFailure(AppFailureKind.storage, '无法读取更新检查日期');
    }
  }

  @override
  Future<bool> claimSuccessfulDay(
    String day,
    RequestCancellation cancellation,
  ) async {
    try {
      return await database.transaction(() async {
        if (await hasSuccessfulCheck(day) || cancellation.isCancelled) {
          return false;
        }
        await database.writeSetting(_successfulDayKey, day);
        // Roll back if the deadline expired or the source changed during I/O.
        if (cancellation.isCancelled) {
          throw const AppFailure(AppFailureKind.cancelled, '更新检查已取消');
        }
        return true;
      });
    } on AppFailure {
      rethrow;
    } on Exception {
      throw const AppFailure(AppFailureKind.storage, '无法保存更新检查日期');
    }
  }

  @override
  Future<bool> isSkipped(AppVersion version) async {
    try {
      return await database.readSetting(_skipKey(version)) == '1';
    } on Exception {
      throw const AppFailure(AppFailureKind.storage, '无法读取已跳过的版本');
    }
  }

  @override
  Future<void> skipVersion(AppVersion version) async {
    try {
      await database.writeSetting(_skipKey(version), '1');
    } on Exception {
      throw const AppFailure(AppFailureKind.storage, '无法保存跳过记录，下次仍会提醒');
    }
  }
}
