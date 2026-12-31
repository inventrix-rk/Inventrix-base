import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:license_core/license_core.dart';

/// A refusal the administrator can act on.
final class AdminException implements Exception {
  const AdminException(this.message);

  final String message;

  @override
  String toString() => message;
}

List<int> randomBytes(int n) {
  final random = Random.secure();
  return List.generate(n, (_) => random.nextInt(256));
}

String randomId(String prefix) =>
    '$prefix-${randomBytes(8).map((b) => b.toRadixString(16).padLeft(2, '0')).join()}';

/// The administrator's folder: encrypted signing keys, the licence ledger and
/// a hash-chained audit log. Back up the whole folder.
final class Vault {
  Vault(this.directory, {this.iterations = 600000});

  final Directory directory;

  /// PBKDF2 rounds; lowered only by tests.
  final int iterations;

  File get _keys => File('${directory.path}/keys.json');
  File get _ledger => File('${directory.path}/ledger.json');
  File get _audit => File('${directory.path}/audit.log');

  Future<SecretKey> _wrappingKey(
    String passphrase,
    List<int> salt,
    int rounds,
  ) => Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: rounds,
    bits: 256,
  ).deriveKeyFromPassword(password: passphrase, nonce: salt);

  Map<String, Object?> _readKeys() => _keys.existsSync()
      ? decodeObject(_keys.readAsStringSync(), 'key file')
      : {'active': '', 'keys': <String, Object?>{}};

  /// Creates a signing key and makes it the active one. Also used to rotate:
  /// the passphrase must open the current key first.
  Future<String> createKey(String keyId, String passphrase) async {
    if (passphrase.length < 12) {
      throw const AdminException('Use a passphrase of at least 12 characters.');
    }
    final file = _readKeys();
    final keys = file['keys']! as Map<String, Object?>;
    if (keys.containsKey(keyId) ||
        !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(keyId)) {
      throw const AdminException('Key ID already used or not allowed.');
    }
    if (keys.isNotEmpty) {
      await privateSeed(passphrase);
    }
    directory.createSync(recursive: true);
    final seed = randomBytes(32);
    final salt = randomBytes(16);
    final box = await AesGcm.with256bits().encrypt(
      seed,
      secretKey: await _wrappingKey(passphrase, salt, iterations),
    );
    keys[keyId] = {
      'public': base64.encode(await publicKeyOf(seed)),
      'iterations': iterations,
      'salt': base64.encode(salt),
      'nonce': base64.encode(box.nonce),
      'cipher': base64.encode(box.cipherText),
      'mac': base64.encode(box.mac.bytes),
    };
    file['active'] = keyId;
    _write(_keys, canonicalJson(file));
    log('key_created', {'key_id': keyId});
    return keyId;
  }

  String get activeKeyId {
    final id = _readKeys()['active']! as String;
    if (id.isEmpty) {
      throw const AdminException('No signing key yet. Run "init".');
    }
    return id;
  }

  /// The value for `--dart-define=INVENTRIX_PUBLIC_KEYS=...`.
  String get publicKeys => (_readKeys()['keys']! as Map<String, Object?>)
      .entries
      .map((e) => '${e.key}:${(e.value! as Map<String, Object?>)['public']}')
      .join(',');

  /// Decrypts the active signing key. The passphrase is the administrator's
  /// authentication.
  Future<List<int>> privateSeed(String passphrase) async {
    final keys = _readKeys()['keys']! as Map<String, Object?>;
    final entry = keys[activeKeyId]! as Map<String, Object?>;
    try {
      return await AesGcm.with256bits().decrypt(
        SecretBox(
          base64.decode(entry['cipher']! as String),
          nonce: base64.decode(entry['nonce']! as String),
          mac: Mac(base64.decode(entry['mac']! as String)),
        ),
        secretKey: await _wrappingKey(
          passphrase,
          base64.decode(entry['salt']! as String),
          entry['iterations']! as int,
        ),
      );
    } on SecretBoxAuthenticationError {
      throw const AdminException('Wrong passphrase.');
    }
  }

  /// Issued licences, oldest first.
  List<Map<String, Object?>> readLedger() => _ledger.existsSync()
      ? (jsonDecode(_ledger.readAsStringSync()) as List<Object?>)
            .cast<Map<String, Object?>>()
      : [];

  void writeLedger(List<Map<String, Object?>> records) =>
      _write(_ledger, jsonEncode(records));

  void _write(File file, String text) {
    directory.createSync(recursive: true);
    final next = File('${file.path}.tmp')..writeAsStringSync(text, flush: true);
    next.renameSync(file.path);
  }

  /// Appends to the audit log; each line commits to the one before it.
  void log(String action, Map<String, Object?> details) {
    directory.createSync(recursive: true);
    final lines = _audit.existsSync() ? _audit.readAsLinesSync() : <String>[];
    final entry = canonicalJson({
      'at': DateTime.now().toUtc().toIso8601String(),
      'action': action,
      'details': details,
      'previous': lines.isEmpty ? '' : sha256Hex(utf8.encode(lines.last)),
    });
    _audit.writeAsStringSync('$entry\n', mode: FileMode.append, flush: true);
  }

  /// The licence a panel job already produced, if it was signed before.
  String? licenseForJob(String jobId) {
    for (final line in _audit.existsSync() ? _audit.readAsLinesSync() : []) {
      final entry = decodeObject(line as String, 'audit entry');
      final details = entry['details'];
      if (entry['action'] == 'job_processed' &&
          details is Map<String, Object?> &&
          details['job_id'] == jobId) {
        return details['license_id'] as String?;
      }
    }
    return null;
  }

  /// False if any line but the last was edited, removed or reordered.
  bool auditIsIntact() {
    var previous = '';
    for (final line in _audit.existsSync() ? _audit.readAsLinesSync() : []) {
      if (decodeObject(line as String, 'audit entry')['previous'] != previous) {
        return false;
      }
      previous = sha256Hex(utf8.encode(line));
    }
    return true;
  }
}
