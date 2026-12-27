// Kerb: what the money spent on eating out could have been, for the FoodSwap
// widget. Pure Dart, unit-tested directly.
//
// Prices are rough UK ones in whole pounds, checked December 2026. They only
// need to be about right: the widget says "2 cinema trips", never a price.

import 'package:budget/kerb/payday/money.dart';

class Idea {
  const Idea(this.text, this.symbol);
  final String text;

  /// An SF Symbol.
  final String symbol;

  Map<String, dynamic> toJson() => {'text': text, 'symbol': symbol};
}

/// A target of his own, in pence.
typedef Aim = ({int target, int left});

class _Thing {
  const _Thing(this.pounds, this.one, this.symbol, [this.many, this.most = 1]);
  final int pounds;
  final String one, symbol;

  /// "pairs of trainers", after a number. Null: only ever one.
  final String? many;

  /// More than this many would sound silly.
  final int most;
}

/// Dearest first.
const List<_Thing> _things = [
  _Thing(1000, 'A new laptop', 'laptopcomputer'),
  _Thing(700, 'A week in the sun', 'beach.umbrella.fill'),
  _Thing(570, 'A PlayStation 5', 'gamecontroller.fill'),
  _Thing(420, 'A Nintendo Switch 2', 'gamecontroller.fill'),
  _Thing(250, 'A weekend away', 'map.fill', 'weekends away', 6),
  _Thing(120, 'A pair of AirPods', 'headphones'),
  _Thing(100, 'A new pair of trainers', 'shoe.fill', 'pairs of trainers', 5),
  _Thing(85, 'A gig ticket', 'music.mic', 'gig tickets', 6),
  _Thing(80, 'A return flight to Europe', 'airplane',
      'return flights to Europe', 8),
  _Thing(60, 'A new game', 'gamecontroller.fill', 'new games', 8),
  _Thing(35, 'A week of groceries', 'cart.fill', 'weeks of groceries', 40),
  _Thing(25, 'A month at the gym', 'dumbbell.fill', 'months at the gym', 24),
  _Thing(10, 'A cinema trip', 'popcorn.fill', 'cinema trips', 12),
];

/// His own targets first, then up to 5 things [spent] pence would have
/// bought, dearest first.
List<Idea> swapIdeas(int spent, {Aim? fund, Aim? goal}) {
  Idea? towards(Aim? aim, String symbol, String part, String rest) {
    if (aim == null || aim.target <= 0 || aim.left <= 0) return null;
    if (spent >= aim.left) return Idea(rest, symbol);
    final int percent = spent * 100 ~/ aim.target;
    return percent < 1 ? null : Idea('$percent% of $part', symbol);
  }

  String money(int pence) => formatGbpCompact(pence / 100);
  final List<Idea> mine = [
    if (towards(
        fund,
        'umbrella.fill',
        'your ${money(fund?.target ?? 0)} emergency fund',
        'The rest of your emergency fund')
        case final Idea i)
      i,
    if (towards(goal, 'target', 'your ${money(goal?.target ?? 0)} goal',
        'The rest of your ${money(goal?.target ?? 0)} goal')
        case final Idea i)
      i,
  ];

  final List<Idea> all = [];
  for (final _Thing t in _things) {
    final int n = spent ~/ (t.pounds * 100);
    if (n < 1 || (t.many != null && n > t.most)) continue;
    all.add(Idea(n == 1 || t.many == null ? t.one : '$n ${t.many}', t.symbol));
  }
  const int most = 5;
  return [
    ...mine,
    // Spread from the dearest to the cheapest, so they aren't all big things.
    if (all.length <= most)
      ...all
    else
      for (int i = 0; i < most; i++) all[i * (all.length - 1) ~/ (most - 1)],
  ];
}
