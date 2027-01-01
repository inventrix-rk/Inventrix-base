import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inventrix/core/database/app_database.dart';
import 'package:inventrix/core/database/license_write_guard.dart';
import 'package:inventrix/features/notifications/data/sql_notification_repository.dart';
import 'package:inventrix/features/notifications/domain/app_notification.dart';

void main() {
  late AppDatabase db;
  late SqlNotificationRepository repository;
  late LicenseWriteGuard guard;

  setUp(() async {
    // Armed with an expired licence: notifications must still be stored.
    guard = LicenseWriteGuard(() => false);
    db = AppDatabase(NativeDatabase.memory().interceptWith(guard));
    await db.initialize();
    guard.arm();
    repository = SqlNotificationRepository(db);
  });

  tearDown(() => db.close());

  AppNotification entry(String key, {DateTime? expiresAt}) => AppNotification(
    category: NotificationCategory.system,
    title: 't',
    message: 'm',
    createdAt: DateTime.utc(2027),
    dedupeKey: key,
    expiresAt: expiresAt,
  );

  test('stores once, reads, marks and clears', () async {
    expect(await repository.addIfNew(entry('a')), isTrue);
    expect(await repository.addIfNew(entry('a')), isFalse);
    await repository.addIfNew(entry('b'));
    expect(await repository.unreadCount(), 2);
    final first = (await repository.list()).first;
    await repository.markRead(first.id);
    expect(await repository.unreadCount(), 1);
    await repository.markAllRead();
    expect(await repository.unreadCount(), 0);
    await repository.clear(first.id);
    expect(await repository.list(), hasLength(1));
    expect(await repository.addIfNew(entry(first.dedupeKey)), isFalse);
  });

  test('purges only what has passed its retention', () async {
    await repository.addIfNew(entry('old', expiresAt: DateTime.utc(2027, 2)));
    await repository.addIfNew(entry('kept'));
    await repository.purge(DateTime.utc(2027, 3));
    expect((await repository.list()).single.dedupeKey, 'kept');
  });

  test('keeps values', () async {
    expect(await repository.readValue('k'), isNull);
    await repository.writeValue('k', '1');
    await repository.writeValue('k', '2');
    expect(await repository.readValue('k'), '2');
  });
}
