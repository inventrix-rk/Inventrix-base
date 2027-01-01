/// Tables that stay writable without a full licence: preferences, the records
/// that exporting and backing up produce, and notifications.
const Set<String> alwaysWritableTables = {
  'app_settings',
  'audit_events',
  'audit_outbox',
  'audit_logs',
  'audit_export_history',
  'backup_history',
  'app_notifications',
};

final RegExp _write = RegExp(
  r'^\s*(?:with\b[\s\S]*?\)\s*)?'
  r'(?:insert(?:\s+or\s+\w+)?\s+into|replace\s+into|'
  r'update(?:\s+or\s+\w+)?|delete\s+from)\s+'
  r'''["`\[]?(\w+)''',
  caseSensitive: false,
);

/// Whether [sql] changes business data.
bool changesBusinessData(String sql) {
  final table = _write.firstMatch(sql)?.group(1)?.toLowerCase();
  return table != null && !alwaysWritableTables.contains(table);
}
