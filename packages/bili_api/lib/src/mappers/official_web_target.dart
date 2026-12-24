/// Decode at most one app browser wrapper. Never dispatch arbitrary intents
/// from server content, even when the outer scheme looks familiar.
Uri? officialWebTarget(String value) {
  if (value.length > 8192 || value.contains(RegExp(r'[\x00-\x20\\]'))) {
    return null;
  }
  var parsed = Uri.tryParse(value);
  if (parsed == null) return null;
  if (parsed.scheme == 'bilibili' &&
      parsed.host == 'browser' &&
      !parsed.hasPort &&
      parsed.userInfo.isEmpty) {
    final String? target;
    try {
      target = parsed.queryParametersAll['url']?.singleOrNull;
    } on FormatException {
      return null;
    }
    if (target == null || target.contains(RegExp(r'[\x00-\x20\\]'))) {
      return null;
    }
    parsed = Uri.tryParse(target);
    if (parsed == null) return null;
  }
  if (!parsed.hasScheme && parsed.hasAuthority) {
    parsed = parsed.replace(scheme: 'https');
  }
  if ((parsed.scheme != 'https' && parsed.scheme != 'http') ||
      parsed.userInfo.isNotEmpty ||
      parsed.hasPort ||
      !(parsed.host == 'bilibili.com' ||
          parsed.host.endsWith('.bilibili.com') ||
          parsed.host == 'b23.tv')) {
    return null;
  }
  return parsed.replace(scheme: 'https');
}
