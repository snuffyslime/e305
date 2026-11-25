import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/accounts/account_repository.dart';
import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../widgets/expressive_ui.dart';

/// First-run and "Add account" screen for choosing an e621-compatible site
/// and optionally signing in with a username and API key.
class AccountSetupScreen extends StatefulWidget {
  const AccountSetupScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    this.onCompleted,
    this.allowCancel = false,
    this.onOpenUrl,
    this.readClipboardText,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final VoidCallback? onCompleted;
  final bool allowCancel;
  final Future<bool> Function(Uri url)? onOpenUrl;
  final Future<String?> Function()? readClipboardText;

  @override
  State<AccountSetupScreen> createState() => _AccountSetupScreenState();
}

class _AccountSetupScreenState extends State<AccountSetupScreen> {
  final _siteController = TextEditingController(text: 'e926.net');
  final _usernameController = TextEditingController();
  final _apiKeyController = TextEditingController();

  bool _obscureApiKey = true;
  bool _showApiKeyGuide = false;
  bool _isSubmitting = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _siteController.addListener(_onSiteChanged);
  }

  @override
  void dispose() {
    _siteController
      ..removeListener(_onSiteChanged)
      ..dispose();
    _usernameController.dispose();
    _apiKeyController.dispose();
    super.dispose();
  }

  void _onSiteChanged() {
    if (mounted) setState(() {});
  }

  String get _trimmedSite => _siteController.text.trim();

  String get _resolvedGuideHostUrl {
    try {
      return normalizeHostUrl(_trimmedSite.isEmpty ? 'e926.net' : _trimmedSite);
    } on FormatException {
      return 'https://e926.net';
    }
  }

  String get _resolvedGuideHostLabel {
    final uri = Uri.tryParse(_resolvedGuideHostUrl);
    return (uri != null && uri.host.isNotEmpty) ? uri.host : 'e926.net';
  }

  Future<void> _openApiKeysPage() async {
    final uri = Uri.parse('$_resolvedGuideHostUrl/api_keys');
    final launcher =
        widget.onOpenUrl ??
        (target) => launchUrl(target, mode: LaunchMode.externalApplication);
    final ok = await launcher(uri);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open ${uri.toString()} in browser.')),
      );
    }
  }

  Future<void> _pasteApiKey() async {
    final raw = widget.readClipboardText != null
        ? await widget.readClipboardText!()
        : (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty || !mounted) return;
    _apiKeyController.value = TextEditingValue(
      text: trimmed,
      selection: TextSelection.collapsed(offset: trimmed.length),
    );
  }

  Future<void> _submit({required bool forceAnonymous}) async {
    if (_isSubmitting) return;

    final rawSite = _siteController.text;
    late final String normalizedHost;
    try {
      normalizedHost = normalizeHostUrl(rawSite);
    } on FormatException catch (error) {
      setState(() => _errorMessage = error.message);
      return;
    }

    final username = forceAnonymous ? '' : _usernameController.text.trim();
    final apiKey = forceAnonymous ? '' : _apiKeyController.text.trim();

    if (!forceAnonymous && (username.isEmpty != apiKey.isEmpty)) {
      setState(() {
        _errorMessage =
            'Enter both username and API key, or browse anonymously.';
      });
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      await widget.apiClient.verifyAccount(
        host: normalizedHost,
        username: username.isEmpty ? null : username,
        apiKey: apiKey.isEmpty ? null : apiKey,
      );
      await widget.accountRepository.saveAndActivate(
        host: normalizedHost,
        username: username.isEmpty ? null : username,
        apiKey: apiKey.isEmpty ? null : apiKey,
      );
      if (!mounted) return;
      if (widget.onCompleted != null) {
        widget.onCompleted!();
      } else if (widget.allowCancel && Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
    } on ApiException catch (error) {
      if (mounted) {
        setState(() => _errorMessage = error.message);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _errorMessage = 'Could not connect to $normalizedHost.';
        });
      }
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Scaffold(
      appBar: widget.allowCancel
          ? AppBar(title: const Text('Add site or account'))
          : null,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Card(
                elevation: 0,
                color: colors.surfaceContainerLow,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          CircleAvatar(
                            radius: 24,
                            backgroundColor: colors.primaryContainer,
                            child: Icon(
                              Icons.pets_rounded,
                              color: colors.onPrimaryContainer,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Welcome to e305',
                                  style: theme.textTheme.headlineSmall,
                                ),
                                Text(
                                  'Choose a site to browse, optionally with an account.',
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 24),
                      const AppSectionHeader(title: '1. Site URL'),
                      const SizedBox(height: 8),
                      TextField(
                        key: const ValueKey('site_url_field'),
                        controller: _siteController,
                        enabled: !_isSubmitting,
                        keyboardType: TextInputType.url,
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(
                          labelText: 'Site host',
                          hintText: 'e926.net',
                          helperText:
                              'Defaults to https:// (supports e926.net or compatible hosts)',
                          prefixIcon: Icon(Icons.link),
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 16),
                      AppSectionHeader(
                        title: '2. Account (optional)',
                        trailing: TextButton.icon(
                          key: const ValueKey('api_key_guide_toggle'),
                          onPressed: () => setState(
                            () => _showApiKeyGuide = !_showApiKeyGuide,
                          ),
                          icon: Icon(
                            _showApiKeyGuide
                                ? Icons.expand_less_rounded
                                : Icons.help_outline_rounded,
                            size: 18,
                          ),
                          label: const Text('Get API key'),
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        key: const ValueKey('username_field'),
                        controller: _usernameController,
                        enabled: !_isSubmitting,
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(
                          labelText: 'Username',
                          prefixIcon: Icon(Icons.person_outline),
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        key: const ValueKey('api_key_field'),
                        controller: _apiKeyController,
                        enabled: !_isSubmitting,
                        obscureText: _obscureApiKey,
                        autocorrect: false,
                        enableSuggestions: false,
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => _submit(forceAnonymous: false),
                        decoration: InputDecoration(
                          labelText: 'API Key',
                          prefixIcon: const Icon(Icons.key_outlined),
                          border: const OutlineInputBorder(),
                          suffixIcon: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                key: const ValueKey('paste_api_key_button'),
                                tooltip: 'Paste API key',
                                onPressed: _isSubmitting ? null : _pasteApiKey,
                                icon: const Icon(
                                  Icons.content_paste_rounded,
                                  size: 20,
                                ),
                              ),
                              IconButton(
                                tooltip: _obscureApiKey
                                    ? 'Show API key'
                                    : 'Hide API key',
                                onPressed: () {
                                  setState(
                                    () => _obscureApiKey = !_obscureApiKey,
                                  );
                                },
                                icon: Icon(
                                  _obscureApiKey
                                      ? Icons.visibility_outlined
                                      : Icons.visibility_off_outlined,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (_showApiKeyGuide) ...[
                        const SizedBox(height: 12),
                        _buildApiKeyGuideCard(theme, colors),
                      ],
                      if (_errorMessage != null) ...[
                        const SizedBox(height: 16),
                        ExpressiveBannerCard(
                          message: _errorMessage!,
                          tone: ExpressiveBannerTone.error,
                        ),
                      ],
                      const SizedBox(height: 24),
                      if (_isSubmitting)
                        const Center(
                          child: Padding(
                            padding: EdgeInsets.symmetric(vertical: 8),
                            child: CircularProgressIndicator(),
                          ),
                        )
                      else
                        Wrap(
                          spacing: 12,
                          runSpacing: 12,
                          alignment: WrapAlignment.end,
                          children: [
                            OutlinedButton(
                              key: const ValueKey('browse_anonymous_button'),
                              onPressed: () => _submit(forceAnonymous: true),
                              child: const Text('Browse anonymously'),
                            ),
                            FilledButton.icon(
                              key: const ValueKey('sign_in_button'),
                              onPressed: () => _submit(forceAnonymous: false),
                              icon: const Icon(Icons.arrow_forward),
                              label: const Text('Sign in'),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildApiKeyGuideCard(ThemeData theme, ColorScheme colors) {
    final hostLabel = _resolvedGuideHostLabel;
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerHigh,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'How to get your $hostLabel API key',
              style: theme.textTheme.labelLarge?.copyWith(
                color: colors.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            _buildGuideStep(
              theme,
              colors,
              '1',
              'Sign in to $hostLabel in your browser.',
            ),
            const SizedBox(height: 8),
            _buildGuideStep(
              theme,
              colors,
              '2',
              'Open Account → My profile → Manage API Keys (or tap the button below).',
            ),
            const SizedBox(height: 8),
            _buildGuideStep(
              theme,
              colors,
              '3',
              'Confirm your password if asked, choose New API Key, name it "e305", and create it.',
            ),
            const SizedBox(height: 8),
            _buildGuideStep(
              theme,
              colors,
              '4',
              'Copy the key and tap Paste in the API Key box above.',
            ),
            const SizedBox(height: 12),
            Text(
              'Keep your API key private — treat it like your password.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.tonalIcon(
                key: const ValueKey('open_api_keys_page_button'),
                onPressed: _isSubmitting ? null : _openApiKeysPage,
                icon: const Icon(Icons.open_in_new_rounded, size: 16),
                label: Text('Open $hostLabel API Keys'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGuideStep(
    ThemeData theme,
    ColorScheme colors,
    String number,
    String text,
  ) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
          child: Material(
            color: colors.primaryContainer,
            shape: const CircleBorder(),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Center(
                widthFactor: 1,
                heightFactor: 1,
                child: Text(
                  number,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.onPrimaryContainer,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: theme.textTheme.bodySmall?.copyWith(color: colors.onSurface),
          ),
        ),
      ],
    );
  }
}
