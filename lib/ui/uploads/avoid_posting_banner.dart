import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/tags/tag_database.dart';

/// Removes any tag tokens matching [tagsToRemove] (case-insensitive) from a
/// space/newline-separated tag string while preserving remaining tags and
/// line structure.
String removeTagsFromText(String rawText, Iterable<String> tagsToRemove) {
  final targets = tagsToRemove
      .map((t) => t.trim().toLowerCase())
      .where((t) => t.isNotEmpty)
      .toSet();
  if (targets.isEmpty || rawText.trim().isEmpty) return rawText;

  final lines = rawText.split('\n');
  final cleanedLines = <String>[];
  for (final line in lines) {
    final kept = line
        .trim()
        .split(RegExp(r'\s+'))
        .where((token) => token.isNotEmpty)
        .where((token) => !targets.contains(token.toLowerCase()))
        .toList();
    if (kept.isNotEmpty) {
      cleanedLines.add(kept.join(' '));
    }
  }
  return cleanedLines.join('\n');
}

/// Removes [match] (both the typed alias/tag and its canonical tag name) from
/// [controller] and places the selection at the end of the updated text.
///
/// Returns `true` if the controller text changed.
bool removeAvoidPostingMatchFromController(
  TextEditingController controller,
  AvoidPostingMatch match,
) {
  final before = controller.text;
  final after = removeTagsFromText(before, [
    match.typedTag,
    match.canonicalTag,
  ]);
  if (after == before) return false;
  controller.value = TextEditingValue(
    text: after,
    selection: TextSelection.collapsed(offset: after.length),
  );
  return true;
}

/// Silently fetches and caches live Avoid Posting rule `details` from
/// `GET /avoid_postings.json` on demand, only for tags that already matched
/// the local nightly SQLite cache.
class AvoidPostingDetailsFetcher {
  AvoidPostingDetailsFetcher({required this.apiClient});

  final E621ApiClient apiClient;
  final Map<String, String?> _cache = {};
  final Set<String> _inFlight = {};
  final CancelToken _cancelToken = CancelToken();

  /// Returns the cached non-empty rule details for [canonicalTag], if fetched.
  String? detailsFor(String canonicalTag) =>
      _cache[canonicalTag.trim().toLowerCase()];

  /// Snapshot of all non-empty details keyed by canonical tag name.
  Map<String, String> get detailsByTag {
    final result = <String, String>{};
    for (final entry in _cache.entries) {
      final value = entry.value;
      if (value != null && value.isNotEmpty) {
        result[entry.key] = value;
      }
    }
    return result;
  }

  /// Triggers silent background fetches for any matched tags not yet cached.
  ///
  /// Invokes [onUpdated] whenever a new non-empty rule detail arrives.
  void ensureFetched({
    required SiteAccount? account,
    required Iterable<AvoidPostingMatch> matches,
    required VoidCallback onUpdated,
  }) {
    if (account == null || _cancelToken.isCancelled) return;
    for (final match in matches) {
      final key = match.canonicalTag.trim().toLowerCase();
      if (key.isEmpty ||
          key == 'avoid_posting' ||
          key == 'conditional_dnp' ||
          _cache.containsKey(key) ||
          _inFlight.contains(key)) {
        continue;
      }
      _inFlight.add(key);
      apiClient
          .fetchAvoidPostingDetails(
            account: account,
            artistName: key,
            cancelToken: _cancelToken,
          )
          .then((details) {
            _inFlight.remove(key);
            _cache[key] = details;
            if (!_cancelToken.isCancelled &&
                details != null &&
                details.isNotEmpty) {
              onUpdated();
            }
          })
          .catchError((_) {
            _inFlight.remove(key);
            // Silently ignore offline/network errors; local DNP rules still apply.
          });
    }
  }

  void dispose() {
    if (!_cancelToken.isCancelled) {
      _cancelToken.cancel('Disposed');
    }
  }
}

/// Inline warning/error banner rendered beneath upload tag inputs when any
/// written tag matches e621's cached Avoid Posting or Conditional DNP list.
class AvoidPostingBanner extends StatelessWidget {
  const AvoidPostingBanner({
    super.key,
    required this.matches,
    this.detailsByTag = const {},
    this.onRemoveTag,
    this.keyPrefix = 'avoid_posting',
    this.compact = false,
  });

  final List<AvoidPostingMatch> matches;
  final Map<String, String> detailsByTag;
  final void Function(AvoidPostingMatch match)? onRemoveTag;
  final String keyPrefix;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (matches.isEmpty) return const SizedBox.shrink();

    final blocked = matches.where((m) => m.isBlocked).toList(growable: false);
    final conditional = matches
        .where((m) => m.isConditional)
        .toList(growable: false);

    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (blocked.isNotEmpty)
          _buildCard(
            key: ValueKey('${keyPrefix}_blocked_banner'),
            theme: theme,
            backgroundColor: colors.errorContainer.withValues(alpha: 0.75),
            borderColor: colors.error.withValues(alpha: 0.55),
            foregroundColor: colors.onErrorContainer,
            icon: Icons.block_rounded,
            title: blocked.length == 1
                ? 'Do Not Post (Avoid Posting)'
                : 'Do Not Post — ${blocked.length} Avoid Posting tags',
            subtitle:
                'Uploading is blocked while an Avoid Posting tag is present. Remove the tag to continue.',
            entries: blocked,
            showRemoveAction: onRemoveTag != null,
            fallbackDetail: null,
          ),
        if (blocked.isNotEmpty && conditional.isNotEmpty)
          const SizedBox(height: 8),
        if (conditional.isNotEmpty)
          _buildCard(
            key: ValueKey('${keyPrefix}_conditional_banner'),
            theme: theme,
            backgroundColor: colors.tertiaryContainer.withValues(alpha: 0.72),
            borderColor: colors.tertiary.withValues(alpha: 0.45),
            foregroundColor: colors.onTertiaryContainer,
            icon: Icons.warning_amber_rounded,
            title: conditional.length == 1
                ? 'Conditional DNP warning'
                : 'Conditional DNP warning (${conditional.length} tags)',
            subtitle:
                'Uploading is allowed only if this post meets the artist’s conditions.',
            entries: conditional,
            showRemoveAction: false,
            fallbackDetail:
                'Check this artist’s conditions on e621’s Avoid Posting list before uploading.',
          ),
      ],
    );
  }

  Widget _buildCard({
    required Key key,
    required ThemeData theme,
    required Color backgroundColor,
    required Color borderColor,
    required Color foregroundColor,
    required IconData icon,
    required String title,
    required String subtitle,
    required List<AvoidPostingMatch> entries,
    required bool showRemoveAction,
    required String? fallbackDetail,
  }) {
    final pad = compact ? 8.0 : 12.0;
    return DecoratedBox(
      key: key,
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor),
      ),
      child: Padding(
        padding: EdgeInsets.all(pad),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, size: 20, color: foregroundColor),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: foregroundColor,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: foregroundColor,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            for (var i = 0; i < entries.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              _buildEntryRow(
                theme: theme,
                foregroundColor: foregroundColor,
                match: entries[i],
                showRemoveAction: showRemoveAction,
                fallbackDetail: fallbackDetail,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildEntryRow({
    required ThemeData theme,
    required Color foregroundColor,
    required AvoidPostingMatch match,
    required bool showRemoveAction,
    required String? fallbackDetail,
  }) {
    final label = match.wasAliased
        ? '${match.typedTag} → ${match.canonicalTag}'
        : match.canonicalTag;
    final detail =
        match.details ?? detailsByTag[match.canonicalTag] ?? fallbackDetail;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '• $label',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: foregroundColor,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (detail != null && detail.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(left: 12, top: 4),
                  child: Text(
                    detail,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: foregroundColor.withValues(alpha: 0.92),
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (showRemoveAction && onRemoveTag != null) ...[
          const SizedBox(width: 8),
          TextButton.icon(
            key: ValueKey('${keyPrefix}_remove_${match.canonicalTag}'),
            style: TextButton.styleFrom(
              foregroundColor: foregroundColor,
              minimumSize: const Size(44, 44),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            ),
            onPressed: () => onRemoveTag!(match),
            icon: const Icon(Icons.close_rounded, size: 16),
            label: const Text('Remove'),
          ),
        ],
      ],
    );
  }
}
