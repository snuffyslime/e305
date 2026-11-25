import 'package:e305/data/dtext/markdown_to_dtext.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('convertMarkdownToDText — supported conversions', () {
    test('handles empty input cleanly', () {
      final result = convertMarkdownToDText('');
      expect(result.dtext, '');
      expect(result.warnings, isEmpty);
      expect(result.hasWarnings, isFalse);
      expect(result.hasUnsupported, isFalse);
    });

    test('converts ATX headings h1 through h6 and Setext headings', () {
      const md = '''
# Title One
## Title Two ##
### Title **Three**
#### Four
##### Five
###### Six

Setext H1
=========

Setext H2
---------
''';
      final result = convertMarkdownToDText(md.trim());
      expect(result.hasWarnings, isFalse);
      expect(
        result.dtext,
        '''
h1. Title One
h2. Title Two
h3. Title [b]Three[/b]
h4. Four
h5. Five
h6. Six

h1. Setext H1

h2. Setext H2''',
      );
    });

    test('converts bold, italic, bold+italic, nested, and strikethrough', () {
      const md =
          '**bold** and __also bold__, *italic* and _also italic_, '
          '***both*** and ___both2___, **bold and *italic***, ~~gone~~';
      final result = convertMarkdownToDText(md);
      expect(result.hasWarnings, isFalse);
      expect(
        result.dtext,
        '[b]bold[/b] and [b]also bold[/b], [i]italic[/i] and [i]also italic[/i], '
        '[b][i]both[/i][/b] and [b][i]both2[/i][/b], '
        '[b]bold and [i]italic[/i][/b], [s]gone[/s]',
      );
    });

    test('preserves snake_case e621 tags and double-underscore identifiers', () {
      const md =
          'Tags: red_fox, blue_eyes, looking_at_viewer, foo__bar, '
          'and _real italic_ plus (__real bold__).';
      final result = convertMarkdownToDText(md);
      expect(result.hasWarnings, isFalse);
      expect(
        result.dtext,
        'Tags: red_fox, blue_eyes, looking_at_viewer, foo__bar, '
        'and [i]real italic[/i] plus ([b]real bold[/b]).',
      );
    });

    test('converts Discord ||spoiler|| and Reddit >!spoiler!< syntax', () {
      const md =
          'Watch out for ||secret ending||!\n'
          '>!Line-start Reddit spoiler with **bold**!<';
      final result = convertMarkdownToDText(md);
      expect(result.hasWarnings, isFalse);
      expect(
        result.dtext,
        'Watch out for [spoiler]secret ending[/spoiler]!\n'
        '[spoiler]Line-start Reddit spoiler with [b]bold[/b][/spoiler]',
      );
    });

    test('converts inline links with and without special URL characters', () {
      const md =
          'Visit [e621](https://e621.net), '
          '[Fox](https://en.wikipedia.org/wiki/Fox_(animal)), '
          '[Space Doc](https://example.com/my doc), '
          'and [Users](/users).';
      final result = convertMarkdownToDText(md);
      expect(result.hasWarnings, isFalse);
      expect(
        result.dtext,
        'Visit "e621":https://e621.net, '
        '"Fox":[https://en.wikipedia.org/wiki/Fox_(animal)], '
        '"Space Doc":[https://example.com/my doc], '
        'and "Users":/users.',
      );
    });

    test('resolves reference links and strips definitions from output', () {
      const md = '''
Read the [DText Guide][guide] and [Wiki][].

[guide]: https://e621.net/wiki_pages/e621:dtext
[wiki]: https://en.wikipedia.org/wiki/Fox_(animal)
''';
      final result = convertMarkdownToDText(md.trim());
      expect(result.hasWarnings, isFalse);
      expect(
        result.dtext,
        'Read the "DText Guide":https://e621.net/wiki_pages/e621:dtext and '
        '"Wiki":[https://en.wikipedia.org/wiki/Fox_(animal)].',
      );
    });

    test('converts blockquotes and nested blockquotes', () {
      const md = '''
> Outer line with **bold**
> > Nested quote
> > > Deep quote
> Back to outer
''';
      final result = convertMarkdownToDText(md.trim());
      expect(result.hasWarnings, isFalse);
      expect(
        result.dtext,
        '''
[quote]
Outer line with [b]bold[/b]
[quote]
Nested quote
[quote]
Deep quote
[/quote]
[/quote]
Back to outer
[/quote]''',
      );
    });

    test('converts unordered lists with indentation to DText * / ** / ***', () {
      const md = '''
- First item
  * Nested with 2 spaces
    + Deeper with 4 spaces
\t- Nested with tab
* Another top item
''';
      final result = convertMarkdownToDText(md.trim());
      expect(result.hasWarnings, isFalse);
      expect(
        result.dtext,
        '''
* First item
** Nested with 2 spaces
*** Deeper with 4 spaces
** Nested with tab
* Another top item''',
      );
    });

    test('converts Markdown pipe tables to DText [table] markup', () {
      const md = '''
| Tag | Notes |
| --- | --- |
| red_fox | **Common** species |
| blue_eyes | *Color* tag |
''';
      final result = convertMarkdownToDText(md.trim());
      expect(result.hasWarnings, isFalse);
      expect(
        result.dtext,
        '''
[table]
[thead]
[tr][th]Tag[/th][th]Notes[/th][/tr]
[/thead]
[tbody]
[tr][td]red_fox[/td][td][b]Common[/b] species[/td][/tr]
[tr][td]blue_eyes[/td][td][i]Color[/i] tag[/td][/tr]
[/tbody]
[/table]''',
      );
    });

    test('converts fenced code blocks (``` and ~~~) without touching internals', () {
      const md = '''
```
**not bold**
![not an image](https://example.com/a.png)
---
<div>raw</div>
```

~~~
1. not ordered list
~~~
''';
      final result = convertMarkdownToDText(md.trim());
      expect(result.hasWarnings, isFalse);
      expect(
        result.dtext,
        '''
[code]
**not bold**
![not an image](https://example.com/a.png)
---
<div>raw</div>
[/code]

[code]
1. not ordered list
[/code]''',
      );
    });

    test('converts <details><summary> collapsible sections', () {
      const md = '''
<details>
<summary>Art Credits</summary>
Drawn by **Artist**
</details>

<details>
No title here
</details>

<details><summary>Inline</summary>Quick *note*</details>
''';
      final result = convertMarkdownToDText(md.trim());
      expect(result.hasWarnings, isFalse);
      expect(
        result.dtext,
        '''
[section=Art Credits]
Drawn by [b]Artist[/b]
[/section]

[section]
No title here
[/section]

[section=Inline]Quick [i]note[/i][/section]''',
      );
    });

    test('converts supported inline HTML tags <u>, <sup>, <sub>', () {
      const md = '<u>Underlined</u>, x<sup>2</sup>, H<sub>2</sub>O';
      final result = convertMarkdownToDText(md);
      expect(result.hasWarnings, isFalse);
      expect(result.dtext, '[u]Underlined[/u], x[sup]2[/sup], H[sub]2[/sub]O');
    });

    test('passes native DText syntax through 100% untouched', () {
      const dtext = '''
See [[red_fox|Red Fox]] and {{red_fox blue_eyes}} on post #12345 (thumb #12345).
Already [b]bold[/b], `inline_code_with_*stars*`, and <https://example.com/a_(b)>.
[code]
**untouched**
[/code]
''';
      final result = convertMarkdownToDText(dtext.trim());
      expect(result.hasWarnings, isFalse);
      expect(result.dtext, dtext.trim());
    });
  });

  group('convertMarkdownToDText — compatibility warnings', () {
    test('flags external images and keeps fallback text', () {
      const md = 'Line 1\n![Fox portrait](https://example.com/fox_pic.png)';
      final result = convertMarkdownToDText(md);
      expect(result.hasWarnings, isTrue);
      expect(result.hasUnsupported, isTrue);
      expect(result.warnings, hasLength(1));
      final w = result.warnings.single;
      expect(w.lineNumber, 2);
      expect(w.feature, 'Images');
      expect(w.severity, MarkdownCompatibilitySeverity.unsupported);
      expect(w.message, contains('thumb #<postId>'));
      expect(result.dtext, contains('![Fox portrait](https://example.com/fox_pic.png)'));
    });

    test('flags ordered lists and preserves readable text', () {
      const md = '1. First step\n2. Second **step**';
      final result = convertMarkdownToDText(md);
      expect(result.warnings, hasLength(2));
      expect(result.warnings[0].lineNumber, 1);
      expect(result.warnings[0].feature, 'Ordered lists');
      expect(
        result.warnings[0].severity,
        MarkdownCompatibilitySeverity.unsupported,
      );
      expect(result.warnings[1].lineNumber, 2);
      expect(result.dtext, '1. First step\n2. Second [b]step[/b]');
    });

    test('flags task checkboxes and degrades to plain DText bullet items', () {
      const md = '- [ ] Unchecked\n  - [x] Checked **done**';
      final result = convertMarkdownToDText(md);
      expect(result.warnings, hasLength(2));
      expect(result.warnings[0].lineNumber, 1);
      expect(result.warnings[0].feature, 'Task checkboxes');
      expect(result.warnings[1].lineNumber, 2);
      expect(result.dtext, '* [ ] Unchecked\n** [x] Checked [b]done[/b]');
    });

    test('flags horizontal rules without confusing Setext headings', () {
      const md = 'Intro\n\n---\n\n***\n\n___';
      final result = convertMarkdownToDText(md);
      expect(result.warnings, hasLength(3));
      expect(result.warnings.map((w) => w.lineNumber), [3, 5, 7]);
      expect(
        result.warnings.every((w) => w.feature == 'Horizontal rule'),
        isTrue,
      );
    });

    test('flags footnote references and definitions', () {
      const md = 'Claim here[^1].\n\n[^1]: Source details.';
      final result = convertMarkdownToDText(md);
      expect(result.warnings, hasLength(2));
      expect(result.warnings[0].lineNumber, 1);
      expect(result.warnings[0].feature, 'Footnotes');
      expect(result.warnings[1].lineNumber, 3);
      expect(result.warnings[1].feature, 'Footnotes');
    });

    test('flags LaTeX math but does NOT flag currency prices like \$5', () {
      const prices =
          r'Commissions start at $5, or $10 for shaded ($5-$10, $19.99 max).';
      final priceResult = convertMarkdownToDText(prices);
      expect(priceResult.hasWarnings, isFalse);

      const math =
          'Inline \$E = mc^2\$ and display \$\$a^2 + b^2 = c^2\$\$\n'
          '\$\$\n'
          '\\frac{1}{2}\n'
          '\$\$';
      final mathResult = convertMarkdownToDText(math);
      expect(mathResult.warnings, hasLength(3));
      expect(
        mathResult.warnings.every(
          (w) =>
              w.feature == 'Math / LaTeX' &&
              w.severity == MarkdownCompatibilitySeverity.unsupported,
        ),
        isTrue,
      );
      expect(mathResult.warnings[0].lineNumber, 1);
      expect(mathResult.warnings[1].lineNumber, 1);
      expect(mathResult.warnings[2].lineNumber, 2);
    });

    test('flags unsupported raw HTML tags while ignoring angle URLs & <u>', () {
      const md = '''
<div>Block</div>
<span class="hi">Inline</span>
<img src="https://example.com/a.png">
Line break<br>
<center>Centered</center>
<a href="https://example.com">Anchor</a>
<font color="red">Red</font>
<u>Allowed underline</u> and <https://example.com/ok>
''';
      final result = convertMarkdownToDText(md.trim());
      expect(result.warnings, hasLength(7));
      expect(
        result.warnings.every(
          (w) =>
              w.feature == 'Raw HTML' &&
              w.severity == MarkdownCompatibilitySeverity.unsupported,
        ),
        isTrue,
      );
      expect(result.warnings.map((w) => w.lineNumber), [1, 2, 3, 4, 5, 6, 7]);
      expect(
        result.dtext,
        contains('[u]Allowed underline[/u] and <https://example.com/ok>'),
      );
    });

    test('flags headers inside <details> and native [section] blocks', () {
      const md = '''
<details>
<summary>Info</summary>
# Disallowed Header
</details>

[section=Native]
## Also Disallowed
[/section]
''';
      final result = convertMarkdownToDText(md.trim());
      expect(result.warnings, hasLength(2));
      expect(result.warnings[0].lineNumber, 3);
      expect(result.warnings[0].feature, 'Headers inside collapsible section');
      expect(result.warnings[1].lineNumber, 7);
      expect(result.warnings[1].feature, 'Headers inside collapsible section');
    });

    test('emits partial warning for fenced code block language', () {
      const md = '```python\nprint("hi")\n```';
      final result = convertMarkdownToDText(md);
      expect(result.hasWarnings, isTrue);
      expect(result.hasUnsupported, isFalse);
      expect(result.warnings, hasLength(1));
      expect(result.warnings.single.lineNumber, 1);
      expect(result.warnings.single.feature, 'Code block language');
      expect(
        result.warnings.single.severity,
        MarkdownCompatibilitySeverity.partial,
      );
      expect(result.dtext, '[code]\nprint("hi")\n[/code]');
    });

    test('emits partial warning for pipe table column alignment', () {
      const md = '''
| Name | Score |
| :--- | ---: |
| Fox | 100 |
''';
      final result = convertMarkdownToDText(md.trim());
      expect(result.hasWarnings, isTrue);
      expect(result.hasUnsupported, isFalse);
      expect(result.warnings, hasLength(1));
      expect(result.warnings.single.lineNumber, 2);
      expect(result.warnings.single.feature, 'Table alignment');
      expect(
        result.warnings.single.severity,
        MarkdownCompatibilitySeverity.partial,
      );
    });

    test('emits unsupported warning for unresolved reference link', () {
      const md = 'Broken [click here][missing_ref] link.';
      final result = convertMarkdownToDText(md);
      expect(result.warnings, hasLength(1));
      expect(result.warnings.single.lineNumber, 1);
      expect(result.warnings.single.feature, 'Unresolved reference link');
      expect(
        result.warnings.single.severity,
        MarkdownCompatibilitySeverity.unsupported,
      );
    });

    test('does not emit warnings for syntax inside inline backticks', () {
      const md = 'Code: `![img](url)` and `<div>` and `\$E=mc^2\$`';
      final result = convertMarkdownToDText(md);
      expect(result.hasWarnings, isFalse);
      expect(result.dtext, md);
    });

    test('reports exact original line numbers for warnings inside blockquotes', () {
      const md = '''
Intro line
> Quoted ok
> ![Pic](https://example.com/a.png)
''';
      final result = convertMarkdownToDText(md.trim());
      expect(result.warnings, hasLength(1));
      expect(result.warnings.single.lineNumber, 3);
      expect(result.warnings.single.feature, 'Images');
    });

    test(
      'handles malformed nested parentheses in O(N) linear time without ReDoS',
      () {
        final malformedImage = '![a](${'(' * 5000}';
        final malformedLink = '[a](${'(' * 5000}';
        final repeatedPrefix = '${'![a](' * 1000})';

        final sw = Stopwatch()..start();
        final r1 = convertMarkdownToDText(malformedImage);
        final r2 = convertMarkdownToDText(malformedLink);
        final r3 = convertMarkdownToDText(repeatedPrefix);
        sw.stop();

        expect(sw.elapsedMilliseconds, lessThan(250));
        expect(r1.dtext, malformedImage);
        expect(r2.dtext, malformedLink);
        expect(r3.dtext, isNotEmpty);
      },
    );

    test('converts angle-bracketed URLs and strips optional link titles', () {
      const md =
          '[Titled](https://e621.net "Official Site") and '
          '[Angle](<https://example.com/a)b> "With paren")';
      final result = convertMarkdownToDText(md);
      expect(result.hasWarnings, isFalse);
      expect(
        result.dtext,
        '"Titled":https://e621.net and "Angle":[https://example.com/a)b]',
      );
    });
  });
}
