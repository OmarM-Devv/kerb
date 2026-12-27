import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/kerb/payday/dates.dart';
import 'package:budget/kerb/savings/saved_moves.dart';

// The Shortcut logger can run before a dashboard is mounted. Keep the
// period-specific reserve local and never apply it to a different cycle.
const reserveKey = 'savings.held';

Map<String, dynamic> reserveJson(DateRange period,
        {required int held,
        required int savings,
        int carried = 0,
        int billsToday = 0,
        DateTime? day}) =>
    {
      'start': period.key,
      'end': isoDate(period.end),
      'held': held,
      'savings': savings,
      'carried': carried,
      if (day != null) 'day': isoDate(day),
      'billsToday': billsToday
    };

/// Null when Kerb hasn't worked out what to hold back in [period] yet, as on
/// payday before it's opened.
Future<int?> readReserve(KerbStore store, DateRange period) async {
  final data = await store.getJson(reserveKey);
  if (data?['start'] != period.key || data?['end'] != isoDate(period.end))
    return null;
  final held = data?['held'];
  return held is int ? held : null;
}

/// Adjustments for the pay period of [day] that rest on what the account
/// held at [balanceAt]: planned savings already moved out of it, bills that
/// last period's pay was held back for, and bills that left on [day].
/// [start] is the period's first day, null when Kerb hasn't worked it out yet.
Future<({int saved, int carried, int billsToday, DateTime? start})>
    readBalanceNotes(KerbStore store, DateTime day, DateTime balanceAt) async {
  final data = await store.getJson(reserveKey);
  final start = data?['start'], end = data?['end'], today = isoDate(day);
  final savings = data?['savings'], carried = data?['carried'];
  final bills = data?['day'] == today ? data!['billsToday'] : 0;
  if (start is! String ||
      end is! String ||
      today.compareTo(start) < 0 ||
      today.compareTo(end) >= 0) {
    return (saved: 0, carried: 0, billsToday: 0, start: null);
  }
  final moved = (await SavedMoves.load(store))
      .between(parseIsoDate(start)!, balanceAt);
  final planned = savings is int ? savings : 0;
  return (
    saved: moved < planned ? moved : planned,
    carried: carried is int ? carried : 0,
    billsToday: bills is int ? bills : 0,
    start: parseIsoDate(start)
  );
}
