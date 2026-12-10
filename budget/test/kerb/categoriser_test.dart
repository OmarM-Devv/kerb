import 'package:budget/kerb/categorise/categoriser.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late MerchantCategoriser c;
  setUp(() => c = MerchantCategoriser(InMemoryKerbStore()));

  test('maps Monzo categories to Cashew defaults', () async {
    expect(await c.suggest(merchant: 'Greggs', monzoCategory: 'eating_out'),
        CashewDefaultCategory.dining);
    expect(await c.suggest(merchant: 'TfL', monzoCategory: 'transport'),
        CashewDefaultCategory.transit);
    expect(await c.suggest(merchant: 'Pot', monzoCategory: 'savings'), isNull);
    expect(await c.suggest(merchant: 'X', monzoCategory: 'unknown_new'),
        isNull);
  });

  test('a correction teaches future categorisation by merchant', () async {
    expect(await c.suggest(merchant: 'Amazon', monzoCategory: 'shopping'),
        CashewDefaultCategory.shopping);
    await c.learn('AMAZON.CO.UK*AB12CD', 'my-subscriptions-pk');
    // Same merchant, different noise in the descriptor.
    expect(
        await c.suggest(merchant: 'amazon co uk ab12cd', monzoCategory: 'shopping'),
        'my-subscriptions-pk');
  });

  test('learned category for a deleted category falls back', () async {
    await c.learn('Costa', 'deleted-pk');
    expect(
        await c.suggest(
            merchant: 'Costa',
            monzoCategory: 'eating_out',
            existingCategoryPks: {'1', '2'}),
        CashewDefaultCategory.dining);
  });

  test('forget removes a learned mapping', () async {
    await c.learn('Costa', '5');
    await c.forget('COSTA');
    expect(await c.learnedCategoryPk('Costa'), isNull);
  });
}
