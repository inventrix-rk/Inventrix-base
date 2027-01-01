import 'package:inventrix/features/backup/domain/services/backup_reminder.dart';
import 'package:inventrix/features/notifications/domain/app_notification.dart';
import 'package:inventrix/features/notifications/domain/notification_ports.dart';
import 'package:license_core/license_core.dart';

/// Days before an end date at which the user is reminded.
const List<int> reminderDays = [7, 3, 1];

/// Screens the reminders lead to.
abstract final class ReminderRoutes {
  static const String license = '/more/license';
  static const String update = '/more/update';
  static const String backup = '/more/backup';
}

/// A device notification to be shown later.
typedef ScheduledReminder = ({DeviceNotification notification, DateTime at});

/// What is due now and what is to be scheduled.
typedef ReminderPlan = ({
  List<AppNotification> due,
  List<ScheduledReminder> scheduled,
});

/// A number for [key] that is the same on every run, as the system needs to
/// replace or cancel a notification.
int notificationId(String key) {
  // FNV-1a, kept within a positive 31-bit integer.
  var hash = 0x811c9dc5;
  for (final unit in key.codeUnits) {
    hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
  }
  return hash & 0x7fffffff;
}

/// 10:00 in the device's time zone on the date [days] before [end]. Built
/// from calendar fields, so a change of clocks does not move the hour.
DateTime reminderTime(DateTime end, int days) {
  final local = end.toLocal();
  return DateTime(local.year, local.month, local.day - days, 10).toUtc();
}

String _date(DateTime value) {
  final d = value.toLocal();
  return '${d.day.toString().padLeft(2, '0')}/'
      '${d.month.toString().padLeft(2, '0')}/${d.year}';
}

String _days(int days) => days == 1 ? '1 day' : '$days days';

/// Reminders for one end date: the closest one already reached is due, the
/// later ones are scheduled.
void _planEnd({
  required DateTime end,
  required DateTime now,
  required String key,
  required NotificationCategory category,
  required String Function(int days) title,
  required String message,
  required String related,
  required List<AppNotification> due,
  required List<ScheduledReminder> scheduled,
}) {
  if (!now.isBefore(end)) {
    return;
  }
  int? reached;
  for (final days in reminderDays) {
    final at = reminderTime(end, days);
    if (at.isAfter(now)) {
      scheduled.add((
        notification: DeviceNotification(
          id: notificationId('$key:$days'),
          channel: NotificationChannel.license,
          title: title(days),
          message: message,
          route: ReminderRoutes.license,
        ),
        at: at,
      ));
    } else if (reached == null || days < reached) {
      reached = days;
    }
  }
  if (reached != null) {
    due.add(
      AppNotification(
        category: category,
        title: title(reached),
        message: message,
        createdAt: now,
        dedupeKey: '$key:$reached',
        relatedId: related,
        route: ReminderRoutes.license,
      ),
    );
  }
}

/// Licence entries: activation, expiry reminders and expiry. A lifetime
/// licence has no expiry, so it gets no expiry reminders.
ReminderPlan planLicense(License? license, DateTime now) {
  final due = <AppNotification>[];
  final scheduled = <ScheduledReminder>[];
  if (license == null) {
    return (due: due, scheduled: scheduled);
  }
  final id = license.licenseId;
  due.add(
    AppNotification(
      category: NotificationCategory.license,
      title: 'Licence active',
      message: license.expiresAt == null
          ? 'Your lifetime licence is active.'
          : 'Your licence is valid until ${_date(license.expiresAt!)}.',
      createdAt: now,
      dedupeKey: 'license:$id:${formatUtc(license.issuedAt)}',
      relatedId: id,
      route: ReminderRoutes.license,
    ),
  );
  final end = license.expiresAt;
  if (end == null) {
    return (due: due, scheduled: scheduled);
  }
  final key = 'license-expiry:$id:${formatUtc(end)}';
  if (!now.isBefore(end)) {
    due.add(
      AppNotification(
        category: NotificationCategory.licenseExpiry,
        title: 'Your licence has expired',
        message:
            'It ended on ${_date(end)}. Your data is safe: you can still '
            'view, export and back it up. Renew to make changes.',
        createdAt: now,
        dedupeKey: '$key:expired',
        relatedId: id,
        route: ReminderRoutes.license,
      ),
    );
  }
  _planEnd(
    end: end,
    now: now,
    key: key,
    category: NotificationCategory.licenseExpiry,
    title: (days) => 'Licence expires in ${_days(days)}',
    message:
        'Your licence ends on ${_date(end)}. Renew to keep making changes.',
    related: id,
    due: due,
    scheduled: scheduled,
  );
  return (due: due, scheduled: scheduled);
}

/// Support and update entitlement. Its end never stops the app.
ReminderPlan planSupport(License? license, DateTime now) {
  final due = <AppNotification>[];
  final scheduled = <ScheduledReminder>[];
  final end = license?.supportEnd;
  if (license == null || end == null) {
    return (due: due, scheduled: scheduled);
  }
  final id = license.licenseId;
  final key = 'support-expiry:$id:${formatUtc(end)}';
  const keeps = 'The app keeps working; support does not deactivate it.';
  if (now.isBefore(end)) {
    due.add(
      AppNotification(
        category: NotificationCategory.support,
        title: 'Support and updates active',
        message: 'Included until ${_date(end)}.',
        createdAt: now,
        dedupeKey: 'support:$id:${formatUtc(end)}',
        relatedId: id,
        route: ReminderRoutes.license,
      ),
    );
  } else {
    due.add(
      AppNotification(
        category: NotificationCategory.supportExpiry,
        title: 'Support and updates have ended',
        message:
            'They ended on ${_date(end)}. $keeps Renew to receive newer '
            'versions.',
        createdAt: now,
        dedupeKey: '$key:expired',
        relatedId: id,
        route: ReminderRoutes.license,
      ),
    );
  }
  _planEnd(
    end: end,
    now: now,
    key: key,
    category: NotificationCategory.supportExpiry,
    title: (days) => 'Support ends in ${_days(days)}',
    message: 'Support and updates end on ${_date(end)}. $keeps',
    related: id,
    due: due,
    scheduled: scheduled,
  );
  return (due: due, scheduled: scheduled);
}

/// Backup reminder, following the interval chosen in the settings (`0` is
/// off) and the last backup that left the app.
ReminderPlan planBackup({
  required int intervalDays,
  required DateTime? lastExportedAt,
  required DateTime now,
}) {
  final due = <AppNotification>[];
  final scheduled = <ScheduledReminder>[];
  if (intervalDays <= 0) {
    return (due: due, scheduled: scheduled);
  }
  const message =
      'Create a backup and share or save it outside the app, so it survives '
      'the loss of this device.';
  final isDue = BackupReminder.isDue(
    reminderDays: intervalDays,
    lastExportedAt: lastExportedAt,
    now: now,
  );
  final DateTime at;
  if (isDue) {
    final interval = Duration(days: intervalDays).inMilliseconds;
    // One entry per elapsed interval, not one per start of the app.
    final period =
        (now.millisecondsSinceEpoch -
            (lastExportedAt?.millisecondsSinceEpoch ?? 0)) ~/
        interval;
    final overdue = lastExportedAt != null && period >= 2;
    due.add(
      AppNotification(
        category: NotificationCategory.backupReminder,
        title: overdue ? 'Backup is overdue' : 'Time to back up',
        message: lastExportedAt == null
            ? 'No backup has left this app yet. $message'
            : 'The last one left the app on ${_date(lastExportedAt)}. $message',
        createdAt: now,
        dedupeKey:
            'backup-due:${lastExportedAt?.millisecondsSinceEpoch ?? 'never'}:'
            '$period',
        route: ReminderRoutes.backup,
        expiresAt: now.add(const Duration(days: 90)),
      ),
    );
    // The next 10:00.
    final today = reminderTime(now, 0);
    at = today.isAfter(now) ? today : reminderTime(now, -1);
  } else {
    at = lastExportedAt!.add(Duration(days: intervalDays)).toUtc();
  }
  scheduled.add((
    notification: DeviceNotification(
      id: notificationId('backup-reminder'),
      channel: NotificationChannel.backup,
      title: 'Time to back up',
      message: message,
      route: ReminderRoutes.backup,
    ),
    at: at,
  ));
  return (due: due, scheduled: scheduled);
}
