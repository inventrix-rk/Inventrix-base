import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:inventrix/app/router/route_paths.dart';
import 'package:inventrix/features/notifications/domain/app_notification.dart';
import 'package:inventrix/features/notifications/presentation/bloc/notifications_cubit.dart';
import 'package:inventrix/shared/presentation/widgets/app_app_bar.dart';
import 'package:inventrix/shared/presentation/widgets/app_icon_button.dart';
import 'package:inventrix/shared/presentation/widgets/empty_state.dart';
import 'package:material_ui/material_ui.dart';

IconData _icon(NotificationCategory category) => switch (category) {
  NotificationCategory.license => Icons.verified_user_outlined,
  NotificationCategory.licenseExpiry => Icons.event_busy_outlined,
  NotificationCategory.support => Icons.support_agent_outlined,
  NotificationCategory.supportExpiry => Icons.support_agent_outlined,
  NotificationCategory.updateAvailable => Icons.system_update_outlined,
  NotificationCategory.mandatoryUpdate => Icons.priority_high,
  NotificationCategory.backupReminder => Icons.backup_outlined,
  NotificationCategory.backupSucceeded => Icons.check_circle_outline,
  NotificationCategory.backupFailed => Icons.error_outline,
  NotificationCategory.lowStorage => Icons.sd_card_alert_outlined,
  NotificationCategory.system => Icons.info_outline,
};

String _when(DateTime value) {
  final d = value.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)}/${d.year} '
      '${two(d.hour)}:${two(d.minute)}';
}

/// The notification centre.
class NotificationsPage extends StatefulWidget {
  /// Creates the page.
  const NotificationsPage({required this.cubit, super.key});

  /// The app-wide notification state.
  final NotificationsCubit cubit;

  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage> {
  @override
  void initState() {
    super.initState();
    unawaited(widget.cubit.refresh());
  }

  Future<void> _open(AppNotification n) async {
    final router = GoRouter.of(context);
    if (!n.read) {
      await widget.cubit.markRead(n);
    }
    final route = n.route;
    if (route != null) {
      unawaited(router.push(route));
    }
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<NotificationsCubit, NotificationsState>(
      bloc: widget.cubit,
      builder: (context, state) => Scaffold(
        appBar: AppAppBar(
          title: 'Notifications',
          actions: [
            AppIconButton(
              key: const Key('notifications_mark_all'),
              tooltip: 'Mark all as read',
              icon: Icons.done_all,
              onPressed: state.unread == 0
                  ? null
                  : () => unawaited(widget.cubit.markAllRead()),
            ),
            AppIconButton(
              key: const Key('notifications_preferences'),
              tooltip: 'Notification settings',
              icon: Icons.tune,
              onPressed: () => context.push(RoutePaths.notificationSettings),
            ),
          ],
        ),
        body: _body(context, state),
      ),
    );
  }

  Widget _body(BuildContext context, NotificationsState state) {
    if (state.loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (state.failed) {
      return EmptyState(
        icon: Icons.error_outline,
        title: 'Notifications could not be read',
        action: FilledButton(
          onPressed: () => unawaited(widget.cubit.load()),
          child: const Text('Try again'),
        ),
      );
    }
    if (state.items.isEmpty) {
      return const EmptyState(
        icon: Icons.notifications_none,
        title: 'No notifications',
        message: 'Licence, support, update and backup reminders appear here.',
      );
    }
    final unreadStyle = Theme.of(
      context,
    ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700);
    return ListView.separated(
      itemCount: state.items.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final n = state.items[index];
        return ListTile(
          key: Key('notification_${n.id}'),
          isThreeLine: true,
          leading: Icon(_icon(n.category)),
          title: Text(
            n.title,
            style: n.read ? null : unreadStyle,
            semanticsLabel: n.read ? n.title : 'Unread: ${n.title}',
          ),
          subtitle: Text('${n.message}\n${_when(n.createdAt)}'),
          trailing: AppIconButton(
            tooltip: 'Clear',
            icon: Icons.close,
            onPressed: () => unawaited(widget.cubit.clear(n)),
          ),
          onTap: () => unawaited(_open(n)),
        );
      },
    );
  }
}
