import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/payday/dates.dart';

// The Shortcut logger can run before a dashboard is mounted. Keep the
// period-specific reserve local and never apply it to a different cycle.
const reserveKey = 'savings.held';
Future<int> readReserve(KerbStore store, DateRange period) async {
  final data = await store.getJson(reserveKey);
  if (data?['start'] != period.key || data?['end'] != isoDate(period.end))
    return 0;
  return data?['held'] as int? ?? 0;
}
