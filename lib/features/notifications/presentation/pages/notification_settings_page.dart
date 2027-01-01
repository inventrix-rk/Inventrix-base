import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:inventrix/features/notifications/presentation/bloc/notifications_cubit.dart';
import 'package:inventrix/shared/presentation/widgets/app_app_bar.dart';
import 'package:material_ui/material_ui.dart';

/// Which events may alert the device.
class NotificationSettingsPage extends StatelessWidget {
  /// Creates the page.
  const NotificationSettingsPage({required this.cubit, super.key});

  /// The app-wide notification state.
  final NotificationsCubit cubit;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const AppAppBar(title: 'Notification settings'),
      body: BlocBuilder<NotificationsCubit, NotificationsState>(
        bloc: cubit,
        builder: (context, state) {
          final prefs = state.preferences;
          final on = prefs.deviceAlerts;
          return ListView(
            children: [
              if (!state.permissionGranted)
                ListTile(
                  leading: const Icon(Icons.notifications_off_outlined),
                  title: const Text('Notifications are blocked'),
                  subtitle: const Text(
                    'If Allow does nothing, turn notifications on for '
                    'Inventrix in your device settings.',
                  ),
                  trailing: TextButton(
                    onPressed: () => unawaited(cubit.allow()),
                    child: const Text('Allow'),
                  ),
                ),
              SwitchListTile(
                key: const Key('notify_device'),
                title: const Text('Device notifications'),
                subtitle: const Text(
                  'The list inside the app is kept either way.',
                ),
                value: prefs.deviceAlerts,
                onChanged: (v) =>
                    unawaited(cubit.save(prefs.copyWith(deviceAlerts: v))),
              ),
              const Divider(height: 1),
              SwitchListTile(
                title: const Text('Licence expiry'),
                subtitle: const Text('7, 3 and 1 days before'),
                value: prefs.license,
                onChanged: on
                    ? (v) => unawaited(cubit.save(prefs.copyWith(license: v)))
                    : null,
              ),
              SwitchListTile(
                title: const Text('Support expiry'),
                subtitle: const Text('7, 3 and 1 days before'),
                value: prefs.support,
                onChanged: on
                    ? (v) => unawaited(cubit.save(prefs.copyWith(support: v)))
                    : null,
              ),
              SwitchListTile(
                title: const Text('App updates'),
                value: prefs.updates,
                onChanged: on
                    ? (v) => unawaited(cubit.save(prefs.copyWith(updates: v)))
                    : null,
              ),
              SwitchListTile(
                title: const Text('Backup reminders'),
                subtitle: const Text('How often is set under More > Settings.'),
                value: prefs.backup,
                onChanged: on
                    ? (v) => unawaited(cubit.save(prefs.copyWith(backup: v)))
                    : null,
              ),
            ],
          );
        },
      ),
    );
  }
}
