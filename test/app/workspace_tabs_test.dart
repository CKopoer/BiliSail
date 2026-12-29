import 'package:bilisail/app/workspace_navigation.dart';
import 'package:bilisail/app/workspace_tabs.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('moving tabs keeps identity and visits but changes cycling and adjacent close', () {
    final workspace = WorkspaceTabs();
    workspace.acceptRoute(Uri.parse('/video/A'));
    final a = workspace.active;
    workspace.acceptRoute(Uri.parse('/user/2'));
    final profile = workspace.active;
    workspace.acceptRoute(Uri.parse('/video/B'));
    final b = workspace.active;
    expect(workspace.moveTab(b.id, 1), isTrue);
    expect(workspace.tabs.skip(1), [b, a, profile]);
    expect(workspace.active, same(b));
    expect(workspace.latestPlayback, same(b));
    expect(workspace.backDestination(), same(profile));
    expect(workspace.destinationAfterClosingActive?.id, 'home');
    expect(workspace.goBack(), isTrue);
    expect(workspace.active, same(profile));
    workspace.cycle(backwards: true);
    expect(workspace.active, same(a));
    workspace.cycle();
    expect(workspace.active, same(profile));
    expect(workspace.moveTab(b.id, 2), isTrue);
    expect(workspace.tabs.skip(1), [a, b, profile]);
    expect(workspace.latestPlayback, same(a));
    expect(workspace.destinationAfterClosingActive, same(b));
    expect(workspace.close(profile.id), isTrue);
    expect(workspace.active, same(b));
  });

  test('reordering duplicate background tabs preserves deferred loading and URL reuse', () {
    final workspace = WorkspaceTabs()..playbackTabLimit = 2;
    final uri = Uri.parse('/video/A');
    workspace.addBackgroundTab(uri);
    final first = workspace.tabs.last;
    workspace.addBackgroundTab(uri);
    final second = workspace.tabs.last;
    expect(workspace.atCapacity(playback: true), isTrue);
    expect(workspace.moveTab(second.id, 1), isTrue);
    expect(workspace.activeId, 'home');
    expect(workspace.canGoBack, isFalse);
    expect(workspace.latestPlayback, isNull);
    expect(workspace.shouldMount(first.id), isFalse);
    expect(workspace.shouldMount(second.id), isFalse);
    workspace.acceptRoute(uri);
    expect(workspace.active, same(first));
    expect(workspace.shouldMount(second.id), isFalse);
    workspace.close(first.id);
    expect(workspace.active, same(second));
    expect(workspace.shouldMount(second.id), isTrue);
  });

  test(
    'the root, stale moves and shared modes cannot reorder retained tabs',
    () {
      final workspace = WorkspaceTabs();
      final a = workspace.addBrowseTab();
      final b = workspace.addBrowseTab();
      expect(workspace.moveTab('home', 1), isFalse);
      expect(workspace.moveTab(a.id, 0), isFalse);
      expect(workspace.moveTab(a.id, 3), isFalse);
      expect(workspace.moveTab(a.id, 1), isFalse);
      expect(workspace.moveTab('missing', 1), isFalse);
      expect(workspace.moveTab(a.id, 2), isTrue);
      workspace.setDualMode(true);
      expect(workspace.moveTab(a.id, 1), isFalse);
      workspace.setDualMode(false);
      workspace.setSingleMode(true);
      expect(workspace.moveTab(a.id, 1), isFalse);
      workspace.setSingleMode(false);
      expect(workspace.tabs.first.id, 'home');
      expect(workspace.tabs.skip(1), [b, a]);
      expect(workspace.active, same(b));
      workspace.close(a.id);
      expect(workspace.moveTab(a.id, 1), isFalse);
    },
  );

  test('dragging the oldest tab to the end does not change cache eviction', () {
    final workspace = WorkspaceTabs();
    for (var i = 1; i < WorkspaceTabs.maximumTabs; i++) {
      workspace.acceptRoute(Uri.parse('/user/$i'));
    }
    final oldest = workspace.tabs[1];
    final next = workspace.tabs[2];
    workspace.moveTab(oldest.id, workspace.tabs.length - 1);
    workspace.setSingleMode(true);
    workspace.acceptRoute(Uri.parse('/user/new'));
    expect(workspace.tabs, isNot(contains(oldest)));
    expect(workspace.tabs, contains(next));
    expect(workspace.tabs, hasLength(WorkspaceTabs.maximumTabs));
  });

  test('task names reflect channels and keep private route parameters out', () {
    for (final entry in {
      '/': '首页',
      '/?channel=dynamic': '动态',
      '/?channel=watchLater': '稍后再看',
      '/?channel=favorites': '我的收藏',
      '/search?q=Flutter': '搜索：Flutter',
      '/user/42': '个人空间',
      '/messages?talker=123&name=private': '我的消息',
      '/settings?returnTo=private': '设置',
    }.entries) {
      final tab = WorkspaceTabs()..acceptRoute(Uri.parse(entry.key));
      expect(workspaceWindowTitle(tab.active), '${entry.value} - BiliSail');
    }
    expect(workspaceMediaTitle('视频', '视频'), '视频');
    expect(workspaceMediaTitle('视频', '  '), '视频');
  });

  test(
    'only current media may name a reused window, including same-path episodes',
    () {
      final tabs = WorkspaceTabs()..setSingleMode(true);
      for (final path in [
        '/video/A?cid=1',
        '/video/A?cid=2',
        '/pgc/season/1?ep=1',
        '/pgc/season/1?ep=2',
        '/course/season/1?ep=3',
        '/live/42',
        '/offline/local',
        '/story/A',
      ]) {
        final old = tabs.active.location;
        tabs.acceptRoute(Uri.parse(path));
        final id = tabs.activeId;
        final location = tabs.active.location;
        expect(tabs.updateMediaTitle(id, 'stale', location: old), isFalse);
        expect(workspaceWindowTitle(tabs.active), 'BiliSail');
        expect(tabs.updateMediaTitle(id, '标题\n🎬', location: location), isTrue);
        expect(workspaceWindowTitle(tabs.active), '标题 🎬 - BiliSail');
        expect(
          tabs.updateMediaTitle(id, '标题\n🎬', location: location),
          isFalse,
        );
        tabs.acceptRoute(tabs.active.route);
        expect(workspaceWindowTitle(tabs.active), '标题 🎬 - BiliSail');
      }
      final last = tabs.active;
      tabs.clearMediaTitles();
      expect(workspaceWindowTitle(tabs.active), 'BiliSail');
      tabs.close(last.id);
      expect(
        tabs.updateMediaTitle(last.id, 'stale', location: last.location),
        isFalse,
      );
    },
  );

  for (final mode in ['single', 'dual', 'multiple']) {
    test('minimize and restore retain the exact media tab in $mode mode', () {
      final w = WorkspaceTabs()
        ..setDualMode(mode == 'dual')
        ..setSingleMode(mode == 'single')
        ..acceptRoute(Uri.parse('/user/42'));
      final browser = w.activeId;
      w.acceptRoute(Uri.parse('/video/A'));
      final id = w.activeId;
      expect(w.minimizePlayback('stale'), isFalse);
      expect(w.minimizePlayback(id), isTrue);
      expect(w.activeId, browser);
      expect(w.tabs.any((tab) => tab.id == id), isTrue);
      w.select(id);
      expect(w.active.location.path, '/video/A');
      expect(w.goBack(), isTrue);
      expect(w.activeId, browser);
    });
  }

  test('a hidden B survives its profile origin without consuming A', () {
    final w = WorkspaceTabs()..setSingleMode(true);
    for (final path in ['/video/A', '/user/42', '/video/B']) {
      w.acceptRoute(Uri.parse(path));
    }
    final id = w.activeId;
    expect(w.minimizePlayback(id), isTrue);
    expect(w.active.location.path, '/user/42');
    expect(w.latestPlayback!.location.path, '/video/B');
    w.select(id);
    expect(w.goBack(), isTrue);
    expect(w.active.location.path, '/user/42');
    expect(w.goBack(), isTrue);
    expect(w.active.location.path, '/video/A');
  });
  test('background openings create independent tabs without visiting them', () {
    final workspace = WorkspaceTabs();
    workspace.acceptRoute(Uri.parse('/search?q=cat'));
    final search = workspace.active;
    final link = Uri.parse('/video/A?cid=2&queue=list&tab=${search.id}');

    expect(workspace.addBackgroundTab(link), isTrue);
    final first = workspace.tabs.last;
    expect(workspace.addBackgroundTab(link), isTrue);
    final second = workspace.tabs.last;
    expect(first.id, isNot(second.id));
    expect(first.location, Uri.parse('/video/A?cid=2&queue=list'));
    expect(second.location, first.location);
    expect(workspace.active, same(search));
    expect(workspace.backDestination()?.id, 'home');
    expect(workspace.latestPlayback, isNull);
    expect(workspace.shouldMount(second.id), isFalse);

    workspace.select(second.id);
    expect(workspace.shouldMount(second.id), isTrue);
    expect(workspace.latestPlayback, same(second));
    expect(workspace.goBack(), isTrue);
    expect(workspace.active, same(search));
  });

  test('background openings respect mode and capacity', () {
    final workspace = WorkspaceTabs();
    final link = Uri.parse('/user/42');
    workspace.setDualMode(true);
    expect(workspace.addBackgroundTab(link), isFalse);
    workspace.setDualMode(false);
    workspace.setSingleMode(true);
    expect(workspace.addBackgroundTab(link), isFalse);
    expect(workspace.addBrowseTab().id, 'home');
    workspace.setSingleMode(false);
    for (var i = 1; i < WorkspaceTabs.maximumTabs; i++) {
      expect(workspace.addBackgroundTab(link), isTrue);
    }
    expect(workspace.addBackgroundTab(link), isFalse);
    expect(workspace.tabs, hasLength(WorkspaceTabs.maximumTabs));
    expect(workspace.activeId, 'home');
  });

  test(
    'media history keys keep a dual slot open and discard old forward visits',
    () {
      final workspace = WorkspaceTabs()..setDualMode(true);
      for (final media in ['A', 'B', 'C']) {
        workspace.acceptRoute(Uri.parse('/video/$media'));
      }
      final id = workspace.activeId;
      expect(workspace.movePlaybackHistory(id, backwards: true), isTrue);
      expect(workspace.active.location.path, '/video/B');
      expect(workspace.movePlaybackHistory(id, backwards: true), isTrue);
      expect(workspace.movePlaybackHistory(id, backwards: true), isFalse);
      expect(workspace.active.location.path, '/video/A');
      expect(workspace.movePlaybackHistory(id, backwards: false), isTrue);
      expect(workspace.active.location.path, '/video/B');
      workspace.acceptRoute(Uri.parse('/video/D'));
      expect(workspace.movePlaybackHistory(id, backwards: false), isFalse);
      expect(workspace.goBack(), isTrue);
      expect(workspace.active.location.path, '/video/B');
      expect(workspace.movePlaybackHistory(id, backwards: false), isTrue);
      expect(workspace.active.location.path, '/video/D');
    },
  );

  for (final single in [true, false]) {
    test('media history traverses playback visits, single=$single', () {
      final workspace = WorkspaceTabs()..setSingleMode(single);
      for (final media in ['A', 'B', 'C']) {
        workspace.acceptRoute(Uri.parse('/video/$media'));
      }
      for (final step in [
        (true, 'B'),
        (true, 'A'),
        (false, 'B'),
        (false, 'C'),
      ]) {
        expect(
          workspace.movePlaybackHistory(workspace.activeId, backwards: step.$1),
          isTrue,
        );
        expect(workspace.active.location.path, '/video/${step.$2}');
        workspace.acceptRoute(workspace.active.route);
      }
      expect(
        workspace.movePlaybackHistory(workspace.activeId, backwards: false),
        isFalse,
      );
      expect(workspace.tabs, hasLength(single ? 2 : 4));
    });
  }

  for (final single in [true, false]) {
    test(
      'one playback slot restores deep history in both directions, single=$single',
      () {
        final workspace = WorkspaceTabs()
          ..setSingleMode(single)
          ..setDualMode(!single);
        for (var i = 0; i < 100; i++) {
          expect(workspace.acceptRoute(Uri.parse('/video/$i?cid=$i')), isTrue);
        }
        final slot = workspace.activeId;
        expect(workspace.tabs, hasLength(2));
        for (var i = 98; i >= 0; i--) {
          final uri = Uri.parse('/video/$i?cid=$i');
          expect(workspace.backDestination()?.location, uri);
          expect(workspace.goBack(), isTrue);
          expect(workspace.activeId, slot);
          expect(workspace.active.location, uri);
          workspace.acceptRoute(workspace.active.route);
        }
        for (var i = 1; i < 100; i++) {
          expect(workspace.movePlaybackHistory(slot, backwards: false), isTrue);
          expect(workspace.active.location.path, '/video/$i');
        }
        expect(workspace.tabs, hasLength(2));
      },
    );
  }

  test(
    'multi-tab playback limit counts pending tabs separately from browsing',
    () {
      final workspace = WorkspaceTabs();
      for (var i = 0; i < 16; i++) {
        expect(workspace.acceptRoute(Uri.parse('/video/$i')), isTrue);
      }
      expect(workspace.acceptRoute(Uri.parse('/video/16')), isFalse);
      expect(workspace.acceptRoute(Uri.parse('/user/42')), isTrue);
      final profile = workspace.active;
      expect(
        workspace.acceptRoute(Uri.parse('/video/16?tab=${profile.id}')),
        isFalse,
      );
      expect(workspace.active, same(profile));
      expect(workspace.addBackgroundTab(Uri.parse('/live/42')), isFalse);
      workspace.playbackTabLimit = 17;
      expect(workspace.addBackgroundTab(Uri.parse('/live/42')), isTrue);
      final pending = workspace.tabs.last;
      expect(workspace.shouldMount(pending.id), isFalse);
      expect(workspace.acceptRoute(Uri.parse('/pgc/episode/1')), isFalse);
      workspace.playbackTabLimit = 1;
      expect(workspace.acceptRoute(Uri.parse('/video/0')), isTrue);
      expect(workspace.tabs.where((t) => t.isPlayback), hasLength(17));
      expect(workspace.addBackgroundTab(Uri.parse('/user/43')), isTrue);
      for (final tab in workspace.tabs.where((t) => t.isPlayback)) {
        expect(workspace.close(tab.id), isTrue);
      }
      expect(workspace.acceptRoute(Uri.parse('/offline/item')), isTrue);
      expect(workspace.acceptRoute(Uri.parse('/video/1')), isFalse);
    },
  );

  test(
    'zero allows unlimited foreground and background playback tabs only',
    () {
      final workspace = WorkspaceTabs()..playbackTabLimit = 0;
      for (var i = 0; i < WorkspaceTabs.maximumTabs - 1; i++) {
        expect(workspace.acceptRoute(Uri.parse('/user/$i')), isTrue);
      }
      expect(workspace.acceptRoute(Uri.parse('/user/extra')), isFalse);
      for (var i = 0; i < 70; i++) {
        expect(workspace.acceptRoute(Uri.parse('/video/$i')), isTrue);
        expect(workspace.addBackgroundTab(Uri.parse('/live/$i')), isTrue);
      }
      expect(workspace.tabs.where((tab) => tab.isPlayback), hasLength(140));
      expect(workspace.addBackgroundTab(Uri.parse('/user/extra')), isFalse);
      workspace.playbackTabLimit = 16;
      expect(workspace.acceptRoute(Uri.parse('/video/extra')), isFalse);
      expect(workspace.addBackgroundTab(Uri.parse('/live/extra')), isFalse);
      expect(workspace.acceptRoute(Uri.parse('/video/0')), isTrue);
      expect(workspace.tabs.where((tab) => tab.isPlayback), hasLength(140));
    },
  );

  test('single page revisiting the current video returns to the newer profile first', () {
    final workspace = WorkspaceTabs()..setSingleMode(true);
    for (final path in [
      '/video/A',
      '/user/1',
      '/video/B',
      '/user/2',
      '/video/B',
      '/video/C',
    ]) {
      workspace.acceptRoute(Uri.parse(path));
    }
    for (final path in [
      '/video/B',
      '/user/2',
      '/video/B',
      '/user/1',
      '/video/A',
      '/',
    ]) {
      expect(workspace.backDestination()?.location.path, path);
      expect(workspace.goBack(), isTrue);
      expect(workspace.active.location.path, path);
    }
    expect(workspace.tabs, hasLength(1));
  });
  test(
    'video titles survive route commits, part changes and tab selection',
    () {
      final workspace = WorkspaceTabs();
      final location = Uri.parse('/video/BV1ab411c7mD');
      workspace.acceptRoute(location);
      final id = workspace.activeId;
      expect(workspace.active.title, 'BV1ab411c7mD');
      expect(
        workspace.updatePlaybackTitle(id, '视频标题', location: location),
        isTrue,
      );
      workspace.acceptRoute(workspace.active.route);
      expect(workspace.active.title, '视频标题');
      workspace.updateLocation(id, Uri.parse('$location?cid=2'));
      expect(workspace.active.title, '视频标题');
      workspace.select('home');
      workspace.select(id);
      expect(workspace.active.title, '视频标题');
      expect(workspace.active.location.queryParameters['cid'], '2');
      expect(
        workspace.updatePlaybackTitle(id, '视频标题', location: location),
        isFalse,
      );
      expect(
        workspace.updatePlaybackTitle(id, '  ', location: location),
        isFalse,
      );
      expect(workspace.active.title, '视频标题');
    },
  );

  test('video replacement clears its title and rejects stale metadata', () {
    final workspace = WorkspaceTabs()..setDualMode(true);
    final first = Uri.parse('/video/BV1ab411c7mD');
    final second = Uri.parse('/video/BV1cd411c7mD');
    workspace.acceptRoute(first);
    final id = workspace.activeId;
    workspace.updatePlaybackTitle(id, '第一个视频', location: first);
    workspace.acceptRoute(second);
    expect(workspace.activeId, id);
    expect(workspace.active.title, 'BV1cd411c7mD');
    expect(
      workspace.updatePlaybackTitle(id, '迟到的标题', location: first),
      isFalse,
    );
    expect(
      workspace.updatePlaybackTitle(id, '第二个视频', location: second),
      isTrue,
    );
    expect(workspace.active.title, '第二个视频');
    workspace.close(id);
    expect(workspace.updatePlaybackTitle(id, '已关闭', location: second), isFalse);
    expect(workspace.tabs, hasLength(1));
  });

  test('background video metadata renames only its owning tab', () {
    final workspace = WorkspaceTabs();
    final first = Uri.parse('/video/BV1ab411c7mD');
    workspace.acceptRoute(first);
    final id = workspace.activeId;
    workspace.acceptRoute(Uri.parse('/video/BV1cd411c7mD'));
    final activeId = workspace.activeId;
    workspace.updatePlaybackTitle(id, '后台视频', location: first);
    expect(workspace.activeId, activeId);
    expect(workspace.active.title, 'BV1cd411c7mD');
    expect(workspace.tabs.firstWhere((tab) => tab.id == id).title, '后台视频');
    workspace.updateLocation(id, Uri.parse('/search?q=测试'));
    expect(workspace.tabs.firstWhere((tab) => tab.id == id).title, '搜索：测试');
  });

  test('latest playback follows visits and falls back when pages close', () {
    final workspace = WorkspaceTabs();
    expect(workspace.latestPlayback, isNull);
    final media = <WorkspaceTab>[];
    for (final route in ['/video/A', '/pgc/42', '/live/12', '/offline/task']) {
      workspace.acceptRoute(Uri.parse(route));
      media.add(workspace.active);
      expect(workspace.latestPlayback?.id, media.last.id);
    }
    workspace.select(media.first.id);
    workspace.acceptRoute(Uri.parse('/?channel=dynamic'));
    expect(workspace.latestPlayback?.id, media.first.id);
    // A background source update is not a visit to that media page.
    workspace.updateLocation(media.last.id, Uri.parse('/offline/next'));
    expect(workspace.latestPlayback?.id, media.first.id);
    for (final tab in [media.first, ...media.skip(1).toList().reversed]) {
      expect(workspace.latestPlayback?.id, tab.id);
      expect(workspace.close(tab.id), isTrue);
    }
    expect(workspace.latestPlayback, isNull);
  });

  test('multi-tab latest playback survives root navigation and bounded Back history', () {
    final workspace = WorkspaceTabs();
    workspace.acceptRoute(Uri.parse('/video/A'));
    final first = workspace.active;
    workspace.acceptRoute(Uri.parse('/video/B'));
    final second = workspace.active;
    workspace.select(first.id);
    workspace.acceptRoute(Uri.parse('/?channel=dynamic'));
    for (var index = 0; index < WorkspaceTabs.maximumHistory * 2; index++) {
      workspace.acceptRoute(Uri.parse('/user/${index % 2}'));
    }
    expect(workspace.latestPlayback?.id, first.id);
    expect(workspace.close(first.id), isTrue);
    expect(workspace.latestPlayback?.id, second.id);
    workspace.setDualMode(true);
    expect(workspace.playbackId, second.id);
    expect(workspace.latestPlayback?.id, second.id);
  });

  test('Back and closing the selected tab count as playback visits', () {
    final workspace = WorkspaceTabs();
    workspace.acceptRoute(Uri.parse('/video/A'));
    final first = workspace.active;
    workspace.acceptRoute(Uri.parse('/video/B'));
    final second = workspace.active;
    expect(workspace.goBack(), isTrue);
    expect(workspace.latestPlayback?.id, first.id);
    workspace.select(second.id);
    workspace.acceptRoute(Uri.parse('/user/42'));
    expect(workspace.close(workspace.activeId), isTrue);
    expect(workspace.activeId, second.id);
    expect(workspace.latestPlayback?.id, second.id);
  });

  test('single player Home closes media and restores the entry search', () {
    final workspace = WorkspaceTabs()..setSingleMode(true);
    workspace.acceptRoute(Uri.parse('/?channel=popular'));
    workspace.acceptRoute(Uri.parse('/search?q=cat'));
    final entry = workspace.active;
    workspace.acceptRoute(Uri.parse('/video/A'));
    workspace.acceptRoute(Uri.parse('/user/42'));
    workspace.acceptRoute(Uri.parse('/video/B'));
    for (var index = 0; index < 100; index++) {
      workspace.acceptRoute(Uri.parse(index.isEven ? '/user/42' : '/video/B'));
    }
    workspace.returnFromPlayback();
    expect(workspace.activeId, entry.id);
    expect(workspace.active.location, entry.location);
    expect(workspace.tabs.where((tab) => tab.isPlayback), isEmpty);
    expect(workspace.goBack(), isTrue);
    expect(workspace.active.location, Uri.parse('/?channel=popular'));
  });

  test('single player Home protects its entry page at capacity', () {
    final workspace = WorkspaceTabs()..setSingleMode(true);
    workspace.acceptRoute(Uri.parse('/search?q=cat'));
    final entry = workspace.active;
    workspace.acceptRoute(Uri.parse('/video/A'));
    for (var index = 0; index < 40; index++) {
      workspace.acceptRoute(Uri.parse('/user/$index'));
    }
    workspace.acceptRoute(Uri.parse('/video/B'));
    workspace.returnFromPlayback();
    expect(workspace.activeId, entry.id);
    expect(workspace.tabs.where((tab) => tab.isPlayback), isEmpty);
  });

  test('dual player Home preserves media and the browsing destination', () {
    final workspace = WorkspaceTabs()..setDualMode(true);
    workspace.acceptRoute(Uri.parse('/search?q=cat'));
    final entry = workspace.active;
    workspace.acceptRoute(Uri.parse('/video/A'));
    workspace.acceptRoute(Uri.parse('/video/B'));
    final media = workspace.active;
    final history = workspace.playbackHistory;
    workspace.returnFromPlayback();
    expect(workspace.activeId, entry.id);
    expect(workspace.tabs, contains(media));
    expect(workspace.playbackHistory, history);
    expect(workspace.playbackId, media.id);
  });

  test('multiple player Home opens the home root and retains media tabs', () {
    final workspace = WorkspaceTabs();
    workspace.acceptRoute(Uri.parse('/me'));
    workspace.acceptRoute(Uri.parse('/video/A'));
    workspace.acceptRoute(Uri.parse('/video/B'));
    final media = workspace.tabs.where((tab) => tab.isPlayback).toList();
    workspace.returnFromPlayback();
    expect(workspace.activeId, 'home');
    expect(workspace.active.location.path, '/');
    expect(workspace.tabs, containsAll(media));
  });

  test('single page retains repeated visits past the multi-tab limit', () {
    final workspace = WorkspaceTabs()..setSingleMode(true);
    workspace.acceptRoute(Uri.parse('/video/A'));
    for (var index = 0; index < 100; index++) {
      workspace.acceptRoute(Uri.parse(index.isEven ? '/user/42' : '/video/A'));
    }
    var count = 0;
    while (workspace.canGoBack) {
      final destination = workspace.backDestination();
      expect(workspace.goBack(), isTrue);
      expect(workspace.active.id, destination?.id);
      count++;
      expect(count, lessThanOrEqualTo(101));
    }
    expect(count, 101);
    expect(workspace.activeId, 'home');
    expect(workspace.tabs, hasLength(1));
  });

  for (final media in [
    '/video/A?cid=2',
    '/pgc/episode/3',
    '/live/42',
    '/offline/task',
  ]) {
    test(
      'single page returns through spaces to $media and releases popped pages',
      () {
        final workspace = WorkspaceTabs()..setSingleMode(true);
        workspace.acceptRoute(Uri.parse(media));
        final playback = workspace.active;
        workspace.acceptRoute(Uri.parse('/user/42'));
        final profile = workspace.active;
        workspace.acceptRoute(Uri.parse('/search?q=cat'));
        final search = workspace.active;
        expect(workspace.backDestination()?.id, profile.id);
        expect(workspace.goBack(), isTrue);
        expect(workspace.active.id, profile.id);
        expect(workspace.tabs.map((tab) => tab.id), isNot(contains(search.id)));
        workspace.acceptRoute(workspace.active.route);
        expect(workspace.backDestination()?.id, playback.id);
        expect(workspace.goBack(), isTrue);
        expect(workspace.active.location, playback.location);
        expect(workspace.active.id, playback.id);
        expect(
          workspace.tabs.map((tab) => tab.id),
          isNot(contains(profile.id)),
        );
        expect(
          workspace.updateLocation(profile.id, Uri.parse('/user/99')),
          isFalse,
        );
        expect(workspace.goBack(), isTrue);
        expect(workspace.activeId, 'home');
        expect(workspace.tabs, hasLength(1));
        expect(workspace.canGoBack, isFalse);
      },
    );
  }

  test('single page keeps repeated visits until their last pop', () {
    final workspace = WorkspaceTabs()..setSingleMode(true);
    workspace.acceptRoute(Uri.parse('/video/A?cid=2'));
    final first = workspace.active;
    workspace.acceptRoute(Uri.parse('/user/42'));
    final profile = workspace.active;
    workspace.acceptRoute(Uri.parse('/video/B'));
    final second = workspace.active;
    workspace.acceptRoute(profile.location);
    expect(workspace.active.id, profile.id);
    expect(workspace.goBack(), isTrue);
    expect(workspace.active.id, second.id);
    expect(workspace.tabs.map((tab) => tab.id), contains(profile.id));
    expect(workspace.goBack(), isTrue);
    expect(workspace.active.id, profile.id);
    expect(second.id, first.id);
    expect(workspace.latestPlayback?.location, first.location);
    expect(workspace.goBack(), isTrue);
    expect(workspace.active.id, first.id);
    expect(workspace.active.location.queryParameters['cid'], '2');
    expect(workspace.tabs, hasLength(2));
  });

  test('single page bounds its cache and preserves the last playback behind spaces', () {
    final workspace = WorkspaceTabs()..setSingleMode(true);
    workspace.acceptRoute(Uri.parse('/video/A'));
    final playback = workspace.activeId;
    for (var index = 0; index < 80; index++) {
      expect(workspace.acceptRoute(Uri.parse('/user/$index')), isTrue);
    }
    expect(workspace.tabs, hasLength(WorkspaceTabs.maximumTabs));
    var backs = 0;
    while (!workspace.active.isPlayback && workspace.goBack()) {
      backs++;
    }
    expect(backs, 80);
    expect(workspace.activeId, playback);
    expect(workspace.goBack(), isTrue);
    expect(workspace.tabs, hasLength(1));
  });

  test('switching from dual to single keeps media history before consuming the page', () {
    final workspace = WorkspaceTabs()..setDualMode(true);
    workspace.acceptRoute(Uri.parse('/video/A?cid=2'));
    final playback = workspace.activeId;
    workspace.acceptRoute(Uri.parse('/video/B'));
    workspace.setDualMode(false);
    workspace.setSingleMode(true);
    workspace.acceptRoute(Uri.parse('/user/42'));
    expect(workspace.goBack(), isTrue);
    expect(workspace.activeId, playback);
    expect(workspace.active.location.path, '/video/B');
    expect(workspace.backDestination()?.location, Uri.parse('/video/A?cid=2'));
    expect(workspace.goBack(), isTrue);
    expect(workspace.activeId, playback);
    expect(workspace.active.location, Uri.parse('/video/A?cid=2'));
    expect(workspace.goBack(), isTrue);
    expect(workspace.tabs, hasLength(1));
  });

  test('single page treats root selection and same-page changes as history boundaries', () {
    final workspace = WorkspaceTabs()..setSingleMode(true);
    workspace.acceptRoute(Uri.parse('/video/A'));
    final playback = workspace.activeId;
    workspace.acceptRoute(Uri.parse('/video/A?cid=2&tab=$playback'));
    workspace.acceptRoute(Uri.parse('/user/42'));
    expect(workspace.goBack(), isTrue);
    expect(workspace.active.location.queryParameters['cid'], '2');
    workspace.acceptRoute(Uri.parse('/settings'));
    expect(workspace.canGoBack, isFalse);
    workspace.acceptRoute(Uri.parse('/settings?section=playback&tab=home'));
    workspace.acceptRoute(Uri.parse('/user/43'));
    expect(workspace.goBack(), isTrue);
    expect(workspace.active.location.path, '/settings');
    expect(workspace.canGoBack, isFalse);
  });

  for (final dual in [true, false]) {
    test(
      'Back previews match commits without consuming history in dual=$dual',
      () {
        final workspace = WorkspaceTabs()..setDualMode(dual);
        for (final location in [
          '/history',
          '/user/42',
          '/video/A',
          '/video/B',
        ]) {
          workspace.acceptRoute(Uri.parse(location));
        }
        while (workspace.canGoBack) {
          final current = workspace.active;
          final tabs = workspace.tabs;
          final preview = workspace.backDestination();
          expect(preview, isNotNull);
          expect(workspace.active, same(current));
          expect(workspace.tabs, tabs);
          expect(workspace.backDestination()?.location, preview?.location);
          expect(workspace.goBack(), isTrue);
          expect(workspace.active.id, preview?.id);
          expect(workspace.active.location, preview?.location);
        }
        expect(workspace.backDestination(), isNull);
      },
    );

    test('inbox preview restores root identity in dual=$dual', () {
      final workspace = WorkspaceTabs()..setDualMode(dual);
      workspace.acceptRoute(Uri.parse('/settings?section=shortcuts'));
      workspace.acceptRoute(Uri.parse('/messages'));
      final preview = workspace.backDestination(fromMessages: true);
      expect(workspace.active.isMessages, isTrue);
      expect(preview?.location.toString(), '/settings?section=shortcuts');
      expect(workspace.returnFromMessages(), isTrue);
      expect(workspace.active.location, preview?.location);
    });
  }

  test('inbox Back to playback keeps its browsing slot and media history', () {
    final workspace = WorkspaceTabs()..setDualMode(true);
    workspace.acceptRoute(Uri.parse('/search?q=cat'));
    final search = workspace.activeId;
    workspace.acceptRoute(Uri.parse('/video/A'));
    workspace.acceptRoute(Uri.parse('/video/B'));
    final playback = workspace.activeId;
    workspace.acceptRoute(Uri.parse('/messages'));
    expect(workspace.returnFromMessages(), isTrue);
    expect(workspace.activeId, playback);
    expect(workspace.active.location.path, '/video/B');
    expect(workspace.browseId, search);
    expect(workspace.goBack(), isTrue);
    expect(workspace.active.location.path, '/video/A');
    expect(workspace.goBack(), isTrue);
    expect(workspace.activeId, search);
  });

  for (final dual in [true, false]) {
    test('inbox Back restores its root entry and query in dual=$dual', () {
      final workspace = WorkspaceTabs()..setDualMode(dual);
      for (final route in [
        '/?channel=popular&section=每周必看',
        '/settings?section=shortcuts',
        '/me',
      ]) {
        workspace.acceptRoute(Uri.parse(route));
        final origin = workspace.active.location;
        workspace.acceptRoute(Uri.parse('/messages?talker=2'));
        workspace.acceptRoute(Uri.parse('/messages?tab=home'));
        expect(workspace.canReturnFromMessages, isTrue);
        expect(workspace.returnFromMessages(), isTrue);
        expect(workspace.active.location, origin);
        expect(workspace.activeId, 'home');
        expect(workspace.tabs, hasLength(1));
        expect(workspace.canReturnFromMessages, isFalse);
        expect(workspace.returnFromMessages(), isFalse);
        expect(workspace.goBack(), isFalse);
      }
    });

    test(
      'inbox Back restores the entry page and its history in dual=$dual',
      () {
        final workspace = WorkspaceTabs()..setDualMode(dual);
        final root = Uri.parse('/?channel=videoDynamic');
        workspace.acceptRoute(root);
        workspace.acceptRoute(Uri.parse('/search?q=cat'));
        final search = workspace.active;
        workspace.acceptRoute(Uri.parse('/user/42'));
        final profile = workspace.active;
        workspace.acceptRoute(Uri.parse('/messages?talker=42'));
        workspace.acceptRoute(Uri.parse('/messages'));
        expect(workspace.returnFromMessages(), isTrue);
        expect(workspace.activeId, profile.id);
        expect(workspace.tabs.first.location, root);
        workspace.acceptRoute(workspace.active.route);
        expect(workspace.goBack(), isTrue);
        expect(workspace.activeId, search.id);
        expect(workspace.goBack(), isTrue);
        expect(workspace.active.location, root);
        expect(workspace.canReturnFromMessages, isFalse);
        expect(workspace.goBack(), isFalse);
      },
    );

    test('inbox Back never recreates a closed entry page in dual=$dual', () {
      final workspace = WorkspaceTabs()..setDualMode(dual);
      workspace.acceptRoute(Uri.parse('/me'));
      workspace.acceptRoute(Uri.parse('/search?q=cat'));
      final search = workspace.activeId;
      workspace.acceptRoute(Uri.parse('/messages'));
      expect(workspace.close(search), isTrue);
      expect(workspace.returnFromMessages(), isTrue);
      expect(workspace.active.location.path, '/me');
      expect(workspace.tabs, hasLength(1));
      expect(workspace.goBack(), isFalse);
    });

    test(
      'a profile starting another chat cannot loop into inbox in dual=$dual',
      () {
        final workspace = WorkspaceTabs()..setDualMode(dual);
        workspace.acceptRoute(Uri.parse('/messages'));
        workspace.acceptRoute(Uri.parse('/user/42'));
        final profile = workspace.activeId;
        workspace.acceptRoute(Uri.parse('/messages?talker=42'));
        expect(workspace.returnFromMessages(), isTrue);
        expect(workspace.activeId, profile);
        expect(workspace.goBack(), isTrue);
        expect(workspace.active.location.path, '/');
        expect(workspace.goBack(), isFalse);
      },
    );
  }

  test('desktop browser back skips playback visits and keeps the player', () {
    final workspace = WorkspaceTabs()..setDualMode(true);
    workspace.acceptRoute(Uri.parse('/search?q=cat'));
    final search = workspace.activeId;
    workspace.acceptRoute(Uri.parse('/video/A'));
    final playback = workspace.activeId;
    workspace.acceptRoute(Uri.parse('/history'));
    final history = workspace.activeId;
    expect(workspace.canGoBackBrowsing, isTrue);
    expect(workspace.goBackBrowsing(), isTrue);
    expect(workspace.activeId, search);
    expect(workspace.tabs.map((tab) => tab.id), isNot(contains(history)));
    expect(workspace.playbackId, playback);
    expect(
      workspace.tabs.where((tab) => tab.id == playback).single.location.path,
      '/video/A',
    );
    expect(workspace.goBackBrowsing(), isTrue);
    expect(workspace.activeId, 'home');
    expect(workspace.tabs.map((tab) => tab.id), isNot(contains(search)));
    expect(workspace.goBackBrowsing(), isFalse);
  });

  test(
    'dual slots reuse media, back restores URI and close returns to browsing',
    () {
      final workspace = WorkspaceTabs()..setDualMode(true);
      workspace.acceptRoute(Uri.parse('/search?q=cat'));
      final browse = workspace.active;
      workspace.acceptRoute(Uri.parse('/video/A?cid=2&queue=test'));
      final playback = workspace.active.id;
      workspace.acceptRoute(Uri.parse('/video/B'));
      workspace.acceptRoute(Uri.parse('/pgc/episode/3'));
      expect(workspace.visibleTabs.map((tab) => tab.id), [browse.id, playback]);
      expect(workspace.tabs, hasLength(3));
      expect(workspace.goBack(), isTrue);
      expect(workspace.active.location.path, '/video/B');
      // Committing the selected route must not reinsert the item just popped.
      workspace.acceptRoute(workspace.active.route);
      expect(workspace.goBack(), isTrue);
      expect(workspace.active.location, Uri.parse('/video/A?cid=2&queue=test'));
      expect(workspace.close(playback), isTrue);
      expect(workspace.active, same(browse));
      expect(workspace.visibleTabs, hasLength(1));
      expect(workspace.close(browse.id), isFalse);
    },
  );

  test(
    'dual history ignores advancement and rejects an obsolete page callback',
    () {
      final workspace = WorkspaceTabs()..setDualMode(true);
      workspace.acceptRoute(Uri.parse('/video/A'));
      final first = workspace.active;
      workspace.acceptRoute(Uri.parse('/video/B'));
      expect(
        workspace.updateLocation(
          first.id,
          Uri.parse('/video/stale'),
          expectedLocation: first.location,
        ),
        isFalse,
      );
      workspace.updateLocation(first.id, Uri.parse('/video/C?queue=test'));
      workspace.goBack();
      expect(workspace.active.location.path, '/video/A');
      workspace.goBack();
      expect(workspace.active.id, 'home');
      expect(workspace.playbackId, isNull);
      expect(workspace.tabs.map((tab) => tab.id), isNot(contains(first.id)));
      workspace.cycle();
      expect(workspace.active.id, 'home');
      expect(
        workspace.updateLocation(first.id, Uri.parse('/video/late')),
        isFalse,
      );
      workspace.acceptRoute(Uri.parse('/video/fresh'));
      expect(workspace.active.id, isNot(first.id));
      workspace.goBack();
      expect(workspace.active.id, 'home');
    },
  );

  test(
    'mode changes retain old tabs and dual history outlives mounted views',
    () {
      final workspace = WorkspaceTabs();
      workspace.acceptRoute(Uri.parse('/video/old'));
      final old = workspace.active;
      workspace.acceptRoute(Uri.parse('/video/current'));
      workspace.setDualMode(true);
      for (var index = 0; index < 40; index++) {
        workspace.acceptRoute(Uri.parse('/video/$index'));
        workspace.acceptRoute(Uri.parse('/search?q=$index'));
      }
      expect(workspace.tabs, hasLength(WorkspaceTabs.maximumTabs));
      expect(workspace.visibleTabs, hasLength(2));
      workspace.select(workspace.playbackId!);
      var count = 0;
      while (workspace.active.isPlayback) {
        workspace.goBack();
        count++;
      }
      expect(count, 41);
      // Capacity eviction is permitted; mode changes themselves never discard.
      workspace.setDualMode(false);
      expect(workspace.visibleTabs, workspace.tabs);
      expect(workspace.tabs.where((tab) => tab.id == old.id), isEmpty);
    },
  );

  test('switching modes alone preserves all retained pages and selection', () {
    final workspace = WorkspaceTabs();
    workspace.acceptRoute(Uri.parse('/video/A'));
    workspace.acceptRoute(Uri.parse('/video/B'));
    workspace.acceptRoute(Uri.parse('/search?q=keep'));
    final before = workspace.tabs;
    final active = workspace.active;
    workspace.setDualMode(true);
    expect(workspace.visibleTabs, hasLength(2));
    workspace.setDualMode(false);
    expect(workspace.tabs, before);
    expect(workspace.active, same(active));
  });
  test(
    'profile recipients reuse the inbox and consume intent without a visit',
    () {
      final workspace = WorkspaceTabs();
      workspace.acceptRoute(Uri.parse('/messages'));
      final inboxId = workspace.activeId;
      workspace.acceptRoute(Uri.parse('/user/2'));
      final profileId = workspace.activeId;
      workspace.acceptRoute(Uri.parse('/messages?talker=2'));
      expect(workspace.activeId, inboxId);
      expect(workspace.tabs, hasLength(2));
      expect(workspace.active.location.queryParameters['talker'], '2');
      workspace.acceptRoute(Uri.parse('/messages?tab=$inboxId'));
      expect(workspace.goBack(), isFalse);
      expect(workspace.activeId, 'home');
      expect(workspace.tabs.map((tab) => tab.id), contains(profileId));
    },
  );
  test('background playback updates preserve selection and visit history', () {
    final workspace = WorkspaceTabs();
    workspace.acceptRoute(Uri.parse('/video/BV1234567890?queue=fixture'));
    final videoId = workspace.activeId;
    workspace.acceptRoute(Uri.parse('/search?q=still-reading'));
    final searchId = workspace.activeId;
    expect(
      workspace.updateLocation(
        videoId,
        Uri.parse('/video/BV0987654321?queue=fixture&tab=$videoId'),
      ),
      isTrue,
    );
    expect(workspace.activeId, searchId);
    expect(workspace.tabs, hasLength(3));
    expect(
      workspace.tabs.firstWhere((tab) => tab.id == videoId).location,
      Uri.parse('/video/BV0987654321?queue=fixture'),
    );
    expect(workspace.goBack(), isTrue);
    expect(workspace.activeId, videoId);
    expect(workspace.active.location.path, '/video/BV0987654321');
    expect(workspace.goBack(), isTrue);
    expect(workspace.activeId, 'home');
    expect(workspace.canGoBack, isFalse);
  });

  test('late playback cannot recreate closed tabs or replace pinned home', () {
    final workspace = WorkspaceTabs();
    workspace.acceptRoute(Uri.parse('/video/BV1234567890'));
    final videoId = workspace.activeId;
    workspace.close(videoId);
    expect(
      workspace.updateLocation(videoId, Uri.parse('/video/BV0987654321')),
      isFalse,
    );
    expect(
      workspace.updateLocation('home', Uri.parse('/video/BV0987654321')),
      isFalse,
    );
    expect(workspace.tabs, hasLength(1));
    expect(workspace.activeId, 'home');
    expect(workspace.canGoBack, isFalse);
  });

  test(
    'back follows visits, reuses pages and does not record route commits',
    () {
      final workspace = WorkspaceTabs();
      workspace.acceptRoute(Uri.parse('/search?q=test'));
      final search = workspace.active;
      workspace.acceptRoute(Uri.parse('/video/BV1234567890'));
      final video = workspace.active;
      workspace.select(search.id);
      workspace.acceptRoute(search.route);
      expect(workspace.goBack(), isTrue);
      expect(workspace.activeId, video.id);
      workspace.acceptRoute(video.route);
      expect(workspace.goBack(), isTrue);
      expect(workspace.activeId, search.id);
      expect(workspace.goBack(), isTrue);
      expect(workspace.activeId, 'home');
      expect(workspace.canGoBack, isFalse);
      expect(workspace.tabs, hasLength(3));
    },
  );

  test('settings categories stay on the primary root without a visit', () {
    final workspace = WorkspaceTabs();
    workspace.acceptRoute(Uri.parse('/?channel=bangumi&tab=home'));
    workspace.acceptRoute(Uri.parse('/settings'));
    workspace.acceptRoute(
      Uri.parse('/settings?section=playback&tab=${workspace.activeId}'),
    );
    expect(workspace.goBack(), isFalse);
    expect(workspace.active.location.queryParameters['section'], 'playback');
    expect(workspace.canGoBack, isFalse);
    expect(workspace.tabs, hasLength(1));
  });

  test(
    'workspace back keeps repeated destinations and their retained pages',
    () {
      final workspace = WorkspaceTabs();
      workspace.acceptRoute(Uri.parse('/search?q=test'));
      final search = workspace.active;
      workspace.acceptRoute(Uri.parse('/video/BV1234567890'));
      final video = workspace.active;
      workspace.acceptRoute(Uri.parse('/search?q=test'));
      workspace.goBack();
      expect(workspace.activeId, video.id);
      expect(workspace.tabs.map((tab) => tab.id), contains(search.id));
      workspace.goBack();
      expect(workspace.activeId, search.id);
      expect(workspace.tabs.map((tab) => tab.id), contains(video.id));
      workspace.goBack();
      expect(workspace.tabs, hasLength(3));
      expect(workspace.goBack(), isFalse);
    },
  );

  test('closing a page removes stale visits from back history', () {
    final workspace = WorkspaceTabs();
    workspace.acceptRoute(Uri.parse('/search?q=test'));
    final search = workspace.activeId;
    workspace.acceptRoute(Uri.parse('/settings'));
    workspace.select(search);
    workspace.close(search);
    expect(workspace.activeId, 'home');
    expect(workspace.goBack(), isFalse);
    expect(workspace.active.location.path, '/settings');
    expect(workspace.activeId, 'home');
    expect(workspace.canGoBack, isFalse);
  });

  test('dual Back restores an evicted browsing origin behind the player', () {
    final workspace = WorkspaceTabs()..setDualMode(true);
    workspace.acceptRoute(Uri.parse('/search?q=cat'));
    workspace.acceptRoute(Uri.parse('/video/A'));
    for (var i = 0; i < 30; i++) {
      workspace.acceptRoute(Uri.parse('/user/$i'));
    }
    for (var i = 0; i < 30; i++) {
      expect(workspace.goBack(includePlayback: true), isTrue);
    }
    expect(workspace.active.location.path, '/video/A');
    expect(workspace.visibleTabs.first.location, Uri.parse('/search?q=cat'));
    expect(workspace.goBack(), isTrue);
    expect(workspace.active.location, Uri.parse('/search?q=cat'));
  });

  test('dual browsing evicts old pages and remains bounded past 16', () {
    final workspace = WorkspaceTabs()..setDualMode(true);
    for (var i = 0; i < 40; i++) {
      expect(workspace.acceptRoute(Uri.parse('/search?q=$i')), isTrue);
    }
    expect(workspace.tabs, hasLength(WorkspaceTabs.maximumTabs));
    expect(workspace.active.location.queryParameters['q'], '39');
    expect(workspace.tabs.first.id, 'home');
    var backCount = 0;
    while (workspace.goBack()) {
      backCount++;
    }
    expect(backCount, 40);
    expect(workspace.activeId, 'home');
    expect(workspace.tabs, hasLength(1));
  });

  test('all primary routes share the protected root without visits', () {
    final workspace = WorkspaceTabs();
    for (final route in [
      '/me',
      '/messages?talker=2&tab=old-inbox',
      '/downloads?tab=old-downloads',
      '/settings?section=shortcuts&tab=old-settings',
      '/?channel=popular&section=每周必看',
      '/me?tab=obsolete',
      '/?channel=live&section=我的关注&tab=home',
    ]) {
      workspace.acceptRoute(Uri.parse(route));
      expect(workspace.activeId, 'home');
      expect(workspace.active.isRoot, isTrue);
      expect(workspace.active.pinned, isTrue);
      expect(workspace.tabs, hasLength(1));
      expect(workspace.canGoBack, isFalse);
      expect(workspace.close('home'), isFalse);
    }
    expect(workspace.updateLocation('home', Uri.parse('/me')), isTrue);
    expect(workspace.active.isAccount, isTrue);
    expect(workspace.active.title, '我的');
    expect(workspace.updateLocation('home', Uri.parse('/user/2')), isFalse);
    final browse = workspace.addBrowseTab();
    workspace.acceptRoute(Uri.parse('/?channel=popular&tab=${browse.id}'));
    expect(workspace.activeId, browse.id);
    expect(workspace.active.pinned, isFalse);
    workspace.acceptRoute(Uri.parse('/me?tab=${browse.id}'));
    expect(workspace.activeId, 'home');
    expect(workspace.tabs, hasLength(2));
  });

  test(
    'dual primary navigation removes browsing pages and keeps media history',
    () {
      final workspace = WorkspaceTabs()..setDualMode(true);
      workspace.acceptRoute(Uri.parse('/user/42'));
      final profile = workspace.active;
      workspace.acceptRoute(Uri.parse('/article/123'));
      workspace.acceptRoute(Uri.parse('/video/A'));
      workspace.acceptRoute(Uri.parse('/video/B'));
      final playback = workspace.active;

      expect(workspace.closeTemporaryBrowsingPages(), isTrue);
      expect(workspace.active, same(playback));
      expect(workspace.playbackId, playback.id);
      expect(workspace.browseId, 'home');
      expect(workspace.tabs.map((tab) => tab.id), ['home', playback.id]);
      expect(workspace.updateLocation(profile.id, profile.location), isFalse);

      workspace.acceptRoute(Uri.parse('/settings?section=playback'));
      expect(workspace.canGoBack, isFalse);
      expect(workspace.backDestination(), isNull);
      expect(workspace.closeTemporaryBrowsingPages(), isFalse);
      workspace.select(playback.id);
      expect(workspace.goBack(), isTrue);
      expect(workspace.active.location.path, '/video/A');
      expect(workspace.goBack(), isTrue);
      expect(
        workspace.active.location,
        Uri.parse('/settings?section=playback'),
      );
      workspace.acceptRoute(profile.location);
      expect(workspace.activeId, isNot(profile.id));
    },
  );

  for (final single in [false, true]) {
    test('primary navigation cleanup preserves pages with single=$single', () {
      final workspace = WorkspaceTabs()..setSingleMode(single);
      workspace.acceptRoute(Uri.parse('/user/42'));
      final profile = workspace.active;
      expect(workspace.closeTemporaryBrowsingPages(), isFalse);
      workspace.acceptRoute(Uri.parse('/me'));
      expect(workspace.tabs, contains(profile));
    });
  }

  test('dual Back consumes transient pages and falls back to the My root', () {
    final workspace = WorkspaceTabs()..setDualMode(true);
    workspace.acceptRoute(Uri.parse('/me'));
    workspace.acceptRoute(Uri.parse('/search?q=keep'));
    final search = workspace.activeId;
    workspace.acceptRoute(Uri.parse('/user/42'));
    final profile = workspace.activeId;
    expect(workspace.goBack(), isTrue);
    expect(workspace.activeId, search);
    expect(workspace.tabs.map((tab) => tab.id), isNot(contains(profile)));
    expect(workspace.updateLocation(profile, Uri.parse('/user/43')), isFalse);
    expect(workspace.goBack(), isTrue);
    expect(workspace.activeId, 'home');
    expect(workspace.active.isAccount, isTrue);
    expect(workspace.tabs, hasLength(1));
    expect(workspace.goBack(), isFalse);
    workspace.setDualMode(false);
    expect(workspace.goBack(), isFalse);
  });

  test('repeated tab selection has a bounded navigation history', () {
    final workspace = WorkspaceTabs();
    final browse = workspace.addBrowseTab();
    for (var i = 0; i < 100; i++) {
      workspace.select(i.isEven ? 'home' : browse.id);
    }
    var backCount = 0;
    while (workspace.goBack()) {
      backCount++;
    }
    expect(backCount, WorkspaceTabs.maximumHistory);
  });

  test('messages reuse the fixed root while keeping the video tab', () {
    final workspace = WorkspaceTabs();
    workspace.acceptRoute(Uri.parse('/video/BV1234567890'));
    final video = workspace.active.id;
    workspace.acceptRoute(Uri.parse('/messages'));
    final messages = workspace.active.id;
    expect(workspace.active.title, '我的消息');
    workspace.acceptRoute(Uri.parse('/video/BV1234567890'));
    expect(workspace.active.id, video);
    workspace.acceptRoute(Uri.parse('/messages'));
    expect(workspace.active.id, messages);
    workspace.acceptRoute(Uri.parse('/messages?tab=$video'));
    expect(workspace.activeId, 'home');
    expect(workspace.tabs.firstWhere((tab) => tab.id == video).isVideo, isTrue);
    expect(messages, 'home');
    expect(workspace.tabs, hasLength(2));
  });
  test('user spaces reuse their tab by UID and preserve the video tab', () {
    final workspace = WorkspaceTabs();
    workspace.acceptRoute(Uri.parse('/video/BV1234567890'));
    final videoTab = workspace.active.id;
    workspace.acceptRoute(Uri.parse('/user/9007199254740993'));
    final userTab = workspace.active.id;
    expect(workspace.active.isProfile, isTrue);
    expect(workspace.active.title, '用户主页 · 9007199254740993');
    expect(workspace.tabs.length, 3);
    workspace.acceptRoute(Uri.parse('/user/42'));
    expect(workspace.active.id, isNot(userTab));
    workspace.acceptRoute(Uri.parse('/user/9007199254740993'));
    expect(workspace.active.id, userTab);
    expect(workspace.tabs.length, 4);
    workspace.close(userTab);
    expect(workspace.active.id, videoTab);
  });

  test(
    'pinned home, distinct browse tabs, query identity and adjacent close',
    () {
      final workspace = WorkspaceTabs();
      expect(workspace.close('home'), isFalse);
      final browse = workspace.addBrowseTab();
      expect(browse.id, isNot('home'));
      workspace.acceptRoute(Uri.parse('/search?q=猫'));
      final firstSearch = workspace.active;
      workspace.acceptRoute(Uri.parse('/search?q=狗'));
      final secondSearch = workspace.active;
      expect(secondSearch.id, isNot(firstSearch.id));
      workspace.acceptRoute(Uri.parse('/search?q=猫'));
      expect(workspace.activeId, firstSearch.id);
      expect(workspace.tabs.length, 4);
      workspace.close(firstSearch.id);
      expect(workspace.activeId, browse.id);
      workspace.acceptRoute(Uri.parse('/'));
      expect(workspace.activeId, 'home');
      expect(workspace.tabs.length, 3);
    },
  );

  test(
    'tab routes retain identity and a deep link cannot replace pinned home',
    () {
      final workspace = WorkspaceTabs();
      final browse = workspace.addBrowseTab();
      workspace.acceptRoute(Uri.parse('/?channel=popular&tab=${browse.id}'));
      expect(workspace.activeId, browse.id);
      expect(workspace.active.location.queryParameters['channel'], 'popular');
      expect(
        workspace.active.location.queryParameters.containsKey('tab'),
        isFalse,
      );
      workspace.acceptRoute(Uri.parse('/video/BV1234567890?tab=home'));
      expect(workspace.tabs.first.isBrowse, isTrue);
      expect(workspace.active.isVideo, isTrue);
      workspace.cycle();
      expect(workspace.activeId, 'home');
      workspace.cycle(backwards: true);
      expect(workspace.active.isVideo, isTrue);
    },
  );

  test('feature navigation respects workspace capacity', () {
    final workspace = WorkspaceTabs();
    for (var index = 0; index < 40; index++) {
      workspace.acceptRoute(Uri.parse('/search?q=query$index'));
    }
    expect(workspace.tabs.length, WorkspaceTabs.maximumTabs);
    expect(workspace.tabs.first.pinned, isTrue);
    expect(workspace.active.location.queryParameters['q'], 'query14');
  });
}
