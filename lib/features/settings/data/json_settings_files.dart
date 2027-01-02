import 'dart:convert';
import 'dart:typed_data';

import '../../../core/platform/settings_file_picker.dart';
import '../../../domain/app_failure.dart';
import '../domain/app_settings.dart';
import '../domain/settings_repository.dart';
import 'sqlite_settings_repository.dart';

final class JsonSettingsFiles implements SettingsFileRepository {
  const JsonSettingsFiles(
    this._settings, {
    this.picker = const SettingsFilePicker(),
  });

  final SqliteSettingsRepository _settings;
  final SettingsFilePicker picker;
  static const _format = 'BiliSail.settings.v1';
  static const _invalid = AppFailure(AppFailureKind.protocol, '请选择有效的哔帆设置文件');

  @override
  Future<bool> export(int viewId, AppSettings settings) =>
      picker.save(viewId, encode(settings));

  @override
  Future<AppSettings?> open(int viewId) async {
    final bytes = await picker.open(viewId);
    return bytes == null ? null : decode(bytes);
  }

  // Never copy the database or the raw snapshot. Shortcut conflicts can retain
  // arbitrary legacy JSON, so export only the effective, typed bindings.
  Map<String, Object?> _portable(AppSettings value) =>
      _settings.encodePreferences(value)
        ..remove('appIcon')
        ..remove('androidInterfaceMode')
        ..remove('sponsorBlockServerUrl')
        ..remove('updateMirror')
        ..['shortcuts'] = value.shortcuts.effectiveBindingsJson();

  Uint8List encode(AppSettings value) {
    final bytes = utf8.encode(
      jsonEncode({'format': _format, 'preferences': _portable(value)}),
    );
    if (bytes.length > SettingsFilePicker.maxBytes) {
      throw const AppFailure(AppFailureKind.storage, '设置文件过大，无法导出');
    }
    return bytes;
  }

  AppSettings decode(Uint8List bytes) {
    if (bytes.isEmpty || bytes.length > SettingsFilePicker.maxBytes) {
      throw _invalid;
    }
    final Object? file;
    try {
      file = jsonDecode(utf8.decode(bytes));
    } on FormatException {
      throw _invalid;
    }
    if (file is! Map<String, Object?> || file['format'] != _format) {
      throw _invalid;
    }
    final data = file['preferences'];
    if (data is! Map<String, Object?>) throw _invalid;
    final template = _portable(_settings.defaults);
    // A backup does not control the device UI or redirect service requests.
    data.removeWhere(
      (key, _) =>
          !template.containsKey(key) &&
          key != 'danmakuFontScale' &&
          key != 'videoContinuation',
    );
    final version = data['schemaVersion'];
    if (version is! int || version < 108) throw _invalid;
    if (version > (template['schemaVersion'] as int)) {
      throw const AppFailure(AppFailureKind.protocol, '设置文件版本过高，请先更新哔帆');
    }
    if (version == template['schemaVersion']) {
      _validateFields(data, template);
    }
    final imported = _settings.decodePreferences(data);
    if (imported.shortcuts.issues.isNotEmpty) throw _invalid;
    return imported;
  }

  // Reject incomplete backups rather than silently resetting a nested group.
  // Dynamic danmaku sizing and legacy continuation may omit their keys.
  void _validateFields(
    Map<String, Object?> data,
    Map<String, Object?> template,
  ) {
    for (final entry in template.entries) {
      final key = entry.key;
      if (!data.containsKey(key)) {
        if (key == 'danmakuFontScale' || key == 'videoContinuation') continue;
        throw _invalid;
      }
      final value = data[key];
      final valid = switch (entry.value) {
        bool() => value is bool,
        int() => value is int,
        num() => value is num && value.isFinite,
        String() => value is String,
        List<Object?>() =>
          value is List<Object?> &&
              (key == 'playbackRates'
                  ? value.every((v) => v is num && v.isFinite)
                  : value.every((v) => v is String)),
        Map<String, Object?>() => value is Map<String, Object?>,
        null =>
          value == null ||
              switch (key) {
                'videoGridMinWidths' =>
                  value is List<Object?> && value.every((v) => v is int),
                'articleWidthFraction' => value is num && value.isFinite,
                'interfaceScalePercent' => value is int,
                _ => false,
              },
        _ => false,
      };
      if (!valid) throw _invalid;
      if (entry.value case final Map<String, Object?> nested) {
        _validateFields(value as Map<String, Object?>, nested);
      }
    }
  }
}
