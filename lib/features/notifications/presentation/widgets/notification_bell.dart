import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:inventrix/app/router/route_paths.dart';
import 'package:inventrix/features/notifications/presentation/bloc/notifications_cubit.dart';
import 'package:inventrix/shared/presentation/widgets/app_icon_button.dart';
import 'package:material_ui/material_ui.dart';

/// App bar button with the unread count.
class NotificationBell extends StatelessWidget {
  /// Creates the button.
  const NotificationBell({required this.cubit, super.key});

  /// The app-wide notification state.
  final NotificationsCubit cubit;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<NotificationsCubit, NotificationsState>(
      bloc: cubit,
      builder: (context, state) => Badge(
        isLabelVisible: state.unread > 0,
        label: Text(state.unread > 99 ? '99+' : '${state.unread}'),
        offset: const Offset(-4, 4),
        child: AppIconButton(
          key: const Key('notifications_bell'),
          tooltip: state.unread == 0
              ? 'Notifications'
              : 'Notifications, ${state.unread} unread',
          icon: Icons.notifications_outlined,
          onPressed: () => context.push(RoutePaths.notifications),
        ),
      ),
    );
  }
}
