// Kerb: the native side of the iPhone widgets (KerbWidgetChannel.swift). The
// app hands over figures; the widgets hand back the cash he tapped in.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const MethodChannel widgetChannel = MethodChannel('dev.omarm.kerb/widgets');

/// Null when there's no native side (Android, tests) or it fails.
Future<T?> _ask<T>(Future<T?> Function() call, String what) async {
  try {
    return await call();
  } on MissingPluginException {
    return null;
  } on PlatformException catch (e) {
    debugPrint('Kerb widgets: $what failed (${e.code})');
    return null;
  }
}

/// Stores the figures and redraws the widgets if they changed.
Future<void> saveWidgets(String json) =>
    _ask(() => widgetChannel.invokeMethod<void>('save', json), 'save');

/// What he added on a widget, oldest first. Each stays until [clearQuickAdd].
Future<List<String>> pendingQuickAdds() async => [
      ...?(await _ask(
              () => widgetChannel.invokeListMethod<dynamic>('pending'),
              'pending'))
          ?.whereType<String>()
    ];

Future<void> clearQuickAdd(String id) =>
    _ask(() => widgetChannel.invokeMethod<void>('clear', id), 'clear');
