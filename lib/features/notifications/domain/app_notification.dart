/// What a notification is about. [name] is stored, so never rename a value.
enum NotificationCategory {
  license('Licence'),
  licenseExpiry('Licence expiry'),
  support('Support'),
  supportExpiry('Support expiry'),
  updateAvailable('Update available'),
  mandatoryUpdate('Required update'),
  backupReminder('Backup reminder'),
  backupSucceeded('Backup successful'),
  backupFailed('Backup failed'),
  lowStorage('Low storage'),
  system('System');

  const NotificationCategory(this.label);

  /// Name shown to the user.
  final String label;
}

/// One entry of the notification centre. Stored only on this device.
final class AppNotification {
  /// Creates a notification.
  const AppNotification({
    required this.category,
    required this.title,
    required this.message,
    required this.createdAt,
    required this.dedupeKey,
    this.id = 0,
    this.read = false,
    this.relatedId,
    this.route,
    this.expiresAt,
  });

  /// Row id; `0` until stored.
  final int id;

  /// What it is about.
  final NotificationCategory category;

  /// One line.
  final String title;

  /// Full text.
  final String message;

  /// When it was added (UTC).
  final DateTime createdAt;

  /// Whether the user has seen it.
  final bool read;

  /// Licence, release or backup it refers to.
  final String? relatedId;

  /// Screen that deals with it.
  final String? route;

  /// A second notification with the same key is never added.
  final String dedupeKey;

  /// When the entry may be removed; `null` keeps it.
  final DateTime? expiresAt;
}
