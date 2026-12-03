import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';

import '../../../../core/auth/auth_providers.dart';
import '../../../../core/config/cloud_config.dart';
import '../../../backup/data/cloud_backup_service.dart';
import '../../../subscription/domain/cloud_plus_service.dart';
import '../../../subscription/presentation/controllers/cloud_plus_controller.dart';

class AccountCloudCard extends ConsumerWidget {
  const AccountCloudCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authUserProvider).value;
    final state = ref.watch(cloudPlusProvider);
    final monthly = state.products[CloudPlusService.monthlyProductId];
    final yearly = state.products[CloudPlusService.yearlyProductId];
    final active = state.entitlement.active;

    Future<void> run(Future<String> Function() action) async {
      try {
        final message = await action();
        if (context.mounted)
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(message)));
      } catch (error) {
        if (context.mounted)
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('$error')));
      }
    }

    return Card(
      child: Column(
        children: [
          ListTile(
            leading: CircleAvatar(
              child: Icon(
                user == null
                    ? Icons.person_outline
                    : Icons.verified_user_outlined,
              ),
            ),
            title: Text(
              user == null
                  ? 'Guest — local device only'
                  : user.email ?? 'Google account',
            ),
            subtitle: Text(
              user == null
                  ? 'Local .bin backup is available. Sign in for subscription and cloud backup.'
                  : active
                  ? 'Cloud Plus active • no ads • automatic daily backup'
                  : 'Signed in • choose a plan to enable cloud backup and remove ads',
            ),
          ),
          if (user == null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: FilledButton.icon(
                onPressed: CloudConfig.hasGoogle
                    ? () async {
                        try {
                          await ref
                              .read(authRepositoryProvider)
                              .signInWithGoogle();
                        } catch (error) {
                          if (context.mounted)
                            ScaffoldMessenger.of(
                              context,
                            ).showSnackBar(SnackBar(content: Text('$error')));
                        }
                      }
                    : null,
                icon: const Icon(Icons.login),
                label: Text(
                  CloudConfig.hasGoogle
                      ? 'Continue with Google'
                      : 'Google sign-in needs build configuration',
                ),
              ),
            )
          else ...[
            if (!active) ...[
              const Divider(height: 1),
              ListTile(
                title: const Text('Monthly Cloud Plus'),
                subtitle: const Text(r'$0.99/month • cloud backup • no ads'),
                trailing: FilledButton(
                  onPressed: state.loading
                      ? null
                      : () => ref
                            .read(cloudPlusProvider.notifier)
                            .buy(CloudPlusService.monthlyProductId),
                  child: Text(monthly?.price ?? r'$0.99'),
                ),
              ),
              ListTile(
                title: const Text('Yearly Cloud Plus'),
                subtitle: const Text(r'$6.99/year • cloud backup • no ads'),
                trailing: FilledButton(
                  onPressed: state.loading
                      ? null
                      : () => ref
                            .read(cloudPlusProvider.notifier)
                            .buy(CloudPlusService.yearlyProductId),
                  child: Text(yearly?.price ?? r'$6.99'),
                ),
              ),
              TextButton.icon(
                onPressed: state.loading
                    ? null
                    : () => ref.read(cloudPlusProvider.notifier).restore(),
                icon: const Icon(Icons.restore),
                label: const Text('Restore Google Play subscription'),
              ),
            ] else ...[
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.cloud_upload_outlined),
                title: const Text('Back up now'),
                subtitle: const Text(
                  'Uploads one compressed ZIP to your private Supabase folder',
                ),
                onTap: () =>
                    run(ref.read(favoriteDuaCloudBackupProvider).upload),
              ),
              ListTile(
                leading: const Icon(Icons.cloud_download_outlined),
                title: const Text('Restore cloud backup'),
                subtitle: const Text('Replaces local data with the cloud ZIP'),
                onTap: () async {
                  final confirmed = await showDialog<bool>(
                    context: context,
                    builder: (dialogContext) => AlertDialog(
                      title: const Text('Restore cloud backup?'),
                      content: const Text(
                        'Your current local Favorite Dua database and files will be replaced. A safety copy is kept on the device.',
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(dialogContext, false),
                          child: const Text('Cancel'),
                        ),
                        FilledButton(
                          onPressed: () => Navigator.pop(dialogContext, true),
                          child: const Text('Restore'),
                        ),
                      ],
                    ),
                  );
                  if (confirmed == true && context.mounted) {
                    final restore = ref
                        .read(favoriteDuaCloudBackupProvider)
                        .restore;
                    await showDialog<void>(
                      context: context,
                      barrierDismissible: false,
                      builder: (_) =>
                          _CloudRestoreProgressDialog(restore: restore),
                    );
                  }
                },
              ),
            ],
            const Divider(height: 1),
            TextButton.icon(
              onPressed: () => ref.read(authRepositoryProvider).signOut(),
              icon: const Icon(Icons.logout),
              label: const Text('Sign out'),
            ),
          ],
          if (state.loading) const LinearProgressIndicator(),
          if (state.message != null)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(state.message!),
            ),
        ],
      ),
    );
  }
}

class _CloudRestoreProgressDialog extends StatefulWidget {
  const _CloudRestoreProgressDialog({required this.restore});

  final Future<String> Function({ValueChanged<String>? onProgress}) restore;

  @override
  State<_CloudRestoreProgressDialog> createState() =>
      _CloudRestoreProgressDialogState();
}

class _CloudRestoreProgressDialogState
    extends State<_CloudRestoreProgressDialog> {
  String? _result;
  Object? _error;
  String _progress = 'Starting restore…';

  @override
  void initState() {
    super.initState();
    _restore();
  }

  Future<void> _restore() async {
    try {
      final result = await widget.restore(
        onProgress: (message) {
          if (mounted) setState(() => _progress = message);
        },
      );
      if (mounted) setState(() => _result = result);
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final complete = _result != null || _error != null;
    return PopScope(
      canPop: complete,
      child: AlertDialog(
        title: Text(
          _error != null
              ? 'Restore failed'
              : _result != null
              ? 'Restore complete'
              : 'Restoring cloud backup…',
        ),
        content: complete
            ? Text(_error != null ? '$_error' : _result!)
            : Row(
                children: [
                  const CircularProgressIndicator(),
                  const SizedBox(width: 20),
                  Expanded(child: Text(_progress)),
                ],
              ),
        actions: complete
            ? [
                FilledButton(
                  onPressed: _result != null
                      ? SystemNavigator.pop
                      : () => Navigator.pop(context),
                  child: Text(_result != null ? 'Close app' : 'Done'),
                ),
              ]
            : null,
      ),
    );
  }
}
