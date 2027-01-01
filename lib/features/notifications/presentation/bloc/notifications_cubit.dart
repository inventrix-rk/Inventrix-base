import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:inventrix/features/notifications/domain/app_notification.dart';
import 'package:inventrix/features/notifications/domain/notification_center.dart';
import 'package:inventrix/features/notifications/domain/notification_preferences.dart';

/// What the notification screens and the unread badge show.
final class NotificationsState {
  /// Creates a state.
  const NotificationsState({
    this.items = const [],
    this.unread = 0,
    this.preferences = const NotificationPreferences(),
    this.permissionGranted = true,
    this.loading = true,
    this.failed = false,
  });

  /// Entries, newest first.
  final List<AppNotification> items;

  /// Unread count.
  final int unread;

  /// Device notification choices.
  final NotificationPreferences preferences;

  /// Whether the system lets the app notify.
  final bool permissionGranted;

  /// Before the first read.
  final bool loading;

  /// The list could not be read.
  final bool failed;
}

/// Follows the notification centre for the screens.
final class NotificationsCubit extends Cubit<NotificationsState> {
  /// Creates the cubit and reads the centre.
  NotificationsCubit(this._center) : super(const NotificationsState()) {
    _changes = _center.changes.listen((_) => unawaited(load()));
    unawaited(load());
  }

  final NotificationCenter _center;
  late final StreamSubscription<void> _changes;

  /// Reads everything again.
  Future<void> load() async {
    try {
      final items = await _center.list();
      final preferences = await _center.preferences();
      final granted = await _center.permissionGranted();
      if (isClosed) {
        return;
      }
      emit(
        NotificationsState(
          items: items,
          unread: items.where((n) => !n.read).length,
          preferences: preferences,
          permissionGranted: granted,
          loading: false,
        ),
      );
    } on Object {
      if (!isClosed) {
        emit(const NotificationsState(loading: false, failed: true));
      }
    }
  }

  /// Checks for newly due reminders.
  Future<void> refresh() => _center.sync();

  /// Marks one as read.
  Future<void> markRead(AppNotification n) => _center.markRead(n.id);

  /// Marks all as read.
  Future<void> markAllRead() => _center.markAllRead();

  /// Removes one.
  Future<void> clear(AppNotification n) => _center.clear(n.id);

  /// Saves device notification choices.
  Future<void> save(NotificationPreferences preferences) async {
    await _center.savePreferences(preferences);
    await load();
  }

  /// Asks the system for permission.
  Future<void> allow() async {
    await _center.requestPermission();
    await load();
  }

  @override
  Future<void> close() async {
    await _changes.cancel();
    return super.close();
  }
}
