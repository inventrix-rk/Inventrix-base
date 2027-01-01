/// Which events may also alert the device. The notification centre inside the
/// app always records everything.
final class NotificationPreferences {
  /// Creates preferences; everything is on by default.
  const NotificationPreferences({
    this.deviceAlerts = true,
    this.license = true,
    this.support = true,
    this.updates = true,
    this.backup = true,
  });

  /// Master switch for device notifications.
  final bool deviceAlerts;

  /// Licence expiry reminders.
  final bool license;

  /// Support expiry reminders.
  final bool support;

  /// New versions.
  final bool updates;

  /// Backup reminders.
  final bool backup;

  /// Copy with changes.
  NotificationPreferences copyWith({
    bool? deviceAlerts,
    bool? license,
    bool? support,
    bool? updates,
    bool? backup,
  }) => NotificationPreferences(
    deviceAlerts: deviceAlerts ?? this.deviceAlerts,
    license: license ?? this.license,
    support: support ?? this.support,
    updates: updates ?? this.updates,
    backup: backup ?? this.backup,
  );
}
