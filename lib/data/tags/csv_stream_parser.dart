/// Streaming RFC-4180 CSV parser designed for large e621 database exports
/// (`tags.csv.gz` and `tag_aliases.csv.gz`).
///
/// Properly handles commas inside quoted fields, doubled `""` quotes, `\r\n`
/// line endings, and multi-line quoted values (such as alias `reason` notes)
/// even when tokens split across chunk boundaries.
Stream<List<String>> parseCsvStream(Stream<String> chunks) async* {
  final currentRow = <String>[];
  final currentField = StringBuffer();
  var inQuotes = false;
  var pendingQuoteInQuotedField = false;
  var pendingCr = false;

  await for (final chunk in chunks) {
    for (var i = 0; i < chunk.length; i++) {
      final code = chunk.codeUnitAt(i);

      if (pendingCr) {
        pendingCr = false;
        if (code == 0x0A) {
          // Swallow `\n` immediately following `\r` outside quotes.
          continue;
        }
      }

      if (pendingQuoteInQuotedField) {
        pendingQuoteInQuotedField = false;
        if (code == 0x22) {
          // Escaped quote `""` inside a quoted field.
          currentField.write('"');
          continue;
        }
        // Previous `"` closed the quoted field; process current character normally.
        inQuotes = false;
      }

      if (inQuotes) {
        if (code == 0x22) {
          pendingQuoteInQuotedField = true;
        } else {
          currentField.writeCharCode(code);
        }
        continue;
      }

      if (code == 0x22 && currentField.isEmpty) {
        inQuotes = true;
      } else if (code == 0x2C) {
        // Comma separates fields.
        currentRow.add(currentField.toString());
        currentField.clear();
      } else if (code == 0x0A || code == 0x0D) {
        if (code == 0x0D) {
          pendingCr = true;
        }
        currentRow.add(currentField.toString());
        currentField.clear();
        if (currentRow.length > 1 || currentRow.first.isNotEmpty) {
          yield List<String>.of(currentRow);
        }
        currentRow.clear();
      } else {
        currentField.writeCharCode(code);
      }
    }
  }

  if (currentField.isNotEmpty || currentRow.isNotEmpty) {
    currentRow.add(currentField.toString());
    if (currentRow.length > 1 || currentRow.first.isNotEmpty) {
      yield List<String>.of(currentRow);
    }
  }
}
