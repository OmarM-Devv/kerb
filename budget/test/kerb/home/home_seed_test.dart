import 'package:budget/kerb/kerb_hub_page.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<String> after(KerbStore store, String saved) async {
    await updateSeedOnce(store, saved, (seed) async => saved = seed);
    return saved;
  }

  test('only the old default accent colour is replaced', () async {
    expect(oldSeed, '0xff1b447a');
    expect(await after(InMemoryKerbStore(), oldSeed), '0xff3b6e9c');
    expect(await after(InMemoryKerbStore(), '0xff1b447b'), '0xff1b447b');
    expect(await after(InMemoryKerbStore(), '0xffd86078'), '0xffd86078');
  });

  test('and only once, so choosing it later is respected', () async {
    final InMemoryKerbStore store = InMemoryKerbStore();
    expect(await after(store, '0xffd86078'), '0xffd86078');
    expect(store.values.keys, ['theme.seed.v1']);
    expect(await after(store, oldSeed), oldSeed);
  });

  test('tried again if saving fails', () async {
    final InMemoryKerbStore store = InMemoryKerbStore();
    await expectLater(
        updateSeedOnce(store, oldSeed, (_) async => throw StateError('fake')),
        throwsStateError);
    expect(await after(store, oldSeed), newSeed);
  });
}
