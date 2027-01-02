import '../../../core/input/input_stroke.dart';
import '../../../domain/shortcut_command.dart';
export '../../../domain/shortcut_command.dart' show ShortcutAction;
import '../../../domain/playback_rates.dart';

final class ShortcutSettings {
  static const _defaultDisabled = {ShortcutAction.bossKey};

  const ShortcutSettings.defaults({
    this.useAppleDefaults = false,
    this.desktopShortcuts = false,
  }) : seekSeconds = 3,
       holdDelayMs = 400,
       holdRate = 2,
       enabled = true,
       _disabled = _defaultDisabled,
       _overrides = const {},
       issues = const [],
       storedJson = null;
  ShortcutSettings({
    this.useAppleDefaults = false,
    this.desktopShortcuts = false,
    this.seekSeconds = 3,
    this.holdDelayMs = 400,
    this.holdRate = 2,
    this.enabled = true,
    List<String> issues = const [],
    this.storedJson,
    Set<ShortcutAction> disabled = _defaultDisabled,
    Map<ShortcutAction, List<String>> overrides = const {},
  }) : issues = List.unmodifiable(issues),
       _disabled = Set.unmodifiable(disabled),
       _overrides = Map.unmodifiable(
         overrides.map(
           (key, value) => MapEntry(key, List<String>.unmodifiable(value)),
         ),
       );
  final List<String> issues;

  /// Injected platform policy, never persisted over a user's explicit bindings.
  final bool useAppleDefaults;
  final bool desktopShortcuts;
  bool supportsAction(ShortcutAction action) =>
      desktopShortcuts || !action.desktopOnly;

  final Map<String, Object?>? storedJson;
  final int seekSeconds;
  final int holdDelayMs;
  final double holdRate;
  final bool enabled;
  final Set<ShortcutAction> _disabled;
  bool isEnabled(ShortcutAction action) => !_disabled.contains(action);
  final Map<ShortcutAction, List<String>> _overrides;
  ShortcutAction? actionFor(String? key) => enabled
      ? ShortcutAction.values
            .where(
              (action) => isEnabled(action) && keysFor(action).contains(key),
            )
            .firstOrNull
      : null;
  List<String> keysFor(ShortcutAction action) {
    if (!supportsAction(action)) return const [];
    if (_overrides[action] case final keys?) return keys;
    final defaults = action.defaultsFor(useAppleDefaults: useAppleDefaults);
    if (_overrides.isEmpty ||
        (!action.desktopOnly && action.addedKeys.isEmpty)) {
      return defaults;
    }
    return List.unmodifiable(
      defaults.where(
        (key) =>
            (!action.desktopOnly && !action.addedKeys.contains(key)) ||
            !_overrides.entries.any(
              (entry) => supportsAction(entry.key) && entry.value.contains(key),
            ),
      ),
    );
  }

  Map<String, Object?> toJson() => storedJson ?? effectiveBindingsJson();

  Map<String, Object?> effectiveBindingsJson() => {
    'seekSeconds': seekSeconds,
    'holdDelayMs': holdDelayMs,
    'holdRate': holdRate,
    'enabled': enabled,
    'disabled': [
      for (final action in _disabled)
        if (action != ShortcutAction.bossKey) action.name,
    ],
    // Legacy snapshots have no opt-in for the boss key.
    if (isEnabled(ShortcutAction.bossKey)) 'bossKeyEnabled': true,
    'bindings': {
      for (final entry in _overrides.entries) entry.key.name: entry.value,
    },
  };
  static ShortcutSettings fromJson(
    Object? value, {
    bool useAppleDefaults = false,
    bool desktopShortcuts = false,
  }) {
    if (value is! Map<String, Object?>) {
      return ShortcutSettings.defaults(
        useAppleDefaults: useAppleDefaults,
        desktopShortcuts: desktopShortcuts,
      );
    }
    final bindings = value['bindings'];
    final overrides = <ShortcutAction, List<String>>{};
    final issues = <String>[];
    if (bindings is Map<String, Object?>) {
      for (final action in ShortcutAction.values) {
        final keys = bindings[action.name];
        if (!bindings.containsKey(action.name)) continue;
        final valid = keys is List
            ? keys
                  .whereType<String>()
                  .map(canonicalKey)
                  .whereType<String>()
                  .toSet()
                  .toList()
            : <String>[];
        overrides[action] = valid;
        if (keys is! List || valid.length != keys.length) {
          issues.add('${action.label}：无效键位已停用');
        }
      }
    }
    // Newly introduced defaults must not displace older explicit bindings.
    final explicitKeys = overrides.entries
        .where((entry) => desktopShortcuts || !entry.key.desktopOnly)
        .expand((entry) => entry.value)
        .toSet();
    for (final action in ShortcutAction.values) {
      if (overrides.containsKey(action) ||
          (action.desktopOnly && !desktopShortcuts)) {
        continue;
      }
      final defaults = action.defaultsFor(useAppleDefaults: useAppleDefaults);
      final introduced = {
        ...defaults.where((key) => !action.defaultKeys.contains(key)),
        if (action.desktopOnly ||
            action == ShortcutAction.nextTab ||
            action == ShortcutAction.previousTab ||
            action == ShortcutAction.toggleSidebar)
          ...defaults,
        if (action == ShortcutAction.closeTab) 'MouseBack',
      };
      final available = defaults
          .where(
            (key) => !introduced.contains(key) || !explicitKeys.contains(key),
          )
          .toList();
      if (available.length != defaults.length) overrides[action] = available;
    }
    final disabled = value['disabled'];
    final result = ShortcutSettings(
      useAppleDefaults: useAppleDefaults,
      desktopShortcuts: desktopShortcuts,
      seekSeconds: value['seekSeconds'] is int
          ? (value['seekSeconds'] as int).clamp(1, 90)
          : 3,
      holdDelayMs: value['holdDelayMs'] is int
          ? (value['holdDelayMs'] as int).clamp(200, 1500)
          : 400,
      holdRate: value['holdRate'] is num && (value['holdRate'] as num).isFinite
          ? PlaybackRates.nearest(
              (value['holdRate'] as num).toDouble().clamp(1.25, 3),
            )
          : 2,
      enabled: value['enabled'] != false,
      overrides: overrides,
      disabled: {
        for (final action in ShortcutAction.values)
          if (action == ShortcutAction.bossKey
              ? value['bossKeyEnabled'] != true
              : disabled is List && disabled.contains(action.name))
            action,
      },
    );
    final used = <String, Set<ShortcutAction>>{};
    for (final action in ShortcutAction.values) {
      for (final key in result.keysFor(action)) {
        (used[key] ??= {}).add(action);
      }
    }
    for (final entry in used.entries) {
      if (entry.value.length > 1) {
        issues.add('${entry.key}：冲突键位已停用，请重新设置');
        for (final action in entry.value) {
          overrides[action] = (overrides[action] ?? result.keysFor(action))
              .where((key) => key != entry.key)
              .toList();
        }
      }
    }
    if (issues.isEmpty) return result;
    return ShortcutSettings(
      useAppleDefaults: useAppleDefaults,
      desktopShortcuts: desktopShortcuts,
      seekSeconds: result.seekSeconds,
      holdDelayMs: result.holdDelayMs,
      holdRate: result.holdRate,
      enabled: result.enabled,
      disabled: result._disabled,
      overrides: overrides,
      issues: List.unmodifiable(issues),
      storedJson: Map.unmodifiable(value),
    );
  }

  ShortcutSettings withEnabled(bool value) => ShortcutSettings(
    useAppleDefaults: useAppleDefaults,
    desktopShortcuts: desktopShortcuts,
    seekSeconds: seekSeconds,
    holdDelayMs: holdDelayMs,
    holdRate: holdRate,
    enabled: value,
    overrides: _overrides,
    disabled: _disabled,
  );
  ShortcutSettings withKeys(ShortcutAction action, List<String> keys) =>
      ShortcutSettings(
        useAppleDefaults: useAppleDefaults,
        desktopShortcuts: desktopShortcuts,
        seekSeconds: seekSeconds,
        holdDelayMs: holdDelayMs,
        holdRate: holdRate,
        enabled: enabled,
        disabled: _disabled,
        overrides: {..._overrides, action: keys},
      );
  ShortcutSettings withActionEnabled(ShortcutAction action, bool value) =>
      ShortcutSettings(
        useAppleDefaults: useAppleDefaults,
        desktopShortcuts: desktopShortcuts,
        seekSeconds: seekSeconds,
        holdDelayMs: holdDelayMs,
        holdRate: holdRate,
        enabled: enabled,
        overrides: _overrides,
        disabled: value
            ? ({..._disabled}..remove(action))
            : {..._disabled, action},
      );
  ShortcutSettings withPlayback({
    int? seekSeconds,
    int? holdDelayMs,
    double? holdRate,
  }) => ShortcutSettings(
    useAppleDefaults: useAppleDefaults,
    desktopShortcuts: desktopShortcuts,
    seekSeconds: (seekSeconds ?? this.seekSeconds).clamp(1, 90),
    holdDelayMs: (holdDelayMs ?? this.holdDelayMs).clamp(200, 1500),
    holdRate: PlaybackRates.nearest((holdRate ?? this.holdRate).clamp(1.25, 3)),
    enabled: enabled,
    disabled: _disabled,
    overrides: _overrides,
  );
  String? get conflict {
    final used = <String, ShortcutAction>{};
    for (final action in ShortcutAction.values) {
      for (final raw in keysFor(action)) {
        final key = canonicalKey(raw);
        if (key == null) return '$raw 键名无效';
        final previous = used[key];
        if (previous != null && previous != action) {
          return '$key 已用于${previous.label}';
        }
        used[key] = action;
      }
    }
    return null;
  }

  static String? canonicalKey(String input) =>
      ShortcutChord.parse(input)?.toString();
}
