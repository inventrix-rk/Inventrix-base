import 'canonical_json.dart';

final _version = RegExp(r'^(\d{1,9})\.(\d{1,9})\.(\d{1,9})(-[0-9A-Za-z.]+)?$');

/// Compares `x.y.z[-pre]` numerically; a pre-release comes before its release.
/// Throws [LicenseFormatException] for anything else.
int compareVersions(String a, String b) {
  final x = _version.firstMatch(a);
  final y = _version.firstMatch(b);
  if (x == null || y == null) {
    throw const LicenseFormatException('Versions must look like 1.2.3.');
  }
  for (var i = 1; i <= 3; i++) {
    final c = int.parse(x[i]!).compareTo(int.parse(y[i]!));
    if (c != 0) {
      return c;
    }
  }
  if ((x[4] == null) != (y[4] == null)) {
    return x[4] == null ? 1 : -1;
  }
  return (x[4] ?? '').compareTo(y[4] ?? '');
}
