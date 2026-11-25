import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/posts/search_filters.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'PostSummary parses modern ThumbnailPost, nullable URLs, and resolution selection safely',
    () {
      final posts = PostSummary.parseList([
        {
          'id': 101,
          'file_ext': 'webm',
          'width': 1920,
          'height': 1080,
          'duration': 12.5,
          'preview_url': 'https://static1.e621.net/data/preview/aa/bb/1.jpg',
          'preview_webp': 'https://static1.e621.net/data/preview/aa/bb/1.webp',
          'sample_url': 'https://static1.e621.net/data/sample/aa/bb/1.jpg',
          'file_url': 'https://static1.e621.net/data/aa/bb/1.webm',
          'score': 42,
          'fav_count': 19,
          'is_favorited': true,
          'rating': 's',
        },
        {
          'id': 102,
          'file_ext': 'swf',
          'width': 800,
          'height': 600,
          'duration': null,
          'preview_url': null,
          'preview_webp': null,
          'sample_url': null,
          'file_url': null,
          'score': -3,
          'fav_count': 0,
          'is_favorited': false,
          'rating': 'q',
        },
        // Extended/Basic fallback shape
        {
          'id': 103,
          'files': {
            'meta': {'ext': 'gif', 'duration': null},
            'original': {
              'width': 500,
              'height': 500,
              'url': 'https://example.com/3.gif',
            },
            'preview': {'jpg': 'https://example.com/3p.jpg', 'webp': null},
            'sample': {'jpg': 'https://example.com/3s.jpg'},
          },
          'stats': {'score': 7, 'favorites': 5},
          'rating': 'e',
        },
      ]);

      expect(posts.length, 3);
      expect(
        posts[0].preferredThumbnailUrl,
        'https://static1.e621.net/data/preview/aa/bb/1.webp',
      );
      // Videos never use .webm as a grid thumbnail even when full is chosen.
      expect(
        posts[0].thumbnailUrlFor(ImageResolution.full),
        'https://static1.e621.net/data/sample/aa/bb/1.jpg',
      );
      expect(
        posts[0].viewerUrlFor(ImageResolution.full),
        'https://static1.e621.net/data/aa/bb/1.webm',
      );
      expect(posts[0].isVideo, isTrue);
      expect(posts[1].isSwf, isTrue);
      expect(posts[1].preferredThumbnailUrl, isNull);
      expect(posts[2].isAnimated, isTrue);
      expect(
        posts[2].thumbnailUrlFor(ImageResolution.preview),
        'https://example.com/3p.jpg',
      );
      expect(
        posts[2].thumbnailUrlFor(ImageResolution.sample),
        'https://example.com/3s.jpg',
      );
      expect(
        posts[2].thumbnailUrlFor(ImageResolution.full),
        'https://example.com/3.gif',
      );
      expect(posts[2].score, 7);
      expect(posts[2].favCount, 5);
      expect(posts[0].displayAspectRatio, closeTo(16 / 9, 0.001));
      expect(posts[2].displayAspectRatio, closeTo(1.0, 0.001));

      // Unusual aspect ratios clamp between 1:3 and 3:1; invalid dims default to 4:3.
      const ultraTall = PostSummary(
        id: 104,
        fileExt: 'png',
        width: 500,
        height: 4000,
        duration: null,
        previewUrl: null,
        previewWebp: null,
        sampleUrl: null,
        fileUrl: null,
        score: 0,
        favCount: 0,
        isFavorited: false,
        rating: 's',
      );
      const ultraWide = PostSummary(
        id: 105,
        fileExt: 'png',
        width: 4000,
        height: 500,
        duration: null,
        previewUrl: null,
        previewWebp: null,
        sampleUrl: null,
        fileUrl: null,
        score: 0,
        favCount: 0,
        isFavorited: false,
        rating: 's',
      );
      const missingDims = PostSummary(
        id: 106,
        fileExt: 'png',
        width: 0,
        height: 0,
        duration: null,
        previewUrl: null,
        previewWebp: null,
        sampleUrl: null,
        fileUrl: null,
        score: 0,
        favCount: 0,
        isFavorited: false,
        rating: 's',
      );
      expect(ultraTall.displayAspectRatio, closeTo(1 / 3, 0.001));
      expect(ultraWide.displayAspectRatio, closeTo(3.0, 0.001));
      expect(missingDims.displayAspectRatio, closeTo(4 / 3, 0.001));
    },
  );

  test('PostSummary.parseList unwraps legacy {"posts": [...]} map safely', () {
    final posts = PostSummary.parseList({
      'posts': [
        {
          'id': 55,
          'file': {
            'ext': 'png',
            'width': 400,
            'height': 300,
            'url': 'https://example.com/a.png',
          },
          'preview': {'url': 'https://example.com/p.jpg'},
          'sample': {'url': null},
          'score': {'total': 12},
          'fav_count': 4,
          'rating': 's',
        },
      ],
    });
    expect(posts.single.id, 55);
    expect(posts.single.score, 12);
    expect(posts.single.preferredThumbnailUrl, 'https://example.com/p.jpg');
  });

  test('TagSuggestion parses autocomplete payload and maps category names', () {
    final tag = TagSuggestion.fromJson({
      'id': 77,
      'name': 'canid',
      'post_count': 12345,
      'category': 5,
    });
    expect(tag.id, 77);
    expect(tag.name, 'canid');
    expect(tag.postCount, 12345);
    expect(tag.categoryLabel, 'Species');
  });

  test(
    'SearchFilters builds invisible metatags (including multi-select OR / rating exclusion) and SearchQuery enforces 40-tag limit',
    () {
      final filters = const SearchFilters().copyWith(
        order: 'score_asc',
        ratings: {'s'},
        fileTypes: {'png'},
        flags: {'hassource:true', 'inpool:true'},
      );
      expect(filters.activeCount, 5);
      expect(filters.hasCustomOrder, isTrue);
      expect(
        filters.toMetatags(),
        containsAll([
          'order:score_asc',
          'rating:s',
          'type:png',
          'hassource:true',
          'inpool:true',
        ]),
      );

      final query = SearchQuery(rawText: 'fox solo', filters: filters);
      expect(
        query.buildTagsParam(),
        'fox solo order:score_asc rating:s type:png hassource:true inpool:true',
      );
      expect(query.exceedsTagLimit, isFalse);

      // Multi-select ratings (2 of 3) use -rating:<excluded> so it safely ANDs
      // with other OR groups such as multiple fileTypes (~type:mp4 ~type:webm).
      final multiFilters = const SearchFilters().copyWith(
        ratings: {'s', 'q'},
        fileTypes: {'mp4', 'webm'},
        statuses: {'pending', 'flagged'},
        dateRange: 'week',
        ratios: {'1', '>=1.6'},
        durations: {'<=15', '15..60'},
        fileSizes: {'<=5MB', '>=10MB'},
      );
      expect(
        multiFilters.toMetatags(),
        containsAll([
          '-rating:e',
          '~type:mp4',
          '~type:webm',
          '~status:flagged',
          '~status:pending',
          'date:week',
          '~ratio:1',
          '~ratio:>=1.6',
          '~duration:15..60',
          '~duration:<=15',
          '~filesize:<=5MB',
          '~filesize:>=10MB',
        ]),
      );

      final thirtyEightTags = List.generate(38, (i) => 'tag$i').join(' ');
      final overLimit = SearchQuery(rawText: thirtyEightTags, filters: filters);
      expect(overLimit.totalTagCount, 43);
      expect(overLimit.exceedsTagLimit, isTrue);
    },
  );
}
