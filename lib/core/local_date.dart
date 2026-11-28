/// Business-local calendar dates as `YYYY-MM-DD`. Arithmetic runs on UTC
/// midnights, so daylight-saving changes can never skip or repeat a day.
DateTime? tryParseLocalDate(String value) {
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value);
  if (match == null) return null;
  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  final date = DateTime.utc(year, month, day);
  return date.year == year && date.month == month && date.day == day ? date : null;
}

String formatLocalDate(DateTime date) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${date.year.toString().padLeft(4, '0')}-${two(date.month)}-${two(date.day)}';
}

String addLocalDays(String date, int days) =>
    formatLocalDate(tryParseLocalDate(date)!.add(Duration(days: days)));

int localDaysBetween(String from, String toExclusive) =>
    tryParseLocalDate(toExclusive)!.difference(tryParseLocalDate(from)!).inDays;

/// The device's current calendar date, as a business-local date string.
String localDateOf(DateTime moment) =>
    formatLocalDate(DateTime.utc(moment.year, moment.month, moment.day));
