import 'dart:io';

import 'package:budget/kerb/categorise/categoriser.dart';
import 'package:budget/kerb/categorise/monzo_categories.dart';
import 'package:budget/struct/defaultCategories.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('names are Monzo\'s; the keys he already has never change', () {
    expect({for (final c in monzoCategories) c.name}, {
      'Eating out', 'Groceries', 'Shopping', 'Transport', 'Entertainment',
      'Bills', 'Personal care', 'Holidays', 'Expenses', 'General', 'Family',
      'Finances', 'Charity', 'Gifts', 'Cash', 'Transfers', 'Savings', 'Income',
    });
    expect({for (final c in monzoCategories) c.pk}, hasLength(18));
    expect(
        [for (final c in monzoCategories.take(11)) '${c.pk} ${c.name}'],
        [
          '1 Eating out', '2 Groceries', '3 Shopping', '4 Transport',
          '5 Entertainment', '6 Bills', '7 Gifts', '8 Personal care',
          '9 Expenses', '10 Holidays', '11 Income',
        ]);
  });

  test('every icon is in the app', () {
    for (final MonzoCategory c in monzoCategories) {
      expect(File('assets/categories/${c.icon}').existsSync(), isTrue,
          reason: c.icon);
    }
  });

  test('a new install starts with Monzo\'s names', () {
    expect({for (final c in defaultCategories()) c.categoryPk: c.name},
        {for (final c in monzoCategories.take(11)) c.pk: c.name});
  });

  test('a category he made in Monzo is General, and its id is never shown',
      () {
    expect(monzoCategoryFor('category_0000FAKE').name, 'General');
    expect(monzoCategoryToCashew['general'], MonzoCategoryPk.general);
  });
}
