// Kerb: calendar-date helpers shared by the payday budget and category caps.
//
// Pure Dart (no Flutter or database imports) so it is unit-tested directly.
//
// All day arithmetic is done on calendar dates, never by adding 24 hour
// Durations: Omar is in Europe/London, where a "day" is 23 or 25 hours long
// when BST starts or ends, and Duration maths would drift by a day.
// `DateTime(y, m, d + n)` normalises overflow on the calendar, and day counts
// are taken between UTC midnights, which have no daylight saving.

/// Midnight (local) at the start of [d]'s calendar day.
DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// [d]'s calendar date moved by [days] (negative to go back), at local midnight.
DateTime addDays(DateTime d, int days) =>
    DateTime(d.year, d.month, d.day + days);

/// Whole calendar days from [from] to [to] (negative if [to] is earlier).
/// The time of day is ignored.
int daysBetween(DateTime from, DateTime to) =>
    DateTime.utc(to.year, to.month, to.day)
        .difference(DateTime.utc(from.year, from.month, from.day))
        .inDays;

bool isSameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

int daysInMonth(int year, int month) => DateTime.utc(year, month + 1, 0).day;

bool isWeekend(DateTime d) =>
    d.weekday == DateTime.saturday || d.weekday == DateTime.sunday;

/// A half-open range of calendar days: [start] (inclusive, local midnight)
/// to [end] (exclusive, local midnight).
class DateRange {
  DateRange(DateTime start, DateTime end)
      : start = dateOnly(start),
        end = dateOnly(end);

  final DateTime start;
  final DateTime end;

  /// True when [t] (any time of day) falls on a day inside the range.
  bool contains(DateTime t) {
    final DateTime local = t.isUtc ? t.toLocal() : t;
    return daysBetween(start, local) >= 0 && daysBetween(local, end) > 0;
  }

  int get lengthInDays => daysBetween(start, end);

  /// The last day inside the range.
  DateTime get lastDay => addDays(end, -1);

  /// "2026-12-07", used to key per-period state.
  String get key => isoDate(start);

  DateRange union(DateRange other) => DateRange(
        start.isBefore(other.start) ? start : other.start,
        end.isAfter(other.end) ? end : other.end,
      );

  @override
  bool operator ==(Object other) =>
      other is DateRange &&
      isSameDay(other.start, start) &&
      isSameDay(other.end, end);

  @override
  int get hashCode => Object.hash(isoDate(start), isoDate(end));

  @override
  String toString() => "DateRange(${isoDate(start)} .. ${isoDate(end)})";
}

String isoDate(DateTime d) =>
    "${d.year.toString().padLeft(4, "0")}-"
    "${d.month.toString().padLeft(2, "0")}-"
    "${d.day.toString().padLeft(2, "0")}";

DateTime? parseIsoDate(String? s) {
  if (s == null) return null;
  final RegExpMatch? m = RegExp(r"^(\d{4})-(\d{2})-(\d{2})").firstMatch(s);
  if (m == null) return null;
  return DateTime(
      int.parse(m.group(1)!), int.parse(m.group(2)!), int.parse(m.group(3)!));
}

/// Bank holidays in England and Wales, 2025 to 2028, including substitute
/// days. Source: https://www.gov.uk/bank-holidays (England and Wales list).
/// Dates outside these years are treated as normal working days, so extend
/// this list when gov.uk publishes later years.
const Set<String> englandWalesBankHolidays = {
  // 2025
  "2025-01-01", "2025-04-18", "2025-04-21", "2025-05-05",
  "2025-05-26", "2025-08-25", "2025-12-25", "2025-12-26",
  // 2026 (Boxing Day is a Saturday, substitute Monday 28 Dec)
  "2026-01-01", "2026-04-03", "2026-04-06", "2026-05-04",
  "2026-05-25", "2026-08-31", "2026-12-25", "2026-12-28",
  // 2027 (Christmas Day and Boxing Day fall at the weekend)
  "2027-01-01", "2027-03-26", "2027-03-29", "2027-05-03",
  "2027-05-31", "2027-08-30", "2027-12-27", "2027-12-28",
  // 2028 (New Year's Day is a Saturday, substitute Monday 3 Jan)
  "2028-01-03", "2028-04-14", "2028-04-17", "2028-05-01",
  "2028-05-29", "2028-08-28", "2028-12-25", "2028-12-26",
};

bool isEnglandWalesBankHoliday(DateTime d) =>
    englandWalesBankHolidays.contains(isoDate(d));

const List<String> _weekdayShort = [
  "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" //
];
const List<String> _monthShort = [
  "Jan", "Feb", "Mar", "Apr", "May", "Jun", //
  "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"
];

/// "Fri 28 Nov". Locale-independent on purpose (no intl initialisation).
String formatShortDate(DateTime d) =>
    "${_weekdayShort[d.weekday - 1]} ${d.day} ${_monthShort[d.month - 1]}";

/// "Fri 28 Nov 2025".
String formatShortDateWithYear(DateTime d) => "${formatShortDate(d)} ${d.year}";
