import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/posts/post_detail.dart';
import '../post_viewer/tag_category_colors.dart';
import 'expressive_ui.dart';

/// Native Flutter renderer for e621/e926 DText markup.
///
/// Supports headers (`h1.`–`h6.`), `[code]` blocks, `[quote]` / `[quote=color]`
/// boxes, interactive `[section]` collapsibles, `*`/`**` nested bullet lists,
/// `[ltable]` compact tables, inline `[b]`, `[i]`, `[u]`, `[s]`, `[sup]`,
/// `[sub]`, `[color=...]`, interactive tap-to-reveal `[spoiler]` pills, inline
/// `` `code` ``, `"label":url` / `"label":[url]` / `<url>` / bare URLs,
/// `[[wiki|label]]`, `{{tag search}}`, and shortlinks (`post #123`, `pool #123`,
/// `topic #123`, `forum #123`, `thumb #123`, `set #123`, `comment #123`).
class DTextView extends StatefulWidget {
  const DTextView({
    super.key,
    required this.text,
    this.baseHost = 'https://e926.net',
    this.textStyle,
    this.onOpenUrl,
    this.onOpenTagSearch,
    this.onOpenWiki,
    this.onOpenPostId,
    this.onOpenPoolId,
    this.onOpenTopicId,
  });

  final String text;
  final String baseHost;
  final TextStyle? textStyle;
  final Future<bool> Function(Uri uri)? onOpenUrl;
  final void Function(String query)? onOpenTagSearch;
  final void Function(String title)? onOpenWiki;
  final void Function(int postId)? onOpenPostId;
  final void Function(int poolId)? onOpenPoolId;
  final void Function(int topicId)? onOpenTopicId;

  @override
  State<DTextView> createState() => _DTextViewState();
}

class _DTextViewState extends State<DTextView> {
  List<_DTextBlock> _blocks = const [];
  late final _DTextCallbacks _callbacks;

  @override
  void initState() {
    super.initState();
    _callbacks = _DTextCallbacks(widgetProvider: () => widget);
    _reparseBlocks();
  }

  @override
  void didUpdateWidget(covariant DTextView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) {
      _reparseBlocks();
    }
  }

  void _reparseBlocks() {
    final normalized = widget.text.replaceAll('\r\n', '\n').trim();
    if (normalized.isEmpty) {
      _blocks = const [];
      return;
    }
    _blocks = _parseDTextBlocks(normalized);
  }

  @override
  Widget build(BuildContext context) {
    if (_blocks.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < _blocks.length; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          _buildBlock(context, _blocks[i]),
        ],
      ],
    );
  }

  Widget _buildBlock(BuildContext context, _DTextBlock block) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final baseStyle = widget.textStyle ?? theme.textTheme.bodyMedium!;

    switch (block) {
      case _CodeBlock(:final content):
        final isAmoled = isAmoledDarkTheme(context);
        final codeBaseStyle = widget.textStyle != null
            ? baseStyle
            : (theme.textTheme.bodySmall ?? baseStyle);
        return Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: colors.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
            border: isAmoled
                ? Border.fromBorderSide(amoledHairlineBorderSide(context))
                : null,
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SelectableText(
              content,
              style: codeBaseStyle.copyWith(
                fontFamily: 'monospace',
                color: baseStyle.color,
              ),
            ),
          ),
        );

      case _QuoteBlock(:final body, :final colorName):
        final isAmoled = isAmoledDarkTheme(context);
        final quoteSurface = isAmoled
            ? colors.surfaceContainer
            : colors.surfaceContainerLow;
        final borderColor =
            resolveDTextColor(
              colorName,
              theme.brightness,
              surfaceColor: quoteSurface,
            ) ??
            colors.primary;
        return ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: quoteSurface,
              borderRadius: BorderRadius.circular(12),
              border: isAmoled
                  ? Border.fromBorderSide(amoledHairlineBorderSide(context))
                  : null,
            ),
            child: Stack(
              children: [
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: 4,
                  child: ColoredBox(color: borderColor),
                ),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: DTextView(
                    text: body,
                    baseHost: widget.baseHost,
                    textStyle: baseStyle,
                    onOpenUrl: widget.onOpenUrl,
                    onOpenTagSearch: widget.onOpenTagSearch,
                    onOpenWiki: widget.onOpenWiki,
                    onOpenPostId: widget.onOpenPostId,
                    onOpenPoolId: widget.onOpenPoolId,
                    onOpenTopicId: widget.onOpenTopicId,
                  ),
                ),
              ],
            ),
          ),
        );

      case _SectionBlock(:final title, :final body, :final initiallyExpanded):
        return Card(
          elevation: 0,
          margin: EdgeInsets.zero,
          color: colors.surfaceContainerLow,
          child: ExpansionTile(
            initiallyExpanded: initiallyExpanded,
            tilePadding: const EdgeInsets.symmetric(horizontal: 12),
            childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            title: Text(
              title.isEmpty ? 'Expandable section' : title,
              style: theme.textTheme.titleSmall,
            ),
            children: [
              DTextView(
                text: body,
                baseHost: widget.baseHost,
                textStyle: baseStyle,
                onOpenUrl: widget.onOpenUrl,
                onOpenTagSearch: widget.onOpenTagSearch,
                onOpenWiki: widget.onOpenWiki,
                onOpenPostId: widget.onOpenPostId,
                onOpenPoolId: widget.onOpenPoolId,
                onOpenTopicId: widget.onOpenTopicId,
              ),
            ],
          ),
        );

      case _HeadingBlock(:final level, :final content):
        final headingStyle = switch (level) {
          1 => theme.textTheme.headlineSmall,
          2 => theme.textTheme.titleLarge,
          3 => theme.textTheme.titleMedium,
          4 => theme.textTheme.titleSmall,
          _ => theme.textTheme.labelLarge,
        }?.copyWith(fontWeight: FontWeight.w700);
        return _DTextInlineText(
          raw: content,
          style: headingStyle ?? baseStyle,
          callbacks: _callbacks,
        );

      case _ListBlock(:final items):
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) const SizedBox(height: 4),
              Padding(
                padding: EdgeInsets.only(left: (items[i].depth - 1) * 16.0),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 1, right: 8),
                      child: Text(
                        items[i].depth == 1 ? '•' : '◦',
                        style: baseStyle.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                    Expanded(
                      child: _DTextInlineText(
                        raw: items[i].content,
                        style: baseStyle,
                        callbacks: _callbacks,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        );

      case _TableBlock(:final rows):
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Table(
            defaultColumnWidth: const IntrinsicColumnWidth(),
            border: TableBorder.all(
              color: colors.outlineVariant.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(8),
            ),
            children: [
              for (var r = 0; r < rows.length; r++)
                TableRow(
                  decoration: r == 0
                      ? BoxDecoration(color: colors.surfaceContainerHigh)
                      : null,
                  children: [
                    for (final cell in rows[r])
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        child: _DTextInlineText(
                          raw: cell,
                          style: r == 0
                              ? baseStyle.copyWith(fontWeight: FontWeight.w700)
                              : baseStyle,
                          callbacks: _callbacks,
                        ),
                      ),
                  ],
                ),
            ],
          ),
        );

      case _ParagraphBlock(:final content):
        return _DTextInlineText(
          raw: content,
          style: baseStyle,
          callbacks: _callbacks,
        );
    }
  }
}

class _DTextCallbacks {
  const _DTextCallbacks({required this.widgetProvider});

  final DTextView Function() widgetProvider;

  static final RegExp _poolLinkRe = RegExp(r'^/pools/(\d+)');
  static final RegExp _postLinkRe = RegExp(r'^/posts/(\d+)');
  static final RegExp _topicLinkRe = RegExp(r'^/forum_topics/(\d+)');

  DTextView get _w => widgetProvider();

  Future<void> _openUrl(Uri uri) async {
    final handler = _w.onOpenUrl;
    if (handler != null) {
      await handler(uri);
      return;
    }
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Uri _siteUri(String path) {
    final baseHost = _w.baseHost;
    final cleanHost = baseHost.endsWith('/')
        ? baseHost.substring(0, baseHost.length - 1)
        : baseHost;
    final cleanPath = path.startsWith('/') ? path : '/$path';
    return Uri.parse('$cleanHost$cleanPath');
  }

  void openRawLink(String target) {
    final trimmed = target.trim();
    if (trimmed.isEmpty) return;

    // Intercept relative site links when native callbacks are available.
    final poolMatch = _poolLinkRe.firstMatch(trimmed);
    if (poolMatch != null && _w.onOpenPoolId != null) {
      _w.onOpenPoolId!(int.parse(poolMatch.group(1)!));
      return;
    }
    final postMatch = _postLinkRe.firstMatch(trimmed);
    if (postMatch != null && _w.onOpenPostId != null) {
      _w.onOpenPostId!(int.parse(postMatch.group(1)!));
      return;
    }
    final topicMatch = _topicLinkRe.firstMatch(trimmed);
    if (topicMatch != null && _w.onOpenTopicId != null) {
      _w.onOpenTopicId!(int.parse(topicMatch.group(1)!));
      return;
    }

    if (trimmed.startsWith('/')) {
      _openUrl(_siteUri(trimmed));
      return;
    }
    final uri = Uri.tryParse(trimmed);
    if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
      _openUrl(uri);
    }
  }

  void openWiki(String title) {
    final clean = title.split('#').first.trim();
    if (clean.isEmpty) return;
    if (_w.onOpenWiki != null) {
      _w.onOpenWiki!(clean);
      return;
    }
    final encoded = Uri.encodeQueryComponent(clean.replaceAll(' ', '_'));
    _openUrl(_siteUri('/wiki_pages/show_or_new?title=$encoded'));
  }

  void openTagSearch(String query) {
    final clean = query.trim();
    if (clean.isEmpty) return;
    if (_w.onOpenTagSearch != null) {
      _w.onOpenTagSearch!(clean);
      return;
    }
    final encoded = Uri.encodeQueryComponent(clean);
    _openUrl(_siteUri('/posts?tags=$encoded'));
  }

  void openShortlink(String kind, int id) {
    switch (kind) {
      case 'post':
      case 'thumb':
        if (_w.onOpenPostId != null) {
          _w.onOpenPostId!(id);
          return;
        }
        _openUrl(_siteUri('/posts/$id'));
      case 'pool':
        if (_w.onOpenPoolId != null) {
          _w.onOpenPoolId!(id);
          return;
        }
        _openUrl(_siteUri('/pools/$id'));
      case 'topic':
        if (_w.onOpenTopicId != null) {
          _w.onOpenTopicId!(id);
          return;
        }
        _openUrl(_siteUri('/forum_topics/$id'));
      case 'forum':
        _openUrl(_siteUri('/forum_posts/$id'));
      case 'comment':
        _openUrl(_siteUri('/comments/$id'));
      case 'blip':
        _openUrl(_siteUri('/blips/$id'));
      case 'set':
        _openUrl(_siteUri('/post_sets/$id'));
      case 'takedown':
        _openUrl(_siteUri('/takedowns/$id'));
      case 'record':
        _openUrl(_siteUri('/user_feedbacks/$id'));
      case 'ticket':
        _openUrl(_siteUri('/tickets/$id'));
    }
  }
}

sealed class _DTextBlock {
  const _DTextBlock();
}

class _CodeBlock extends _DTextBlock {
  const _CodeBlock(this.content);
  final String content;
}

class _QuoteBlock extends _DTextBlock {
  const _QuoteBlock(this.body, {this.colorName});
  final String body;
  final String? colorName;
}

class _SectionBlock extends _DTextBlock {
  const _SectionBlock({
    required this.title,
    required this.body,
    required this.initiallyExpanded,
  });
  final String title;
  final String body;
  final bool initiallyExpanded;
}

class _HeadingBlock extends _DTextBlock {
  const _HeadingBlock(this.level, this.content);
  final int level;
  final String content;
}

class _ListItem {
  const _ListItem(this.depth, this.content);
  final int depth;
  final String content;
}

class _ListBlock extends _DTextBlock {
  const _ListBlock(this.items);
  final List<_ListItem> items;
}

class _TableBlock extends _DTextBlock {
  const _TableBlock(this.rows);
  final List<List<String>> rows;
}

class _ParagraphBlock extends _DTextBlock {
  const _ParagraphBlock(this.content);
  final String content;
}

class _DTextPatterns {
  static final RegExp anchorMarker = RegExp(r'\[#[A-Za-z0-9_]+\]');
  static final RegExp blockTag = RegExp(
    r'\[(code|quote|section|ltable)(?:,expanded)?(?:=([^\]]*))?\]',
    caseSensitive: false,
  );
  static final Map<String, RegExp> openTagByName = {
    for (final tag in const ['code', 'quote', 'section', 'ltable'])
      tag: RegExp(
        '\\[$tag(?:,expanded)?(?:=[^\\]]*)?\\]',
        caseSensitive: false,
      ),
  };
  static final Map<String, RegExp> closeTagByName = {
    for (final tag in const ['code', 'quote', 'section', 'ltable'])
      tag: RegExp('\\[/$tag\\]', caseSensitive: false),
  };
  static final RegExp heading = RegExp(
    r'^h([1-6])\.\s*(.+)$',
    caseSensitive: false,
  );
  static final RegExp list = RegExp(r'^(\*{1,4})\s+(.+)$');
  static final RegExp inlineToken = RegExp(
    r'\[b\](.*?)\[/b\]'
    r'|\[i\](.*?)\[/i\]'
    r'|\[u\](.*?)\[/u\]'
    r'|\[s\](.*?)\[/s\]'
    r'|\[sup\](.*?)\[/sup\]'
    r'|\[sub\](.*?)\[/sub\]'
    r'|\[spoiler\](.*?)\[/spoiler\]'
    r'|\[color=([#A-Za-z0-9_-]+)\](.*?)\[/color\]'
    r'|`([^`]+)`'
    r'|"([^"]+)":\[([^\]]+)\]'
    r'|"([^"]+)":((?:https?://|/)[^\s<>,;\)\]]+)'
    r'|\[\[([^\]]+)\]\]'
    r'|\{\{([^\}]+)\}\}'
    r'|\b(post|thumb|pool|topic|forum|comment|blip|set|takedown|record|ticket)\s+#(\d+)\b'
    r'|<(https?://[^>]+)>'
    r'|(https?://[^\s<>\)\]]+)',
    caseSensitive: false,
    dotAll: true,
  );
}

RegExpMatch? _firstMatchFrom(RegExp pattern, String input, int startIndex) {
  final iterator = pattern.allMatches(input, startIndex).iterator;
  return iterator.moveNext() ? iterator.current : null;
}

List<_DTextBlock> _parseDTextBlocks(String input) {
  // Strip hidden anchor markers like `[#anchor_name]`.
  final cleaned = input.replaceAll(_DTextPatterns.anchorMarker, '');
  final blocks = <_DTextBlock>[];

  var cursor = 0;
  while (cursor < cleaned.length) {
    final match = _firstMatchFrom(_DTextPatterns.blockTag, cleaned, cursor);
    if (match == null) {
      blocks.addAll(_parsePlainLines(cleaned.substring(cursor)));
      break;
    }
    final matchStart = match.start;
    if (matchStart > cursor) {
      blocks.addAll(_parsePlainLines(cleaned.substring(cursor, matchStart)));
    }

    final tagName = match.group(1)!.toLowerCase();
    final fullOpen = match.group(0)!;
    final arg = (match.group(2) ?? '').trim();
    final contentStart = match.end;
    final closeIndex = _findMatchingCloseTag(cleaned, tagName, contentStart);
    if (closeIndex < 0) {
      blocks.addAll(_parsePlainLines(cleaned.substring(matchStart)));
      break;
    }

    final inner = cleaned.substring(contentStart, closeIndex).trim();
    final closeTagLength = '[/$tagName]'.length;
    cursor = closeIndex + closeTagLength;

    switch (tagName) {
      case 'code':
        blocks.add(_CodeBlock(inner));
      case 'quote':
        blocks.add(_QuoteBlock(inner, colorName: arg.isEmpty ? null : arg));
      case 'section':
        final expanded = fullOpen.toLowerCase().contains(',expanded');
        blocks.add(
          _SectionBlock(
            title: arg,
            body: inner,
            initiallyExpanded: expanded,
          ),
        );
      case 'ltable':
        final rows = <List<String>>[];
        for (final line in inner.split('\n')) {
          final trimmed = line.trim();
          if (trimmed.isEmpty) continue;
          rows.add(trimmed.split('|').map((c) => c.trim()).toList());
        }
        if (rows.isNotEmpty) {
          // Normalize column counts for Flutter's Table widget.
          final maxCols = rows.fold<int>(
            0,
            (prev, r) => r.length > prev ? r.length : prev,
          );
          final normalizedRows = [
            for (final r in rows)
              [...r, for (var k = r.length; k < maxCols; k++) ''],
          ];
          blocks.add(_TableBlock(normalizedRows));
        }
    }
  }

  return blocks;
}

int _findMatchingCloseTag(String text, String tagName, int startIndex) {
  final openRe = _DTextPatterns.openTagByName[tagName];
  final closeRe = _DTextPatterns.closeTagByName[tagName];
  if (openRe == null || closeRe == null) return -1;

  var depth = 1;
  var index = startIndex;

  while (index < text.length) {
    final nextClose = _firstMatchFrom(closeRe, text, index);
    if (nextClose == null) return -1;
    final closePos = nextClose.start;

    if (tagName == 'code') {
      return closePos;
    }

    final nextOpen = _firstMatchFrom(openRe, text, index);
    if (nextOpen != null && nextOpen.start < closePos) {
      depth++;
      index = nextOpen.end;
    } else {
      depth--;
      if (depth == 0) return closePos;
      index = nextClose.end;
    }
  }
  return -1;
}

List<_DTextBlock> _parsePlainLines(String raw) {
  final blocks = <_DTextBlock>[];
  final lines = raw.split('\n');
  final paragraphBuffer = <String>[];
  final listBuffer = <_ListItem>[];

  void flushParagraph() {
    if (paragraphBuffer.isEmpty) return;
    final joined = paragraphBuffer.join('\n').trim();
    paragraphBuffer.clear();
    if (joined.isNotEmpty) {
      blocks.add(_ParagraphBlock(joined));
    }
  }

  void flushList() {
    if (listBuffer.isEmpty) return;
    blocks.add(_ListBlock(List.unmodifiable(listBuffer)));
    listBuffer.clear();
  }

  for (final line in lines) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) {
      flushParagraph();
      flushList();
      continue;
    }
    final hMatch = _DTextPatterns.heading.firstMatch(trimmed);
    if (hMatch != null) {
      flushParagraph();
      flushList();
      blocks.add(
        _HeadingBlock(int.parse(hMatch.group(1)!), hMatch.group(2)!.trim()),
      );
      continue;
    }
    final lMatch = _DTextPatterns.list.firstMatch(trimmed);
    if (lMatch != null) {
      flushParagraph();
      listBuffer.add(_ListItem(lMatch.group(1)!.length, lMatch.group(2)!.trim()));
      continue;
    }
    flushList();
    paragraphBuffer.add(line);
  }

  flushParagraph();
  flushList();
  return blocks;
}

class _DTextInlineText extends StatefulWidget {
  const _DTextInlineText({
    required this.raw,
    required this.style,
    required this.callbacks,
  });

  final String raw;
  final TextStyle style;
  final _DTextCallbacks callbacks;

  @override
  State<_DTextInlineText> createState() => _DTextInlineTextState();
}

class _DTextInlineTextState extends State<_DTextInlineText> {
  final List<TapGestureRecognizer> _recognizers = <TapGestureRecognizer>[];
  List<InlineSpan> _spans = const [];

  String? _cachedRaw;
  TextStyle? _cachedStyle;
  TextStyle? _cachedLabelSmallStyle;
  Brightness? _cachedBrightness;
  Color? _cachedPrimary;
  Color? _cachedCodeBg;
  Color? _cachedSurface;

  void _disposeRecognizers() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
  }

  void _ensureSpans(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final brightness = theme.brightness;
    final labelSmallStyle = theme.textTheme.labelSmall ?? widget.style;

    if (_cachedRaw == widget.raw &&
        _cachedStyle == widget.style &&
        _cachedLabelSmallStyle == labelSmallStyle &&
        _cachedBrightness == brightness &&
        _cachedPrimary == colors.primary &&
        _cachedCodeBg == colors.surfaceContainerHighest &&
        _cachedSurface == colors.surface) {
      return;
    }

    _disposeRecognizers();
    _cachedRaw = widget.raw;
    _cachedStyle = widget.style;
    _cachedLabelSmallStyle = labelSmallStyle;
    _cachedBrightness = brightness;
    _cachedPrimary = colors.primary;
    _cachedCodeBg = colors.surfaceContainerHighest;
    _cachedSurface = colors.surface;

    _spans = _buildInlineSpans(
      widget.raw,
      style: widget.style,
      labelSmallStyle: labelSmallStyle,
      colors: colors,
      brightness: brightness,
      surfaceColor: colors.surface,
      callbacksProvider: () => widget.callbacks,
      recognizers: _recognizers,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ensureSpans(context);
  }

  @override
  void didUpdateWidget(covariant _DTextInlineText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.raw != widget.raw || oldWidget.style != widget.style) {
      _ensureSpans(context);
    }
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _ensureSpans(context);
    return Text.rich(TextSpan(style: widget.style, children: _spans));
  }
}

List<InlineSpan> _buildInlineSpans(
  String text, {
  required TextStyle style,
  required TextStyle labelSmallStyle,
  required ColorScheme colors,
  required Brightness brightness,
  Color? surfaceColor,
  required _DTextCallbacks Function() callbacksProvider,
  required List<TapGestureRecognizer> recognizers,
}) {
  final spans = <InlineSpan>[];

  TapGestureRecognizer createTap(VoidCallback onTap) {
    final recognizer = TapGestureRecognizer()..onTap = onTap;
    recognizers.add(recognizer);
    return recognizer;
  }

  var cursor = 0;
  for (final match in _DTextPatterns.inlineToken.allMatches(text)) {
    if (match.start > cursor) {
      spans.add(TextSpan(text: text.substring(cursor, match.start)));
    }
    cursor = match.end;

    final linkStyle = style.copyWith(
      color: colors.primary,
      decoration: TextDecoration.underline,
      decorationColor: colors.primary,
    );

    if (match.group(1) != null) {
      final boldStyle = style.copyWith(fontWeight: FontWeight.w700);
      spans.add(
        TextSpan(
          style: boldStyle,
          children: _buildInlineSpans(
            match.group(1)!,
            style: boldStyle,
            labelSmallStyle: labelSmallStyle,
            colors: colors,
            brightness: brightness,
            surfaceColor: surfaceColor,
            callbacksProvider: callbacksProvider,
            recognizers: recognizers,
          ),
        ),
      );
    } else if (match.group(2) != null) {
      final italicStyle = style.copyWith(fontStyle: FontStyle.italic);
      spans.add(
        TextSpan(
          style: italicStyle,
          children: _buildInlineSpans(
            match.group(2)!,
            style: italicStyle,
            labelSmallStyle: labelSmallStyle,
            colors: colors,
            brightness: brightness,
            surfaceColor: surfaceColor,
            callbacksProvider: callbacksProvider,
            recognizers: recognizers,
          ),
        ),
      );
    } else if (match.group(3) != null) {
      final underlineStyle = style.copyWith(
        decoration: TextDecoration.underline,
      );
      spans.add(
        TextSpan(
          style: underlineStyle,
          children: _buildInlineSpans(
            match.group(3)!,
            style: underlineStyle,
            labelSmallStyle: labelSmallStyle,
            colors: colors,
            brightness: brightness,
            surfaceColor: surfaceColor,
            callbacksProvider: callbacksProvider,
            recognizers: recognizers,
          ),
        ),
      );
    } else if (match.group(4) != null) {
      final strikeStyle = style.copyWith(
        decoration: TextDecoration.lineThrough,
      );
      spans.add(
        TextSpan(
          style: strikeStyle,
          children: _buildInlineSpans(
            match.group(4)!,
            style: strikeStyle,
            labelSmallStyle: labelSmallStyle,
            colors: colors,
            brightness: brightness,
            surfaceColor: surfaceColor,
            callbacksProvider: callbacksProvider,
            recognizers: recognizers,
          ),
        ),
      );
    } else if (match.group(5) != null || match.group(6) != null) {
      final inner = match.group(5) ?? match.group(6)!;
      spans.add(
        TextSpan(
          text: inner,
          style: labelSmallStyle.copyWith(
            color: style.color,
            fontWeight: style.fontWeight,
            fontStyle: style.fontStyle,
            decoration: style.decoration,
            decorationColor: style.decorationColor,
          ),
        ),
      );
    } else if (match.group(7) != null) {
      spans.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: _InlineSpoilerPill(
            text: match.group(7)!,
            style: style,
          ),
        ),
      );
    } else if (match.group(8) != null && match.group(9) != null) {
      final resolvedColor = resolveDTextColor(
        match.group(8),
        brightness,
        surfaceColor: surfaceColor,
      );
      final coloredStyle = resolvedColor != null
          ? style.copyWith(color: resolvedColor)
          : style;
      spans.add(
        TextSpan(
          style: coloredStyle,
          children: _buildInlineSpans(
            match.group(9)!,
            style: coloredStyle,
            labelSmallStyle: labelSmallStyle,
            colors: colors,
            brightness: brightness,
            surfaceColor: surfaceColor,
            callbacksProvider: callbacksProvider,
            recognizers: recognizers,
          ),
        ),
      );
    } else if (match.group(10) != null) {
      spans.add(
        TextSpan(
          text: match.group(10),
          style: style.copyWith(
            fontFamily: 'monospace',
            backgroundColor: colors.surfaceContainerHighest,
          ),
        ),
      );
    } else if (match.group(11) != null && match.group(12) != null) {
      final label = match.group(11)!;
      final url = match.group(12)!;
      spans.add(
        TextSpan(
          text: label,
          style: linkStyle,
          recognizer: createTap(() => callbacksProvider().openRawLink(url)),
        ),
      );
    } else if (match.group(13) != null && match.group(14) != null) {
      final label = match.group(13)!;
      final url = match.group(14)!;
      spans.add(
        TextSpan(
          text: label,
          style: linkStyle,
          recognizer: createTap(() => callbacksProvider().openRawLink(url)),
        ),
      );
    } else if (match.group(15) != null) {
      final rawWiki = match.group(15)!;
      final parts = rawWiki.split('|');
      final target = parts.first.trim();
      final label = parts.length > 1 && parts[1].trim().isNotEmpty
          ? parts[1].trim()
          : target.replaceAll('_', ' ');
      spans.add(
        TextSpan(
          text: label,
          style: linkStyle,
          recognizer: createTap(() => callbacksProvider().openWiki(target)),
        ),
      );
    } else if (match.group(16) != null) {
      final tagQuery = match.group(16)!.trim();
      spans.add(
        TextSpan(
          text: tagQuery,
          style: linkStyle,
          recognizer: createTap(
            () => callbacksProvider().openTagSearch(tagQuery),
          ),
        ),
      );
    } else if (match.group(17) != null && match.group(18) != null) {
      final kind = match.group(17)!.toLowerCase();
      final id = int.tryParse(match.group(18)!) ?? 0;
      spans.add(
        TextSpan(
          text: '${match.group(17)} #$id',
          style: linkStyle,
          recognizer: createTap(
            () => callbacksProvider().openShortlink(kind, id),
          ),
        ),
      );
    } else if (match.group(19) != null || match.group(20) != null) {
      final url = match.group(19) ?? match.group(20)!;
      spans.add(
        TextSpan(
          text: url,
          style: linkStyle,
          recognizer: createTap(() => callbacksProvider().openRawLink(url)),
        ),
      );
    }
  }

  if (cursor < text.length) {
    spans.add(TextSpan(text: text.substring(cursor)));
  }
  return spans;
}

class _InlineSpoilerPill extends StatefulWidget {
  const _InlineSpoilerPill({
    required this.text,
    required this.style,
  });

  final String text;
  final TextStyle style;

  @override
  State<_InlineSpoilerPill> createState() => _InlineSpoilerPillState();
}

class _InlineSpoilerPillState extends State<_InlineSpoilerPill> {
  bool _revealed = false;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: () => setState(() => _revealed = !_revealed),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: _revealed
              ? colors.surfaceContainerHighest
              : colors.onSurface,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          widget.text,
          style: widget.style.copyWith(
            color: _revealed ? colors.onSurface : Colors.transparent,
          ),
        ),
      ),
    );
  }
}

double _wcagContrastRatio(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final lighter = la > lb ? la : lb;
  final darker = la > lb ? lb : la;
  return (lighter + 0.05) / (darker + 0.05);
}

Color _clampHexColorForBrightness(
  Color color,
  Brightness brightness, {
  Color? surfaceColor,
}) {
  final isDark = brightness == Brightness.dark;
  final surface =
      surfaceColor ??
      (isDark ? const Color(0xFF121216) : const Color(0xFFFFFFFF));
  var hsl = HSLColor.fromColor(color);
  if (isDark) {
    if (hsl.lightness < 0.58) {
      hsl = hsl.withLightness(0.58);
    }
  } else {
    if (hsl.lightness > 0.45) {
      hsl = hsl.withLightness(0.45);
    }
  }
  var candidate = hsl.toColor();
  // Ensure WCAG AA (>= 4.5:1) even for bright/dark high-chroma hues (e.g., yellow on light, blue on dark).
  var step = 0;
  while (_wcagContrastRatio(candidate, surface) < 4.5 && step < 16) {
    final nextL = isDark
        ? (hsl.lightness + 0.04).clamp(0.0, 0.96)
        : (hsl.lightness - 0.04).clamp(0.06, 1.0);
    if (nextL == hsl.lightness) break;
    hsl = hsl.withLightness(nextL);
    candidate = hsl.toColor();
    step++;
  }
  return candidate;
}

/// Resolves a DText `[color=...]` or `[quote=...]` value into a WCAG-readable
/// [Color] for [brightness].
Color? resolveDTextColor(
  String? raw,
  Brightness brightness, {
  Color? surfaceColor,
}) {
  if (raw == null || raw.trim().isEmpty) return null;
  final key = raw.trim().toLowerCase();
  // e621 tag category color aliases.
  switch (key) {
    case 'artist':
      return tagCategoryColor(PostTagCategory.artist, brightness);
    case 'contributor':
      return tagCategoryColor(PostTagCategory.contributor, brightness);
    case 'copyright':
      return tagCategoryColor(PostTagCategory.copyright, brightness);
    case 'character':
      return tagCategoryColor(PostTagCategory.character, brightness);
    case 'species':
      return tagCategoryColor(PostTagCategory.species, brightness);
    case 'general':
      return tagCategoryColor(PostTagCategory.general, brightness);
    case 'meta':
      return tagCategoryColor(PostTagCategory.meta, brightness);
    case 'lore':
      return tagCategoryColor(PostTagCategory.lore, brightness);
    case 'invalid':
      return tagCategoryColor(PostTagCategory.invalid, brightness);
  }

  // Hex `#rgb` or `#rrggbb` with brightness-aware lightness clamping.
  if (key.startsWith('#')) {
    var hex = key.substring(1);
    if (hex.length == 3) {
      hex = '${hex[0]}${hex[0]}${hex[1]}${hex[1]}${hex[2]}${hex[2]}';
    }
    if (hex.length == 6) {
      final parsed = int.tryParse('FF$hex', radix: 16);
      if (parsed != null) {
        return _clampHexColorForBrightness(
          Color(parsed),
          brightness,
          surfaceColor: surfaceColor,
        );
      }
    }
  }

  // Brightness-aware WCAG AA HTML named colors.
  final isDark = brightness == Brightness.dark;
  return switch (key) {
    'red' => isDark ? const Color(0xFFFF6B6B) : const Color(0xFFC62828),
    'orange' => isDark ? const Color(0xFFFFA94D) : const Color(0xFFA84300),
    'yellow' => isDark ? const Color(0xFFFFD43B) : const Color(0xFF7D5A00),
    'green' => isDark ? const Color(0xFF69DB7C) : const Color(0xFF1B7A2B),
    'blue' => isDark ? const Color(0xFF74C0FC) : const Color(0xFF1565C0),
    'cyan' || 'aqua' =>
      isDark ? const Color(0xFF66D9E8) : const Color(0xFF006978),
    'teal' => isDark ? const Color(0xFF63E6BE) : const Color(0xFF00695C),
    'purple' || 'violet' =>
      isDark ? const Color(0xFFD0BFFF) : const Color(0xFF6A1B9A),
    'pink' || 'magenta' =>
      isDark ? const Color(0xFFF783AC) : const Color(0xFFAD1457),
    'brown' => isDark ? const Color(0xFFD4A373) : const Color(0xFF5D4037),
    'grey' || 'gray' =>
      isDark ? const Color(0xFFB0B7C3) : const Color(0xFF5F6368),
    'gold' => isDark ? const Color(0xFFFFD166) : const Color(0xFF8A6200),
    'white' => isDark ? const Color(0xFFF1F3F5) : const Color(0xFF5F6368),
    'black' => isDark ? const Color(0xFFB0B7C3) : const Color(0xFF1A1A1A),
    _ => null,
  };
}
