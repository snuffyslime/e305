import 'package:e305/data/navigation/app_sections.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('AppSectionRegistry defines all 45 sections with unique storage keys and expected defaults', () {
    expect(AppSectionRegistry.all.length, 45);

    final keys = AppSectionRegistry.all.map((s) => s.storageKey).toSet();
    expect(keys.length, 45);

    const expectedDefaultVisible = {
      AppSectionId.search,
      AppSectionId.feed,
      AppSectionId.hot,
      AppSectionId.favorites,
      AppSectionId.followedTags,
      AppSectionId.pools,
      AppSectionId.history,
      AppSectionId.forums,
      AppSectionId.reverseSearch,
      AppSectionId.settings,
      AppSectionId.uploadPost,
      AppSectionId.support,
      AppSectionId.pending,
      AppSectionId.modqueue,
      AppSectionId.staffWorkbench,
      AppSectionId.replacementsQueue,
      AppSectionId.appealsDesk,
    };

    for (final section in AppSectionRegistry.all) {
      expect(
        section.defaultVisibleInDrawer,
        expectedDefaultVisible.contains(section.id),
        reason: 'Unexpected default drawer visibility for ${section.id}',
      );
    }

    // All 20 Site Map listings must be in AppSectionGroup.listings and hidden by default.
    final listings = AppSectionRegistry.byGroup(AppSectionGroup.listings);
    expect(listings.length, 20);
    expect(listings.every((s) => !s.defaultVisibleInDrawer), isTrue);

    // Default Feeds and Tools order matches normal-user usage priority.
    int indexOf(AppSectionId id) =>
        AppSectionRegistry.all.indexWhere((s) => s.id == id);
    expect(indexOf(AppSectionId.search), lessThan(indexOf(AppSectionId.feed)));
    expect(indexOf(AppSectionId.feed), lessThan(indexOf(AppSectionId.hot)));
    expect(indexOf(AppSectionId.hot), lessThan(indexOf(AppSectionId.favorites)));
    expect(
      indexOf(AppSectionId.favorites),
      lessThan(indexOf(AppSectionId.followedTags)),
    );
    expect(
      indexOf(AppSectionId.followedTags),
      lessThan(indexOf(AppSectionId.pools)),
    );
    expect(indexOf(AppSectionId.pools), lessThan(indexOf(AppSectionId.history)));
    expect(
      indexOf(AppSectionId.history),
      lessThan(indexOf(AppSectionId.forums)),
    );
    expect(
      indexOf(AppSectionId.forums),
      lessThan(indexOf(AppSectionId.reverseSearch)),
    );
    expect(
      indexOf(AppSectionId.settings),
      lessThan(indexOf(AppSectionId.uploadPost)),
    );
    expect(
      indexOf(AppSectionId.uploadPost),
      lessThan(indexOf(AppSectionId.support)),
    );
  });

  test('AppSectionRegistry.matchQuery finds sections by name and keywords and respects staff permission', () {
    expect(
      AppSectionRegistry.matchQuery('feed', canModerateQueue: false).first.id,
      AppSectionId.feed,
    );
    expect(
      AppSectionRegistry.matchQuery('for you', canModerateQueue: false).first.id,
      AppSectionId.feed,
    );
    expect(
      AppSectionRegistry.matchQuery('dmail', canModerateQueue: false)
          .first
          .id,
      AppSectionId.dmails,
    );
    expect(
      AppSectionRegistry.matchQuery('dm', canModerateQueue: false).first.id,
      AppSectionId.dmails,
    );
    expect(
      AppSectionRegistry.matchQuery('inbox', canModerateQueue: false).first.id,
      AppSectionId.dmails,
    );
    expect(
      AppSectionRegistry.matchQuery('saved search', canModerateQueue: false)
          .first
          .id,
      AppSectionId.savedSearches,
    );

    final settingsMatches = AppSectionRegistry.matchQuery(
      'settings',
      canModerateQueue: false,
    );
    expect(
      settingsMatches.map((s) => s.id),
      containsAll([AppSectionId.settings, AppSectionId.siteSettings]),
    );

    // Staff sections must only match when canModerateQueue is true.
    expect(
      AppSectionRegistry.matchQuery('modqueue', canModerateQueue: false),
      isEmpty,
    );
    expect(
      AppSectionRegistry.matchQuery('modqueue', canModerateQueue: true)
          .first
          .id,
      AppSectionId.modqueue,
    );

    // Non-section inputs must return empty.
    expect(AppSectionRegistry.matchQuery('', canModerateQueue: true), isEmpty);
    expect(AppSectionRegistry.matchQuery('a', canModerateQueue: true), isEmpty);
    expect(
      AppSectionRegistry.matchQuery('fox wolf', canModerateQueue: true),
      isEmpty,
    );
    expect(
      AppSectionRegistry.matchQuery('-wiki', canModerateQueue: true),
      isEmpty,
    );
    expect(
      AppSectionRegistry.matchQuery('pool:12', canModerateQueue: true),
      isEmpty,
    );
    expect(
      AppSectionRegistry.matchQuery('rating:s', canModerateQueue: true),
      isEmpty,
    );
    // Common e621 tags that are only mid-word substrings of section titles must NOT match.
    expect(AppSectionRegistry.matchQuery('lips', canModerateQueue: true), isEmpty);
    expect(AppSectionRegistry.matchQuery('men', canModerateQueue: true), isEmpty);
    expect(AppSectionRegistry.matchQuery('ear', canModerateQueue: true), isEmpty);
  });

  test('AppSectionRegistry partitions sections cleanly into main, staffRelated, and moreSelections', () {
    // Support e305 stays available across all builds so Ko-fi donations are always reachable.
    final mainSections = AppSectionRegistry.byDrawerCategory(
      DrawerCustomizationCategory.main,
      canModerateQueue: true,
    );
    final staffRelatedPublic = AppSectionRegistry.byDrawerCategory(
      DrawerCustomizationCategory.staffRelated,
      canModerateQueue: false,
    );
    final staffRelatedAll = AppSectionRegistry.byDrawerCategory(
      DrawerCustomizationCategory.staffRelated,
      canModerateQueue: true,
    );
    final moreSelections = AppSectionRegistry.byDrawerCategory(
      DrawerCustomizationCategory.moreSelections,
      canModerateQueue: true,
    );

    expect(mainSections.length, 20);
    expect(mainSections.any((s) => s.id == AppSectionId.feed), isTrue);
    expect(mainSections.any((s) => s.id == AppSectionId.support), isTrue);
    expect(staffRelatedPublic.length, 7);
    expect(staffRelatedAll.length, 12);
    expect(moreSelections.length, 13);
    expect(
      mainSections.length + staffRelatedAll.length + moreSelections.length,
      AppSectionRegistry.all.length,
    );
    expect(
      AppSectionRegistry.matchQuery(
        'support',
        canModerateQueue: false,
      ).map((s) => s.id),
      contains(AppSectionId.support),
    );

    expect(
      staffRelatedPublic.map((s) => s.id),
      unorderedEquals([
        AppSectionId.postEvents,
        AppSectionId.bans,
        AppSectionId.tickets,
        AppSectionId.avoidPostings,
        AppSectionId.modActions,
        AppSectionId.takedowns,
        AppSectionId.uploadWhitelists,
      ]),
    );
    expect(
      staffRelatedAll.map((s) => s.id),
      containsAll([
        AppSectionId.pending,
        AppSectionId.modqueue,
        AppSectionId.staffWorkbench,
        AppSectionId.replacementsQueue,
        AppSectionId.appealsDesk,
      ]),
    );
    expect(
      moreSelections.map((s) => s.id),
      unorderedEquals([
        AppSectionId.popularArchive,
        AppSectionId.searchTrends,
        AppSectionId.siteStats,
        AppSectionId.dbExports,
        AppSectionId.artists,
        AppSectionId.tags,
        AppSectionId.notes,
        AppSectionId.sets,
        AppSectionId.users,
        AppSectionId.wiki,
        AppSectionId.postVersions,
        AppSectionId.newsUpdates,
        AppSectionId.mascots,
      ]),
    );

    final defaultOrder = AppSectionRegistry.defaultCustomizationOrder(
      canModerateQueue: true,
      monetizationEnabled: true,
    );
    expect(defaultOrder.length, 45);
    expect(
      defaultOrder.take(20).every(
        (s) => s.drawerCategory == DrawerCustomizationCategory.main,
      ),
      isTrue,
    );
    expect(
      defaultOrder.skip(20).take(12).every(
        (s) => s.drawerCategory == DrawerCustomizationCategory.staffRelated,
      ),
      isTrue,
    );
    expect(
      defaultOrder.skip(32).every(
        (s) => s.drawerCategory == DrawerCustomizationCategory.moreSelections,
      ),
      isTrue,
    );
  });
}
