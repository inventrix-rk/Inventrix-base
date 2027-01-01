import 'dart:async';
import 'dart:convert';

import 'package:inventrix/features/notifications/domain/app_notification.dart';
import 'package:inventrix/features/notifications/domain/notification_ports.dart';
import 'package:inventrix/features/notifications/domain/notification_preferences.dart';
import 'package:inventrix/features/notifications/domain/reminder_planner.dart';
import 'package:license_core/license_core.dart';

/// What the reminders are computed from, read at the time of a [sync].
typedef ReminderFacts = ({
  License? license,
  int backupIntervalDays,
  DateTime? lastExportedAt,
  ReleaseManifest? update,
  bool updateRequired,
  int? freeBytes,
});

/// Below this much free space the user is warned.
const int lowStorageBytes = 500 * 1024 * 1024;

/// Keeps the notification centre and the scheduled device notifications in
/// step with the licence, support, updates and backups.
///
/// Everything stays on this device. No method throws: a notification problem
/// must never disturb the app.
final class NotificationCenter {
  /// Creates the centre. [triggers] are streams after which it syncs again.
  NotificationCenter({
    required NotificationRepository repository,
    required LocalNotifier notifier,
    required Future<ReminderFacts> Function() facts,
    DateTime Function() now = DateTime.now,
    List<Stream<void>> triggers = const [],
    void Function(Object error, StackTrace stackTrace)? onError,
  }) : _repository = repository,
       _notifier = notifier,
       _facts = facts,
       _now = now,
       _onError = onError {
    _subscriptions = [
      for (final trigger in triggers) trigger.listen((_) => sync()),
    ];
  }

  static const String _preferencesKey = 'notifications.preferences';
  static const String _scheduledKey = 'notifications.scheduled';
  static const String _askedKey = 'notifications.permission_asked';

  final NotificationRepository _repository;
  final LocalNotifier _notifier;
  final Future<ReminderFacts> Function() _facts;
  final DateTime Function() _now;
  final void Function(Object, StackTrace)? _onError;
  late final List<StreamSubscription<void>> _subscriptions;
  final StreamController<void> _changes = StreamController<void>.broadcast();
  Future<void> _queue = Future.value();

  /// Fires when the list or the unread count may have changed.
  Stream<void> get changes => _changes.stream;

  /// The centre, newest first.
  Future<List<AppNotification>> list() => _repository.list();

  /// Unread entries; `0` when they cannot be read.
  Future<int> unreadCount() async {
    try {
      return await _repository.unreadCount();
    } on Object catch (error, stackTrace) {
      _onError?.call(error, stackTrace);
      return 0;
    }
  }

  /// Marks one entry as read.
  Future<void> markRead(int id) => _change(() => _repository.markRead(id));

  /// Marks every entry as read.
  Future<void> markAllRead() => _change(_repository.markAllRead);

  /// Removes one entry for good.
  Future<void> clear(int id) => _change(() => _repository.clear(id));

  /// Stored preferences, or the defaults.
  Future<NotificationPreferences> preferences() async {
    try {
      final text = await _repository.readValue(_preferencesKey);
      if (text != null) {
        final json = jsonDecode(text) as Map<String, Object?>;
        bool on(String key) => json[key] != false;
        return NotificationPreferences(
          deviceAlerts: on('deviceAlerts'),
          license: on('license'),
          support: on('support'),
          updates: on('updates'),
          backup: on('backup'),
        );
      }
    } on Object catch (error, stackTrace) {
      _onError?.call(error, stackTrace);
    }
    return const NotificationPreferences();
  }

  /// Saves the preferences and reschedules accordingly.
  Future<void> savePreferences(NotificationPreferences value) async {
    await _repository.writeValue(
      _preferencesKey,
      jsonEncode({
        'deviceAlerts': value.deviceAlerts,
        'license': value.license,
        'support': value.support,
        'updates': value.updates,
        'backup': value.backup,
      }),
    );
    await sync();
  }

  /// Whether the system lets the app notify.
  Future<bool> permissionGranted() async {
    try {
      return await _notifier.enabled();
    } on Object {
      return false;
    }
  }

  /// Asks for permission, then reschedules.
  Future<bool> requestPermission() async {
    var granted = false;
    try {
      granted = await _notifier.requestPermission();
    } on Object catch (error, stackTrace) {
      _onError?.call(error, stackTrace);
    }
    await sync();
    return granted;
  }

  /// Asks for permission the first time there is something to remind about.
  Future<void> askPermissionOnce() async {
    try {
      if (await _repository.readValue(_askedKey) != null) {
        return;
      }
      if ((await _facts()).license == null) {
        return;
      }
      await _repository.writeValue(_askedKey, 'true');
      if (!await _notifier.enabled()) {
        await requestPermission();
      }
    } on Object catch (error, stackTrace) {
      _onError?.call(error, stackTrace);
    }
  }

  /// Records a finished backup operation. [succeeded] must only be `true`
  /// when the archive was written and verified.
  Future<void> recordBackup({
    required String backupId,
    required bool succeeded,
    String? detail,
  }) => _change(() async {
    final now = _now().toUtc();
    await _repository.addIfNew(
      AppNotification(
        category: succeeded
            ? NotificationCategory.backupSucceeded
            : NotificationCategory.backupFailed,
        title: succeeded ? 'Backup created' : 'Backup failed',
        message: succeeded
            ? 'The backup was written and checked. Save or share it to keep '
                  'a copy outside this device.'
            : detail ?? 'The backup could not be created.',
        createdAt: now,
        dedupeKey: 'backup:$backupId',
        relatedId: backupId,
        route: ReminderRoutes.backup,
        expiresAt: now.add(const Duration(days: 90)),
      ),
    );
  });

  /// Records something about the app itself, once per [key].
  Future<void> recordSystem({
    required String key,
    required String title,
    required String message,
  }) => _change(() async {
    final now = _now().toUtc();
    await _repository.addIfNew(
      AppNotification(
        category: NotificationCategory.system,
        title: title,
        message: message,
        createdAt: now,
        dedupeKey: 'system:$key',
        expiresAt: now.add(const Duration(days: 90)),
      ),
    );
  });

  /// Adds what has become due and brings the scheduled device notifications
  /// up to date. Runs one at a time.
  Future<void> sync() => _change(_sync);

  /// Stops listening.
  Future<void> dispose() async {
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    await _queue;
    await _changes.close();
  }

  Future<void> _change(Future<void> Function() action) =>
      _queue = _queue.then((_) async {
        try {
          await action();
        } on Object catch (error, stackTrace) {
          _onError?.call(error, stackTrace);
        }
        if (!_changes.isClosed) {
          _changes.add(null);
        }
      });

  Future<void> _sync() async {
    final now = _now().toUtc();
    final facts = await _facts();
    final settings = await preferences();
    final license = planLicense(facts.license, now);
    final support = planSupport(facts.license, now);
    final backup = planBackup(
      intervalDays: facts.backupIntervalDays,
      lastExportedAt: facts.lastExportedAt,
      now: now,
    );
    await _repository.purge(now);
    for (final entry in [...license.due, ...support.due, ...backup.due]) {
      await _repository.addIfNew(entry);
    }
    await _addLowStorage(facts.freeBytes, now);
    await _addUpdate(facts, settings, now);
    await _reschedule([
      if (settings.deviceAlerts) ...[
        if (settings.license) ...license.scheduled,
        if (settings.support) ...support.scheduled,
        if (settings.backup) ...backup.scheduled,
      ],
    ], now);
  }

  Future<void> _addLowStorage(int? freeBytes, DateTime now) async {
    if (freeBytes == null || freeBytes >= lowStorageBytes) {
      return;
    }
    // At most once a week.
    final week = now.millisecondsSinceEpoch ~/ Duration.millisecondsPerDay ~/ 7;
    await _repository.addIfNew(
      AppNotification(
        category: NotificationCategory.lowStorage,
        title: 'Storage is almost full',
        message:
            'Only ${freeBytes ~/ (1024 * 1024)} MB is free. Free some space '
            'so that saving and backups keep working.',
        createdAt: now,
        dedupeKey: 'low-storage:$week',
        route: ReminderRoutes.backup,
        expiresAt: now.add(const Duration(days: 90)),
      ),
    );
  }

  Future<void> _addUpdate(
    ReminderFacts facts,
    NotificationPreferences settings,
    DateTime now,
  ) async {
    final release = facts.update;
    if (release == null) {
      return;
    }
    final required = facts.updateRequired;
    final title = required
        ? 'Update ${release.version} is required'
        : 'Version ${release.version} is available';
    final message = required
        ? 'This is a required update. Your data stays available until you '
              'install it.'
        : 'This update is optional. Install it when it suits you.';
    final key =
        'update:${release.releaseId}:${required ? 'required' : 'offer'}';
    final added = await _repository.addIfNew(
      AppNotification(
        category: required
            ? NotificationCategory.mandatoryUpdate
            : NotificationCategory.updateAvailable,
        title: title,
        message: message,
        createdAt: now,
        dedupeKey: key,
        relatedId: release.releaseId,
        route: ReminderRoutes.update,
      ),
    );
    if (added && settings.deviceAlerts && settings.updates) {
      await _notifier.show(
        DeviceNotification(
          id: notificationId(key),
          channel: NotificationChannel.updates,
          title: title,
          message: message,
          route: ReminderRoutes.update,
        ),
      );
    }
  }

  /// Replaces the schedule. What was scheduled before and is no longer wanted
  /// is cancelled; a reminder that already appeared is left alone.
  Future<void> _reschedule(List<ScheduledReminder> wanted, DateTime now) async {
    final before = <int, int>{};
    final text = await _repository.readValue(_scheduledKey);
    if (text != null) {
      try {
        for (final entry
            in (jsonDecode(text) as Map<String, Object?>).entries) {
          before[int.parse(entry.key)] = entry.value! as int;
        }
      } on Object catch (error, stackTrace) {
        _onError?.call(error, stackTrace);
      }
    }
    final ids = {for (final reminder in wanted) reminder.notification.id};
    for (final entry in before.entries) {
      if (!ids.contains(entry.key) &&
          entry.value > now.millisecondsSinceEpoch) {
        await _notifier.cancel(entry.key);
      }
    }
    final after = <String, int>{};
    for (final reminder in wanted) {
      // One that the system refuses must not stop the others.
      try {
        await _notifier.schedule(reminder.notification, reminder.at);
        after['${reminder.notification.id}'] =
            reminder.at.millisecondsSinceEpoch;
      } on Object catch (error, stackTrace) {
        _onError?.call(error, stackTrace);
      }
    }
    await _repository.writeValue(_scheduledKey, jsonEncode(after));
  }
}
