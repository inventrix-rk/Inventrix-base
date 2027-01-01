# Notifications and reminders

Two mechanisms, both on the device. No Firebase Cloud Messaging or other push
service is used, and nothing about notifications leaves the device.

## Notification centre

- Stored in the local encrypted database: table `app_notifications`
  (schema 18). Preferences and the list of scheduled reminders are in
  `app_settings`. Both stay writable when the licence has expired.
- Open it from the bell on the dashboard or More > Notifications: unread
  count, mark one or all as read, clear, tap to open the related screen.
- Each entry has a deduplication key. A cleared entry is hidden, not deleted,
  so it does not return. Backup, storage and system entries are removed after
  90 days.

| Category | When it is added |
| --- | --- |
| Licence | A licence is installed |
| Licence expiry | 7, 3 and 1 days before, and once after expiry. Never for lifetime |
| Support | Support and updates are active |
| Support expiry | 7, 3 and 1 days before, and once after. The app keeps working |
| Update available / Required update | A newer release this device may install |
| Backup reminder | The interval in Settings has passed since the last exported backup |
| Backup successful / failed | When the backup history records the result |
| Low storage | Less than 500 MB free, at most weekly |
| System | The result of installing an update |

If the app was closed over several thresholds, only the closest one is added.

## Device notifications

Package: `flutter_local_notifications` with `timezone`.

- Scheduled: licence and support expiry (10:00 local time, 7, 3 and 1 days
  before) and the next backup reminder. Shown immediately: a new update.
- Times are scheduled as absolute instants, so a later time-zone change does
  not shift or repeat them. The hour shown then follows the old zone until the
  app next runs and reschedules.
- The schedule is rebuilt at start, on resume, every 15 minutes while running,
  and after a licence, update, backup export or reminder setting change. A
  renewal cancels the old reminders.
- Preferences (More > Notifications > settings): a master switch and one per
  group. They affect device notifications only.

### Android

- Channels: *Licence and support*, *App updates*, *Backup*.
- Permissions: `POST_NOTIFICATIONS` (asked once after activation on
  Android 13+), `RECEIVE_BOOT_COMPLETED` (restores reminders after restart).
- Inexact alarms: no exact-alarm permission; delivery may be some minutes late.
  Some manufacturers' battery savers delay or drop alarms of closed apps.
- Build: `compileSdk` 37 and core library desugaring are enabled.

### Windows

- Toast notifications, also without an MSIX package. Windows has no
  permission prompt; the user can turn them off in system settings.
- Building needs the Visual Studio C++ workload, as for any Flutter Windows
  app.

## Checks to do on real devices

These cannot be automated here.

1. Android 13+: activate, accept the permission prompt.
2. Set a backup interval, confirm a reminder appears at 10:00 the next day
   with the app closed, and again after restarting the phone.
3. Tap a notification with the app closed and open: the right screen opens.
4. Release build: confirm a scheduled reminder still arrives (code shrinking
   can affect the notification plugin).
5. Windows: repeat 2 and 3.

## Tests

- `test/features/notifications/notification_center_test.dart`: rules,
  scheduling, deduplication, preferences, backup results.
- `test/features/notifications/sql_notification_repository_test.dart`: storage
  with an expired licence.
- `test/core/database/migration_test.dart`: upgrade 17 to 18.
