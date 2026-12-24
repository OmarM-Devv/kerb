// Sync must survive a lost or out-of-step import map, single bad payments,
// late declines and a dead login.

import 'package:budget/kerb/monzo/monzo_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_monzo.dart';

void main() {
  late MonzoTestRig rig;

  setUp(() async {
    rig = MonzoTestRig();
    await rig.fake.connect(rig.secrets);
  });

  test('a dead login after reinstalling asks to connect again', () async {
    // The Keychain survives a reinstall; Kerb's own state doesn't.
    rig.store.values.clear();
    rig.fake
      ..revokeAccessToken()
      ..refreshFails = true;
    final MonzoService service = rig.service();
    Object? thrown;
    try {
      await service.waitForApprovalAndImport();
    } catch (e) {
      thrown = e;
    }
    expect(service.status.value.phase, MonzoPhase.readyToConnect);
    expect(service.status.value.message, contains('Connect'));
    expect(thrown, isNull);
  });
}
