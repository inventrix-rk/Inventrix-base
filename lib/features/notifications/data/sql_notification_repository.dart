import 'package:drift/drift.dart';
import 'package:inventrix/core/database/app_database.dart';
import 'package:inventrix/features/notifications/domain/app_notification.dart';
import 'package:inventrix/features/notifications/domain/notification_ports.dart';

/// The `app_notifications` table (created by migration 18). Small values go
/// to `app_settings`. Both stay writable without a licence, so reminders work
/// when they matter most.
final class SqlNotificationRepository implements NotificationRepository {
  /// Creates the repository.
  const SqlNotificationRepository(this._db);

  final AppDatabase _db;

  @override
  Future<bool> addIfNew(AppNotification n) async {
    final existing = await _db
        .customSelect(
          'SELECT 1 FROM app_notifications WHERE dedupe_key = ?',
          variables: [Variable<String>(n.dedupeKey)],
        )
        .get();
    if (existing.isNotEmpty) {
      return false;
    }
    await _db.customStatement(
      'INSERT OR IGNORE INTO app_notifications (category, title, message, '
      'created_at, dedupe_key, related_id, route, expires_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
      [
        n.category.name,
        n.title,
        n.message,
        n.createdAt.toUtc().millisecondsSinceEpoch,
        n.dedupeKey,
        n.relatedId,
        n.route,
        n.expiresAt?.toUtc().millisecondsSinceEpoch,
      ],
    );
    return true;
  }

  @override
  Future<List<AppNotification>> list() async {
    final rows = await _db
        .customSelect(
          'SELECT * FROM app_notifications WHERE cleared = 0 '
          'ORDER BY created_at DESC, id DESC',
        )
        .get();
    return [for (final row in rows) _entry(row)];
  }

  @override
  Future<int> unreadCount() async {
    final row = await _db
        .customSelect(
          'SELECT COUNT(*) AS n FROM app_notifications '
          'WHERE cleared = 0 AND is_read = 0',
        )
        .getSingle();
    return row.read<int>('n');
  }

  @override
  Future<void> markRead(int id) => _db.customStatement(
    'UPDATE app_notifications SET is_read = 1 WHERE id = ?',
    [id],
  );

  @override
  Future<void> markAllRead() => _db.customStatement(
    'UPDATE app_notifications SET is_read = 1 WHERE is_read = 0',
  );

  // The row stays, so its key keeps the notification from coming back.
  @override
  Future<void> clear(int id) => _db.customStatement(
    'UPDATE app_notifications SET cleared = 1 WHERE id = ?',
    [id],
  );

  @override
  Future<void> purge(DateTime now) => _db.customStatement(
    'DELETE FROM app_notifications '
    'WHERE expires_at IS NOT NULL AND expires_at < ?',
    [now.toUtc().millisecondsSinceEpoch],
  );

  @override
  Future<String?> readValue(String key) async {
    final row = await (_db.select(
      _db.appSettings,
    )..where((t) => t.key.equals(key))).getSingleOrNull();
    return row?.value;
  }

  @override
  Future<void> writeValue(String key, String value) async {
    await _db
        .into(_db.appSettings)
        .insertOnConflictUpdate(
          AppSettingsCompanion(
            key: Value(key),
            value: Value(value),
            updatedAt: Value(DateTime.now().toUtc().millisecondsSinceEpoch),
          ),
        );
  }

  AppNotification _entry(QueryRow row) {
    DateTime time(int ms) =>
        DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
    final expires = row.readNullable<int>('expires_at');
    return AppNotification(
      id: row.read<int>('id'),
      // A category from a newer version (a restored backup) reads as system.
      category:
          NotificationCategory.values.asNameMap()[row.read<String>(
            'category',
          )] ??
          NotificationCategory.system,
      title: row.read<String>('title'),
      message: row.read<String>('message'),
      createdAt: time(row.read<int>('created_at')),
      read: row.read<int>('is_read') == 1,
      dedupeKey: row.read<String>('dedupe_key'),
      relatedId: row.readNullable<String>('related_id'),
      route: row.readNullable<String>('route'),
      expiresAt: expires == null ? null : time(expires),
    );
  }
}
