import 'license.dart';

/// All amounts are integer paise, before GST.
const int yearlyLicensePaise = 499900;
const int yearlySupportPaise = 199900;
const int lifetimeLicensePaise = 1999900;

/// Monthly instalment policy: a twelfth of the annual price, rounded down to
/// the paisa. 4,999 -> 416.58 and 1,999 -> 166.58.
const int monthlyLicensePaise = yearlyLicensePaise ~/ 12;
const int monthlySupportPaise = yearlySupportPaise ~/ 12;

/// The price of one plan, with software and support kept separate.
final class PlanPrice {
  const PlanPrice({
    required this.type,
    required this.licensePaise,
    required this.supportPaise,
    required this.licenseDuration,
    required this.supportDuration,
  });

  final LicenseType type;
  final int licensePaise;

  /// Optional support and updates for [supportDuration].
  final int supportPaise;
  final String licenseDuration;
  final String supportDuration;

  int subtotalPaise({required bool withSupport}) =>
      licensePaise + (withSupport ? supportPaise : 0);

  /// GST at [rateBasisPoints] (1800 = 18%), rounded half up to the paisa.
  int gstPaise({required bool withSupport, required int rateBasisPoints}) =>
      (subtotalPaise(withSupport: withSupport) * rateBasisPoints + 5000) ~/
      10000;
}

const List<PlanPrice> planPrices = [
  PlanPrice(
    type: LicenseType.trial,
    licensePaise: 0,
    supportPaise: 0,
    licenseDuration: '14 days',
    supportDuration: 'Not included',
  ),
  PlanPrice(
    type: LicenseType.monthly,
    licensePaise: monthlyLicensePaise,
    supportPaise: monthlySupportPaise,
    licenseDuration: '1 month',
    supportDuration: '1 month',
  ),
  PlanPrice(
    type: LicenseType.yearly,
    licensePaise: yearlyLicensePaise,
    supportPaise: yearlySupportPaise,
    licenseDuration: '1 year',
    supportDuration: '1 year',
  ),
  PlanPrice(
    type: LicenseType.lifetime,
    licensePaise: lifetimeLicensePaise,
    supportPaise: yearlySupportPaise,
    licenseDuration: 'Permanent',
    supportDuration: '1 year',
  ),
];

/// `19999900` -> `₹1,99,999`; paise shown only when present.
String formatRupees(int paise) {
  final rupees = (paise ~/ 100).toString();
  var grouped = rupees;
  if (rupees.length > 3) {
    var head = rupees.substring(0, rupees.length - 3);
    final parts = <String>[];
    while (head.length > 2) {
      parts.insert(0, head.substring(head.length - 2));
      head = head.substring(0, head.length - 2);
    }
    parts.insert(0, head);
    grouped = '${parts.join(',')},${rupees.substring(rupees.length - 3)}';
  }
  final rest = paise % 100;
  return rest == 0
      ? '₹$grouped'
      : '₹$grouped.${rest.toString().padLeft(2, '0')}';
}
