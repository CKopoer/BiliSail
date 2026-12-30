import 'package:bilisail/app/workspace_navigation.dart';
import 'package:bilisail/features/feed/domain/home_channel.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('live belongs to home only in compact navigation and groups match the strip order', () {
    for (final compact in [false, true]) {
      final groups = HomeNavigation(compact: compact)
          .groups(HomeChannel.recommended);
      expect(groups.first, [
        HomeChannel.recommended,
        HomeChannel.popular,
        if (compact) HomeChannel.live,
        HomeChannel.bangumi,
        HomeChannel.guochuang,
        HomeChannel.cinema,
        HomeChannel.categories,
      ]);
      expect(groups[1], [HomeChannel.dynamic, HomeChannel.videoDynamic]);
      if (!compact) expect(groups[2], [HomeChannel.live]);
      expect(groups.last, [HomeChannel.watchLater, HomeChannel.favorites]);
      expect({
        for (final group in groups) ...group,
      }, HomeChannel.primaryValues.toSet());
    }
  });
  test(
    'each optional destination can be hidden independently at both widths',
    () {
      for (final compact in [false, true]) {
        for (final tab in HomeTab.values) {
          final normal = HomeNavigation(compact: compact);
          final filtered = HomeNavigation(compact: compact, hidden: {tab});
          List<String> names(HomeNavigation navigation) => [
            for (final section in [
              ...navigation.primary,
              ...navigation.utilities,
            ])
              section.name,
            for (final channel
                in navigation
                    .groups(HomeChannel.recommended)
                    .expand((group) => group))
              channel.name,
          ];
          expect(names(normal), contains(tab.name));
          expect(
            names(filtered),
            names(normal).where((name) => name != tab.name),
          );
          expect(
            filtered.bottom,
            normal.bottom.where((section) => section.name != tab.name),
          );
        }
      }
    },
  );
  test('only fixed destinations remain when all optional tabs are hidden', () {
    for (final compact in [false, true]) {
      final navigation = HomeNavigation(
        compact: compact,
        hidden: HomeTab.values.toSet(),
      );
      expect(navigation.primary, [
        WorkspaceSection.home,
        WorkspaceSection.dynamic,
        WorkspaceSection.mine,
      ]);
      expect(navigation.bottom, navigation.primary);
      expect(navigation.utilities, isEmpty);
      expect(navigation.channels(WorkspaceSection.home), [
        HomeChannel.recommended,
      ]);
      expect(navigation.channels(WorkspaceSection.dynamic), [
        HomeChannel.dynamic,
      ]);
      for (final channel in [
        'popular',
        'ranking',
        'bangumi',
        'guochuang',
        'cinema',
        'categories',
      ]) {
        expect(
          navigation.channelFor(Uri.parse('/?channel=$channel')),
          HomeChannel.recommended,
        );
      }
      expect(
        navigation.channelFor(Uri.parse('/?channel=videoDynamic')),
        HomeChannel.dynamic,
      );
      expect(
        navigation.groups(HomeChannel.live),
        contains(equals([HomeChannel.live])),
      );
    }
  });
  test(
    'return from settings drops hidden filters and preserves the workspace tab',
    () {
      const navigation = HomeNavigation(
        compact: true,
        hidden: {HomeTab.live, HomeTab.popular, HomeTab.videoDynamic},
      );
      for (final channel in ['live', 'popular', 'videoDynamic']) {
        final origin = Uri.parse('/?channel=$channel&section=old&tab=12');
        expect(navigation.settingsReturnLocation(origin).queryParameters, {
          'channel': channel == 'videoDynamic' ? 'dynamic' : 'recommended',
          'tab': '12',
        });
      }
      for (final origin in [
        '/?channel=bangumi&section=推荐',
        '/me?section=history',
      ]) {
        expect(
          navigation.settingsReturnLocation(Uri.parse(origin)),
          Uri.parse(origin),
        );
      }
    },
  );
  test('primary channel destinations jump while inner tabs animate', () {
    for (final compact in [false, true]) {
      for (final from in [HomeChannel.recommended, HomeChannel.popular]) {
        for (final to in [HomeChannel.dynamic, HomeChannel.videoDynamic]) {
          expect(
            shouldAnimateChannelSelection(from, to, compact: compact),
            isFalse,
          );
          expect(
            shouldAnimateChannelSelection(to, from, compact: compact),
            isFalse,
          );
        }
      }
      expect(
        shouldAnimateChannelSelection(
          HomeChannel.recommended,
          HomeChannel.popular,
          compact: compact,
        ),
        isTrue,
      );
      expect(
        shouldAnimateChannelSelection(
          HomeChannel.dynamic,
          HomeChannel.videoDynamic,
          compact: compact,
        ),
        isTrue,
      );
      expect(
        shouldAnimateChannelSelection(
          HomeChannel.live,
          HomeChannel.bangumi,
          compact: compact,
        ),
        compact,
      );
    }
  });
  test('utility roots have distinct navigation identities', () {
    for (final (path, section) in [
      ('/messages', WorkspaceSection.messages),
      ('/downloads', WorkspaceSection.downloads),
      ('/settings', WorkspaceSection.settings),
    ]) {
      for (final compact in [false, true]) {
        expect(sectionForLocation(Uri.parse(path), compact: compact), section);
        expect(HomeNavigation(compact: compact).channels(section), isEmpty);
      }
    }
  });
  test(
    'every existing channel belongs to exactly one group at either width',
    () {
      for (final compact in [true, false]) {
        final navigation = HomeNavigation(compact: compact);
        final sections = [
          WorkspaceSection.home,
          WorkspaceSection.dynamic,
          if (!compact) WorkspaceSection.live,
          WorkspaceSection.mine,
        ];
        final all = [
          for (final section in sections) ...navigation.channels(section),
        ];
        expect(all.toSet(), HomeChannel.primaryValues.toSet());
        expect(all.length, HomeChannel.primaryValues.length);
        for (final section in sections) {
          for (final channel in navigation.channels(section)) {
            expect(
              sectionForLocation(
                Uri.parse('/?channel=${channel.name}'),
                compact: compact,
              ),
              section,
            );
          }
        }
        expect(
          navigation.channels(WorkspaceSection.home),
          containsAll([
            HomeChannel.bangumi,
            HomeChannel.guochuang,
            HomeChannel.cinema,
          ]),
        );
      }
    },
  );
}
