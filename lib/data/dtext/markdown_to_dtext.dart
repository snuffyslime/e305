/// Markdown → e621 DText converter with live compatibility tracking.
///
/// Converts standard Markdown (CommonMark / GFM + Discord/Reddit spoiler
/// conventions) into valid e621 DText markup while tracking every feature that
/// DText does not support (or only partially supports), along with exact
/// 1-based line numbers so composers can warn the user live while typing.
library;

import 'package:flutter/foundation.dart';

/// App-wide preference for whether text composers use Markdown input mode
/// (`true`) or native e621 DText mode (`false`, default).
///
/// Kept in sync by `SettingsRepository` (`AppSettings.preferMarkdownInput`) so
/// every composer sheet and dialog reacts immediately when toggled in Settings.
class DTextInputPreferences {
  DTextInputPreferences._();

  /// Reactive notifier for whether text composers use Markdown input mode
  /// (`true`) or native e621 DText mode (`false`, default).
  static final ValueNotifier<bool> preferMarkdownNotifier = ValueNotifier<bool>(
    false,
  );

  /// Whether text composers currently use Markdown input mode (`true`) or
  /// native e621 DText mode (`false`, default).
  static bool get preferMarkdown => preferMarkdownNotifier.value;

  static set preferMarkdown(bool value) {
    preferMarkdownNotifier.value = value;
  }

  /// Optional persistence hook registered by `SettingsRepository` so updates
  /// persist across app restarts.
  static void Function(bool preferMarkdown)? onPreferenceChanged;

  /// Updates [preferMarkdown] and notifies [onPreferenceChanged] so the user's
  /// latest choice persists automatically.
  static void setPreferMarkdown(bool value) {
    if (preferMarkdownNotifier.value == value) return;
    preferMarkdownNotifier.value = value;
    onPreferenceChanged?.call(value);
  }
}

/// Severity of a Markdown → DText compatibility warning.
enum MarkdownCompatibilitySeverity {
  /// The Markdown construct has no equivalent in e621 DText.
  unsupported,

  /// The Markdown construct converts to DText, but a detail (such as code
  /// block syntax highlighting language or table column alignment) is lost.
  partial,
}

/// A single compatibility warning emitted while converting Markdown to DText.
class MarkdownCompatibilityWarning {
  const MarkdownCompatibilityWarning({
    required this.lineNumber,
    required this.feature,
    required this.snippet,
    required this.message,
    required this.severity,
  });

  /// 1-based line number in the original Markdown input where the feature
  /// appears.
  final int lineNumber;

  /// Short human-readable feature name (e.g. `'Images'`, `'Ordered lists'`).
  final String feature;

  /// Concise trimmed excerpt of the offending Markdown syntax (at most 48
  /// characters).
  final String snippet;

  /// Plain-English explanation of why DText can't fully represent this syntax,
  /// including a DText alternative whenever one exists.
  final String message;

  /// Whether the construct is unsupported or only partially converted.
  final MarkdownCompatibilitySeverity severity;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is MarkdownCompatibilityWarning &&
        other.lineNumber == lineNumber &&
        other.feature == feature &&
        other.snippet == snippet &&
        other.message == message &&
        other.severity == severity;
  }

  @override
  int get hashCode =>
      Object.hash(lineNumber, feature, snippet, message, severity);

  @override
  String toString() =>
      'MarkdownCompatibilityWarning(line $lineNumber, $severity, '
      '$feature: $snippet — $message)';
}

/// Output of [convertMarkdownToDText], containing the converted DText string
/// and any compatibility warnings discovered during conversion.
class MarkdownToDTextResult {
  const MarkdownToDTextResult({
    required this.dtext,
    required this.warnings,
  });

  /// Converted e621 DText markup ready to preview or submit.
  final String dtext;

  /// Compatibility warnings detected in the Markdown input, in source order.
  final List<MarkdownCompatibilityWarning> warnings;

  /// Whether any warnings (unsupported or partial) were emitted.
  bool get hasWarnings => warnings.isNotEmpty;

  /// Whether at least one strictly unsupported Markdown feature was detected.
  bool get hasUnsupported =>
      warnings.any((w) => w.severity == MarkdownCompatibilitySeverity.unsupported);

  /// Count of strictly unsupported warnings.
  int get unsupportedCount => warnings
      .where((w) => w.severity == MarkdownCompatibilitySeverity.unsupported)
      .length;

  /// Count of partially supported warnings.
  int get partialCount => warnings
      .where((w) => w.severity == MarkdownCompatibilitySeverity.partial)
      .length;
}

class _NumberedLine {
  const _NumberedLine(this.lineNumber, this.text);

  final int lineNumber;
  final String text;
}

/// Converts [markdown] into e621 DText markup and returns both the converted
/// DText and a list of live compatibility warnings with exact 1-based line
/// numbers.
MarkdownToDTextResult convertMarkdownToDText(String markdown) {
  if (markdown.isEmpty) {
    return const MarkdownToDTextResult(dtext: '', warnings: []);
  }

  final normalized = markdown.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final rawLines = normalized.split('\n');
  final numberedLines = <_NumberedLine>[
    for (var i = 0; i < rawLines.length; i++) _NumberedLine(i + 1, rawLines[i]),
  ];

  // Pass 1: collect reference link definitions (`[label]: https://...`) outside
  // fenced code blocks and native `[code]...[/code]` blocks.
  final refDefs = <String, String>{};
  final refDefLineNumbers = <int>{};
  _collectReferenceDefinitions(numberedLines, refDefs, refDefLineNumbers);

  // Pass 2: convert blocks and inline formatting while tracking exact lines.
  final warnings = <MarkdownCompatibilityWarning>[];
  final outputLines = _convertBlockLines(
    numberedLines,
    refDefs: refDefs,
    refDefLineNumbers: refDefLineNumbers,
    warnings: warnings,
    initialSectionDepth: 0,
  );

  // If stripping trailing reference link definitions left behind extra trailing
  // blank lines that were not trailing blank lines in the original input, trim
  // only those orphaned trailing blank lines.
  final originalHadTrailingBlank =
      rawLines.isNotEmpty && rawLines.last.trim().isEmpty;
  if (refDefLineNumbers.isNotEmpty && !originalHadTrailingBlank) {
    while (outputLines.isNotEmpty && outputLines.last.trim().isEmpty) {
      outputLines.removeLast();
    }
  }

  return MarkdownToDTextResult(
    dtext: outputLines.join('\n'),
    warnings: List<MarkdownCompatibilityWarning>.unmodifiable(warnings),
  );
}

final RegExp _whitespaceRe = RegExp(r'\s+');
final RegExp _detailsOpenAttrRe = RegExp(r'\bopen\b', caseSensitive: false);
final RegExp _detailsCloseInlineRe = RegExp(
  r'</details>',
  caseSensitive: false,
);
final RegExp _tableSepCellRe = RegExp(r'^:?-{1,}:?$');
final RegExp _dtextLinkBracketsRe = RegExp(r'[()\[\]\s,;<>"]|[.,!?:]$');

final RegExp _fenceOpenRe = RegExp(r'^(\s{0,3})(`{3,}|~{3,})(.*)$');
final RegExp _refDefRe = RegExp(
  r'^\s{0,3}\[(?!\^)([^\]]+)\]:\s*<?([^\s>]+)>?(?:\s+(?:"[^"]*"|\x27[^\x27]*\x27|\([^)]*\)))?\s*$',
);
final RegExp _atxHeadingRe = RegExp(r'^\s{0,3}(#{1,6})\s+(.+?)\s*#*\s*$');
final RegExp _setextH1Re = RegExp(r'^\s{0,3}={2,}\s*$');
final RegExp _setextH2Re = RegExp(r'^\s{0,3}-{2,}\s*$');
final RegExp _hrRe = RegExp(
  r'^\s{0,3}(?:(?:\*\s*){3,}|(?:-\s*){3,}|(?:_\s*){3,})$',
);
final RegExp _blockquoteRe = RegExp(r'^\s{0,3}>(?!!)\s?(.*)$');
final RegExp _taskListRe = RegExp(r'^([ \t]*)[-*+]\s+\[([ xX])\]\s+(.*)$');
final RegExp _unorderedListRe = RegExp(r'^([ \t]*)[-*+]\s+(.*)$');
final RegExp _orderedListRe = RegExp(r'^([ \t]*)(\d+)[.)]\s+(.*)$');
final RegExp _footnoteDefRe = RegExp(r'^\s{0,3}\[\^([^\]]+)\]:\s*(.*)$');
final RegExp _blockMathFenceRe = RegExp(r'^\s*\$\$\s*$');
final RegExp _detailsOpenRe = RegExp(
  r'^\s*<details(\b[^>]*)>(.*)$',
  caseSensitive: false,
);
final RegExp _detailsCloseRe = RegExp(
  r'^\s*</details>\s*$',
  caseSensitive: false,
);
final RegExp _summaryTagRe = RegExp(
  r'<summary\b[^>]*>(.*?)</summary>',
  caseSensitive: false,
);
final RegExp _nativeCodeOpenRe = RegExp(r'\[code\]', caseSensitive: false);
final RegExp _nativeCodeCloseRe = RegExp(r'\[/code\]', caseSensitive: false);
final RegExp _nativeSectionOpenRe = RegExp(
  r'\[section(?:,expanded)?(?:=[^\]]*)?\]',
  caseSensitive: false,
);
final RegExp _nativeSectionCloseRe = RegExp(
  r'\[/section\]',
  caseSensitive: false,
);

void _collectReferenceDefinitions(
  List<_NumberedLine> lines,
  Map<String, String> refDefs,
  Set<int> refDefLineNumbers,
) {
  String? activeFenceChar;
  var activeFenceLen = 0;
  var inNativeCode = false;

  for (final entry in lines) {
    final line = entry.text;

    if (activeFenceChar != null) {
      if (_isMatchingFenceClose(line, activeFenceChar, activeFenceLen)) {
        activeFenceChar = null;
        activeFenceLen = 0;
      }
      continue;
    }

    if (inNativeCode) {
      if (_nativeCodeCloseRe.hasMatch(line)) {
        inNativeCode = false;
      }
      continue;
    }

    final fence = _matchFenceOpen(line);
    if (fence != null) {
      activeFenceChar = fence.char;
      activeFenceLen = fence.length;
      continue;
    }

    if (_opensMultilineNativeCode(line)) {
      inNativeCode = true;
      continue;
    }

    final refMatch = _refDefRe.firstMatch(line);
    if (refMatch != null) {
      final label = refMatch.group(1)!.trim().toLowerCase();
      final url = refMatch.group(2)!.trim();
      refDefs[label] = url;
      refDefLineNumbers.add(entry.lineNumber);
    }
  }
}

({String char, int length, String info})? _matchFenceOpen(String line) {
  final match = _fenceOpenRe.firstMatch(line);
  if (match == null) return null;
  final fence = match.group(2)!;
  final char = fence[0];
  final info = match.group(3)!.trim();
  // CommonMark: backtick fence info strings cannot contain backticks (prevents
  // single-line inline code like ```code``` from opening a fenced block).
  if (char == '`' && info.contains('`')) {
    return null;
  }
  return (char: char, length: fence.length, info: info);
}

bool _isMatchingFenceClose(String line, String fenceChar, int minLength) {
  final trimmed = line.trim();
  if (trimmed.length < minLength) return false;
  for (var i = 0; i < trimmed.length; i++) {
    if (trimmed[i] != fenceChar) return false;
  }
  return true;
}

bool _opensMultilineNativeCode(String line) {
  final openMatch = _nativeCodeOpenRe.firstMatch(line);
  if (openMatch == null) return false;
  final afterOpen = line.substring(openMatch.end);
  return !_nativeCodeCloseRe.hasMatch(afterOpen);
}

List<String> _convertBlockLines(
  List<_NumberedLine> lines, {
  required Map<String, String> refDefs,
  required Set<int> refDefLineNumbers,
  required List<MarkdownCompatibilityWarning> warnings,
  required int initialSectionDepth,
}) {
  final out = <String>[];
  var sectionDepth = initialSectionDepth;
  var inNativeCode = false;
  var i = 0;

  while (i < lines.length) {
    final entry = lines[i];
    final line = entry.text;
    final lineNumber = entry.lineNumber;

    // 1. Inside a native DText `[code]` block: pass through completely raw.
    if (inNativeCode) {
      out.add(line);
      if (_nativeCodeCloseRe.hasMatch(line)) {
        inNativeCode = false;
      }
      i++;
      continue;
    }

    // 2. Skip reference link definition lines collected in pass 1.
    if (refDefLineNumbers.contains(lineNumber)) {
      i++;
      continue;
    }

    // 3. Fenced code block (``` or ~~~).
    final fence = _matchFenceOpen(line);
    if (fence != null) {
      if (fence.info.isNotEmpty) {
        final lang = fence.info.split(_whitespaceRe).first;
        warnings.add(
          MarkdownCompatibilityWarning(
            lineNumber: lineNumber,
            feature: 'Code block language',
            snippet: _truncateSnippet(line),
            message:
                'DText [code] blocks do not support syntax highlighting for '
                '"$lang"; the code is preserved as plain monospace.',
            severity: MarkdownCompatibilitySeverity.partial,
          ),
        );
      }

      final codeLines = <String>[];
      i++;
      while (i < lines.length) {
        if (_isMatchingFenceClose(lines[i].text, fence.char, fence.length)) {
          i++;
          break;
        }
        codeLines.add(lines[i].text);
        i++;
      }

      out.add('[code]');
      out.addAll(codeLines);
      out.add('[/code]');
      continue;
    }

    // 4. Native multi-line `[code]` block opening.
    if (_opensMultilineNativeCode(line)) {
      inNativeCode = true;
      out.add(line);
      i++;
      continue;
    }

    // 5. Block math (`$$` on its own line).
    if (_blockMathFenceRe.hasMatch(line)) {
      final mathLines = <String>[line];
      final startLine = lineNumber;
      i++;
      while (i < lines.length) {
        mathLines.add(lines[i].text);
        if (_blockMathFenceRe.hasMatch(lines[i].text)) {
          i++;
          break;
        }
        i++;
      }
      final excerpt = mathLines.length > 2
          ? mathLines.sublist(0, 2).join(' ')
          : mathLines.join(' ');
      warnings.add(
        MarkdownCompatibilityWarning(
          lineNumber: startLine,
          feature: 'Math / LaTeX',
          snippet: _truncateSnippet(excerpt),
          message: 'DText does not render LaTeX math equations.',
          severity: MarkdownCompatibilitySeverity.unsupported,
        ),
      );
      out.addAll(mathLines);
      continue;
    }

    // 6. Collapsible `<details>` opening.
    final detailsMatch = _detailsOpenRe.firstMatch(line);
    if (detailsMatch != null) {
      final attrs = detailsMatch.group(1) ?? '';
      final isExpanded = _detailsOpenAttrRe.hasMatch(attrs);
      var remainder = detailsMatch.group(2)!.trim();
      String? title;

      final inlineSummary = _summaryTagRe.firstMatch(remainder);
      if (inlineSummary != null) {
        title = inlineSummary.group(1)!.trim();
        remainder =
            (remainder.substring(0, inlineSummary.start) +
                    remainder.substring(inlineSummary.end))
                .trim();
      } else if (remainder.isEmpty) {
        // Peek ahead for `<summary>Title</summary>` on the next non-blank line.
        var peek = i + 1;
        while (peek < lines.length && lines[peek].text.trim().isEmpty) {
          peek++;
        }
        if (peek < lines.length) {
          final nextSummary = _summaryTagRe.firstMatch(lines[peek].text.trim());
          if (nextSummary != null &&
              nextSummary.start == 0 &&
              nextSummary.end == lines[peek].text.trim().length) {
            title = nextSummary.group(1)!.trim();
            i = peek;
          }
        }
      }

      final openTag = _buildSectionOpenTag(
        title: title,
        expanded: isExpanded,
      );

      // Single-line `<details><summary>T</summary>Body</details>` case.
      final closeInRemainder = _detailsCloseInlineRe.firstMatch(remainder);
      if (closeInRemainder != null) {
        final innerRaw = remainder.substring(0, closeInRemainder.start).trim();
        final convertedInner = innerRaw.isEmpty
            ? ''
            : _convertInline(
                innerRaw,
                lineNumber: lineNumber,
                refDefs: refDefs,
                warnings: warnings,
              );
        out.add('$openTag$convertedInner[/section]');
        i++;
        continue;
      }

      sectionDepth++;
      out.add(openTag);
      if (remainder.isNotEmpty) {
        out.add(
          _convertInline(
            remainder,
            lineNumber: lineNumber,
            refDefs: refDefs,
            warnings: warnings,
          ),
        );
      }
      i++;
      continue;
    }

    // 7. Collapsible `</details>` closing.
    if (_detailsCloseRe.hasMatch(line)) {
      if (sectionDepth > 0) sectionDepth--;
      out.add('[/section]');
      i++;
      continue;
    }

    // 8. Blockquotes (`> ...`, supporting nested `> > ...`).
    if (_blockquoteRe.hasMatch(line)) {
      final quoteLines = <_NumberedLine>[];
      while (i < lines.length) {
        final qMatch = _blockquoteRe.firstMatch(lines[i].text);
        if (qMatch == null) break;
        quoteLines.add(_NumberedLine(lines[i].lineNumber, qMatch.group(1)!));
        i++;
      }
      final convertedQuote = _convertBlockLines(
        quoteLines,
        refDefs: refDefs,
        refDefLineNumbers: refDefLineNumbers,
        warnings: warnings,
        initialSectionDepth: sectionDepth,
      );
      out.add('[quote]');
      out.addAll(convertedQuote);
      out.add('[/quote]');
      continue;
    }

    // 9. Pipe tables (`| H1 | H2 |\n| --- | --- |\n| A | B |`).
    if (i + 1 < lines.length &&
        _looksLikeTableHeaderAndSeparator(line, lines[i + 1].text)) {
      final sepEntry = lines[i + 1];
      final headerCells = _splitTableRow(line);
      final sepCells = _splitTableRow(sepEntry.text);

      final hasAlignment = sepCells.any(
        (cell) => cell.startsWith(':') || cell.endsWith(':'),
      );
      if (hasAlignment) {
        warnings.add(
          MarkdownCompatibilityWarning(
            lineNumber: sepEntry.lineNumber,
            feature: 'Table alignment',
            snippet: _truncateSnippet(sepEntry.text),
            message:
                'DText [table] does not support column alignment markers '
                '(:---, :---:, ---:); converted with default alignment.',
            severity: MarkdownCompatibilitySeverity.partial,
          ),
        );
      }

      final convertedHeaders = [
        for (final cell in headerCells)
          _convertInline(
            cell,
            lineNumber: lineNumber,
            refDefs: refDefs,
            warnings: warnings,
          ),
      ];

      final bodyRows = <List<String>>[];
      i += 2;
      while (i < lines.length) {
        final rowLine = lines[i].text;
        if (rowLine.trim().isEmpty ||
            !rowLine.contains('|') ||
            _matchFenceOpen(rowLine) != null ||
            _atxHeadingRe.hasMatch(rowLine) ||
            _blockquoteRe.hasMatch(rowLine)) {
          break;
        }
        final cells = _splitTableRow(rowLine);
        if (cells.isEmpty) break;
        bodyRows.add([
          for (final cell in cells)
            _convertInline(
              cell,
              lineNumber: lines[i].lineNumber,
              refDefs: refDefs,
              warnings: warnings,
            ),
        ]);
        i++;
      }

      out.add('[table]');
      out.add('[thead]');
      out.add(
        '[tr]${convertedHeaders.map((c) => '[th]$c[/th]').join()}[/tr]',
      );
      out.add('[/thead]');
      if (bodyRows.isNotEmpty) {
        out.add('[tbody]');
        for (final row in bodyRows) {
          out.add('[tr]${row.map((c) => '[td]$c[/td]').join()}[/tr]');
        }
        out.add('[/tbody]');
      }
      out.add('[/table]');
      continue;
    }

    // 10. ATX Headings (`# H1`..`###### H6`).
    final atxMatch = _atxHeadingRe.firstMatch(line);
    if (atxMatch != null) {
      final level = atxMatch.group(1)!.length;
      final headingText = _convertInline(
        atxMatch.group(2)!.trim(),
        lineNumber: lineNumber,
        refDefs: refDefs,
        warnings: warnings,
      );
      if (sectionDepth > 0) {
        warnings.add(
          MarkdownCompatibilityWarning(
            lineNumber: lineNumber,
            feature: 'Headers inside collapsible section',
            snippet: _truncateSnippet(line),
            message:
                'e621 DText does not allow headers (h1.–h6.) inside [section] '
                'blocks. Use [b]bold text[/b] instead.',
            severity: MarkdownCompatibilitySeverity.unsupported,
          ),
        );
      }
      out.add('h$level. $headingText');
      i++;
      continue;
    }

    // 11. Setext Headings (`Title\n===` or `Title\n---`).
    if (i + 1 < lines.length &&
        _canBeSetextHeadingText(line) &&
        (_setextH1Re.hasMatch(lines[i + 1].text) ||
            _setextH2Re.hasMatch(lines[i + 1].text))) {
      final level = _setextH1Re.hasMatch(lines[i + 1].text) ? 1 : 2;
      final headingText = _convertInline(
        line.trim(),
        lineNumber: lineNumber,
        refDefs: refDefs,
        warnings: warnings,
      );
      if (sectionDepth > 0) {
        warnings.add(
          MarkdownCompatibilityWarning(
            lineNumber: lineNumber,
            feature: 'Headers inside collapsible section',
            snippet: _truncateSnippet(line),
            message:
                'e621 DText does not allow headers (h1.–h6.) inside [section] '
                'blocks. Use [b]bold text[/b] instead.',
            severity: MarkdownCompatibilitySeverity.unsupported,
          ),
        );
      }
      out.add('h$level. $headingText');
      i += 2;
      continue;
    }

    // 12. Horizontal rules (`---`, `***`, `___`).
    if (_hrRe.hasMatch(line)) {
      warnings.add(
        MarkdownCompatibilityWarning(
          lineNumber: lineNumber,
          feature: 'Horizontal rule',
          snippet: _truncateSnippet(line),
          message: 'DText does not support horizontal divider lines (`---`).',
          severity: MarkdownCompatibilitySeverity.unsupported,
        ),
      );
      out.add(line.trim());
      i++;
      continue;
    }

    // 13. Footnote definitions (`[^1]: ...`).
    final footnoteDefMatch = _footnoteDefRe.firstMatch(line);
    if (footnoteDefMatch != null) {
      warnings.add(
        MarkdownCompatibilityWarning(
          lineNumber: lineNumber,
          feature: 'Footnotes',
          snippet: _truncateSnippet(line),
          message: 'DText does not support Markdown footnotes.',
          severity: MarkdownCompatibilitySeverity.unsupported,
        ),
      );
      final label = footnoteDefMatch.group(1)!;
      final body = _convertInline(
        footnoteDefMatch.group(2)!,
        lineNumber: lineNumber,
        refDefs: refDefs,
        warnings: warnings,
      );
      out.add('[^$label]: $body');
      i++;
      continue;
    }

    // 14. Task lists (`- [ ] item` / `- [x] item`).
    final taskMatch = _taskListRe.firstMatch(line);
    if (taskMatch != null) {
      warnings.add(
        MarkdownCompatibilityWarning(
          lineNumber: lineNumber,
          feature: 'Task checkboxes',
          snippet: _truncateSnippet(line),
          message:
              "DText doesn't support interactive checkboxes; converted to a "
              'plain bullet item.',
          severity: MarkdownCompatibilitySeverity.unsupported,
        ),
      );
      final stars = '*' * (1 + _indentLevel(taskMatch.group(1)!));
      final mark = taskMatch.group(2)!;
      final body = _convertInline(
        taskMatch.group(3)!,
        lineNumber: lineNumber,
        refDefs: refDefs,
        warnings: warnings,
      );
      out.add('$stars [$mark] $body');
      i++;
      continue;
    }

    // 15. Unordered lists (`- item`, `* item`, `+ item` with indentation).
    final ulMatch = _unorderedListRe.firstMatch(line);
    if (ulMatch != null) {
      final stars = '*' * (1 + _indentLevel(ulMatch.group(1)!));
      final body = _convertInline(
        ulMatch.group(2)!,
        lineNumber: lineNumber,
        refDefs: refDefs,
        warnings: warnings,
      );
      out.add('$stars $body');
      i++;
      continue;
    }

    // 16. Ordered lists (`1. item`, `2. item`).
    final olMatch = _orderedListRe.firstMatch(line);
    if (olMatch != null) {
      warnings.add(
        MarkdownCompatibilityWarning(
          lineNumber: lineNumber,
          feature: 'Ordered lists',
          snippet: _truncateSnippet(line),
          message:
              'DText only supports bullet lists (`*`), not automatic numbered '
              'lists.',
          severity: MarkdownCompatibilitySeverity.unsupported,
        ),
      );
      final indent = olMatch.group(1)!;
      final number = olMatch.group(2)!;
      final body = _convertInline(
        olMatch.group(3)!,
        lineNumber: lineNumber,
        refDefs: refDefs,
        warnings: warnings,
      );
      out.add('$indent$number. $body');
      i++;
      continue;
    }

    // 17. Regular line: update native `[section]` depth & run inline rules.
    sectionDepth = _updateNativeSectionDepth(line, sectionDepth);
    out.add(
      _convertInline(
        line,
        lineNumber: lineNumber,
        refDefs: refDefs,
        warnings: warnings,
      ),
    );
    i++;
  }

  return out;
}

String _buildSectionOpenTag({required String? title, required bool expanded}) {
  final cleanTitle = title?.trim() ?? '';
  if (expanded) {
    return cleanTitle.isEmpty
        ? '[section,expanded]'
        : '[section,expanded=$cleanTitle]';
  }
  return cleanTitle.isEmpty ? '[section]' : '[section=$cleanTitle]';
}

bool _canBeSetextHeadingText(String line) {
  final trimmed = line.trim();
  if (trimmed.isEmpty) return false;
  if (_hrRe.hasMatch(line)) return false;
  if (_atxHeadingRe.hasMatch(line)) return false;
  if (_blockquoteRe.hasMatch(line)) return false;
  if (_taskListRe.hasMatch(line)) return false;
  if (_unorderedListRe.hasMatch(line)) return false;
  if (_orderedListRe.hasMatch(line)) return false;
  if (_detailsOpenRe.hasMatch(line) || _detailsCloseRe.hasMatch(line)) {
    return false;
  }
  return true;
}

bool _looksLikeTableHeaderAndSeparator(String headerLine, String sepLine) {
  if (!headerLine.contains('|') || !sepLine.contains('|')) return false;
  final sepCells = _splitTableRow(sepLine);
  if (sepCells.isEmpty) return false;
  for (final cell in sepCells) {
    if (!_tableSepCellRe.hasMatch(cell)) return false;
  }
  final headerCells = _splitTableRow(headerLine);
  return headerCells.isNotEmpty;
}

List<String> _splitTableRow(String line) {
  var trimmed = line.trim();
  if (trimmed.startsWith('|')) {
    trimmed = trimmed.substring(1);
  }
  if (trimmed.endsWith('|') && !trimmed.endsWith(r'\|')) {
    trimmed = trimmed.substring(0, trimmed.length - 1);
  }

  final cells = <String>[];
  final buffer = StringBuffer();
  var inCode = false;

  for (var i = 0; i < trimmed.length; i++) {
    final ch = trimmed[i];
    if (ch == '`' && (i == 0 || trimmed[i - 1] != r'\')) {
      inCode = !inCode;
      buffer.write(ch);
      continue;
    }
    if (ch == '|' && !inCode) {
      if (i > 0 && trimmed[i - 1] == r'\') {
        final current = buffer.toString();
        buffer
          ..clear()
          ..write(current.substring(0, current.length - 1))
          ..write('|');
      } else {
        cells.add(buffer.toString().trim());
        buffer.clear();
      }
      continue;
    }
    buffer.write(ch);
  }
  cells.add(buffer.toString().trim());
  return cells;
}

int _indentLevel(String indent) {
  var spaces = 0;
  for (final unit in indent.codeUnits) {
    if (unit == 0x09) {
      spaces += 2;
    } else if (unit == 0x20) {
      spaces += 1;
    }
  }
  return spaces ~/ 2;
}

int _updateNativeSectionDepth(String line, int currentDepth) {
  final opens = _nativeSectionOpenRe.allMatches(line).length;
  final closes = _nativeSectionCloseRe.allMatches(line).length;
  final next = currentDepth + opens - closes;
  return next < 0 ? 0 : next;
}

// Inline regexes.
final RegExp _inlineCodeSpanRe = RegExp(r'(?<!\\)(`+)(?!`)(.+?)(?<!`)\1(?!`)');
final RegExp _inlineNativeCodeRe = RegExp(
  r'\[code\].*?\[/code\]',
  caseSensitive: false,
);
final RegExp _nativeWikiRe = RegExp(r'\[\[[^\]]+\]\]');
final RegExp _nativeSearchRe = RegExp(r'\{\{[^}]+\}\}');
final RegExp _nativeAngleUrlRe = RegExp(r'<https?://[^>]+>', caseSensitive: false);
final RegExp _nativeDTextLinkRe = RegExp(
  r'"[^"]+":(?:\[[^\]]+\]|(?:https?://|/)[^\s<>,;\)\]]+)',
  caseSensitive: false,
);
final RegExp _refImageRe = RegExp(r'!\[([^\]]*)\]\[([^\]]*)\]');
final RegExp _refLinkRe = RegExp(r'\[([^\]]+)\]\[([^\]]*)\]');
final RegExp _inlineFootnoteRe = RegExp(r'\[\^([^\]]+)\]');
final RegExp _bareUrlRe = RegExp(r'https?://[^\s<>\)\]]+', caseSensitive: false);
final RegExp _displayMathInlineRe = RegExp(r'\$\$([^$\n]+?)\$\$');
final RegExp _inlineMathRe = RegExp(
  r'(?<!\\)(?<!\$)\$(?!\s)([^$\n]+?)(?<!\s)\$(?!\$)(?!\d)',
);
final RegExp _mathContentRe = RegExp(r'[A-Za-z\\^_=+\-*/<>()\[\]{}]');
final RegExp _htmlUnderlineRe = RegExp(
  r'<u>(.*?)</u>',
  caseSensitive: false,
);
final RegExp _htmlSupRe = RegExp(
  r'<sup>(.*?)</sup>',
  caseSensitive: false,
);
final RegExp _htmlSubRe = RegExp(
  r'<sub>(.*?)</sub>',
  caseSensitive: false,
);
final RegExp _rawHtmlTagRe = RegExp(
  r'<(/?)([A-Za-z][A-Za-z0-9-]*)(?:\s+[^<>]*)?/?>',
);
final RegExp _discordSpoilerRe = RegExp(r'\|\|([^\n|]+?)\|\|');
final RegExp _redditSpoilerRe = RegExp(r'>!([^\n]+?)!<');
final RegExp _strikeRe = RegExp(r'~~(?!\s)([^\n~]+?)(?<!\s)~~');
final RegExp _boldItalicAsteriskRe = RegExp(
  r'\*\*\*(?!\s)([^\n*]+?)(?<!\s)\*\*\*',
);
final RegExp _boldItalicUnderscoreRe = RegExp(
  r'(?<![A-Za-z0-9_])___(?!\s)([^\n_]+?)(?<!\s)___(?![A-Za-z0-9_])',
);
final RegExp _boldAsteriskRe = RegExp(
  r'(?<!\*)\*\*(?!\s|\*)(.+?)(?<!\s)\*\*(?!\*)',
);
final RegExp _boldUnderscoreRe = RegExp(
  r'(?<![A-Za-z0-9_])__(?!\s|_)((?:(?!__).)+?)(?<!\s)__(?![A-Za-z0-9_])',
);
final RegExp _italicAsteriskRe = RegExp(
  r'(?<!\*)\*(?!\s|\*)([^\n*]+?)(?<!\s|\*)\*(?!\*)',
);
final RegExp _italicUnderscoreRe = RegExp(
  r'(?<![A-Za-z0-9_])_(?!\s|_)([^\n_]+?)(?<!\s|_)_(?![A-Za-z0-9_])',
);
final RegExp _tokenRestoreRe = RegExp(r'\uE000(\d+)\uE001');

String _convertInline(
  String input, {
  required int lineNumber,
  required Map<String, String> refDefs,
  required List<MarkdownCompatibilityWarning> warnings,
}) {
  if (input.isEmpty) return input;

  final tokens = <String>[];
  String protect(String value) {
    final index = tokens.length;
    tokens.add(value);
    return '\uE000$index\uE001';
  }

  var text = input;

  // 1. Protect inline `[code]...[/code]` and backtick code spans first so
  //    nothing inside code is converted or flagged.
  text = text.replaceAllMapped(
    _inlineNativeCodeRe,
    (m) => protect(m.group(0)!),
  );
  text = text.replaceAllMapped(
    _inlineCodeSpanRe,
    (m) => protect(m.group(0)!),
  );

  // 2. Protect native DText links, wiki links, and tag searches so they pass
  //    through 100% untouched. (Angle-bracket URLs are protected after inline
  //    Markdown links/images so `[text](<url>)` destinations parse cleanly.)
  text = text.replaceAllMapped(_nativeWikiRe, (m) => protect(m.group(0)!));
  text = text.replaceAllMapped(_nativeSearchRe, (m) => protect(m.group(0)!));
  text = text.replaceAllMapped(_nativeDTextLinkRe, (m) => protect(m.group(0)!));

  // 3. Images (`![alt](url)` and `![alt][ref]`): unsupported in DText.
  text = _replaceInlineMarkdownLinksOrImages(
    text,
    isImage: true,
    onMatch: (raw, label, url) {
      warnings.add(
        MarkdownCompatibilityWarning(
          lineNumber: lineNumber,
          feature: 'Images',
          snippet: _truncateSnippet(raw),
          message:
              'DText cannot embed external images. Use `thumb #<postId>` for '
              'e621 posts or a link instead.',
          severity: MarkdownCompatibilitySeverity.unsupported,
        ),
      );
      return protect(raw);
    },
  );
  text = text.replaceAllMapped(_refImageRe, (m) {
    final raw = m.group(0)!;
    warnings.add(
      MarkdownCompatibilityWarning(
        lineNumber: lineNumber,
        feature: 'Images',
        snippet: _truncateSnippet(raw),
        message:
            'DText cannot embed external images. Use `thumb #<postId>` for '
            'e621 posts or a link instead.',
        severity: MarkdownCompatibilitySeverity.unsupported,
      ),
    );
    return protect(raw);
  });

  // 4. Inline links (`[text](url)`).
  text = _replaceInlineMarkdownLinksOrImages(
    text,
    isImage: false,
    onMatch: (raw, label, url) => protect(_formatDTextLink(label, url)),
  );

  // 5. Reference links (`[text][ref]` / `[text][]`).
  text = text.replaceAllMapped(_refLinkRe, (m) {
    final raw = m.group(0)!;
    final label = m.group(1)!;
    final ref = m.group(2)!.trim();
    final key = (ref.isEmpty ? label : ref).toLowerCase();
    final url = refDefs[key];
    if (url != null) {
      return protect(_formatDTextLink(label, url));
    }
    warnings.add(
      MarkdownCompatibilityWarning(
        lineNumber: lineNumber,
        feature: 'Unresolved reference link',
        snippet: _truncateSnippet(raw),
        message:
            'Reference link "${ref.isEmpty ? label : ref}" has no matching '
            '`[label]: url` definition.',
        severity: MarkdownCompatibilitySeverity.unsupported,
      ),
    );
    return protect(raw);
  });

  // 6. Inline footnote references (`[^1]`).
  text = text.replaceAllMapped(_inlineFootnoteRe, (m) {
    final raw = m.group(0)!;
    warnings.add(
      MarkdownCompatibilityWarning(
        lineNumber: lineNumber,
        feature: 'Footnotes',
        snippet: _truncateSnippet(raw),
        message: 'DText does not support Markdown footnotes.',
        severity: MarkdownCompatibilitySeverity.unsupported,
      ),
    );
    return protect(raw);
  });

  // 7. Protect angle-bracket URLs and bare URLs so underscores/asterisks
  //    inside URLs aren't mangled or flagged as raw HTML.
  text = text.replaceAllMapped(_nativeAngleUrlRe, (m) => protect(m.group(0)!));
  text = text.replaceAllMapped(_bareUrlRe, (m) => protect(m.group(0)!));

  // 8. Inline Math / LaTeX (`$$...$$` and `$...$`, without flagging `$5`).
  text = text.replaceAllMapped(_displayMathInlineRe, (m) {
    final raw = m.group(0)!;
    warnings.add(
      MarkdownCompatibilityWarning(
        lineNumber: lineNumber,
        feature: 'Math / LaTeX',
        snippet: _truncateSnippet(raw),
        message: 'DText does not render LaTeX math equations.',
        severity: MarkdownCompatibilitySeverity.unsupported,
      ),
    );
    return protect(raw);
  });
  text = text.replaceAllMapped(_inlineMathRe, (m) {
    final raw = m.group(0)!;
    final inner = m.group(1)!;
    if (!_mathContentRe.hasMatch(inner)) {
      return raw;
    }
    warnings.add(
      MarkdownCompatibilityWarning(
        lineNumber: lineNumber,
        feature: 'Math / LaTeX',
        snippet: _truncateSnippet(raw),
        message: 'DText does not render LaTeX math equations.',
        severity: MarkdownCompatibilitySeverity.unsupported,
      ),
    );
    return protect(raw);
  });

  // 9. Spoilers (`||text||` Discord-style and `>!text!<` Reddit-style).
  //    Run before HTML checks so `>!...!<` is converted cleanly first.
  text = text.replaceAllMapped(
    _discordSpoilerRe,
    (m) => '[spoiler]${m.group(1)!}[/spoiler]',
  );
  text = text.replaceAllMapped(
    _redditSpoilerRe,
    (m) => '[spoiler]${m.group(1)!}[/spoiler]',
  );

  // 10. Supported inline HTML tags (`<u>`, `<sup>`, `<sub>`).
  text = text.replaceAllMapped(
    _htmlUnderlineRe,
    (m) => '[u]${m.group(1)!}[/u]',
  );
  text = text.replaceAllMapped(
    _htmlSupRe,
    (m) => '[sup]${m.group(1)!}[/sup]',
  );
  text = text.replaceAllMapped(
    _htmlSubRe,
    (m) => '[sub]${m.group(1)!}[/sub]',
  );

  // 11. Unsupported raw HTML tags (`<div>`, `<span>`, `<img ...>`, `<br>`, etc.).
  final warnedHtmlTagsOnLine = <String>{};
  text = text.replaceAllMapped(_rawHtmlTagRe, (m) {
    final raw = m.group(0)!;
    final isClosing = m.group(1) == '/';
    final tagName = m.group(2)!.toLowerCase();
    if (!isClosing || !warnedHtmlTagsOnLine.contains(tagName)) {
      warnedHtmlTagsOnLine.add(tagName);
      warnings.add(
        MarkdownCompatibilityWarning(
          lineNumber: lineNumber,
          feature: 'Raw HTML',
          snippet: _truncateSnippet(raw),
          message: 'DText does not support raw HTML tags like `<$tagName>`.',
          severity: MarkdownCompatibilitySeverity.unsupported,
        ),
      );
    }
    return protect(raw);
  });

  // 12. Strikethrough (`~~text~~`).
  text = text.replaceAllMapped(_strikeRe, (m) => '[s]${m.group(1)!}[/s]');

  // 13. Bold + Italic (`***text***`, `___text___`).
  text = text.replaceAllMapped(
    _boldItalicAsteriskRe,
    (m) => '[b][i]${m.group(1)!}[/i][/b]',
  );
  text = text.replaceAllMapped(
    _boldItalicUnderscoreRe,
    (m) => '[b][i]${m.group(1)!}[/i][/b]',
  );

  // 14. Bold (`**text**`, `__text__`).
  text = text.replaceAllMapped(
    _boldAsteriskRe,
    (m) => '[b]${m.group(1)!}[/b]',
  );
  text = text.replaceAllMapped(
    _boldUnderscoreRe,
    (m) => '[b]${m.group(1)!}[/b]',
  );

  // 15. Italic (`*text*`, `_text_` with strict non-alphanumeric boundaries so
  //     snake_case e621 tags like `red_fox` and `blue_eyes` are never mangled).
  text = text.replaceAllMapped(
    _italicAsteriskRe,
    (m) => '[i]${m.group(1)!}[/i]',
  );
  text = text.replaceAllMapped(
    _italicUnderscoreRe,
    (m) => '[i]${m.group(1)!}[/i]',
  );

  // 16. Restore protected tokens.
  while (text.contains('\uE000')) {
    final restored = text.replaceAllMapped(_tokenRestoreRe, (m) {
      final index = int.parse(m.group(1)!);
      return tokens[index];
    });
    if (restored == text) break;
    text = restored;
  }

  return text;
}

String _replaceInlineMarkdownLinksOrImages(
  String text, {
  required bool isImage,
  required String Function(String raw, String label, String url) onMatch,
}) {
  final len = text.length;
  final trigger = isImage ? '![' : '[';
  if (!text.contains(trigger) || !text.contains(')')) return text;

  final remainingCloseParens = List<int>.filled(len + 1, 0);
  var closeCount = 0;
  for (var k = len - 1; k >= 0; k--) {
    if (text.codeUnitAt(k) == 0x29 /* ')' */) {
      closeCount++;
    }
    remainingCloseParens[k] = closeCount;
  }

  final out = StringBuffer();
  var i = 0;
  while (i < len) {
    final start = text.indexOf(trigger, i);
    if (start < 0) {
      out.write(text.substring(i));
      break;
    }
    final openBracket = isImage ? start + 1 : start;

    if (!isImage) {
      if (start > 0 && text.codeUnitAt(start - 1) == 0x21 /* '!' */) {
        out.write(text.substring(i, start + 1));
        i = start + 1;
        continue;
      }
      if (openBracket + 1 < len &&
          text.codeUnitAt(openBracket + 1) == 0x5E /* '^' */) {
        out.write(text.substring(i, start + 1));
        i = start + 1;
        continue;
      }
    }

    final closeBracket = text.indexOf(']', openBracket + 1);
    if (closeBracket < 0) {
      out.write(text.substring(i));
      break;
    }

    final labelStart = openBracket + 1;
    final labelLen = closeBracket - labelStart;
    final nlInLabel = text.indexOf('\n', labelStart);
    final hasNewlineInLabel = nlInLabel >= 0 && nlInLabel < closeBracket;
    if ((!isImage && labelLen == 0) ||
        hasNewlineInLabel ||
        closeBracket + 1 >= len ||
        text.codeUnitAt(closeBracket + 1) != 0x28 /* '(' */) {
      out.write(text.substring(i, start + 1));
      i = start + 1;
      continue;
    }

    final destStart = closeBracket + 2;
    if (destStart >= len || remainingCloseParens[destStart] == 0) {
      out.write(text.substring(i));
      break;
    }

    final parsed = _scanInlineDestination(
      text,
      destStart,
      remainingCloseParens,
      allowEmpty: isImage,
    );
    if (parsed == null) {
      out.write(text.substring(i, start + 1));
      i = start + 1;
      continue;
    }

    out.write(text.substring(i, start));
    final raw = text.substring(start, parsed.endIndex);
    final label = text.substring(labelStart, closeBracket);
    out.write(onMatch(raw, label, parsed.url));
    i = parsed.endIndex;
  }

  return out.toString();
}

({String url, int endIndex})? _scanInlineDestination(
  String text,
  int destStart,
  List<int> remainingCloseParens, {
  required bool allowEmpty,
}) {
  final len = text.length;
  if (text.codeUnitAt(destStart) == 0x3C /* '<' */) {
    final gt = text.indexOf('>', destStart + 1);
    if (gt < 0) return null;
    final nl = text.indexOf('\n', destStart + 1);
    if (nl >= 0 && nl < gt) return null;
    final url = text.substring(destStart + 1, gt).trim();
    if (!allowEmpty && url.isEmpty) return null;

    var pos = gt + 1;
    pos = _skipOptionalQuotedTitle(text, pos);
    if (pos < 0 || pos >= len || text.codeUnitAt(pos) != 0x29 /* ')' */) {
      return null;
    }
    return (url: url, endIndex: pos + 1);
  }

  var parenDepth = 0;
  for (var j = destStart; j < len; j++) {
    final unit = text.codeUnitAt(j);
    if (unit == 0x0A /* '\n' */) return null;
    if (unit == 0x28 /* '(' */) {
      parenDepth++;
      if (parenDepth + 1 > remainingCloseParens[j + 1]) return null;
    } else if (unit == 0x29 /* ')' */) {
      if (parenDepth == 0) {
        final url = text.substring(destStart, j).trim();
        if (!allowEmpty && url.isEmpty) return null;
        return (url: url, endIndex: j + 1);
      }
      parenDepth--;
    } else if (unit == 0x22 /* '"' */) {
      if (parenDepth > 0 || j == destStart) return null;
      final prev = text.codeUnitAt(j - 1);
      if (prev != 0x20 && prev != 0x09) return null;
      final closeQuote = text.indexOf('"', j + 1);
      if (closeQuote < 0) return null;
      final nl = text.indexOf('\n', j + 1);
      if (nl >= 0 && nl < closeQuote) return null;
      if (closeQuote + 1 >= len ||
          text.codeUnitAt(closeQuote + 1) != 0x29 /* ')' */) {
        return null;
      }
      final url = text.substring(destStart, j).trim();
      if (!allowEmpty && url.isEmpty) return null;
      return (url: url, endIndex: closeQuote + 2);
    }
  }
  return null;
}

int _skipOptionalQuotedTitle(String text, int start) {
  final len = text.length;
  var pos = start;
  while (pos < len &&
      (text.codeUnitAt(pos) == 0x20 || text.codeUnitAt(pos) == 0x09)) {
    pos++;
  }
  if (pos < len && text.codeUnitAt(pos) == 0x22 /* '"' */) {
    if (pos == start) return -1;
    final closeQuote = text.indexOf('"', pos + 1);
    if (closeQuote < 0) return -1;
    final nl = text.indexOf('\n', pos + 1);
    if (nl >= 0 && nl < closeQuote) return -1;
    return closeQuote + 1;
  }
  return start;
}

String _formatDTextLink(String label, String url) {
  final needsBrackets = _dtextLinkBracketsRe.hasMatch(url);
  if (needsBrackets) {
    return '"$label":[$url]';
  }
  return '"$label":$url';
}

String _truncateSnippet(String raw, {int maxLength = 48}) {
  final compact = raw.replaceAll(_whitespaceRe, ' ').trim();
  if (compact.length <= maxLength) return compact;
  return '${compact.substring(0, maxLength - 1)}…';
}
