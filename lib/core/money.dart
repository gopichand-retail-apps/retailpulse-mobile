import 'dart:math' as math;

import 'package:intl/intl.dart';

/// Money arrives as integer minor units from the service. Conversion to a
/// double happens only here, for display; amounts stay below 2^53, so the
/// shown digits are exact. Arithmetic on money never happens in the app.
///
/// Always shows the ISO code: several currencies share a symbol (CAD and USD
/// both render as "$" in English), and reports place currencies side by side.
String formatMinor(int minor, String currency, String locale) {
  final digits = NumberFormat.simpleCurrency(locale: locale, name: currency).decimalDigits ?? 2;
  final format = NumberFormat.currency(
    locale: locale,
    name: currency,
    symbol: '$currency ',
    decimalDigits: digits,
  );
  return format.format(minor / math.pow(10, digits));
}

/// Unambiguous wording for screen readers and tables: "42.00 CAD".
String spokenMinor(int minor, String currency, String locale) {
  final digits = NumberFormat.simpleCurrency(locale: locale, name: currency).decimalDigits ?? 2;
  final number = NumberFormat.decimalPatternDigits(locale: locale, decimalDigits: digits);
  return '${number.format(minor / math.pow(10, digits))} $currency';
}
