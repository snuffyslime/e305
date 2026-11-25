import '../posts/post_summary.dart';

/// A curated e621/e926 search cheatsheet metatag suggestion rendered by
/// `TagSuggestionsPanel` with Meta category color and a concise description.
class CheatsheetTagSuggestion extends TagSuggestion {
  const CheatsheetTagSuggestion({
    required super.name,
    required this.description,
    this.correctedFrom,
    this.trailingLabel = 'Metatag',
    super.id = -1,
    super.postCount = 0,
    super.category = 7, // PostTagCategory.meta
    super.antecedentName,
  });

  /// Concise human-readable description shown as the tile subtitle.
  final String description;

  /// Non-null when this suggestion was produced via typo autocorrect
  /// (e.g. `order:favcout` → `order:favcount`, `ratng:e` → `rating:e`).
  final String? correctedFrom;

  /// Short trailing label rendered in place of a post count.
  final String trailingLabel;
}

class _MetatagValueSpec {
  const _MetatagValueSpec(this.value, this.description);

  final String value;
  final String description;
}

class _MetatagSpec {
  const _MetatagSpec({
    required this.key,
    required this.description,
    this.values = const [],
    this.acceptsFreeformValue = false,
    this.priority = 50,
  });

  final String key;
  final String description;
  final List<_MetatagValueSpec> values;

  /// Whether arbitrary user-typed values (usernames, numbers, ranges, text)
  /// are valid in addition to [values].
  final bool acceptsFreeformValue;

  /// Lower values sort first when tie-breaking prefix/key matches.
  final int priority;
}

/// Offline-instant e621/e926 search cheatsheet metatag autocomplete &
/// autocorrect engine derived from `docs/e621-reference/wiki/cheatsheet.md`.
abstract final class SearchCheatsheetSuggestions {
  static const List<_MetatagValueSpec> _orderValues = [
    _MetatagValueSpec('score', 'Sort by highest score'),
    _MetatagValueSpec('favcount', 'Sort by favorites'),
    _MetatagValueSpec('id', 'Sort oldest to newest'),
    _MetatagValueSpec('id_desc', 'Sort newest to oldest'),
    _MetatagValueSpec('hot', 'Sort by hot feed ranking'),
    _MetatagValueSpec('random', 'Sort in random order'),
    _MetatagValueSpec('score_asc', 'Sort by lowest score'),
    _MetatagValueSpec('favcount_asc', 'Sort by fewest favorites'),
    _MetatagValueSpec('comment_count', 'Sort by most comments'),
    _MetatagValueSpec('comment_count_asc', 'Sort by fewest comments'),
    _MetatagValueSpec('comment', 'Sort by latest comment'),
    _MetatagValueSpec('comment_asc', 'Sort by oldest comment'),
    _MetatagValueSpec('comment_bumped', 'Sort by bumped comment'),
    _MetatagValueSpec('comment_bumped_asc', 'Sort by oldest bumped comment'),
    _MetatagValueSpec('mpixels', 'Sort by highest resolution'),
    _MetatagValueSpec('mpixels_asc', 'Sort by lowest resolution'),
    _MetatagValueSpec('filesize', 'Sort by largest file size'),
    _MetatagValueSpec('filesize_asc', 'Sort by smallest file size'),
    _MetatagValueSpec('duration', 'Sort by longest duration'),
    _MetatagValueSpec('duration_asc', 'Sort by shortest duration'),
    _MetatagValueSpec('landscape', 'Sort wide to tall'),
    _MetatagValueSpec('portrait', 'Sort tall to wide'),
    _MetatagValueSpec('tagcount', 'Sort by most tags'),
    _MetatagValueSpec('tagcount_asc', 'Sort by fewest tags'),
    _MetatagValueSpec('rank', 'Sort by hot feed ranking'),
    _MetatagValueSpec('id_asc', 'Sort oldest to newest'),
    _MetatagValueSpec('created', 'Sort by newest date'),
    _MetatagValueSpec('created_asc', 'Sort by oldest date'),
    _MetatagValueSpec('created_at', 'Sort by newest date'),
    _MetatagValueSpec('updated', 'Sort by recently updated'),
    _MetatagValueSpec('updated_asc', 'Sort by least recently updated'),
    _MetatagValueSpec('updated_at', 'Sort by recently updated'),
    _MetatagValueSpec('change', 'Sort by latest change'),
    _MetatagValueSpec('change_asc', 'Sort by earliest change'),
    _MetatagValueSpec('note', 'Sort by latest note'),
    _MetatagValueSpec('note_asc', 'Sort by oldest note'),
    _MetatagValueSpec('ratio', 'Sort wide to tall'),
    _MetatagValueSpec('ratio_asc', 'Sort tall to wide'),
    _MetatagValueSpec('aspect_ratio', 'Sort wide to tall'),
    _MetatagValueSpec('size', 'Sort by largest file size'),
    _MetatagValueSpec('comm_count', 'Sort by most comments'),
    _MetatagValueSpec('comm', 'Sort by latest comment'),
    _MetatagValueSpec('comm_bumped', 'Sort by bumped comment'),
    _MetatagValueSpec('md5', 'Sort by MD5 descending'),
    _MetatagValueSpec('md5_asc', 'Sort by MD5 ascending'),
    _MetatagValueSpec('deleted', 'Sort deleted posts'),
    _MetatagValueSpec('general_tags', 'Sort by most general tags'),
    _MetatagValueSpec('general_tags_asc', 'Sort by fewest general tags'),
    _MetatagValueSpec('gentags', 'Sort by most general tags'),
    _MetatagValueSpec('gentags_asc', 'Sort by fewest general tags'),
    _MetatagValueSpec('artist_tags', 'Sort by most artist tags'),
    _MetatagValueSpec('artist_tags_asc', 'Sort by fewest artist tags'),
    _MetatagValueSpec('arttags', 'Sort by most artist tags'),
    _MetatagValueSpec('arttags_asc', 'Sort by fewest artist tags'),
    _MetatagValueSpec('contributor_tags', 'Sort by most contributor tags'),
    _MetatagValueSpec(
      'contributor_tags_asc',
      'Sort by fewest contributor tags',
    ),
    _MetatagValueSpec('conttags', 'Sort by most contributor tags'),
    _MetatagValueSpec('conttags_asc', 'Sort by fewest contributor tags'),
    _MetatagValueSpec('copyright_tags', 'Sort by most copyright tags'),
    _MetatagValueSpec('copyright_tags_asc', 'Sort by fewest copyright tags'),
    _MetatagValueSpec('copytags', 'Sort by most copyright tags'),
    _MetatagValueSpec('copytags_asc', 'Sort by fewest copyright tags'),
    _MetatagValueSpec('character_tags', 'Sort by most character tags'),
    _MetatagValueSpec('character_tags_asc', 'Sort by fewest character tags'),
    _MetatagValueSpec('chartags', 'Sort by most character tags'),
    _MetatagValueSpec('chartags_asc', 'Sort by fewest character tags'),
    _MetatagValueSpec('species_tags', 'Sort by most species tags'),
    _MetatagValueSpec('species_tags_asc', 'Sort by fewest species tags'),
    _MetatagValueSpec('spectags', 'Sort by most species tags'),
    _MetatagValueSpec('spectags_asc', 'Sort by fewest species tags'),
    _MetatagValueSpec('invalid_tags', 'Sort by most invalid tags'),
    _MetatagValueSpec('invalid_tags_asc', 'Sort by fewest invalid tags'),
    _MetatagValueSpec('invtags', 'Sort by most invalid tags'),
    _MetatagValueSpec('invtags_asc', 'Sort by fewest invalid tags'),
    _MetatagValueSpec('meta_tags', 'Sort by most meta tags'),
    _MetatagValueSpec('meta_tags_asc', 'Sort by fewest meta tags'),
    _MetatagValueSpec('metatags', 'Sort by most meta tags'),
    _MetatagValueSpec('metatags_asc', 'Sort by fewest meta tags'),
    _MetatagValueSpec('lore_tags', 'Sort by most lore tags'),
    _MetatagValueSpec('lore_tags_asc', 'Sort by fewest lore tags'),
    _MetatagValueSpec('lortags', 'Sort by most lore tags'),
    _MetatagValueSpec('lortags_asc', 'Sort by fewest lore tags'),
  ];

  static const List<_MetatagValueSpec> _ratingValues = [
    _MetatagValueSpec('s', 'Safe rating'),
    _MetatagValueSpec('q', 'Questionable rating'),
    _MetatagValueSpec('e', 'Explicit rating'),
    _MetatagValueSpec('safe', 'Safe rating'),
    _MetatagValueSpec('questionable', 'Questionable rating'),
    _MetatagValueSpec('explicit', 'Explicit rating'),
  ];

  static const List<_MetatagValueSpec> _typeValues = [
    _MetatagValueSpec('png', 'PNG images'),
    _MetatagValueSpec('jpg', 'JPEG images'),
    _MetatagValueSpec('gif', 'GIF animations & images'),
    _MetatagValueSpec('webm', 'WebM videos'),
    _MetatagValueSpec('mp4', 'MP4 videos'),
    _MetatagValueSpec('webp', 'WebP images'),
    _MetatagValueSpec('swf', 'Flash animations (SWF)'),
  ];

  static const List<_MetatagValueSpec> _statusValues = [
    _MetatagValueSpec('active', 'Active approved posts'),
    _MetatagValueSpec('pending', 'Posts awaiting approval'),
    _MetatagValueSpec('deleted', 'Deleted posts'),
    _MetatagValueSpec('flagged', 'Flagged posts'),
    _MetatagValueSpec('modqueue', 'Pending or flagged posts'),
    _MetatagValueSpec('any', 'All posts including deleted'),
    _MetatagValueSpec('all', 'All posts including deleted'),
  ];

  static const List<_MetatagValueSpec> _isValues = [
    _MetatagValueSpec('parent', 'Posts with child posts'),
    _MetatagValueSpec('child', 'Posts with a parent post'),
    _MetatagValueSpec('sfw', 'Safe-for-work posts'),
    _MetatagValueSpec('nsfw', 'Not-safe-for-work posts'),
  ];

  static const List<_MetatagValueSpec> _boolValues = [
    _MetatagValueSpec('true', 'Yes / enabled'),
    _MetatagValueSpec('false', 'No / disabled'),
  ];

  static const List<_MetatagValueSpec> _lockedValues = [
    _MetatagValueSpec('rating', 'Rating is locked'),
    _MetatagValueSpec('note', 'Notes are locked'),
    _MetatagValueSpec('notes', 'Notes are locked'),
    _MetatagValueSpec('status', 'Status is locked'),
  ];

  static const List<_MetatagValueSpec> _meValues = [
    _MetatagValueSpec('me', 'Current signed-in user'),
  ];

  static const List<_MetatagValueSpec> _approverValues = [
    _MetatagValueSpec('me', 'Approved by you'),
    _MetatagValueSpec('any', 'Approved by any moderator'),
    _MetatagValueSpec('none', 'Unapproved posts'),
  ];

  static const List<_MetatagValueSpec> _parentChildValues = [
    _MetatagValueSpec('none', 'No linked post'),
    _MetatagValueSpec('any', 'Has linked post'),
  ];

  static const List<_MetatagValueSpec> _scorePresets = [
    _MetatagValueSpec('>=10', 'Score 10 or higher'),
    _MetatagValueSpec('>=50', 'Score 50 or higher'),
    _MetatagValueSpec('>=100', 'Score 100 or higher'),
    _MetatagValueSpec('>=500', 'Score 500 or higher'),
    _MetatagValueSpec('<0', 'Negative score'),
  ];

  static const List<_MetatagValueSpec> _favcountPresets = [
    _MetatagValueSpec('>=10', '10+ favorites'),
    _MetatagValueSpec('>=50', '50+ favorites'),
    _MetatagValueSpec('>=100', '100+ favorites'),
    _MetatagValueSpec('>=500', '500+ favorites'),
  ];

  static const List<_MetatagValueSpec> _commentCountPresets = [
    _MetatagValueSpec('>=1', 'At least 1 comment'),
    _MetatagValueSpec('>=10', '10+ comments'),
    _MetatagValueSpec('>=50', '50+ comments'),
  ];

  static const List<_MetatagValueSpec> _datePresets = [
    _MetatagValueSpec('today', 'Uploaded today'),
    _MetatagValueSpec('yesterday', 'Uploaded yesterday'),
    _MetatagValueSpec('day', 'Past 24 hours'),
    _MetatagValueSpec('week', 'Past 7 days'),
    _MetatagValueSpec('month', 'Past 30 days'),
    _MetatagValueSpec('year', 'Past 365 days'),
    _MetatagValueSpec('decade', 'Past 10 years'),
    _MetatagValueSpec('yesterweek', 'Previous week'),
    _MetatagValueSpec('yestermonth', 'Previous month'),
    _MetatagValueSpec('yesteryear', 'Previous year'),
    _MetatagValueSpec('5_days_ago', 'Relative days ago'),
    _MetatagValueSpec('5_weeks_ago', 'Relative weeks ago'),
    _MetatagValueSpec('5_months_ago', 'Relative months ago'),
    _MetatagValueSpec('5_years_ago', 'Relative years ago'),
  ];

  static const List<_MetatagValueSpec> _agePresets = [
    _MetatagValueSpec('<1d', 'Newer than 1 day'),
    _MetatagValueSpec('<1w', 'Newer than 1 week'),
    _MetatagValueSpec('<1mo', 'Newer than 1 month'),
    _MetatagValueSpec('<1y', 'Newer than 1 year'),
    _MetatagValueSpec('1w..1mo', 'Between 1 week and 1 month old'),
  ];

  static const List<_MetatagValueSpec> _ratioPresets = [
    _MetatagValueSpec('16:9', 'Widescreen 16:9'),
    _MetatagValueSpec('4:3', 'Standard 4:3'),
    _MetatagValueSpec('1:1', 'Square 1:1'),
    _MetatagValueSpec('>=1.6', 'Widescreen (>=16:10)'),
    _MetatagValueSpec('<=0.8', 'Vertical (<=4:5)'),
  ];

  static const List<_MetatagValueSpec> _filesizePresets = [
    _MetatagValueSpec('<=5MB', '5 MB or smaller'),
    _MetatagValueSpec('>=10MB', '10 MB or larger'),
    _MetatagValueSpec('200KB..2MB', 'Between 200 KB and 2 MB'),
  ];

  static const List<_MetatagValueSpec> _durationPresets = [
    _MetatagValueSpec('<=15', 'Short (<=15s)'),
    _MetatagValueSpec('15..60', 'Medium (15–60s)'),
    _MetatagValueSpec('>=60', 'Long (>=60s)'),
  ];

  static const List<_MetatagValueSpec> _widthPresets = [
    _MetatagValueSpec('>=1920', 'Full HD width or wider'),
    _MetatagValueSpec('>=1280', 'HD width or wider'),
    _MetatagValueSpec('>=3840', '4K width or wider'),
  ];

  static const List<_MetatagValueSpec> _heightPresets = [
    _MetatagValueSpec('>=1080', 'Full HD height or taller'),
    _MetatagValueSpec('>=720', 'HD height or taller'),
    _MetatagValueSpec('>=2160', '4K height or taller'),
  ];

  static const List<_MetatagValueSpec> _mpixelsPresets = [
    _MetatagValueSpec('>=1', '1+ megapixel'),
    _MetatagValueSpec('>=2', '2+ megapixels'),
    _MetatagValueSpec('>=4', '4+ megapixels'),
  ];

  static const List<_MetatagValueSpec> _limitPresets = [
    _MetatagValueSpec('50', '50 posts per page'),
    _MetatagValueSpec('100', '100 posts per page'),
    _MetatagValueSpec('320', 'Max 320 posts per page'),
  ];

  static const List<_MetatagValueSpec> _sourcePresets = [
    _MetatagValueSpec('none', 'Posts without a source'),
  ];

  /// Authoritative catalog of e621/e926 search metatags.
  static const List<_MetatagSpec> _catalog = [
    // Primary / high-frequency metatags
    _MetatagSpec(
      key: 'order',
      description: 'Sort search results',
      values: _orderValues,
      priority: 1,
    ),
    _MetatagSpec(
      key: 'rating',
      description: 'Filter by rating (s, q, e)',
      values: _ratingValues,
      priority: 2,
    ),
    _MetatagSpec(
      key: 'type',
      description: 'Filter by file extension',
      values: _typeValues,
      priority: 3,
    ),
    _MetatagSpec(
      key: 'status',
      description: 'Filter by post status',
      values: _statusValues,
      priority: 4,
    ),
    _MetatagSpec(
      key: 'fav',
      description: 'Posts favorited by user',
      values: _meValues,
      acceptsFreeformValue: true,
      priority: 5,
    ),
    _MetatagSpec(
      key: 'score',
      description: 'Filter by post score',
      values: _scorePresets,
      acceptsFreeformValue: true,
      priority: 6,
    ),
    _MetatagSpec(
      key: 'favcount',
      description: 'Filter by favorite count',
      values: _favcountPresets,
      acceptsFreeformValue: true,
      priority: 7,
    ),
    _MetatagSpec(
      key: 'is',
      description: 'Filter by post attribute',
      values: _isValues,
      priority: 8,
    ),
    _MetatagSpec(
      key: 'user',
      description: 'Posts uploaded by user',
      values: _meValues,
      acceptsFreeformValue: true,
      priority: 9,
    ),
    _MetatagSpec(
      key: 'date',
      description: 'Filter by upload date',
      values: _datePresets,
      acceptsFreeformValue: true,
      priority: 10,
    ),
    _MetatagSpec(
      key: 'age',
      description: 'Filter by post age',
      values: _agePresets,
      acceptsFreeformValue: true,
      priority: 11,
    ),
    _MetatagSpec(
      key: 'id',
      description: 'Filter by post ID or range',
      acceptsFreeformValue: true,
      priority: 12,
    ),
    _MetatagSpec(
      key: 'pool',
      description: 'Filter by pool ID or name',
      acceptsFreeformValue: true,
      priority: 13,
    ),
    _MetatagSpec(
      key: 'set',
      description: 'Filter by post set ID or name',
      acceptsFreeformValue: true,
      priority: 14,
    ),
    _MetatagSpec(
      key: 'voted',
      description: 'Posts voted on by user',
      values: _meValues,
      acceptsFreeformValue: true,
      priority: 15,
    ),
    _MetatagSpec(
      key: 'votedup',
      description: 'Posts upvoted by user',
      values: _meValues,
      acceptsFreeformValue: true,
      priority: 16,
    ),
    _MetatagSpec(
      key: 'voteddown',
      description: 'Posts downvoted by user',
      values: _meValues,
      acceptsFreeformValue: true,
      priority: 17,
    ),
    _MetatagSpec(
      key: 'inpool',
      description: 'Whether post belongs to a pool',
      values: _boolValues,
      priority: 18,
    ),
    _MetatagSpec(
      key: 'hassource',
      description: 'Whether post has a source URL',
      values: _boolValues,
      priority: 19,
    ),
    _MetatagSpec(
      key: 'hasdescription',
      description: 'Whether post has a description',
      values: _boolValues,
      priority: 20,
    ),
    _MetatagSpec(
      key: 'parent',
      description: 'Filter by parent post ID',
      values: _parentChildValues,
      acceptsFreeformValue: true,
      priority: 21,
    ),
    _MetatagSpec(
      key: 'child',
      description: 'Filter by child relationship',
      values: _parentChildValues,
      priority: 22,
    ),
    _MetatagSpec(
      key: 'width',
      description: 'Filter by image/video width',
      values: _widthPresets,
      acceptsFreeformValue: true,
      priority: 23,
    ),
    _MetatagSpec(
      key: 'height',
      description: 'Filter by image/video height',
      values: _heightPresets,
      acceptsFreeformValue: true,
      priority: 24,
    ),
    _MetatagSpec(
      key: 'ratio',
      description: 'Filter by aspect ratio',
      values: _ratioPresets,
      acceptsFreeformValue: true,
      priority: 25,
    ),
    _MetatagSpec(
      key: 'filesize',
      description: 'Filter by file size (KB/MB)',
      values: _filesizePresets,
      acceptsFreeformValue: true,
      priority: 26,
    ),
    _MetatagSpec(
      key: 'duration',
      description: 'Filter by video duration (s)',
      values: _durationPresets,
      acceptsFreeformValue: true,
      priority: 27,
    ),
    _MetatagSpec(
      key: 'mpixels',
      description: 'Filter by resolution (MP)',
      values: _mpixelsPresets,
      acceptsFreeformValue: true,
      priority: 28,
    ),
    _MetatagSpec(
      key: 'tagcount',
      description: 'Filter by total tag count',
      acceptsFreeformValue: true,
      priority: 29,
    ),
    _MetatagSpec(
      key: 'source',
      description: 'Filter by source URL prefix',
      values: _sourcePresets,
      acceptsFreeformValue: true,
      priority: 30,
    ),
    _MetatagSpec(
      key: 'description',
      description: 'Search post description text',
      acceptsFreeformValue: true,
      priority: 31,
    ),
    _MetatagSpec(
      key: 'note',
      description: 'Search post note text',
      acceptsFreeformValue: true,
      priority: 32,
    ),
    _MetatagSpec(
      key: 'locked',
      description: 'Filter by locked field',
      values: _lockedValues,
      priority: 33,
    ),
    _MetatagSpec(
      key: 'limit',
      description: 'Posts per page (max 320)',
      values: _limitPresets,
      acceptsFreeformValue: true,
      priority: 34,
    ),
    _MetatagSpec(
      key: 'randseed',
      description: 'Seeded random order number',
      acceptsFreeformValue: true,
      priority: 35,
    ),
    _MetatagSpec(
      key: 'md5',
      description: 'Exact MD5 file hash',
      acceptsFreeformValue: true,
      priority: 36,
    ),
    // Secondary / specialized metatags & aliases from cheatsheet.md
    _MetatagSpec(
      key: 'filetype',
      description: 'Filter by file extension',
      values: _typeValues,
      priority: 40,
    ),
    _MetatagSpec(
      key: 'favoritedby',
      description: 'Posts favorited by user',
      values: _meValues,
      acceptsFreeformValue: true,
      priority: 41,
    ),
    _MetatagSpec(
      key: 'uploader',
      description: 'Posts uploaded by user',
      values: _meValues,
      acceptsFreeformValue: true,
      priority: 42,
    ),
    _MetatagSpec(
      key: 'user_id',
      description: 'Posts uploaded by numeric user ID',
      acceptsFreeformValue: true,
      priority: 43,
    ),
    _MetatagSpec(
      key: 'userid',
      description: 'Filter by numeric user ID',
      acceptsFreeformValue: true,
      priority: 44,
    ),
    _MetatagSpec(
      key: 'username',
      description: 'Filter by username',
      acceptsFreeformValue: true,
      priority: 45,
    ),
    _MetatagSpec(
      key: 'upvote',
      description: 'Posts upvoted by user',
      values: _meValues,
      acceptsFreeformValue: true,
      priority: 46,
    ),
    _MetatagSpec(
      key: 'downvote',
      description: 'Posts downvoted by user',
      values: _meValues,
      acceptsFreeformValue: true,
      priority: 47,
    ),
    _MetatagSpec(
      key: 'approver',
      description: 'Posts approved by user',
      values: _approverValues,
      acceptsFreeformValue: true,
      priority: 48,
    ),
    _MetatagSpec(
      key: 'flagger',
      description: 'Posts flagged by user',
      values: _meValues,
      acceptsFreeformValue: true,
      priority: 49,
    ),
    _MetatagSpec(
      key: 'deletedby',
      description: 'Posts deleted by user',
      values: _meValues,
      acceptsFreeformValue: true,
      priority: 50,
    ),
    _MetatagSpec(
      key: 'commenter',
      description: 'Posts commented on by user',
      values: _meValues,
      acceptsFreeformValue: true,
      priority: 51,
    ),
    _MetatagSpec(
      key: 'comm',
      description: 'Posts commented on by user',
      values: _meValues,
      acceptsFreeformValue: true,
      priority: 52,
    ),
    _MetatagSpec(
      key: 'noter',
      description: 'Posts with notes by user',
      values: _meValues,
      acceptsFreeformValue: true,
      priority: 53,
    ),
    _MetatagSpec(
      key: 'noteupdater',
      description: 'Posts with notes updated by user',
      values: _meValues,
      acceptsFreeformValue: true,
      priority: 54,
    ),
    _MetatagSpec(
      key: 'comment_count',
      description: 'Filter by comment count',
      values: _commentCountPresets,
      acceptsFreeformValue: true,
      priority: 55,
    ),
    _MetatagSpec(
      key: 'gentags',
      description: 'Filter by general tag count',
      acceptsFreeformValue: true,
      priority: 56,
    ),
    _MetatagSpec(
      key: 'arttags',
      description: 'Filter by artist tag count',
      acceptsFreeformValue: true,
      priority: 57,
    ),
    _MetatagSpec(
      key: 'conttags',
      description: 'Filter by contributor tag count',
      acceptsFreeformValue: true,
      priority: 58,
    ),
    _MetatagSpec(
      key: 'copytags',
      description: 'Filter by copyright tag count',
      acceptsFreeformValue: true,
      priority: 59,
    ),
    _MetatagSpec(
      key: 'chartags',
      description: 'Filter by character tag count',
      acceptsFreeformValue: true,
      priority: 60,
    ),
    _MetatagSpec(
      key: 'spectags',
      description: 'Filter by species tag count',
      acceptsFreeformValue: true,
      priority: 61,
    ),
    _MetatagSpec(
      key: 'invtags',
      description: 'Filter by invalid tag count',
      acceptsFreeformValue: true,
      priority: 62,
    ),
    _MetatagSpec(
      key: 'metatags',
      description: 'Filter by meta tag count',
      acceptsFreeformValue: true,
      priority: 63,
    ),
    _MetatagSpec(
      key: 'lortags',
      description: 'Filter by lore tag count',
      acceptsFreeformValue: true,
      priority: 64,
    ),
    _MetatagSpec(
      key: 'isparent',
      description: 'Whether post has child posts',
      values: _boolValues,
      priority: 65,
    ),
    _MetatagSpec(
      key: 'ischild',
      description: 'Whether post has a parent post',
      values: _boolValues,
      priority: 66,
    ),
    _MetatagSpec(
      key: 'hasparent',
      description: 'Whether post has a parent post',
      values: _boolValues,
      priority: 67,
    ),
    _MetatagSpec(
      key: 'haschild',
      description: 'Whether post has child posts',
      values: _boolValues,
      priority: 68,
    ),
    _MetatagSpec(
      key: 'haschildren',
      description: 'Whether post has child posts',
      values: _boolValues,
      priority: 69,
    ),
    _MetatagSpec(
      key: 'ratinglocked',
      description: 'Whether post rating is locked',
      values: _boolValues,
      priority: 70,
    ),
    _MetatagSpec(
      key: 'notelocked',
      description: 'Whether post notes are locked',
      values: _boolValues,
      priority: 71,
    ),
    _MetatagSpec(
      key: 'statuslocked',
      description: 'Whether post status is locked',
      values: _boolValues,
      priority: 72,
    ),
    _MetatagSpec(
      key: 'pending_replacements',
      description: 'Whether post has pending replacements',
      values: _boolValues,
      priority: 73,
    ),
    _MetatagSpec(
      key: 'artverified',
      description: 'Whether artist is verified',
      values: _boolValues,
      priority: 74,
    ),
    _MetatagSpec(
      key: 'delreason',
      description: 'Search deletion reason',
      acceptsFreeformValue: true,
      priority: 75,
    ),
    _MetatagSpec(
      key: 'flagreason',
      description: 'Search flag reason',
      acceptsFreeformValue: true,
      priority: 76,
    ),
    _MetatagSpec(
      key: 'flagnote',
      description: 'Search flag notes',
      acceptsFreeformValue: true,
      priority: 77,
    ),
  ];

  static final Map<String, _MetatagSpec> _byKey = {
    for (final spec in _catalog) spec.key: spec,
  };

  /// Strips leading whitespace and a single `-` or `~` modifier.
  static String stripPrefix(String rawToken) {
    var clean = rawToken.trim();
    if (clean.startsWith('-') || clean.startsWith('~')) {
      clean = clean.substring(1);
    }
    return clean;
  }

  /// Returns `true` if [rawToken] contains a `:` namespace delimiter (after
  /// stripping any leading `-`/`~` modifier).
  static bool isMetatagToken(String rawToken) =>
      stripPrefix(rawToken).contains(':');

  /// Returns `true` if [rawToken] can be answered instantaneously offline by
  /// the search cheatsheet (either a `:` metatag query or an exact/prefix
  /// metatag key match).
  static bool hasInstantSuggestions(String rawToken) =>
      suggest(rawToken, limit: 1).isNotEmpty;

  /// Returns offline-instant metatag suggestions and typo autocorrections for
  /// [rawToken] (which may include a leading `-` or `~` modifier).
  static List<CheatsheetTagSuggestion> suggest(
    String rawToken, {
    int limit = 15,
  }) {
    if (limit <= 0) return const [];
    final clean = stripPrefix(rawToken);
    if (clean.isEmpty) return const [];

    final colonIndex = clean.indexOf(':');
    if (colonIndex >= 0) {
      return _suggestWithColon(
        clean: clean,
        colonIndex: colonIndex,
        limit: limit,
      );
    }
    return _suggestPlainWord(clean: clean, limit: limit);
  }

  static List<CheatsheetTagSuggestion> _suggestPlainWord({
    required String clean,
    required int limit,
  }) {
    final lower = clean.toLowerCase();
    if (lower.length < 2) return const [];

    final scored = <(_MetatagSpec spec, int rank)>[];
    for (final spec in _catalog) {
      if (spec.key == lower) {
        scored.add((spec, 0));
      } else if (lower.length >= 4 && spec.key.startsWith(lower)) {
        scored.add((spec, 1));
      } else if (lower.length == 3 &&
          spec.priority <= 36 &&
          spec.key.startsWith(lower) &&
          (spec.key.length <= 5 || spec.key == 'rating')) {
        // On 3-letter plain words without `:`, only suggest concise primary
        // metatags (`ord` -> `order:`, `rat` -> `rating:`/`ratio:`, `typ` ->
        // `type:`, `sco` -> `score:`) so common 3-letter tag prefixes like
        // `sta` (`standing`), `com` (`comic`), `art`, or `gen` are not noisy.
        scored.add((spec, 1));
      }
    }
    if (scored.isEmpty) return const [];

    scored.sort((a, b) {
      final rankCmp = a.$2.compareTo(b.$2);
      if (rankCmp != 0) return rankCmp;
      final prioCmp = a.$1.priority.compareTo(b.$1.priority);
      if (prioCmp != 0) return prioCmp;
      return a.$1.key.compareTo(b.$1.key);
    });

    final results = <CheatsheetTagSuggestion>[];
    for (final entry in scored) {
      if (results.length >= limit) break;
      final spec = entry.$1;
      results.add(
        CheatsheetTagSuggestion(
          name: '${spec.key}:',
          description: spec.description,
        ),
      );
    }
    return results;
  }

  static List<CheatsheetTagSuggestion> _suggestWithColon({
    required String clean,
    required int colonIndex,
    required int limit,
  }) {
    final rawKey = clean.substring(0, colonIndex).toLowerCase();
    final rawValueOriginal = clean.substring(colonIndex + 1);
    final rawValue = rawValueOriginal.toLowerCase();
    if (rawKey.isEmpty) return const [];

    final matchedKeys = _resolveKeys(rawKey);
    if (matchedKeys.isEmpty) return const [];

    final scored = <_ScoredSuggestion>[];
    final seenNames = <String>{};

    for (final keyMatch in matchedKeys) {
      final spec = keyMatch.spec;
      final keyCorrected = keyMatch.isCorrected;

      // Case 1: Empty value right after `:` (e.g. `order:`, `rating:`, `oder:`).
      if (rawValue.isEmpty) {
        if (spec.values.isEmpty) {
          final fullName = '${spec.key}:';
          if (seenNames.add(fullName)) {
            scored.add(
              _ScoredSuggestion(
                suggestion: CheatsheetTagSuggestion(
                  name: fullName,
                  description: spec.description,
                  correctedFrom: keyCorrected ? clean : null,
                ),
                tier: keyMatch.tier,
                distance: keyMatch.distance,
                priority: spec.priority,
                orderIndex: 0,
              ),
            );
          }
        } else {
          for (var i = 0; i < spec.values.length; i++) {
            final v = spec.values[i];
            final fullName = '${spec.key}:${v.value}';
            if (seenNames.add(fullName)) {
              scored.add(
                _ScoredSuggestion(
                  suggestion: CheatsheetTagSuggestion(
                    name: fullName,
                    description: v.description,
                    correctedFrom: keyCorrected ? clean : null,
                  ),
                  tier: keyMatch.tier,
                  distance: keyMatch.distance,
                  priority: spec.priority,
                  orderIndex: i,
                ),
              );
            }
          }
        }
        continue;
      }

      // Case 2: Non-empty value — match enumerated/preset values first.
      var matchedAnyValue = false;
      for (var i = 0; i < spec.values.length; i++) {
        final v = spec.values[i];
        final valueLower = v.value.toLowerCase();
        int? valueTier;
        var valueDistance = 0;
        var valueCorrected = false;

        if (valueLower == rawValue) {
          valueTier = 0;
        } else if (valueLower.startsWith(rawValue)) {
          valueTier = 1;
        } else if (rawValue.length >= 2 && valueLower.contains(rawValue)) {
          valueTier = 2;
        } else if (rawValue.length >= 2) {
          final maxDist = _maxEditDistance(rawValue, valueLower);
          if (maxDist > 0) {
            final dist = damerauLevenshtein(rawValue, valueLower);
            if (dist <= maxDist) {
              valueTier = 3;
              valueDistance = dist;
              valueCorrected = true;
            }
          }
        }

        if (valueTier != null) {
          matchedAnyValue = true;
          final fullName = '${spec.key}:${v.value}';
          if (seenNames.add(fullName)) {
            final isCorrected = keyCorrected || valueCorrected;
            scored.add(
              _ScoredSuggestion(
                suggestion: CheatsheetTagSuggestion(
                  name: fullName,
                  description: v.description,
                  correctedFrom: isCorrected ? clean : null,
                ),
                tier: keyMatch.tier * 10 + valueTier,
                distance: keyMatch.distance + valueDistance,
                priority: spec.priority,
                orderIndex: i,
              ),
            );
          }
        }
      }

      // Case 3: Free-form value with a misspelled key (e.g. `scroe:>=100`,
      // `usr:Bob`, `fva:Alice`): preserve the user's exact typed value while
      // autocorrecting the metatag key.
      if (!matchedAnyValue && spec.acceptsFreeformValue && keyCorrected) {
        final fullName = '${spec.key}:$rawValueOriginal';
        if (seenNames.add(fullName)) {
          scored.add(
            _ScoredSuggestion(
              suggestion: CheatsheetTagSuggestion(
                name: fullName,
                description: spec.description,
                correctedFrom: clean,
              ),
              tier: keyMatch.tier * 10 + 4,
              distance: keyMatch.distance,
              priority: spec.priority,
              orderIndex: 0,
            ),
          );
        }
      }
    }

    if (scored.isEmpty) return const [];

    scored.sort((a, b) {
      final tierCmp = a.tier.compareTo(b.tier);
      if (tierCmp != 0) return tierCmp;
      final distCmp = a.distance.compareTo(b.distance);
      if (distCmp != 0) return distCmp;
      final prioCmp = a.priority.compareTo(b.priority);
      if (prioCmp != 0) return prioCmp;
      return a.orderIndex.compareTo(b.orderIndex);
    });

    final count = scored.length > limit ? limit : scored.length;
    return [for (var i = 0; i < count; i++) scored[i].suggestion];
  }

  static List<_KeyMatch> _resolveKeys(String rawKey) {
    final exact = _byKey[rawKey];
    if (exact != null) {
      return [_KeyMatch(spec: exact, tier: 0, distance: 0, isCorrected: false)];
    }

    final matches = <_KeyMatch>[];
    for (final spec in _catalog) {
      if (rawKey.length >= 2 && spec.key.startsWith(rawKey)) {
        matches.add(
          _KeyMatch(
            spec: spec,
            tier: 1,
            distance: spec.key.length - rawKey.length,
            isCorrected: true,
          ),
        );
        continue;
      }

      final maxDist = _maxEditDistance(rawKey, spec.key);
      if (maxDist > 0) {
        final dist = damerauLevenshtein(rawKey, spec.key);
        if (dist <= maxDist) {
          matches.add(
            _KeyMatch(
              spec: spec,
              tier: 2,
              distance: dist,
              isCorrected: true,
            ),
          );
        }
      }
    }

    matches.sort((a, b) {
      final tierCmp = a.tier.compareTo(b.tier);
      if (tierCmp != 0) return tierCmp;
      final distCmp = a.distance.compareTo(b.distance);
      if (distCmp != 0) return distCmp;
      return a.spec.priority.compareTo(b.spec.priority);
    });
    return matches;
  }

  static int _maxEditDistance(String query, String target) {
    final minLen = query.length < target.length ? query.length : target.length;
    if (minLen <= 2) return 0;
    if (query.length <= 4 && target.length <= 5) return 1;
    return 2;
  }

  /// Optimal String Alignment (restricted Damerau-Levenshtein) edit distance.
  ///
  /// Counts single-character insertions, deletions, substitutions, and adjacent
  /// transpositions (e.g. `tpye` → `type`, `favocunt` → `favcount`) as 1 edit.
  static int damerauLevenshtein(String a, String b) {
    if (a == b) return 0;
    final m = a.length;
    final n = b.length;
    if (m == 0) return n;
    if (n == 0) return m;

    final dp = List.generate(m + 1, (_) => List<int>.filled(n + 1, 0));
    for (var i = 0; i <= m; i++) {
      dp[i][0] = i;
    }
    for (var j = 0; j <= n; j++) {
      dp[0][j] = j;
    }

    for (var i = 1; i <= m; i++) {
      final ca = a.codeUnitAt(i - 1);
      for (var j = 1; j <= n; j++) {
        final cb = b.codeUnitAt(j - 1);
        final cost = ca == cb ? 0 : 1;

        var best = dp[i - 1][j] + 1; // deletion
        final insertion = dp[i][j - 1] + 1;
        if (insertion < best) best = insertion;
        final substitution = dp[i - 1][j - 1] + cost;
        if (substitution < best) best = substitution;

        if (i > 1 &&
            j > 1 &&
            ca == b.codeUnitAt(j - 2) &&
            a.codeUnitAt(i - 2) == cb) {
          final transposition = dp[i - 2][j - 2] + 1;
          if (transposition < best) best = transposition;
        }
        dp[i][j] = best;
      }
    }
    return dp[m][n];
  }
}

class _KeyMatch {
  const _KeyMatch({
    required this.spec,
    required this.tier,
    required this.distance,
    required this.isCorrected,
  });

  final _MetatagSpec spec;
  final int tier;
  final int distance;
  final bool isCorrected;
}

class _ScoredSuggestion {
  const _ScoredSuggestion({
    required this.suggestion,
    required this.tier,
    required this.distance,
    required this.priority,
    required this.orderIndex,
  });

  final CheatsheetTagSuggestion suggestion;
  final int tier;
  final int distance;
  final int priority;
  final int orderIndex;
}
