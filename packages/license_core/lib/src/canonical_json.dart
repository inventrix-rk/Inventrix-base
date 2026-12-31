import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Thrown for anything malformed, unsigned or unsupported. [message] is safe
/// to show to a customer.
final class LicenseFormatException implements Exception {
  const LicenseFormatException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Deterministic JSON: object keys sorted, no whitespace, no floating point.
String canonicalJson(Object? value) {
  if (value == null || value is bool || value is int || value is String) {
    return jsonEncode(value);
  }
  if (value is List) {
    return '[${value.map(canonicalJson).join(',')}]';
  }
  if (value is Map<String, Object?>) {
    final keys = value.keys.toList()..sort();
    return '{${keys.map((k) => '${jsonEncode(k)}:${canonicalJson(value[k])}').join(',')}}';
  }
  throw LicenseFormatException('Unsupported value type ${value.runtimeType}.');
}

/// Lower-case hexadecimal SHA-256.
String sha256Hex(List<int> bytes) => sha256.convert(bytes).toString();

/// Strict base64 decoding with a readable error.
Uint8List decodeBase64(String text, String what) {
  try {
    return base64.decode(text);
  } on FormatException {
    throw LicenseFormatException('The $what is damaged.');
  }
}

/// Parses a JSON object, rejecting anything else.
Map<String, Object?> decodeObject(String text, String what) {
  try {
    final value = jsonDecode(text);
    if (value is Map<String, Object?>) {
      return value;
    }
  } on FormatException {
    // Reported below.
  }
  throw LicenseFormatException('This is not a valid $what.');
}

/// Reads a required field of type [T].
T field<T>(Map<String, Object?> map, String name) {
  final value = map[name];
  if (value is T) {
    return value;
  }
  throw LicenseFormatException('Field "$name" is missing or invalid.');
}

/// UTC timestamps travel as ISO-8601 text ending in `Z`.
DateTime? parseUtc(Object? value, String name) {
  if (value == null) {
    return null;
  }
  final parsed = value is String && value.endsWith('Z')
      ? DateTime.tryParse(value)
      : null;
  if (parsed == null) {
    throw LicenseFormatException('Field "$name" is not a UTC timestamp.');
  }
  return parsed;
}

/// The wire form of a timestamp.
String? formatUtc(DateTime? value) => value?.toUtc().toIso8601String();
