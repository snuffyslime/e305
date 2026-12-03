import 'package:material_ui/material_ui.dart';

import '../../data/posts/search_fork_sessions.dart';
import '../widgets/expressive_ui.dart';

Future<String?> showSavedSearchForksSheet(
  BuildContext context,
  SearchForkSessionRepository repository,
) => showAdaptiveModalSheet<String>(
  context: context,
  maxDialogHeight: 520,
  builder: (_) => _SavedSearchForksSheet(repository),
);

Future<String?> showSearchForkNameDialog(
  BuildContext context, {
  required String title,
  required String actionLabel,
  String? initialName,
}) => showDialog<String>(
  context: context,
  builder: (_) => _SearchForkNameDialog(
    title: title,
    actionLabel: actionLabel,
    initialName: initialName,
  ),
);

enum _SessionAction { rename, delete }

class _SavedSearchForksSheet extends StatelessWidget {
  const _SavedSearchForksSheet(this.repository);

  final SearchForkSessionRepository repository;

  Future<void> _manage(
    BuildContext context,
    SavedSearchForkSession session,
    _SessionAction action,
  ) async {
    try {
      final bool changed;
      switch (action) {
        case _SessionAction.rename:
          final name = await showSearchForkNameDialog(
            context,
            title: 'Rename fork session',
            actionLabel: 'Rename',
            initialName: session.name,
          );
          if (name == null || !context.mounted) return;
          changed = await repository.rename(session.id, name);
        case _SessionAction.delete:
          final confirmed = await confirmExpressiveActionDialog(
            context: context,
            title: 'Delete fork session?',
            message: session.name,
            confirmLabel: 'Delete',
            icon: Icons.delete_outline,
            isDestructive: true,
          );
          if (!confirmed || !context.mounted) return;
          changed = await repository.delete(session.id);
      }
      if (!changed && context.mounted) {
        _showMessage(context, 'This fork session is no longer available.');
      }
    } catch (_) {
      if (context.mounted) {
        _showMessage(context, 'Could not change the fork session.');
      }
    }
  }

  void _showMessage(BuildContext context, String message) {
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      ExpressiveHeaderBar(
        title: 'Saved search forks',
        icon: Icons.bookmarks_outlined,
        trailing: [
          IconButton(
            tooltip: 'Close',
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
      const Divider(height: 1),
      Expanded(
        child: ListenableBuilder(
          listenable: repository,
          builder: (context, _) {
            final sessions = repository.sessions;
            if (sessions.isEmpty) {
              return const SingleChildScrollView(
                padding: EdgeInsets.all(16),
                child: ExpressiveEmptyState(
                  icon: Icons.bookmarks_outlined,
                  title: 'No saved fork sessions.',
                ),
              );
            }
            return ListView.builder(
              itemCount: sessions.length,
              itemBuilder: (context, index) {
                final session = sessions[index];
                return ListTile(
                  key: ValueKey(session.id),
                  title: Text(
                    session.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => Navigator.of(context).pop(session.id),
                  trailing: PopupMenuButton<_SessionAction>(
                    tooltip: 'Manage ${session.name}',
                    onSelected: (action) => _manage(context, session, action),
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: _SessionAction.rename,
                        child: Text('Rename'),
                      ),
                      PopupMenuItem(
                        value: _SessionAction.delete,
                        child: Text('Delete'),
                      ),
                    ],
                  ),
                );
              },
            );
          },
        ),
      ),
    ],
  );
}

class _SearchForkNameDialog extends StatefulWidget {
  const _SearchForkNameDialog({
    required this.title,
    required this.actionLabel,
    required this.initialName,
  });

  final String title;
  final String actionLabel;
  final String? initialName;

  @override
  State<_SearchForkNameDialog> createState() => _SearchForkNameDialogState();
}

class _SearchForkNameDialogState extends State<_SearchForkNameDialog> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.initialName);

  void _submit() {
    if (_form.currentState!.validate()) {
      Navigator.of(context).pop(_name.text.trim());
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExpressiveDialog(
    title: widget.title,
    content: Form(
      key: _form,
      child: TextFormField(
        key: const ValueKey('search_fork_session_name'),
        controller: _name,
        autofocus: true,
        decoration: const InputDecoration(labelText: 'Name'),
        maxLength: 80,
        textInputAction: TextInputAction.done,
        onFieldSubmitted: (_) => _submit(),
        validator: (value) =>
            (value ?? '').trim().isEmpty ? 'Enter a name' : null,
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _submit, child: Text(widget.actionLabel)),
    ],
  );
}
