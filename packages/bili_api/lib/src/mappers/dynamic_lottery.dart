// The lottery belongs to the dynamic/opus, even when the node's rid or
// jump_url points at a different resource.
Uri dynamicLotteryUrl(String dynamicId) => Uri.https(
  'www.bilibili.com',
  '/h5/lottery/result',
  {'business_id': dynamicId},
);

String lotteryLabel(Map<String, Object?> node) {
  for (final value in [node['orig_text'], node['text']]) {
    if (value is String && value.trim().isNotEmpty) return value;
  }
  return '互动抽奖';
}
