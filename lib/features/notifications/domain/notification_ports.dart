import 'package:inventrix/features/notifications/domain/app_notification.dart';

/// Storage of the notification centre, in the local database.
abstract interface class NotificationRepository {
  /// Stores [notification] unless its key was ever stored. Returns whether it
  /// was added; a cleared notification does not come back.
  Future<bool> addIfNew(AppNotification notification);

  /// Notifications that were not cleared, newest first.
  Future<List<AppNotification>> list();

  /// How many of them are unread.
  Future<int> unreadCount();

  /// Marks one as read.
  Future<void> markRead(int id);

  /// Marks all as read.
  Future<void> markAllRead();

  /// Hides one for good.
  Future<void> clear(int id);

  /// Removes entries whose retention ended before [now].
  Future<void> purge(DateTime now);

  /// A small value kept with the notification data, or `null`.
  Future<String?> readValue(String key);

  /// Stores such a value.
  Future<void> writeValue(String key, String value);
}

/// Device notifications shown by the operating system.
abstract interface class LocalNotifier {
  /// Whether the system currently lets the app notify.
  Future<bool> enabled();

  /// Asks the user for permission where the system requires it.
  Future<bool> requestPermission();

  /// Shows a notification now.
  Future<void> show(DeviceNotification notification);

  /// Shows a notification at [at]; replaces one with the same id.
  Future<void> schedule(DeviceNotification notification, DateTime at);

  /// Removes a scheduled or shown notification.
  Future<void> cancel(int id);

  /// Removes every notification of the app.
  Future<void> cancelAll();
}

/// Groups of device notifications (Android channels).
enum NotificationChannel {
  license('license', 'Licence and support'),
  updates('updates', 'App updates'),
  backup('backup', 'Backup');

  const NotificationChannel(this.id, this.label);

  /// Stable channel id.
  final String id;

  /// Name shown in system settings.
  final String label;
}

/// A notification handed to the operating system.
final class DeviceNotification {
  /// Creates one.
  const DeviceNotification({
    required this.id,
    required this.channel,
    required this.title,
    required this.message,
    required this.route,
  });

  /// Replaces and cancels by this number.
  final int id;

  /// Android channel.
  final NotificationChannel channel;

  /// One line.
  final String title;

  /// Full text.
  final String message;

  /// Screen opened when it is tapped.
  final String route;
}
