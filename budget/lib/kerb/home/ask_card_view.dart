// Kerb: one optional question on the home screen, "Is this a need or a want?"
// Once answered or skipped, nothing more is asked until the app is next opened.

import 'dart:async';

import 'package:budget/kerb/home/home_parts.dart';
import 'package:budget/kerb/home/kerb_amount.dart';
import 'package:budget/kerb/payday/money.dart';
import 'package:budget/kerb/review/review.dart';
import 'package:budget/kerb/theme/kerb_colors.dart';
import 'package:flutter/material.dart';

/// What has been asked since the app opened. Memory only, on purpose.
class AskSession extends ChangeNotifier {
  AskSession(this._save, {Future<void> Function(String key)? skip})
      : _skip = skip;

  /// Saves an answer for a merchant key; null takes it back.
  final Future<void> Function(String key, Choice? choice) _save;

  /// Never asks about a merchant again.
  final Future<void> Function(String key)? _skip;

  static const Duration undoTime = Duration(seconds: 5);

  Merchant? _merchant;
  Choice? _answer;
  bool _busy = false, _closed = false, _failed = false, _onTop = false;
  Timer? _timer;

  /// The answer just given, while it can still be undone.
  Choice? get answer => _answer;
  bool get failed => _failed;

  /// Where the card was when it was answered, so Undo doesn't move away.
  bool get onTop => _merchant != null && _onTop;

  /// The merchant to show, given the one the figures suggest. It stays put
  /// while an answer is saved, even though the figures have moved on.
  Merchant? showing(Merchant? askAbout) =>
      _closed ? null : _merchant ?? askAbout;

  Future<void> choose(Merchant m, Choice? choice, {bool onTop = false}) async {
    if (_busy || _closed) return;
    _timer?.cancel();
    _busy = true;
    _failed = false;
    if (_merchant == null) _onTop = onTop;
    _merchant = m;
    notifyListeners();
    try {
      await _save(m.key, choice);
      _answer = choice;
    } catch (e) {
      debugPrint('Kerb answer: ${e.runtimeType}');
      _failed = true;
    }
    _busy = false;
    if (_answer == null) {
      _merchant = null;
    } else {
      _timer = Timer(undoTime, () {
        _closed = true;
        _merchant = null;
        notifyListeners();
      });
    }
    notifyListeners();
  }

  Future<void> skip(Merchant m) async {
    if (_busy || _closed) return;
    _closed = true;
    notifyListeners();
    try {
      await _skip?.call(m.key);
    } catch (e) {
      debugPrint('Kerb skip: ${e.runtimeType}');
    }
  }

  /// The app was opened again, so one more question is fine. iOS can keep the
  /// app in memory for days, so starting up isn't the only way it opens.
  void reopened() {
    if (!_closed) return;
    _closed = false;
    _answer = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

class AskCard extends StatelessWidget {
  const AskCard(
      {super.key,
      required this.merchant,
      required this.session,
      this.onTop = false});

  final Merchant merchant;
  final AskSession session;
  final bool onTop;

  @override
  Widget build(BuildContext context) {
    final KerbColors c = KerbColors.of(context);
    final bool large = kerbLargeText(context);
    final int count = merchant.visits.length;
    final Choice? answer = session.answer;
    Widget button(String label, Choice? choice, Color color, Color ink) =>
        KerbButton(label,
            color: color,
            ink: ink,
            width: large ? null : 88,
            onTap: () => session.choose(merchant, choice, onTop: onTop));
    final Widget failed =
        KerbText('That didn’t save. Try again.', 13, 17, color: c.alertInk);
    return KerbCard(
      // The + button sits over the right of this card.
      padding: const EdgeInsets.fromLTRB(16, 16, 84, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: answer != null
            ? [
                Semantics(
                  liveRegion: true,
                  child: KerbText(
                      '${merchant.name} saved as a '
                      '${answer == Choice.need ? 'need' : 'want'}',
                      17,
                      22,
                      bold: true,
                      maxLines: large ? null : 3),
                ),
                if (session.failed) failed,
                const SizedBox(height: 12),
                Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: button('Undo', null, c.actionTint, c.actionInk)),
              ]
            : [
                KerbText('Is ${merchant.name} a need or a want?', 17, 22,
                    bold: true, maxLines: large ? null : 3),
                if (session.failed)
                  failed
                else
                  KerbText(
                      '${formatGbp(merchant.total / 100)} '
                      '${count == 1 ? 'in' : 'over'} ${paymentCount(count)}, '
                      'not sorted yet',
                      13,
                      17,
                      color: c.ink2),
                const SizedBox(height: 12),
                Builder(builder: (context) {
                  final List<Widget> buttons = [
                    button('Need', Choice.need, c.needTint, c.needInk),
                    button('Want', Choice.want, c.wantTint, c.wantInk),
                    KerbButton('Skip',
                        color: Colors.transparent,
                        ink: c.actionInk,
                        onTap: () => session.skip(merchant)),
                  ];
                  return large
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                              for (final Widget b in buttons) ...[
                                if (b != buttons.first)
                                  const SizedBox(height: 8),
                                b,
                              ]
                            ])
                      : Wrap(spacing: 8, runSpacing: 4, children: buttons);
                }),
              ],
      ),
    );
  }
}
