import 'package:material_ui/material_ui.dart';

import '../../data/accounts/account_repository.dart';
import '../../data/api/e621_api_client.dart';
import '../widgets/cached_post_image.dart';
import '../widgets/expressive_ui.dart';
import 'account_setup_screen.dart';

/// Opens the account switcher sheet where users can switch, add, or remove accounts.
Future<void> showAccountSwitcherSheet({
  required BuildContext context,
  required AccountRepository accountRepository,
  required E621ApiClient apiClient,
}) {
  return showAdaptiveModalSheet<void>(
    context: context,
    bottomSheetHeightFactor: null,
    builder: (sheetContext) {
      return _AccountSwitcherContent(
        accountRepository: accountRepository,
        apiClient: apiClient,
      );
    },
  );
}

class _AccountSwitcherContent extends StatelessWidget {
  const _AccountSwitcherContent({
    required this.accountRepository,
    required this.apiClient,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: ListenableBuilder(
        listenable: accountRepository,
        builder: (context, _) {
          final accounts = accountRepository.accounts;
          final activeId = accountRepository.activeAccount?.id;

          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ExpressiveHeaderBar(
                icon: Icons.switch_account_outlined,
                title: 'Accounts',
                trailing: [
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const Divider(height: 1),
              if (accounts.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: ExpressiveEmptyState(
                    icon: Icons.person_outline,
                    title: 'No saved accounts yet.',
                  ),
                )
              else
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    itemCount: accounts.length,
                    itemBuilder: (context, index) {
                      final account = accounts[index];
                      final isActive = account.id == activeId;
                      final avatarUrl = account.avatarUrl;
                      return ListTile(
                        leading: CircleAvatar(
                          radius: 18,
                          backgroundColor: theme.colorScheme.primaryContainer,
                          child: avatarUrl != null && avatarUrl.isNotEmpty
                              ? ClipOval(
                                  child: SizedBox.square(
                                    dimension: 36,
                                    child: CachedPostImage(
                                      url: avatarUrl,
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, _, _) => Icon(
                                        Icons.person_outline,
                                        size: 20,
                                        color: theme
                                            .colorScheme
                                            .onPrimaryContainer,
                                      ),
                                    ),
                                  ),
                                )
                              : Icon(
                                  account.isAnonymous
                                      ? Icons.visibility_outlined
                                      : Icons.person_outline,
                                  size: 20,
                                  color: theme.colorScheme.onPrimaryContainer,
                                ),
                        ),
                        title: Text(account.displayLabel),
                        subtitle: Text(
                          account.isAnonymous ? 'Anonymous' : account.host,
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (isActive)
                              Icon(
                                Icons.check,
                                color: theme.colorScheme.primary,
                              ),
                            IconButton(
                              key: ValueKey('delete_account_${account.id}'),
                              tooltip: 'Remove account',
                              onPressed: () async {
                                final confirmed =
                                    await confirmExpressiveActionDialog(
                                      context: context,
                                      title: 'Remove account?',
                                      message:
                                          'Remove "${account.displayLabel}" from this device?',
                                      confirmLabel: 'Remove',
                                      icon: Icons.delete_outline_rounded,
                                      isDestructive: true,
                                      confirmKey: const ValueKey(
                                        'confirm_delete_account_button',
                                      ),
                                    );
                                if (!confirmed || !context.mounted) {
                                  return;
                                }
                                await accountRepository.remove(account.id);
                                if (accountRepository.accounts.isEmpty &&
                                    context.mounted) {
                                  Navigator.of(context).pop();
                                }
                              },
                              icon: const Icon(Icons.delete_outline),
                            ),
                          ],
                        ),
                        onTap: () async {
                          await accountRepository.activate(account.id);
                          if (context.mounted) {
                            Navigator.of(context).pop();
                          }
                        },
                      );
                    },
                  ),
                ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                child: FilledButton.tonalIcon(
                  key: const ValueKey('add_account_button'),
                  onPressed: () {
                    final navigator = Navigator.of(context);
                    navigator.pop();
                    navigator.push(
                      MaterialPageRoute<void>(
                        builder: (_) => AccountSetupScreen(
                          accountRepository: accountRepository,
                          apiClient: apiClient,
                          allowCancel: true,
                        ),
                      ),
                    );
                  },
                  icon: const Icon(Icons.add),
                  label: const Text('Add account'),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
