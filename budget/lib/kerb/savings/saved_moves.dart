// Kerb: money moved into pots and his own other accounts. It never appears as
// spending, so Kerb notes it here to know how much of this period's planned
// savings has left the account. On the phone only (KerbStore).

import 'package:budget/kerb/kerb_store.dart';

class SavedMoves {
  SavedMoves(this._moves, {this.complete = false});

  static const String key = "savings.moves";

  /// Long enough to cover any pay period.
  static const Duration kept = Duration(days: 75);

  /// Monzo transaction id to pence moved out (negative when it came back) and
  /// when.
  final Map<String, (int, DateTime)> _moves;

  /// Moves from before Kerb started noting them have been read too.
  bool complete;

  static Future<SavedMoves> load(KerbStore store) async {
    final Map<String, dynamic>? j = await store.getJson(key);
    final Map<String, (int, DateTime)> moves = {};
    final dynamic saved = j?["moves"];
    if (saved is Map) {
      saved.forEach((id, v) {
        final DateTime? at = v is List && v.length == 2 && v[1] is String
            ? DateTime.tryParse(v[1] as String)
            : null;
        if (id is String && at != null && v[0] is int) {
          moves[id] = (v[0] as int, at.toUtc());
        }
      });
    }
    return SavedMoves(moves, complete: j?["complete"] == true);
  }

  void add(String id, int pence, DateTime at) =>
      _moves[id] = (pence, at.toUtc());

  void remove(String id) => _moves.remove(id);

  Future<void> save(KerbStore store, DateTime now) {
    final DateTime from = now.toUtc().subtract(kept);
    _moves.removeWhere((_, m) => m.$2.isBefore(from));
    return store.setJson(key, {
      "complete": complete,
      "moves": {
        for (final MapEntry<String, (int, DateTime)> e in _moves.entries)
          e.key: [e.value.$1, e.value.$2.toIso8601String()]
      }
    });
  }

  /// Net pence moved out from [from] up to and including [to].
  int between(DateTime from, DateTime to) {
    int net = 0;
    for (final (int pence, DateTime at) in _moves.values) {
      if (!at.isBefore(from.toUtc()) && !at.isAfter(to.toUtc())) net += pence;
    }
    return net < 0 ? 0 : net;
  }
}
