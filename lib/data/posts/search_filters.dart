import 'package:flutter/foundation.dart';

/// A selectable option inside a filter group (for example `order:score_asc`).
@immutable
class FilterChoice {
  const FilterChoice({
    required this.label,
    required this.value,
    this.subtitle,
  });

  final String label;

  /// Raw value sent after the metatag prefix, or `null` for the default option.
  final String? value;
  final String? subtitle;
}

/// A single sort order chip option that can optionally toggle between its
/// default (descending) direction and reversed (ascending) direction when
/// tapped again while already selected.
@immutable
class SortOrderOption {
  const SortOrderOption({
    required this.id,
    required this.descendingLabel,
    required this.descendingValue,
    this.ascendingLabel,
    this.ascendingValue,
    this.descendingAliases = const {},
    this.ascendingAliases = const {},
    this.isQuick = false,
  });

  /// Stable identifier used for widget keys (`filter_order_$id`).
  final String id;

  /// Chip label shown when unselected or active in descending (default) order.
  final String descendingLabel;

  /// Raw e621 `order:` token for descending (default) order, or `null` for
  /// e621's default newest-first order (`order:id_desc`).
  final String? descendingValue;

  /// Chip label shown when active in ascending (reversed) order, or `null` for
  /// non-reversible sorts such as `hot` or `random`.
  final String? ascendingLabel;

  /// Raw e621 `order:` token for ascending (reversed) order, or `null` for
  /// non-reversible sorts.
  final String? ascendingValue;

  /// Optional raw `order:` aliases recognized as the descending state (for
  /// example `'id_desc'` alongside `null`).
  final Set<String> descendingAliases;

  /// Optional raw `order:` aliases recognized as the ascending state (for
  /// example `'id'` alongside `'id_asc'`).
  final Set<String> ascendingAliases;

  /// Whether this option is shown in the compact quick-sort row before
  /// expanding `More…`.
  final bool isQuick;

  /// Whether tapping this option while already selected reverses its sort
  /// direction.
  bool get isReversible => ascendingValue != null && ascendingLabel != null;

  bool matchesDescending(String? order) {
    final normalized = _normalizeOrder(order);
    if (descendingValue == null) {
      return normalized == null || descendingAliases.contains(normalized);
    }
    return normalized == descendingValue ||
        (normalized != null && descendingAliases.contains(normalized));
  }

  bool matchesAscending(String? order) {
    if (!isReversible) return false;
    final normalized = _normalizeOrder(order);
    if (normalized == null) return false;
    return normalized == ascendingValue ||
        ascendingAliases.contains(normalized);
  }

  bool matches(String? order) =>
      matchesDescending(order) || matchesAscending(order);

  /// Chip label to display given [activeOrder].
  ///
  /// Shows [ascendingLabel] only while this option is selected in its
  /// ascending state; otherwise shows [descendingLabel].
  String labelFor(String? activeOrder) =>
      matchesAscending(activeOrder) ? ascendingLabel! : descendingLabel;

  /// Computes the next `SearchFilters.order` value when this option is tapped
  /// while [currentOrder] is active:
  /// - Unselected -> selects [descendingValue].
  /// - Selected in descending -> flips to [ascendingValue] if reversible, or
  ///   clears to default (`null`) if non-reversible.
  /// - Selected in ascending -> flips back to [descendingValue].
  String? nextOrderOnTap(String? currentOrder) {
    if (matchesDescending(currentOrder)) {
      return isReversible ? ascendingValue : null;
    }
    if (matchesAscending(currentOrder)) {
      return descendingValue;
    }
    return descendingValue;
  }

  static String? _normalizeOrder(String? order) {
    final trimmed = order?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    return trimmed;
  }
}

/// A named subgroup inside Sort Order (e.g. `Score` -> High to low / Low to high).
@immutable
class OrderSubGroup {
  const OrderSubGroup({
    required this.title,
    required this.choices,
  });

  final String title;
  final List<FilterChoice> choices;
}

/// Structured invisible search filters applied alongside the visible search text.
///
/// These options turn into e621 metatags (such as `order:score_asc` or
/// `~type:mp4 ~type:webm`) only when building the API query, keeping the search
/// input box clean and uncluttered.
@immutable
class SearchFilters {
  const SearchFilters({
    this.order,
    this.ratings = const {},
    this.fileTypes = const {},
    this.statuses = const {},
    this.dateRange,
    this.minScore,
    this.minFavs,
    this.minComments,
    this.ratios = const {},
    this.durations = const {},
    this.fileSizes = const {},
    this.flags = const {},
  });

  static const Set<String> _allRatings = {'s', 'q', 'e'};

  final String? order;
  final Set<String> ratings;
  final Set<String> fileTypes;
  final Set<String> statuses;
  final String? dateRange;
  final String? minScore;
  final String? minFavs;
  final String? minComments;
  final Set<String> ratios;
  final Set<String> durations;
  final Set<String> fileSizes;
  final Set<String> flags;

  factory SearchFilters.fromJson(Map<String, dynamic> json) {
    Set<String> values(String key) =>
        Set.unmodifiable((json[key] as List? ?? const []).cast<String>());

    return SearchFilters(
      order: json['order'] as String?,
      ratings: values('ratings'),
      fileTypes: values('fileTypes'),
      statuses: values('statuses'),
      dateRange: json['dateRange'] as String?,
      minScore: json['minScore'] as String?,
      minFavs: json['minFavs'] as String?,
      minComments: json['minComments'] as String?,
      ratios: values('ratios'),
      durations: values('durations'),
      fileSizes: values('fileSizes'),
      flags: values('flags'),
    );
  }

  Map<String, Object> toJson() => {
    'order': ?order,
    if (ratings.isNotEmpty) 'ratings': ratings.toList(),
    if (fileTypes.isNotEmpty) 'fileTypes': fileTypes.toList(),
    if (statuses.isNotEmpty) 'statuses': statuses.toList(),
    'dateRange': ?dateRange,
    'minScore': ?minScore,
    'minFavs': ?minFavs,
    'minComments': ?minComments,
    if (ratios.isNotEmpty) 'ratios': ratios.toList(),
    if (durations.isNotEmpty) 'durations': durations.toList(),
    if (fileSizes.isNotEmpty) 'fileSizes': fileSizes.toList(),
    if (flags.isNotEmpty) 'flags': flags.toList(),
  };

  /// Number of active invisible filter rules currently selected.
  int get activeCount => toMetatags().length;

  /// `true` when any custom `order:` filter is active (disables keyset paging).
  bool get hasCustomOrder => order != null && order!.isNotEmpty;

  /// Converts selected filters into e621 search metatags.
  List<String> toMetatags() {
    final tags = <String>[];
    if (order != null && order!.isNotEmpty) tags.add('order:$order');

    _addRatingMetatags(tags);
    _addMultiMetatags(tags, 'type', fileTypes);
    _addMultiMetatags(tags, 'status', statuses);
    if (dateRange != null && dateRange!.isNotEmpty) {
      tags.add('date:$dateRange');
    }

    if (minScore != null && minScore!.isNotEmpty) tags.add('score:$minScore');
    if (minFavs != null && minFavs!.isNotEmpty) tags.add('favcount:$minFavs');
    if (minComments != null && minComments!.isNotEmpty) {
      tags.add('comment_count:$minComments');
    }

    _addMultiMetatags(tags, 'ratio', ratios);
    _addMultiMetatags(tags, 'duration', durations);
    _addMultiMetatags(tags, 'filesize', fileSizes);

    if (flags.isNotEmpty) {
      final sortedFlags = flags.toList()..sort();
      tags.addAll(sortedFlags);
    }
    return tags;
  }

  void _addRatingMetatags(List<String> out) {
    final selected = ratings.intersection(_allRatings);
    if (selected.isEmpty || selected.length == _allRatings.length) {
      return;
    }
    if (selected.length == 1) {
      out.add('rating:${selected.single}');
      return;
    }
    // Selecting 2 of 3 ratings is equivalent to excluding the 3rd rating,
    // which safely ANDs with any ~ OR filters in other categories.
    final excluded = _allRatings.difference(selected).single;
    out.add('-rating:$excluded');
  }

  static void _addMultiMetatags(
    List<String> out,
    String prefix,
    Set<String> values,
  ) {
    if (values.isEmpty) return;
    final sorted = values.toList()..sort();
    if (sorted.length == 1) {
      out.add('$prefix:${sorted.single}');
    } else {
      for (final value in sorted) {
        out.add('~$prefix:$value');
      }
    }
  }

  /// Returns an empty [SearchFilters] with every option reset to default.
  SearchFilters cleared() => const SearchFilters();

  SearchFilters copyWith({
    String? order,
    bool clearOrder = false,
    Set<String>? ratings,
    Set<String>? fileTypes,
    Set<String>? statuses,
    String? dateRange,
    bool clearDateRange = false,
    String? minScore,
    bool clearMinScore = false,
    String? minFavs,
    bool clearMinFavs = false,
    String? minComments,
    bool clearMinComments = false,
    Set<String>? ratios,
    Set<String>? durations,
    Set<String>? fileSizes,
    Set<String>? flags,
  }) {
    return SearchFilters(
      order: clearOrder ? null : (order ?? this.order),
      ratings: ratings ?? Set<String>.from(this.ratings),
      fileTypes: fileTypes ?? Set<String>.from(this.fileTypes),
      statuses: statuses ?? Set<String>.from(this.statuses),
      dateRange: clearDateRange ? null : (dateRange ?? this.dateRange),
      minScore: clearMinScore ? null : (minScore ?? this.minScore),
      minFavs: clearMinFavs ? null : (minFavs ?? this.minFavs),
      minComments: clearMinComments ? null : (minComments ?? this.minComments),
      ratios: ratios ?? Set<String>.from(this.ratios),
      durations: durations ?? Set<String>.from(this.durations),
      fileSizes: fileSizes ?? Set<String>.from(this.fileSizes),
      flags: flags ?? Set<String>.from(this.flags),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is SearchFilters &&
        other.order == order &&
        setEquals(other.ratings, ratings) &&
        setEquals(other.fileTypes, fileTypes) &&
        setEquals(other.statuses, statuses) &&
        other.dateRange == dateRange &&
        other.minScore == minScore &&
        other.minFavs == minFavs &&
        other.minComments == minComments &&
        setEquals(other.ratios, ratios) &&
        setEquals(other.durations, durations) &&
        setEquals(other.fileSizes, fileSizes) &&
        setEquals(other.flags, flags);
  }

  @override
  int get hashCode => Object.hash(
    order,
    Object.hashAllUnordered(ratings),
    Object.hashAllUnordered(fileTypes),
    Object.hashAllUnordered(statuses),
    dateRange,
    minScore,
    minFavs,
    minComments,
    Object.hashAllUnordered(ratios),
    Object.hashAllUnordered(durations),
    Object.hashAllUnordered(fileSizes),
    Object.hashAllUnordered(flags),
  );
}

/// Combines visible search bar text with invisible [SearchFilters] and enforces
/// e621's 40-tag query limit.
@immutable
class SearchQuery {
  const SearchQuery({
    required this.rawText,
    required this.filters,
  });

  static const int maxTags = 40;

  final String rawText;
  final SearchFilters filters;

  /// Non-empty whitespace-separated tokens typed by the user.
  List<String> get visibleTags {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) return const [];
    return trimmed
        .split(RegExp(r'\s+'))
        .where((token) => token.isNotEmpty)
        .toList();
  }

  /// Combined visible tags and invisible filter metatags.
  List<String> get allTags => [...visibleTags, ...filters.toMetatags()];

  int get totalTagCount => allTags.length;

  bool get exceedsTagLimit => totalTagCount > maxTags;

  /// Full `tags` parameter sent to `GET /posts.json`.
  String buildTagsParam() => allTags.join(' ');
}

/// Cheatsheet option catalogs driving the categorized Filters menu UI.
abstract final class SearchFilterCatalog {
  /// Compact quick-row sort options visible immediately when opening Filters.
  static const List<SortOrderOption> quickSortOrderOptions = [
    SortOrderOption(
      id: 'default',
      descendingLabel: 'Newest ↓',
      descendingValue: null,
      descendingAliases: {'id_desc'},
      ascendingLabel: 'Oldest ↑',
      ascendingValue: 'id_asc',
      ascendingAliases: {'id'},
      isQuick: true,
    ),
    SortOrderOption(
      id: 'hot',
      descendingLabel: 'Hot / Popular',
      descendingValue: 'hot',
      isQuick: true,
    ),
    SortOrderOption(
      id: 'score',
      descendingLabel: 'Score ↓',
      descendingValue: 'score',
      ascendingLabel: 'Score ↑',
      ascendingValue: 'score_asc',
      isQuick: true,
    ),
    SortOrderOption(
      id: 'favcount',
      descendingLabel: 'Favorites ↓',
      descendingValue: 'favcount',
      ascendingLabel: 'Favorites ↑',
      ascendingValue: 'favcount_asc',
      isQuick: true,
    ),
    SortOrderOption(
      id: 'random',
      descendingLabel: 'Random',
      descendingValue: 'random',
      isQuick: true,
    ),
  ];

  /// Extended sort options revealed when expanding `More…`.
  static const List<SortOrderOption> extendedSortOrderOptions = [
    SortOrderOption(
      id: 'updated',
      descendingLabel: 'Recently updated',
      descendingValue: 'updated',
    ),
    SortOrderOption(
      id: 'comment_count',
      descendingLabel: 'Comments ↓',
      descendingValue: 'comment_count',
      ascendingLabel: 'Comments ↑',
      ascendingValue: 'comment_count_asc',
    ),
    SortOrderOption(
      id: 'comment',
      descendingLabel: 'Comment date ↓',
      descendingValue: 'comment',
      ascendingLabel: 'Comment date ↑',
      ascendingValue: 'comment_asc',
    ),
    SortOrderOption(
      id: 'duration',
      descendingLabel: 'Duration ↓',
      descendingValue: 'duration',
      ascendingLabel: 'Duration ↑',
      ascendingValue: 'duration_asc',
    ),
    SortOrderOption(
      id: 'filesize',
      descendingLabel: 'File size ↓',
      descendingValue: 'filesize',
      ascendingLabel: 'File size ↑',
      ascendingValue: 'filesize_asc',
    ),
    SortOrderOption(
      id: 'mpixels',
      descendingLabel: 'Resolution ↓',
      descendingValue: 'mpixels',
      ascendingLabel: 'Resolution ↑',
      ascendingValue: 'mpixels_asc',
    ),
    SortOrderOption(
      id: 'landscape',
      descendingLabel: 'Landscape ↓',
      descendingValue: 'landscape',
      ascendingLabel: 'Portrait ↑',
      ascendingValue: 'portrait',
    ),
  ];

  /// Full list of toggleable and non-reversible sort options.
  static const List<SortOrderOption> sortOrderOptions = [
    ...quickSortOrderOptions,
    ...extendedSortOrderOptions,
  ];

  /// Finds the [SortOrderOption] matching [order], or `null` if [order] is a
  /// custom/unlisted e621 `order:` token.
  static SortOrderOption? sortOrderOptionFor(String? order) {
    for (final option in sortOrderOptions) {
      if (option.matches(order)) return option;
    }
    return null;
  }

  /// Human-readable label for an active [order] token (for example `'Score ↑'`
  /// for `'score_asc'` or `'Oldest ↑'` for `'id_asc'`).
  static String sortOrderLabelFor(String? order) {
    final option = sortOrderOptionFor(order);
    if (option != null) {
      return option.labelFor(order);
    }
    final trimmed = order?.trim();
    if (trimmed != null && trimmed.isNotEmpty) return trimmed;
    return quickSortOrderOptions.first.descendingLabel;
  }

  static const List<OrderSubGroup> orderGroups = [
    OrderSubGroup(
      title: 'General',
      choices: [
        FilterChoice(label: 'Newest (Default)', value: null),
        FilterChoice(label: 'Hot / Popular', value: 'hot'),
        FilterChoice(label: 'Random', value: 'random'),
        FilterChoice(label: 'Oldest', value: 'id'),
        FilterChoice(label: 'Recently updated', value: 'updated'),
      ],
    ),
    OrderSubGroup(
      title: 'Score',
      choices: [
        FilterChoice(label: 'Score ↓', value: 'score'),
        FilterChoice(label: 'Score ↑', value: 'score_asc'),
      ],
    ),
    OrderSubGroup(
      title: 'Favorites',
      choices: [
        FilterChoice(label: 'Favorites ↓', value: 'favcount'),
        FilterChoice(label: 'Favorites ↑', value: 'favcount_asc'),
      ],
    ),
    OrderSubGroup(
      title: 'Comments',
      choices: [
        FilterChoice(label: 'Comments ↓', value: 'comment_count'),
        FilterChoice(label: 'Comments ↑', value: 'comment_count_asc'),
        FilterChoice(label: 'Comment date ↓', value: 'comment'),
        FilterChoice(label: 'Comment date ↑', value: 'comment_asc'),
      ],
    ),
    OrderSubGroup(
      title: 'Duration',
      choices: [
        FilterChoice(label: 'Duration ↓', value: 'duration'),
        FilterChoice(label: 'Duration ↑', value: 'duration_asc'),
      ],
    ),
    OrderSubGroup(
      title: 'File Size',
      choices: [
        FilterChoice(label: 'File size ↓', value: 'filesize'),
        FilterChoice(label: 'File size ↑', value: 'filesize_asc'),
      ],
    ),
    OrderSubGroup(
      title: 'Resolution',
      choices: [
        FilterChoice(label: 'Resolution ↓', value: 'mpixels'),
        FilterChoice(label: 'Resolution ↑', value: 'mpixels_asc'),
      ],
    ),
    OrderSubGroup(
      title: 'Orientation',
      choices: [
        FilterChoice(label: 'Landscape', value: 'landscape'),
        FilterChoice(label: 'Portrait', value: 'portrait'),
      ],
    ),
  ];

  static const List<FilterChoice> ratingChoices = [
    FilterChoice(label: 'Any (Default)', value: null),
    FilterChoice(label: 'Safe', value: 's', subtitle: 'rating:s'),
    FilterChoice(label: 'Questionable', value: 'q', subtitle: 'rating:q'),
    FilterChoice(label: 'Explicit', value: 'e', subtitle: 'rating:e'),
  ];

  static const List<FilterChoice> fileTypeChoices = [
    FilterChoice(label: 'Any (Default)', value: null),
    FilterChoice(label: 'JPG', value: 'jpg'),
    FilterChoice(label: 'PNG', value: 'png'),
    FilterChoice(label: 'GIF', value: 'gif'),
    FilterChoice(label: 'WEBP', value: 'webp'),
    FilterChoice(label: 'MP4', value: 'mp4'),
    FilterChoice(label: 'WEBM', value: 'webm'),
    FilterChoice(label: 'SWF', value: 'swf'),
  ];

  static const List<FilterChoice> statusChoices = [
    FilterChoice(label: 'Active (Default)', value: null),
    FilterChoice(label: 'Pending', value: 'pending'),
    FilterChoice(label: 'Flagged', value: 'flagged'),
    FilterChoice(label: 'Deleted', value: 'deleted'),
    FilterChoice(label: 'Any (incl. deleted)', value: 'any'),
  ];

  static const List<FilterChoice> dateChoices = [
    FilterChoice(label: 'Anytime (Default)', value: null),
    FilterChoice(label: 'Today', value: 'today'),
    FilterChoice(label: 'Yesterday', value: 'yesterday'),
    FilterChoice(label: 'Past week', value: 'week'),
    FilterChoice(label: 'Past month', value: 'month'),
    FilterChoice(label: 'Past year', value: 'year'),
  ];

  static const List<FilterChoice> minScoreChoices = [
    FilterChoice(label: 'Any', value: null),
    FilterChoice(label: '10+', value: '>=10'),
    FilterChoice(label: '50+', value: '>=50'),
    FilterChoice(label: '100+', value: '>=100'),
    FilterChoice(label: '500+', value: '>=500'),
  ];

  static const List<FilterChoice> minFavsChoices = [
    FilterChoice(label: 'Any', value: null),
    FilterChoice(label: '10+', value: '>=10'),
    FilterChoice(label: '50+', value: '>=50'),
    FilterChoice(label: '100+', value: '>=100'),
    FilterChoice(label: '500+', value: '>=500'),
  ];

  static const List<FilterChoice> minCommentsChoices = [
    FilterChoice(label: 'Any', value: null),
    FilterChoice(label: '1+', value: '>=1'),
    FilterChoice(label: '10+', value: '>=10'),
    FilterChoice(label: '50+', value: '>=50'),
  ];

  static const List<FilterChoice> ratioChoices = [
    FilterChoice(label: 'Any', value: null),
    FilterChoice(label: 'Square (1:1)', value: '1'),
    FilterChoice(label: 'Widescreen (16:10+)', value: '>=1.6'),
    FilterChoice(label: 'Vertical (<=4:5)', value: '<=0.8'),
  ];

  static const List<FilterChoice> durationChoices = [
    FilterChoice(label: 'Any', value: null),
    FilterChoice(label: 'Short (<=15s)', value: '<=15'),
    FilterChoice(label: 'Medium (15-60s)', value: '15..60'),
    FilterChoice(label: 'Long (>=60s)', value: '>=60'),
  ];

  static const List<FilterChoice> fileSizeChoices = [
    FilterChoice(label: 'Any', value: null),
    FilterChoice(label: '<= 5 MB', value: '<=5MB'),
    FilterChoice(label: '>= 10 MB', value: '>=10MB'),
  ];

  static const List<FilterChoice> flagChoices = [
    FilterChoice(label: 'Has source', value: 'hassource:true'),
    FilterChoice(label: 'Has description', value: 'hasdescription:true'),
    FilterChoice(label: 'In a pool', value: 'inpool:true'),
    FilterChoice(label: 'Is parent', value: 'isparent:true'),
    FilterChoice(label: 'Is child', value: 'ischild:true'),
    FilterChoice(label: 'Rating locked', value: 'ratinglocked:true'),
    FilterChoice(label: 'Notes locked', value: 'notelocked:true'),
    FilterChoice(label: 'Status locked', value: 'statuslocked:true'),
  ];
}
