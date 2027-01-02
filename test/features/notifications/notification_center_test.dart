import 'package:flutter_test/flutter_test.dart';
import 'package:inventrix/core/result/result.dart';
import 'package:inventrix/core/utils/write_statement.dart';
import 'package:inventrix/features/backup/domain/entities/backup_kind.dart';
import 'package:inventrix/features/backup/domain/entities/backup_record.dart';
import 'package:inventrix/features/backup/domain/repositories/backup_history_repository.dart';
import 'package:inventrix/features/notifications/domain/app_notification.dart';
import 'package:inventrix/features/notifications/domain/notification_center.dart';
import 'package:inventrix/features/notifications/domain/notification_ports.dart';
import 'package:inventrix/features/notifications/domain/notification_preferences.dart';
import 'package:inventrix/features/notifications/domain/notifying_repositories.dart';
import 'package:inventrix/features/notifications/domain/reminder_planner.dart';
import 'package:license_core/license_core.dart';

final class _Repository implements NotificationRepository {
  final List<AppNotification> rows = [];
  final Set<String> keys = {};
  final Map<String, String> values = {};
  var _next = 1;

  @override
  Future<bool> addIfNew(AppNotification n) async {
    if (!keys.add(n.dedupeKey)) {
      return false;
    }
    rows.add(_copy(n, id: _next++));
    return true;
  }

  AppNotification _copy(AppNotification n, {int? id, bool? read}) =>
      AppNotification(
        id: id ?? n.id,
        read: read ?? n.read,
        category: n.category,
        title: n.title,
        message: n.message,
        createdAt: n.createdAt,
        dedupeKey: n.dedupeKey,
        relatedId: n.relatedId,
        route: n.route,
        expiresAt: n.expiresAt,
      );

  @override
  Future<List<AppNotification>> list() async => rows.reversed.toList();

  @override
  Future<int> unreadCount() async => rows.where((n) => !n.read).length;

  @override
  Future<void> markRead(int id) async {
    final i = rows.indexWhere((n) => n.id == id);
    rows[i] = _copy(rows[i], read: true);
  }

  @override
  Future<void> markAllRead() async {
    for (var i = 0; i < rows.length; i++) {
      rows[i] = _copy(rows[i], read: true);
    }
  }

  @override
  Future<void> clear(int id) async => rows.removeWhere((n) => n.id == id);

  @override
  Future<void> purge(DateTime now) async {}

  @override
  Future<String?> readValue(String key) async => values[key];

  @override
  Future<void> writeValue(String key, String value) async =>
      values[key] = value;
}

final class _Notifier implements LocalNotifier {
  final Map<int, ({DeviceNotification notification, DateTime at})> pending = {};
  final List<DeviceNotification> shown = [];
  final List<int> cancelled = [];
  var allowed = false;
  var requests = 0;

  @override
  Future<bool> enabled() async => allowed;

  @override
  Future<bool> requestPermission() async {
    requests++;
    return allowed = true;
  }

  @override
  Future<void> show(DeviceNotification n) async => shown.add(n);

  @override
  Future<void> schedule(DeviceNotification n, DateTime at) async =>
      pending[n.id] = (notification: n, at: at);

  @override
  Future<void> cancel(int id) async {
    cancelled.add(id);
    pending.remove(id);
  }

  @override
  Future<void> cancelAll() async => pending.clear();
}

License _license({
  LicenseType type = LicenseType.yearly,
  DateTime? start,
  DateTime? supportEnd,
}) {
  final from = start ?? DateTime.utc(2027, 1, 10, 12);
  return License(
    licenseId: 'L1',
    customerId: 'C1',
    customerName: 'Shop',
    type: type,
    platform: LicensePlatform.android,
    devicePublicKeyHash: 'd',
    issuedAt: from,
    startsAt: from,
    expiresAt: expiryFor(type, from),
    supportStart: supportEnd == null ? null : from,
    supportEnd: supportEnd,
    signingKeyId: 'k',
  );
}

final _release = ReleaseManifest(
  releaseId: 'r2',
  version: '1.1.0',
  platform: LicensePlatform.android,
  buildNumber: 3,
  fileName: 'a.apk',
  sizeBytes: 1,
  sha256: 'a' * 64,
  minimumSupportedVersion: '1.0.0',
  releasedAt: DateTime.utc(2027),
  notes: '',
  channel: 'stable',
);

void main() {
  late _Repository repository;
  late _Notifier notifier;
  late DateTime now;
  License? license;
  var interval = 0;
  DateTime? exported;
  ReleaseManifest? update;
  var required = false;
  int? free;

  NotificationCenter center() => NotificationCenter(
    repository: repository,
    notifier: notifier,
    now: () => now,
    onError: (error, stack) => Error.throwWithStackTrace(error, stack),
    facts: () async => (
      license: license,
      backupIntervalDays: interval,
      lastExportedAt: exported,
      update: update,
      updateRequired: required,
      freeBytes: free,
    ),
  );

  setUp(() {
    repository = _Repository();
    notifier = _Notifier();
    now = DateTime.utc(2027, 1, 11);
    license = null;
    interval = 0;
    exported = null;
    update = null;
    required = false;
    free = null;
  });

  Iterable<AppNotification> of(NotificationCategory category) =>
      repository.rows.where((n) => n.category == category);

  test('schedules 7, 3 and 1 days before expiry, once', () async {
    license = _license();
    final subject = center();
    await subject.sync();
    await subject.sync();
    expect(notifier.pending, hasLength(3));
    final end = license!.expiresAt!;
    final dates = [for (final p in notifier.pending.values) p.at.toLocal()]
      ..sort();
    expect([for (final d in dates) d.hour], [10, 10, 10]);
    expect(dates.first, reminderTime(end, 7).toLocal());
    expect(dates.last, reminderTime(end, 1).toLocal());
    expect(repository.rows, hasLength(1));
    expect(of(NotificationCategory.license), hasLength(1));
  });

  test('only the closest reached reminder is added', () async {
    license = _license();
    now = license!.expiresAt!.subtract(const Duration(days: 2));
    final subject = center();
    await subject.sync();
    await subject.sync();
    final due = of(NotificationCategory.licenseExpiry).toList();
    expect(due, hasLength(1));
    expect(due.single.title, 'Licence expires in 3 days');
    expect(notifier.pending, hasLength(1));
  });

  test('reports expiry once', () async {
    license = _license();
    now = license!.expiresAt!.add(const Duration(days: 1));
    final subject = center();
    await subject.sync();
    await subject.sync();
    expect(
      of(NotificationCategory.licenseExpiry).single.title,
      'Your licence has expired',
    );
    expect(notifier.pending, isEmpty);
  });

  test('a lifetime licence has no expiry reminders', () async {
    license = _license(type: LicenseType.lifetime);
    now = DateTime.utc(2050);
    await center().sync();
    expect(of(NotificationCategory.licenseExpiry), isEmpty);
    expect(notifier.pending, isEmpty);
  });

  test('support reminders say the app keeps working', () async {
    license = _license(
      type: LicenseType.lifetime,
      supportEnd: DateTime.utc(2028, 1, 10),
    );
    now = DateTime.utc(2028, 1, 9, 12);
    await center().sync();
    final reminder = of(NotificationCategory.supportExpiry).single;
    expect(reminder.title, 'Support ends in 1 day');
    expect(reminder.message, contains('does not deactivate'));
  });

  test('a renewal replaces the old schedule', () async {
    license = _license(type: LicenseType.monthly);
    final subject = center();
    await subject.sync();
    final old = notifier.pending.keys.toList()..sort();
    license = _license(type: LicenseType.yearly);
    await subject.sync();
    expect(notifier.cancelled..sort(), old);
    expect(notifier.pending.keys.where(old.contains), isEmpty);
    expect(notifier.pending, hasLength(3));
  });

  test('a reminder that already fired is not cancelled', () async {
    license = _license();
    final subject = center();
    await subject.sync();
    now = license!.expiresAt!.subtract(const Duration(days: 5));
    await subject.sync();
    expect(notifier.cancelled, isEmpty);
  });

  test('preferences stop device alerts but not the centre', () async {
    license = _license();
    final subject = center();
    await subject.sync();
    await subject.savePreferences(
      const NotificationPreferences(deviceAlerts: false),
    );
    expect(notifier.pending, isEmpty);
    update = _release;
    await subject.sync();
    expect(notifier.shown, isEmpty);
    expect(of(NotificationCategory.updateAvailable), hasLength(1));
    expect((await subject.preferences()).deviceAlerts, isFalse);
  });

  test('announces an update once, and again when it turns required', () async {
    update = _release;
    final subject = center();
    await subject.sync();
    await subject.sync();
    expect(notifier.shown, hasLength(1));
    expect(
      of(NotificationCategory.updateAvailable).single.message,
      contains('optional'),
    );
    required = true;
    await subject.sync();
    expect(of(NotificationCategory.mandatoryUpdate), hasLength(1));
    expect(notifier.shown, hasLength(2));
    expect(notifier.shown.last.route, ReminderRoutes.update);
  });

  test('a cleared notification does not come back', () async {
    update = _release;
    final subject = center();
    await subject.sync();
    await subject.clear(repository.rows.single.id);
    await subject.sync();
    expect(repository.rows, isEmpty);
    expect(notifier.shown, hasLength(1));
  });

  test('reminds about backups and reschedules after an export', () async {
    interval = 7;
    final subject = center();
    await subject.sync();
    await subject.sync();
    expect(of(NotificationCategory.backupReminder), hasLength(1));
    expect(notifier.pending.values.single.at.isAfter(now), isTrue);
    exported = now;
    await subject.sync();
    expect(notifier.pending.values.single.at, now.add(const Duration(days: 7)));
    expect(of(NotificationCategory.backupReminder), hasLength(1));
    now = now.add(const Duration(days: 15));
    await subject.sync();
    expect(
      of(NotificationCategory.backupReminder).last.title,
      'Backup is overdue',
    );
  });

  test('reports backup results only as the history records them', () async {
    final subject = center();
    final history = NotifyingBackupHistory(_History(), () => subject);
    BackupRecord record(String id, BackupKind kind, BackupOutcome outcome) =>
        BackupRecord(
          id: id,
          kind: kind,
          fileName: 'f',
          sizeBytes: 1,
          schemaVersion: 18,
          appVersion: '1',
          outcome: outcome,
          createdAt: now,
        );
    await history.add(record('a', BackupKind.backup, BackupOutcome.success));
    await history.add(record('b', BackupKind.backup, BackupOutcome.failed));
    await history.add(record('c', BackupKind.safety, BackupOutcome.success));
    await history.add(record('d', BackupKind.restore, BackupOutcome.success));
    await subject.sync();
    expect(of(NotificationCategory.backupSucceeded).single.relatedId, 'a');
    expect(of(NotificationCategory.backupFailed).single.relatedId, 'b');
    expect(repository.rows, hasLength(2));
  });

  test('warns about low storage once a week', () async {
    free = 10 * 1024 * 1024;
    final subject = center();
    await subject.sync();
    await subject.sync();
    expect(of(NotificationCategory.lowStorage), hasLength(1));
  });

  test('asks for permission once, after activation', () async {
    final subject = center();
    await subject.askPermissionOnce();
    expect(notifier.requests, 0);
    license = _license();
    await subject.askPermissionOnce();
    notifier.allowed = false;
    await subject.askPermissionOnce();
    expect(notifier.requests, 1);
  });

  test('unread count and read state', () async {
    interval = 7;
    update = _release;
    final subject = center();
    await subject.sync();
    expect(await subject.unreadCount(), 2);
    await subject.markRead(repository.rows.first.id);
    expect(await subject.unreadCount(), 1);
    await subject.markAllRead();
    expect(await subject.unreadCount(), 0);
  });

  test('a failing store never throws', () async {
    final errors = <Object>[];
    final subject = NotificationCenter(
      repository: repository,
      notifier: notifier,
      onError: (error, stack) => errors.add(error),
      facts: () async => throw StateError('closed'),
    );
    await subject.sync();
    expect(errors, hasLength(1));
  });

  test('notifications stay writable without a licence', () {
    expect(
      changesBusinessData('INSERT INTO app_notifications (title) VALUES (?)'),
      isFalse,
    );
    expect(changesBusinessData('INSERT INTO products VALUES (?)'), isTrue);
  });
}

final class _History implements BackupHistoryRepository {
  @override
  Future<Result<void>> add(BackupRecord record) async =>
      const Result.success(null);

  @override
  Future<Result<List<BackupRecord>>> list() async => const Result.success([]);

  @override
  Future<Result<BackupRecord>> getById(String id) => throw UnimplementedError();

  @override
  Future<Result<void>> markExported(String id, DateTime at) async =>
      const Result.success(null);

  @override
  Future<Result<void>> clearStoredPath(String id) async =>
      const Result.success(null);
}
