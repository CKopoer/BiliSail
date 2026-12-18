import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/presentation/television_scope.dart';
import '../../../shared/ui/app_dialog.dart';
import '../../../shared/ui/episode_list.dart';
import '../../../domain/app_failure.dart';
import '../../../domain/audio_quality.dart';
import '../../../domain/request_cancellation.dart';
import '../../../domain/video.dart';
import '../../../domain/video_codec.dart';
import '../application/download_controller.dart';
import '../domain/download_models.dart';
import 'download_collection_list.dart';
import 'download_destination_dialog.dart';
import 'download_labels.dart';

Future<void> showDownloadDialog(
  BuildContext context, {
  required List<DownloadItem> items,
  VideoCollection? collection,
  String? initialKey,
  DownloadSelection? initialSelection,
}) => showAppDialog<void>(
  context: context,
  builder: (_) => DownloadDialog(
    items: items,
    collection: collection,
    initialKey: initialKey,
    initialSelection: initialSelection,
  ),
);

final class DownloadDialog extends ConsumerStatefulWidget {
  const DownloadDialog({
    super.key,
    required this.items,
    this.collection,
    this.initialKey,
    this.initialSelection,
  });

  final List<DownloadItem> items;
  final VideoCollection? collection;
  final String? initialKey;
  final DownloadSelection? initialSelection;

  @override
  ConsumerState<DownloadDialog> createState() => _DownloadDialogState();
}

enum _Step { items, options, review }

final class _DownloadDialogState extends ConsumerState<DownloadDialog> {
  _Step _step = _Step.items;
  String? _destination;
  final _next = FocusNode();
  final _summary = FocusNode();
  late final DownloadItem? _currentItem =
      widget.items
          .where((item) => item.isValid && item.key == widget.initialKey)
          .firstOrNull ??
      widget.items.where((item) => item.isValid).firstOrNull;
  late final _groups = <DownloadVideoGroup>[
    if (widget.collection case final collection?)
      ...DownloadVideoGroup.forCollection(collection, widget.items),
  ];
  bool get _hasCollection => _groups.length > 1;
  Iterable<DownloadItem> get _items =>
      _hasCollection ? _groups.expand((group) => group.items) : widget.items;
  late final Set<String> _selected = {
    if (widget.initialKey == null && !_hasCollection) ...[
      for (final item in widget.items)
        if (item.isValid) item.key,
    ] else if (_currentItem case final current?)
      current.key,
  };
  RequestCancellation? _partsRequest;
  VideoId? _loadingParts;
  final _partsFailed = <VideoId>{};
  late int? _preferredQuality = widget.initialSelection?.quality;
  late VideoCodecPreference _preferredCodec =
      widget.initialSelection?.codec ?? VideoCodecPreference.h264;
  late AudioQualityPreference _preferredAudioQuality =
      widget.initialSelection?.audioQuality ?? AudioQualityPreference.aac192;
  late bool _danmaku = widget.initialSelection?.includeDanmaku ?? true;
  late bool _subtitles = widget.initialSelection?.includeSubtitles ?? true;
  late DownloadOutput _output = ref.read(downloadControllerProvider).canMerge
      ? (widget.initialSelection?.output ?? DownloadOutput.mp4)
      : DownloadOutput.separate;
  DownloadOptions? _options;
  bool _loading = false;
  bool _submitting = false;
  String? _error;
  RequestCancellation? _cancellation;
  late final String _openedScope;
  late final int _openedEpoch;

  bool get _accountChanged {
    final source = ref.read(downloadSourceRepositoryProvider);
    return source.accountScope != _openedScope ||
        source.sessionEpoch != _openedEpoch;
  }

  @override
  void initState() {
    super.initState();
    final source = ref.read(downloadSourceRepositoryProvider);
    _openedScope = source.accountScope;
    _openedEpoch = source.sessionEpoch;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadOptions();
    });
  }

  @override
  void dispose() {
    _next.dispose();
    _summary.dispose();
    _cancellation?.cancel();
    _partsRequest?.cancel();
    super.dispose();
  }

  Future<void> _loadOptions() async {
    final item = _currentItem;
    if (item == null || _accountChanged) return;
    _cancellation?.cancel();
    final cancellation = RequestCancellation();
    _cancellation = cancellation;
    setState(() {
      _loading = true;
      _options = null;
      _error = null;
    });
    try {
      final options = await ref
          .read(downloadControllerProvider.notifier)
          .options(item, cancellation: cancellation);
      if (!mounted || cancellation.isCancelled || _accountChanged) return;
      setState(() {
        _options = options;
        if (options.video.isEmpty) {
          _error = '当前分集没有可下载的视频轨道';
        } else if (options.audio.isEmpty) {
          _error = '当前分集没有可下载的音频轨道';
        }
        _loading = false;
      });
    } on AppFailure catch (error) {
      if (mounted && !cancellation.isCancelled && !_accountChanged) {
        setState(() {
          _loading = false;
          _error = error.message;
        });
      }
    } catch (_) {
      if (mounted && !cancellation.isCancelled && !_accountChanged) {
        setState(() {
          _loading = false;
          _error = '读取下载选项失败，请重试';
        });
      }
    }
  }

  void _select(Iterable<DownloadItem> items, bool selected) {
    final keys = items.where((item) => item.isValid).map((item) => item.key);
    setState(() {
      if (selected) {
        _selected.addAll(keys);
      } else {
        _selected.removeAll(keys);
      }
    });
  }

  Future<void> _loadParts(DownloadVideoGroup group) async {
    final collection = widget.collection;
    if (collection == null || _loadingParts != null || _accountChanged) return;
    final cancellation = RequestCancellation();
    _partsRequest = cancellation;
    setState(() {
      _loadingParts = group.id;
      _partsFailed.remove(group.id);
    });
    try {
      final loaded = await ref
          .read(downloadControllerProvider.notifier)
          .loadCollectionParts(collection, group, cancellation: cancellation);
      if (!mounted || cancellation.isCancelled || _accountChanged) return;
      setState(() => _groups[_groups.indexOf(group)] = loaded);
    } catch (_) {
      if (mounted && !cancellation.isCancelled && !_accountChanged) {
        setState(() => _partsFailed.add(group.id));
      }
    } finally {
      if (mounted) {
        _partsRequest = null;
        setState(() => _loadingParts = null);
      }
    }
  }

  void _back() {
    if (_submitting) return;
    if (_step == _Step.items) {
      Navigator.pop(context);
    } else {
      setState(() {
        _step = _step == _Step.options ? _Step.items : _Step.options;
        if (_options != null) _error = null;
      });
    }
  }

  Future<void> _review({bool force = false}) async {
    if (_submitting || _accountChanged) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      if (!await chooseDownloadDestination(context, ref, force: force) ||
          !mounted ||
          _accountChanged) {
        return;
      }
      final destination = await ref
          .read(downloadControllerProvider.notifier)
          .destinationLabel();
      if (!mounted || _accountChanged) return;
      setState(() {
        _destination = destination;
        _step = _Step.review;
      });
    } on AppFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = '无法读取下载位置，请重新选择');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _submit(DownloadSelection selection) async {
    if (_loading ||
        _submitting ||
        _options?.video.contains(selection.video) != true ||
        _options?.audio.contains(selection.audioQuality) != true ||
        _selected.isEmpty ||
        _accountChanged) {
      if (_accountChanged) {
        setState(() => _error = '账号已变化，请重新打开下载窗口');
      }
      return;
    }
    final source = ref.read(downloadSourceRepositoryProvider);
    final selected = _items
        .where((item) => item.isValid && _selected.contains(item.key))
        .toList();
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      if (TelevisionScope.active(context)) {
        if (_step != _Step.review) return;
        final controller = ref.read(downloadControllerProvider.notifier);
        if (!await controller.hasDestination() ||
            await controller.destinationLabel() != _destination) {
          if (mounted) {
            setState(() {
              _step = _Step.options;
              _error = '下载目录或权限已变化，请重新确认';
            });
          }
          return;
        }
      } else if (!await chooseDownloadDestination(context, ref)) {
        return;
      }
      if (!mounted || _accountChanged) return;
      await ref
          .read(downloadControllerProvider.notifier)
          .enqueue(selected, selection, optionsItemKey: _currentItem?.key);
      if (!mounted) return;
      if (source.sessionEpoch != _openedEpoch ||
          source.accountScope != _openedScope) {
        setState(() => _error = '账号已变化，请重新打开下载窗口');
        return;
      }
      final messenger = ScaffoldMessenger.maybeOf(context);
      Navigator.pop(context);
      messenger?.showSnackBar(
        SnackBar(
          content: Text('已添加 ${selected.length} 项下载任务'),
          duration: const Duration(milliseconds: 1500),
        ),
      );
    } on AppFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = '添加任务失败，请重试');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final source = ref.watch(downloadSourceRepositoryProvider);
    // Progress updates should not rebuild a long collection. Account changes
    // can arrive on the queue stream even when the source instance is stable.
    final (canMerge, accountChanged) = ref.watch(
      downloadControllerProvider.select(
        (queue) => (
          queue.canMerge,
          source.accountScope != _openedScope ||
              source.sessionEpoch != _openedEpoch,
        ),
      ),
    );
    final validCount = _items.where((item) => item.isValid).length;
    final hasUnloadedParts = _groups.any((group) => group.items.isEmpty);
    final options = accountChanged ? null : _options;
    final videoOptions = options?.video ?? const <DownloadVideoOption>{};
    final qualities =
        videoOptions.map((option) => option.quality).toSet().toList()
          ..sort((a, b) => b.compareTo(a));
    final quality = qualities.contains(_preferredQuality)
        ? _preferredQuality
        : qualities.firstOrNull;
    final codecs =
        videoOptions
            .where((option) => option.quality == quality)
            .map((option) => option.codec)
            .toList()
          ..sort((a, b) => a.index.compareTo(b.index));
    final codec = codecs.contains(_preferredCodec)
        ? _preferredCodec
        : codecs.firstOrNull;
    final audioOptions = options?.audio ?? const <AudioQualityPreference>{};
    final audioQuality = _preferredAudioQuality.fallbackOrder
        .where(audioOptions.contains)
        .firstOrNull;
    final output = canMerge ? _output : DownloadOutput.separate;
    final tv = TelevisionScope.active(context);
    final dialog = AlertDialog(
      key: tv ? ValueKey(_step) : null,
      title: Text(
        !tv
            ? '下载视频'
            : switch (_step) {
                _Step.items => '选择下载内容',
                _Step.options => '下载参数',
                _Step.review => '确认摘要',
              },
      ),
      content: SizedBox(
        width: 540,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.65,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!tv || _step == _Step.items) ...[
                  if (_hasCollection)
                    Text(
                      widget.collection?.title ?? '',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  Text(
                    '${_hasCollection ? '选择视频或分 P' : '选择分 P 或剧集'} · 已选 ${_selected.length} / $validCount',
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      TextButton(
                        onPressed: _submitting || accountChanged
                            ? null
                            : () => _select(_items, true),
                        child: Text(hasUnloadedParts ? '全选已加载' : '全选'),
                      ),
                      TextButton(
                        onPressed: _submitting || accountChanged
                            ? null
                            : () => setState(_selected.clear),
                        child: const Text('清空'),
                      ),
                    ],
                  ),
                  Container(
                    constraints: const BoxConstraints(maxHeight: 225),
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: Theme.of(context).colorScheme.outlineVariant,
                      ),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: _hasCollection
                        ? DownloadCollectionList(
                            groups: _groups,
                            current: _currentItem,
                            selected: _selected,
                            enabled: !_submitting && !accountChanged,
                            onSelect: _select,
                            loading: _loadingParts,
                            failed: _partsFailed,
                            onLoad: _loadParts,
                          )
                        : tv
                        ? Focus(
                            canRequestFocus: false,
                            onKeyEvent: (_, event) {
                              if (event.logicalKey !=
                                      LogicalKeyboardKey.arrowRight ||
                                  !_next.canRequestFocus ||
                                  _selected.isEmpty) {
                                return KeyEventResult.ignored;
                              }
                              if (event is KeyDownEvent) _next.requestFocus();
                              return KeyEventResult.handled;
                            },
                            child: EpisodeList(
                              current: _currentItem?.key,
                              rows: [
                                for (final item in widget.items)
                                  (
                                    id: item.key,
                                    height: MediaQuery.textScalerOf(context)
                                        .scale(64)
                                        .clamp(64, double.infinity),
                                    build: (_) => CheckboxListTile(
                                      autofocus: item.key == _currentItem?.key,
                                      title: Text(
                                        '${item.part.title}${item.isValid ? '' : ' · 不可下载'}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      value: _selected.contains(item.key),
                                      onChanged:
                                          !item.isValid ||
                                              accountChanged ||
                                              _submitting
                                          ? null
                                          : (value) =>
                                                _select([item], value ?? false),
                                    ),
                                  ),
                              ],
                            ),
                          )
                        : ListView.builder(
                            shrinkWrap: true,
                            itemCount: widget.items.length,
                            itemBuilder: (context, index) {
                              final item = widget.items[index];
                              return CheckboxListTile(
                                dense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                title: Text(
                                  item.part.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: item.isValid
                                    ? Text('第 ${item.part.page} 集')
                                    : const Text('不可下载'),
                                value: _selected.contains(item.key),
                                onChanged:
                                    item.isValid &&
                                        !_submitting &&
                                        !accountChanged
                                    ? (value) => _select([item], value ?? false)
                                    : null,
                              );
                            },
                          ),
                  ),
                  if (tv && !_hasCollection) const Text('按确认切换勾选，按右键设置下载参数'),
                ],
                if (!tv || _step == _Step.options) ...[
                  if (!tv) const SizedBox(height: 14),
                  if (_loading && !accountChanged) ...[
                    const LinearProgressIndicator(),
                    const SizedBox(height: 8),
                    const Text('正在读取可用画质和音质…'),
                  ] else ...[
                    DropdownButtonFormField<int>(
                      autofocus: tv,
                      initialValue: quality,
                      decoration: const InputDecoration(labelText: '画质'),
                      items: [
                        for (final quality in qualities)
                          DropdownMenuItem(
                            value: quality,
                            child: Text(downloadQualityText(quality)),
                          ),
                      ],
                      onChanged: _submitting
                          ? null
                          : (value) =>
                                setState(() => _preferredQuality = value),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<VideoCodecPreference>(
                      initialValue: codec,
                      decoration: const InputDecoration(labelText: '视频编码'),
                      items: [
                        for (final codec in codecs)
                          DropdownMenuItem(
                            value: codec,
                            child: Text(downloadCodecText(codec)),
                          ),
                      ],
                      onChanged: _submitting
                          ? null
                          : (value) {
                              if (value != null) {
                                setState(() => _preferredCodec = value);
                              }
                            },
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<AudioQualityPreference>(
                      initialValue: audioQuality,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: '音质'),
                      items: [
                        for (final option in AudioQualityPreference.values)
                          if (audioOptions.contains(option))
                            DropdownMenuItem(
                              value: option,
                              child: Text(
                                option.displayLabel,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                      ],
                      onChanged: _submitting || accountChanged
                          ? null
                          : (value) {
                              if (value != null) {
                                setState(() => _preferredAudioQuality = value);
                              }
                            },
                    ),
                    if (_selected.any((key) => key != _currentItem?.key))
                      Text(
                        _selected.length > 1
                            ? '其他分集会选用不高于所选画质的最高档位，优先使用所选编码。音质缺失时自动选择可用档位。'
                            : '其他分集缺少所选音质时会自动选择可用档位',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                  ],
                  const SizedBox(height: 12),
                  DropdownButtonFormField<DownloadOutput>(
                    initialValue: output,
                    decoration: const InputDecoration(labelText: '保存格式'),
                    items: [
                      for (final output in DownloadOutput.values)
                        DropdownMenuItem(
                          value: output,
                          enabled: !output.isMerged || canMerge,
                          child: Text(output.label),
                        ),
                    ],
                    onChanged: _submitting
                        ? null
                        : (value) {
                            if (value != null) setState(() => _output = value);
                          },
                  ),
                  const SizedBox(height: 5),
                  Text(
                    canMerge ? '保留原画质，字幕和弹幕单独保存' : '当前无法合并，可分轨保存',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  if (canMerge &&
                      ref.watch(autoImportDownloadsToPhotosProvider))
                    Text(
                      output == DownloadOutput.mp4
                          ? '兼容的视频将另存到相册，建议选择 H.264 和 AAC'
                          : '如需保存到相册，建议选择合并 MP4',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('保存弹幕'),
                    value: _danmaku,
                    onChanged: _submitting
                        ? null
                        : (value) => setState(() => _danmaku = value ?? false),
                  ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('保存字幕'),
                    value: _subtitles,
                    onChanged: _submitting
                        ? null
                        : (value) =>
                              setState(() => _subtitles = value ?? false),
                  ),
                ],
                if (tv && _step == _Step.review) ...[
                  Text('共 ${_selected.length} 项 · ${output.label}'),
                  if (quality != null && codec != null && audioQuality != null)
                    Text(
                      '${downloadQualityText(quality)} · ${downloadCodecText(codec)} · ${audioQuality.displayLabel}',
                    ),
                  Text(
                    '${_danmaku ? '保存弹幕' : '不保存弹幕'} · ${_subtitles ? '保存字幕' : '不保存字幕'}',
                  ),
                  const SizedBox(height: 12),
                  Text('保存到 ${_destination ?? ''}'),
                  if (ref.watch(publicDownloadStorageProvider) != null)
                    TextButton(
                      onPressed: _submitting || accountChanged
                          ? null
                          : () => _review(force: true),
                      child: const Text('更换下载目录'),
                    ),
                ],
                if (accountChanged) ...[
                  const SizedBox(height: 8),
                  Text(
                    '账号已变化，请重新打开下载窗口',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ] else if (_error case final error?) ...[
                  const SizedBox(height: 8),
                  Text(
                    error,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                  if (!_loading && (quality == null || audioQuality == null))
                    TextButton(
                      onPressed: _loadOptions,
                      child: const Text('重新读取下载选项'),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          autofocus:
              tv &&
              (_step == _Step.review || accountChanged || validCount == 0),
          onPressed: _submitting
              ? null
              : tv
              ? _back
              : () => Navigator.pop(context),
          child: Text(tv && _step != _Step.items ? '上一步' : '取消'),
        ),
        if (tv && _step == _Step.items)
          FilledButton(
            focusNode: _next,
            onPressed:
                accountChanged ||
                    _submitting ||
                    _selected.isEmpty ||
                    _loadingParts != null
                ? null
                : () => setState(() => _step = _Step.options),
            child: const Text('下载参数'),
          )
        else if (tv && _step == _Step.options)
          FilledButton(
            focusNode: _summary,
            onPressed:
                accountChanged ||
                    _submitting ||
                    _loading ||
                    quality == null ||
                    codec == null ||
                    audioQuality == null
                ? null
                : _review,
            child: const Text('确认摘要'),
          )
        else
          FilledButton(
            onPressed:
                !accountChanged &&
                    !_loading &&
                    !_submitting &&
                    _selected.isNotEmpty &&
                    quality != null &&
                    codec != null &&
                    audioQuality != null
                ? () => _submit(
                    DownloadSelection(
                      quality: quality,
                      codec: codec,
                      audioQuality: audioQuality,
                      includeDanmaku: _danmaku,
                      includeSubtitles: _subtitles,
                      output: output,
                    ),
                  )
                : null,
            child: Text(_submitting ? '添加中…' : '开始下载'),
          ),
      ],
    );
    if (!tv) return dialog;
    return PopScope(
      canPop: !_submitting && _step == _Step.items,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_submitting) _back();
      },
      child: Focus(
        canRequestFocus: false,
        onKeyEvent: (_, event) {
          if (_step != _Step.options ||
              event.logicalKey != LogicalKeyboardKey.arrowRight ||
              !_summary.canRequestFocus) {
            return KeyEventResult.ignored;
          }
          if (event is KeyDownEvent) _summary.requestFocus();
          return KeyEventResult.handled;
        },
        child: dialog,
      ),
    );
  }
}
