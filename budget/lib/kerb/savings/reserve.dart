import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/payday/dates.dart';

// The Shortcut logger can run before a dashboard is mounted. Keep the
// period-specific reserve local and never apply it to a different cycle.
const reserveKey = 'savings.held';

Map<String, dynamic> reserveJson(DateRange period,
        {required int held, required int savings}) =>
    {
      'start': period.key,
      'end': isoDate(period.end),
      'held': held,
      'savings': savings
    };

Future<int> readReserve(KerbStore store, DateRange period) async {
  final data = await store.getJson(reserveKey);
  if (data?['start'] != period.key || data?['end'] != isoDate(period.end))
    return 0;
  return data?['held'] as int? ?? 0;
}

/// The part of the reserve on [day] that is planned savings.
Future<int> readPlannedSavings(KerbStore store, DateTime day) async {
  final data = await store.getJson(reserveKey);
  final start = data?['start'], end = data?['end'], savings = data?['savings'];
  final today = isoDate(day);
  if (start is! String || end is! String || savings is! int) return 0;
  return today.compareTo(start) >= 0 && today.compareTo(end) < 0 ? savings : 0;
}
