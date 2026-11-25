import 'package:e305/data/navigation/app_sections.dart';
import 'package:e305/data/navigation/e621_url_router.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('E621UrlRouter.parse', () {
    test('ignores normal tag searches, metatags, and non-e621 URLs', () {
      expect(E621UrlRouter.parse(''), isNull);
      expect(E621UrlRouter.parse('   '), isNull);
      expect(E621UrlRouter.parse('fox order:score'), isNull);
      expect(E621UrlRouter.parse('source:https://e621.net/posts/12345'), isNull);
      expect(E621UrlRouter.parse('fox https://e621.net/posts/12345'), isNull);
      expect(E621UrlRouter.parse('https://e621.net/posts/12345 fox'), isNull);
      expect(E621UrlRouter.parse('https://furaffinity.net/view/12345'), isNull);
      expect(E621UrlRouter.parse('https://example.com/posts/12345'), isNull);
      expect(E621UrlRouter.parse('e621.net'), isNull);
      expect(E621UrlRouter.parse('e926.net'), isNull);
      expect(E621UrlRouter.parse('https://e621.net/unknown_page'), isNull);
      expect(E621UrlRouter.parse('https://e621.net/posts/not_a_number'), isNull);
    });

    test('parses post detail URLs across e621/e926, schemes, www, bare, queries, and fragments', () {
      expect(
        E621UrlRouter.parse('https://e621.net/posts/4567890'),
        const E621PostTarget(4567890),
      );
      expect(
        E621UrlRouter.parse('http://www.e926.net/posts/12345/'),
        const E621PostTarget(12345),
      );
      expect(
        E621UrlRouter.parse('e621.net/posts/98765?q=fox+canine#comment-42'),
        const E621PostTarget(98765),
      );
      expect(
        E621UrlRouter.parse('www.e926.net/posts/555.json'),
        const E621PostTarget(555),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/post/show/4242#note-1'),
        const E621PostTarget(4242),
      );
      expect(
        E621UrlRouter.parse('  https://e621.net/posts/321?q=dragon  '),
        const E621PostTarget(321),
      );
    });

    test('parses post search, favorites, and CDN MD5 URLs', () {
      expect(
        E621UrlRouter.parse('https://e621.net/posts?tags=fox+order%3Ascore'),
        const E621PostSearchTarget('fox order:score'),
      );
      expect(
        E621UrlRouter.parse('https://e926.net/posts?search[tags]=wolf%20rating%3As'),
        const E621PostSearchTarget('wolf rating:s'),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/posts'),
        const E621PostSearchTarget(''),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/favorites?user_id=9876'),
        const E621PostSearchTarget('fav:9876'),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/favorites?user_id=9876&tags=fox'),
        const E621PostSearchTarget('fav:9876 fox'),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/favorites'),
        const E621SectionTarget(AppSectionId.favorites),
      );
      expect(
        E621UrlRouter.parse(
          'https://static1.e621.net/data/ab/cd/abcdef0123456789abcdef0123456789.png',
        ),
        const E621PostSearchTarget('md5:abcdef0123456789abcdef0123456789'),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/'),
        const E621SectionTarget(AppSectionId.search),
      );
    });

    test('parses popular and hot routes with optional date and scale', () {
      expect(
        E621UrlRouter.parse('https://e621.net/posts/popular'),
        const E621PopularTarget(),
      );
      expect(
        E621UrlRouter.parse(
          'https://e621.net/explore/posts/popular?date=2025-04-12&scale=week',
        ),
        E621PopularTarget(date: DateTime(2025, 4, 12), scale: 'week'),
      );
      expect(
        E621UrlRouter.parse('e926.net/popular?scale=month'),
        const E621PopularTarget(scale: 'month'),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/posts/hot'),
        const E621SectionTarget(AppSectionId.hot),
      );
    });

    test('parses pools, post sets, users, artists, and wiki routes', () {
      expect(
        E621UrlRouter.parse('https://e621.net/pools/777'),
        const E621PoolTarget(777),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/pools'),
        const E621SectionTarget(AppSectionId.pools),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/post_sets/444'),
        const E621PostSetTarget(444),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/post_sets'),
        const E621SectionTarget(AppSectionId.sets),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/users/12345'),
        const E621UserTarget('12345'),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/users/Cool_User%20Name'),
        const E621UserTarget('Cool_User Name'),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/users'),
        const E621SectionTarget(AppSectionId.users),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/artists/99'),
        const E621ArtistTarget(id: 99),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/artists/show_or_new?name=cool_artist'),
        const E621ArtistTarget(name: 'cool_artist'),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/artists'),
        const E621SectionTarget(AppSectionId.artists),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/wiki_pages/1234'),
        const E621WikiTarget(id: 1234),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/wiki_pages/canine_species'),
        const E621WikiTarget(title: 'canine_species'),
      );
      expect(
        E621UrlRouter.parse(
          'https://e621.net/wiki_pages/show_or_new?title=e621%3Acheatsheet',
        ),
        const E621WikiTarget(title: 'e621:cheatsheet'),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/wiki_pages'),
        const E621SectionTarget(AppSectionId.wiki),
      );
    });

    test('parses forums, blips, comments, dmails, and tickets routes', () {
      expect(
        E621UrlRouter.parse('https://e621.net/forum_topics/888'),
        const E621ForumTopicTarget(888),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/forum_posts/999#forum_post_999'),
        const E621ForumPostTarget(999),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/forum_topics'),
        const E621SectionTarget(AppSectionId.forums),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/blips/55'),
        const E621BlipTarget(55),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/blips'),
        const E621SectionTarget(AppSectionId.blips),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/comments/3210'),
        const E621CommentTarget(3210),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/comments'),
        const E621SectionTarget(AppSectionId.comments),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/dmails/654'),
        const E621DMailTarget(654),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/dmails'),
        const E621SectionTarget(AppSectionId.dmails),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/tickets/77'),
        const E621SectionTarget(AppSectionId.tickets, itemId: 77),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/tickets'),
        const E621SectionTarget(AppSectionId.tickets),
      );
    });

    test('parses all listing, moderation, help, IQDB, upload, and discovery routes', () {
      expect(
        E621UrlRouter.parse('https://e621.net/tags'),
        const E621SectionTarget(AppSectionId.tags),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/tag_aliases'),
        const E621SectionTarget(AppSectionId.tagProposals),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/tag_implications'),
        const E621SectionTarget(AppSectionId.tagProposals),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/bulk_update_requests'),
        const E621SectionTarget(AppSectionId.tagProposals),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/notes'),
        const E621SectionTarget(AppSectionId.notes),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/post_versions'),
        const E621SectionTarget(AppSectionId.postVersions),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/post_events'),
        const E621SectionTarget(AppSectionId.postEvents),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/post_flags'),
        const E621SectionTarget(AppSectionId.modqueue),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/post_replacements'),
        const E621SectionTarget(AppSectionId.replacementsQueue),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/post_appeals'),
        const E621SectionTarget(AppSectionId.appealsDesk),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/mod_actions'),
        const E621SectionTarget(AppSectionId.modActions),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/takedowns'),
        const E621SectionTarget(AppSectionId.takedowns),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/avoid_postings'),
        const E621SectionTarget(AppSectionId.avoidPostings),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/bans'),
        const E621SectionTarget(AppSectionId.bans),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/help/cheatsheet'),
        const E621HelpPageTarget('cheatsheet'),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/help'),
        const E621SectionTarget(AppSectionId.helpPages),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/news_updates'),
        const E621SectionTarget(AppSectionId.newsUpdates),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/mascots'),
        const E621SectionTarget(AppSectionId.mascots),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/iqdb_queries?post_id=1234'),
        const E621IqdbTarget(postId: 1234),
      );
      expect(
        E621UrlRouter.parse(
          'https://e621.net/iqdb_queries?hash=abcdef0123456789abcdef0123456789',
        ),
        const E621IqdbTarget(hash: 'abcdef0123456789abcdef0123456789'),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/uploads/new'),
        const E621SectionTarget(AppSectionId.uploadPost),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/uploads'),
        const E621SectionTarget(AppSectionId.myUploads),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/stats'),
        const E621SectionTarget(AppSectionId.siteStats),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/db_exports'),
        const E621SectionTarget(AppSectionId.dbExports),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/explore/posts/searches'),
        const E621SectionTarget(AppSectionId.searchTrends),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/search_trends/rising'),
        const E621SectionTarget(AppSectionId.searchTrends),
      );
      expect(
        E621UrlRouter.parse('https://e621.net/saved_searches'),
        const E621SectionTarget(AppSectionId.savedSearches),
      );
    });
  });
}
