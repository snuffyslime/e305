import 'package:e305/data/posts/post_detail.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'PostDetail.fromJson parses wrapped e621 post payload, grouped tags, alternates, and flags',
    () {
      final detail = PostDetail.fromJson({
        'post': {
          'id': 4005902,
          'created_at': '2023-05-01T10:00:00.000-04:00',
          'updated_at': '2023-05-02T12:30:00.000-04:00',
          'rating': 's',
          'file': {
            'width': 1920,
            'height': 1080,
            'ext': 'webm',
            'size': 2621440,
            'md5': 'abc123def456',
            'url': 'https://static1.e621.net/data/orig.webm',
          },
          'preview': {'url': 'https://static1.e621.net/prev.jpg'},
          'sample': {
            'url': 'https://static1.e621.net/samp.jpg',
            'alternates': {
              'samples': {
                '720p': {
                  'url': 'https://static1.e621.net/720p.mp4',
                  'width': 1280,
                  'height': 720,
                },
                '480p': {
                  'url': 'https://static1.e621.net/480p.mp4',
                  'width': 854,
                  'height': 480,
                },
              },
            },
          },
          'score': {'up': 150, 'down': -10, 'total': 140},
          'tags': {
            'general': ['blue_sky', 'grass'],
            'artist': ['cool_artist'],
            'copyright': ['my_series'],
            'character': ['hero_fox'],
            'species': ['fox'],
            'invalid': ['bad_tag'],
            'meta': ['hi_res', 'animated'],
            'lore': ['ancient_lore'],
          },
          'flags': {
            'pending': false,
            'flagged': true,
            'note_locked': true,
            'status_locked': false,
            'rating_locked': true,
            'deleted': false,
          },
          'fav_count': 88,
          'is_favorited': true,
          'sources': [
            'https://furaffinity.net/view/123',
            '-https://dead.example/old',
            'Commission info',
          ],
          'pools': [42],
          'relationships': {
            'parent_id': 4005900,
            'has_active_children': true,
            'children': [4005903, 4005904],
          },
          'uploader_id': 999,
          'duration': 18.5,
        },
      });

      expect(detail.id, 4005902);
      expect(detail.artists, ['cool_artist']);
      expect(detail.tagsByCategory[PostTagCategory.species], ['fox']);
      expect(detail.tagsByCategory[PostTagCategory.meta], ['hi_res', 'animated']);
      expect(detail.parentId, 4005900);
      expect(detail.childIds, [4005903, 4005904]);
      expect(detail.uploaderId, 999);
      expect(detail.uploaderName, isNull);
      expect(detail.scoreTotal, 140);
      expect(detail.favCount, 88);
      expect(detail.isFavorited, isTrue);
      expect(detail.formattedFileSize, '2.5 MB');
      expect(detail.ratingLabel, 'Safe');
      expect(detail.isFlagged, isTrue);
      expect(detail.isRatingLocked, isTrue);
      expect(
        detail.preferredVideoUrl(ImageResolution.full),
        'https://static1.e621.net/data/orig.webm',
      );
      expect(
        detail.preferredVideoUrl(ImageResolution.sample),
        'https://static1.e621.net/720p.mp4',
      );
      expect(
        detail.preferredVideoUrl(ImageResolution.preview),
        'https://static1.e621.net/480p.mp4',
      );
      expect(detail.toSummary().favCount, 88);
      expect(detail.toSummary().score, 140);
    },
  );

  test(
    'PostDetail handles deleted/null file.url and isLaunchableSourceUrl filters struck/plain sources',
    () {
      final detail = PostDetail.fromJson({
        'id': 77,
        'file': {
          'width': 0,
          'height': 0,
          'ext': 'png',
          'size': 0,
          'url': null,
        },
        'tags': <String, dynamic>{},
        'sources': [
          'https://example.com/ok',
          'http://example.org/a',
          '-https://removed.com',
          'not a url',
        ],
      });

      expect(detail.fileUrl, isNull);
      expect(detail.artists, isEmpty);
      expect(isLaunchableSourceUrl('https://example.com/ok'), isTrue);
      expect(isLaunchableSourceUrl('http://example.org/a'), isTrue);
      expect(isLaunchableSourceUrl('-https://removed.com'), isFalse);
      expect(isLaunchableSourceUrl('not a url'), isFalse);
      expect(formatFileSize(512), '512 B');
      expect(formatFileSize(1536), '1.5 KB');
    },
  );

  test('PostVoteResult.fromJson parses score, up, down, and our_score', () {
    final vote = PostVoteResult.fromJson({
      'score': 43,
      'up': 45,
      'down': -2,
      'our_score': 1,
    });
    expect(vote.score, 43);
    expect(vote.up, 45);
    expect(vote.down, -2);
    expect(vote.ourScore, 1);
  });

  test(
    'PostDetail.fromJson parses modern e621 mode=extended payload (stats, files.video, contributor tags)',
    () {
      final detail = PostDetail.fromJson({
        'id': 6870384,
        'created_at': '2026-11-20T10:00:00.000-05:00',
        'updated_at': '2026-11-20T11:00:00.000-05:00',
        'rating': 's',
        'files': {
          'meta': {
            'md5': 'a287c97970ae958de66f73d2ce9eead7',
            'ext': 'webm',
            'size': 8026465,
            'duration': 9.851,
            'has_sample': true,
          },
          'original': {
            'width': 1916,
            'height': 1080,
            'url': 'https://static1.e926.net/data/orig.webm',
          },
          'preview': {
            'width': 454,
            'height': 256,
            'jpg': 'https://static1.e926.net/prev.jpg',
            'webp': 'https://static1.e926.net/prev.webp',
          },
          'sample': {
            'width': 1508,
            'height': 850,
            'jpg': 'https://static1.e926.net/samp.jpg',
          },
          'video': {
            'has': true,
            'original': {
              'url': 'https://static1.e926.net/data/orig.webm',
              'width': 1916,
              'height': 1080,
              'codec': 'vp9',
            },
            'variants': {
              'mp4': {
                'url': 'https://static1.e926.net/sample/alt.mp4',
                'width': 1916,
                'height': 1080,
                'codec': 'avc1',
              },
            },
            'samples': {
              '480p': {
                'url': 'https://static1.e926.net/sample/480p.mp4',
                'width': 852,
                'height': 480,
              },
              '720p': {
                'url': 'https://static1.e926.net/sample/720p.mp4',
                'width': 1278,
                'height': 720,
              },
            },
          },
        },
        'uploader_id': 396514,
        'uploader_name': 'GetAGrip',
        'stats': {
          'score': {'up': 33393, 'down': -580, 'total': 32813},
          'fav_count': 58503,
          'is_favorited': true,
          'vote': 1,
          'comment_count': 476,
        },
        'has': {'parent': false, 'children': true, 'active_children': true},
        'relationships': {
          'parent_id': null,
          'children': [6693846],
        },
        'tags': {
          'artist': ['dimwitdog'],
          'contributor': ['hentaudio_(va)'],
          'species': ['umbreon'],
          'general': ['animated'],
          'meta': ['sound'],
        },
        'description': 'Animated short created for a poll.',
        'sources': ['https://example.com/post'],
      });

      expect(detail.scoreUp, 33393);
      expect(detail.scoreDown, -580);
      expect(detail.scoreTotal, 32813);
      expect(detail.favCount, 58503);
      expect(detail.isFavorited, isTrue);
      expect(detail.ourScore, 1);
      expect(detail.hasActiveChildren, isTrue);
      expect(detail.uploaderName, 'GetAGrip');
      expect(detail.description, 'Animated short created for a poll.');
      expect(detail.tagsByCategory[PostTagCategory.artist], ['dimwitdog']);
      expect(detail.tagsByCategory[PostTagCategory.contributor], [
        'hentaudio_(va)',
      ]);
      expect(detail.tagsByCategory[PostTagCategory.species], ['umbreon']);
      expect(
        detail.preferredVideoUrl(ImageResolution.sample),
        'https://static1.e926.net/sample/720p.mp4',
      );
      expect(
        detail.preferredVideoUrl(ImageResolution.preview),
        'https://static1.e926.net/sample/480p.mp4',
      );
      expect(
        detail.preferredVideoUrl(ImageResolution.full),
        'https://static1.e926.net/data/orig.webm',
      );
    },
  );

  test('PostDetail.fromJson falls back to general tags when tags is a flat list', () {
    final detail = PostDetail.fromJson({
      'id': 99,
      'tags': ['fox', 'blue_sky'],
      'stats': {
        'score': {'up': 10, 'down': -2, 'total': 8},
        'fav_count': 5,
        'is_favorited': false,
        'vote': -1,
      },
    });

    expect(detail.tagsByCategory[PostTagCategory.general], ['fox', 'blue_sky']);
    expect(detail.scoreTotal, 8);
    expect(detail.favCount, 5);
    expect(detail.ourScore, -1);
  });

  test(
    'PostDetail parses staff fields (locked_tags, bg_color, lock/hide flags) and allTagsForEditor places artists first',
    () {
      final detail = PostDetail.fromJson({
        'post': {
          'id': 501,
          'rating': 'q',
          'file': {'ext': 'png', 'width': 800, 'height': 600, 'size': 1024},
          'tags': {
            'general': ['solo', 'blue_sky'],
            'species': ['fox'],
            'artist': ['alpha_artist', 'beta_artist'],
            'meta': ['hi_res'],
          },
          'locked_tags': ['rating:q', '-bad_tag'],
          'bg_color': '112233',
          'is_comment_locked': true,
          'is_comment_disabled': false,
          'hide_from_anonymous': true,
          'hide_from_search_engines': true,
          'hide_favorites_list': true,
        },
      });

      expect(detail.lockedTags, ['rating:q', '-bad_tag']);
      expect(detail.bgColor, '112233');
      expect(detail.isCommentLocked, isTrue);
      expect(detail.isCommentDisabled, isFalse);
      expect(detail.hideFromAnonymous, isTrue);
      expect(detail.hideFromSearchEngines, isTrue);
      expect(detail.hideFavoritesList, isTrue);
      expect(
        detail.allTagsForEditor(),
        'alpha_artist beta_artist\nfox\nsolo blue_sky\nhi_res',
      );

      // Also accepts space-separated locked_tags string.
      final detailFromString = PostDetail.fromJson({
        'id': 502,
        'locked_tags': 'fox -wolf',
        'tags': <String, dynamic>{},
      });
      expect(detailFromString.lockedTags, ['fox', '-wolf']);
    },
  );

  test(
    'TagSuggestion maps categories 2 and 9 to contributor, formats postCount, and preserves antecedentName',
    () {
      const contribModern = TagSuggestion(
        id: 1,
        name: 'voice_actor',
        postCount: 1250,
        category: 2,
      );
      const contribLegacy = TagSuggestion(
        id: 2,
        name: 'old_contrib',
        postCount: 1450000,
        category: 9,
      );
      const aliased = TagSuggestion(
        id: 3,
        name: 'canid',
        postCount: 842,
        category: 5,
        antecedentName: 'doggy',
      );

      expect(contribModern.tagCategory, PostTagCategory.contributor);
      expect(contribModern.categoryLabel, 'Contributor');
      expect(contribModern.formattedPostCount, '1.3K');

      expect(contribLegacy.tagCategory, PostTagCategory.contributor);
      expect(contribLegacy.categoryLabel, 'Contributor');
      expect(contribLegacy.formattedPostCount, '1.5M');

      expect(aliased.tagCategory, PostTagCategory.species);
      expect(aliased.antecedentName, 'doggy');
      expect(aliased.formattedPostCount, '842');
    },
  );
}
