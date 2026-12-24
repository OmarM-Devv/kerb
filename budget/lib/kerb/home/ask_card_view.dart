// Kerb: one optional question on the home screen, "Is this a need or a want?"
// Once answered, nothing more is asked until the app is next opened.

import 'dart:async';

import 'package:budget/kerb/home/home_parts.dart';
import 'package:budget/kerb/home/kerb_amount.dart';
import 'package:budget/kerb/payday/money.dart';
import 'package:budget/kerb/review/review.dart';
import 'package:budget/kerb/theme/kerb_colors.dart';
import 'package:flutter/material.dart';

/// What has been asked since the app opened. Memory only, on purpose.
class AskSession extends ChangeNotifier {
  AskSession(this._save);

  /// Saves an answer for a merchant key; null takes it back.
  final Future<void> Function(String key, Choice? choice) _save;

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
            width: large ? null : 112,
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
                Flex(
                  direction: large ? Axis.vertical : Axis.horizontal,
                  mainAxisSize: large ? MainAxisSize.min : MainAxisSize.max,
                  crossAxisAlignment: large
                      ? CrossAxisAlignment.stretch
                      : CrossAxisAlignment.center,
                  children: [
                    button('Need', Choice.need, c.needTint, c.needInk),
                    const SizedBox(width: 8, height: 8),
                    button('Want', Choice.want, c.wantTint, c.wantInk),
                  ],
                ),
              ],
      ),
    );
  }
}
