import '../../../core/storage/app_database.dart';
import '../../../domain/app_failure.dart';
import '../domain/app_update.dart';

final class SqliteUpdateCheckStore implements UpdateCheckStore {
  const SqliteUpdateCheckStore(this.database);
  final AppDatabase database;
  static const lastStartupDayKey = 'app_update.last_startup_day.v1';
  static const lastPromptedVersionKey = 'app_update.last_prompted_version.v1';

  @override
  Future<bool> claimStartupDay(String day) async {
    try {
      return await database.transaction(() async {
        if (await database.readSetting(lastStartupDayKey) == day) return false;
        await database.writeSetting(lastStartupDayKey, day);
        return true;
      });
    } catch (_) {
      throw const AppFailure(AppFailureKind.storage, '无法保存更新检查日期');
    }
  }

  @override
  Future<bool> claimAutomaticPrompt(AppVersion version) async {
    try {
      return await database.transaction(() async {
        // Older records contain only the base version, which parses as build 0.
        final lastVersion = AppVersion.tryParse(
          await database.readSetting(lastPromptedVersionKey) ?? '',
        );
        if (lastVersion != null && version.compareTo(lastVersion) <= 0) {
          return false;
        }
        await database.writeSetting(lastPromptedVersionKey, version.label);
        return true;
      });
    } catch (_) {
      throw const AppFailure(AppFailureKind.storage, '无法保存更新提醒记录');
    }
  }
}
