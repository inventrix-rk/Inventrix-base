import 'package:material_ui/material_ui.dart';

/// What the user chose in the "Delete all data" dialog.
enum DeleteAllChoice {
  /// Delete everything now.
  delete,

  /// Open the backup screen first.
  backUp,
}

/// Explains what is deleted and asks the user to type DELETE. Returns `null`
/// if the dialog was cancelled.
Future<DeleteAllChoice?> showDeleteAllDataDialog(BuildContext context) =>
    showDialog<DeleteAllChoice>(
      context: context,
      builder: (_) => const _DeleteAllDataDialog(),
    );

class _DeleteAllDataDialog extends StatefulWidget {
  const _DeleteAllDataDialog();

  @override
  State<_DeleteAllDataDialog> createState() => _DeleteAllDataDialogState();
}

class _DeleteAllDataDialogState extends State<_DeleteAllDataDialog> {
  bool _confirmed = false;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AlertDialog(
      title: const Text('Delete all data?'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'This permanently deletes your company details, products, '
              'parties, invoices, payments, settings, pictures and the '
              'backup copies kept inside the app. It cannot be undone.\n\n'
              'Your licence stays. Backups you saved or shared outside the '
              'app are not touched; you need one of them to get this data '
              'back.',
            ),
            const SizedBox(height: 16),
            TextField(
              key: const Key('delete_all_confirm_field'),
              autocorrect: false,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(
                labelText: 'Type DELETE to confirm',
              ),
              onChanged: (value) => setState(
                () => _confirmed = value.trim().toUpperCase() == 'DELETE',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(DeleteAllChoice.backUp),
          child: const Text('Back up first'),
        ),
        FilledButton(
          key: const Key('delete_all_confirm'),
          style: FilledButton.styleFrom(
            backgroundColor: colors.error,
            foregroundColor: colors.onError,
          ),
          onPressed: _confirmed
              ? () => Navigator.of(context).pop(DeleteAllChoice.delete)
              : null,
          child: const Text('Delete everything'),
        ),
      ],
    );
  }
}
