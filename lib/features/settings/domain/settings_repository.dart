import 'app_settings.dart';

abstract interface class SettingsRepository {
  Future<AppSettings> load();
  Future<void> save(AppSettings settings);
}

enum QuickSetupEntry { firstUse, upgrade, handled }

enum QuickSetupOutcome { completed, skipped }

/// Installation state is independent of accounts and preference resets.
abstract interface class QuickSetupRepository {
  Future<QuickSetupEntry> quickSetupEntry();
  Future<void> finishQuickSetup(
    QuickSetupOutcome outcome,
    AppSettings? changes,
  );
}
