import 'package:material_ui/material_ui.dart';

import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/social/community_interactions_api.dart';
import '../widgets/expressive_ui.dart';

/// Builds a clean e621/e926 web compose URL for replying to a DMail,
/// prefilled with the recipient username and a `Re:` subject line.
Uri buildWebDmailReplyUrl(
  SiteAccount account, {
  required String toName,
  required String title,
}) {
  final baseUri = Uri.parse(account.host);
  final cleanTo = toName.trim();
  final cleanTitle = title.trim();
  final replyTitle = cleanTitle.isEmpty
      ? ''
      : RegExp(r'^re:\s*', caseSensitive: false).hasMatch(cleanTitle)
      ? cleanTitle
      : 'Re: $cleanTitle';

  final queryParameters = <String, String>{
    if (cleanTo.isNotEmpty) 'dmail[to_name]': cleanTo,
    if (replyTitle.isNotEmpty) 'dmail[title]': replyTitle,
  };

  final basePath = baseUri.path.replaceFirst(RegExp(r'/+$'), '');
  return baseUri.replace(
    path: '$basePath/dmails/new',
    queryParameters: queryParameters.isEmpty ? null : queryParameters,
  );
}

/// Opens a Material 3 modal bottom sheet to mute unwanted DMail senders or
/// keywords (`PATCH /maintenance/user/dmail_filter.json`) right from any DMail.
///
/// Returns the saved filter word string if updated, or `null` if dismissed.
Future<String?> showDmailFilterSheet({
  required BuildContext context,
  required SiteAccount account,
  required E621ApiClient apiClient,
  required int dmailId,
  String? senderName,
  String initialWords = '',
  CommunityInteractionsApi? interactionsApi,
}) {
  return showAdaptiveModalSheet<String>(
    context: context,
    bottomSheetHeightFactor: null,
    builder: (sheetContext) => DmailFilterSheet(
      account: account,
      apiClient: apiClient,
      dmailId: dmailId,
      senderName: senderName,
      initialWords: initialWords,
      interactionsApi: interactionsApi,
      handleSafeAreaAndInsets: false,
    ),
  );
}

/// Interactive Material 3 sheet for editing the user's e621 DMail filter words.
class DmailFilterSheet extends StatefulWidget {
  const DmailFilterSheet({
    super.key,
    required this.account,
    required this.apiClient,
    required this.dmailId,
    this.senderName,
    this.initialWords = '',
    this.interactionsApi,
    this.handleSafeAreaAndInsets = true,
  });

  final SiteAccount account;
  final E621ApiClient apiClient;
  final int dmailId;
  final String? senderName;
  final String initialWords;
  final CommunityInteractionsApi? interactionsApi;
  final bool handleSafeAreaAndInsets;

  @override
  State<DmailFilterSheet> createState() => _DmailFilterSheetState();
}

class _DmailFilterSheetState extends State<DmailFilterSheet> {
  late final CommunityInteractionsApi _api;
  late final TextEditingController _wordsController;

  bool _isSaving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _api = widget.interactionsApi ?? CommunityInteractionsApi(widget.apiClient);
    _wordsController = TextEditingController(text: widget.initialWords.trim());
  }

  @override
  void dispose() {
    _wordsController.dispose();
    super.dispose();
  }

  List<String> _parseTerms(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return const [];
    return trimmed
        .split(RegExp(r'\s+'))
        .where((token) => token.isNotEmpty)
        .toList(growable: false);
  }

  bool _containsTerm(String term) {
    final lower = term.trim().toLowerCase();
    if (lower.isEmpty) return false;
    return _parseTerms(
      _wordsController.text,
    ).any((existing) => existing.toLowerCase() == lower);
  }

  void _toggleTerm(String term) {
    final clean = term.trim();
    if (clean.isEmpty) return;
    final terms = _parseTerms(_wordsController.text).toList();
    final idx = terms.indexWhere(
      (existing) => existing.toLowerCase() == clean.toLowerCase(),
    );
    if (idx >= 0) {
      terms.removeAt(idx);
    } else {
      terms.add(clean);
    }
    final nextText = terms.join(' ');
    _wordsController.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: nextText.length),
    );
    setState(() => _error = null);
  }

  Future<void> _saveFilter() async {
    if (_isSaving) return;
    final words = _wordsController.text.trim();
    setState(() {
      _isSaving = true;
      _error = null;
    });

    try {
      await _api.updateDmailFilter(
        account: widget.account,
        dmailId: widget.dmailId,
        words: words,
      );
      if (!mounted) return;
      Navigator.of(context).pop(words);
    } on ApiException catch (err) {
      if (!mounted) return;
      setState(() {
        _error = err.message;
        _isSaving = false;
      });
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _error = '$err';
        _isSaving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final cleanSender = widget.senderName?.trim();
    final hasSender = cleanSender != null && cleanSender.isNotEmpty;
    final senderMuted = hasSender && _containsTerm(cleanSender);
    final terms = _parseTerms(_wordsController.text);

    final scrollView = SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        16,
        16,
        16,
        widget.handleSafeAreaAndInsets ? 16 + bottomInset : 16,
      ),
      child: Column(
        key: ValueKey('dmail_filter_sheet_${widget.dmailId}'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ExpressiveHeaderBar(
            icon: Icons.filter_alt_outlined,
            title: 'DMail Filter',
            padding: EdgeInsets.zero,
            trailing: [
              IconButton(
                tooltip: 'Close',
                onPressed: _isSaving ? null : () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Incoming DMails matching any space-separated username or keyword '
            'below are automatically marked as read on ${widget.account.displayHost}.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          if (hasSender) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilterChip(
                  key: const ValueKey('dmail_filter_mute_sender_chip'),
                  selected: senderMuted,
                  avatar: Icon(
                    senderMuted
                        ? Icons.person_off_rounded
                        : Icons.person_off_outlined,
                    size: 16,
                  ),
                  label: Text(
                    senderMuted
                        ? 'Muting sender: $cleanSender'
                        : 'Mute sender: $cleanSender',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onSelected: _isSaving
                      ? null
                      : (_) => _toggleTerm(cleanSender),
                ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('dmail_filter_words_input'),
            controller: _wordsController,
            minLines: 2,
            maxLines: 5,
            enabled: !_isSaving,
            onChanged: (_) => setState(() => _error = null),
            decoration: InputDecoration(
              labelText: 'Muted usernames & keywords',
              hintText: 'spam_user raffle promo',
              helperText: 'Separate terms with spaces. Leave blank to clear.',
              errorText: _error,
            ),
          ),
          if (terms.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final term in terms)
                  InputChip(
                    label: Text(
                      term,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onDeleted: _isSaving ? null : () => _toggleTerm(term),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          OverflowBar(
            alignment: MainAxisAlignment.end,
            spacing: 8,
            overflowSpacing: 8,
            overflowAlignment: OverflowBarAlignment.end,
            children: [
              TextButton(
                onPressed: _isSaving ? null : () => Navigator.of(context).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton.icon(
                key: const ValueKey('dmail_filter_save_button'),
                onPressed: _isSaving ? null : _saveFilter,
                icon: _isSaving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.check_rounded, size: 18),
                label: const Text('Save Filter'),
              ),
            ],
          ),
        ],
      ),
    );

    if (widget.handleSafeAreaAndInsets) {
      return SafeArea(child: scrollView);
    }
    return scrollView;
  }
}
