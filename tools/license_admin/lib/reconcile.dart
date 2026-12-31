import 'package:license_core/license_core.dart';

import 'vault.dart';

/// Compares the signing ledger with a panel backup and describes every
/// difference. Reads both; changes neither. The ledger is authoritative.
List<String> reconcile(List<Map<String, Object?>> ledger, String backup) {
  final json = decodeObject(backup, 'panel backup');
  if (json['format'] != 'inventrix-panel-backup' || json['version'] != 1) {
    throw const AdminException('This is not a supported panel backup.');
  }
  final panel = <String, Map<String, Object?>>{
    for (final item in field<List<Object?>>(json, 'licenses'))
      if (item is Map<String, Object?>) field<String>(item, 'id'): item,
  };
  final differences = <String>[];
  for (final record in ledger) {
    final id = record['license_id']! as String;
    final other = panel.remove(id);
    if (other == null) {
      differences.add('$id: in the ledger but not in the panel. Import it.');
      continue;
    }
    if (other['customerId'] != record['customer_id']) {
      differences.add('$id: the customer differs.');
    }
    if (other['status'] != record['state']) {
      differences.add(
        '$id: ledger says ${record['state']}, panel says ${other['status']}.',
      );
    }
    if (other['signedLicense'] != record['file']) {
      differences.add('$id: the panel holds a different signed file.');
    }
  }
  for (final id in panel.keys) {
    differences.add(
      '$id: in the panel but not in this ledger. Is this the newest vault?',
    );
  }
  return differences;
}
