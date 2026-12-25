// Kerb: runs async jobs one at a time, in the order they were asked for.

import 'dart:async';

class TaskLock {
  Future<void>? _last;

  /// Not re-entrant: [job] must not wait for another run of the same lock.
  Future<T> run<T>(Future<T> Function() job) async {
    final Future<void>? previous = _last;
    final Completer<void> done = Completer<void>();
    _last = done.future;
    if (previous != null) await previous;
    try {
      return await job();
    } finally {
      if (identical(_last, done.future)) _last = null;
      done.complete();
    }
  }
}
