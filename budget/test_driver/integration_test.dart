// Host side of `flutter drive`: saves each screenshot the simulator test
// takes into ../sim-out/ (uploaded as a CI artifact).

import 'dart:io';

import 'package:integration_test/integration_test_driver_extended.dart';

Future<void> main() => integrationDriver(
      onScreenshot: (String name, List<int> bytes, [Map<String, Object?>? args]) async {
        final File f = File('../sim-out/it-$name.png');
        await f.parent.create(recursive: true);
        await f.writeAsBytes(bytes);
        return true;
      },
    );
