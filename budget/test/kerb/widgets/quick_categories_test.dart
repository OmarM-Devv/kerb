import 'dart:io';

import 'package:budget/kerb/food/food.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:budget/kerb/widgets/could_have.dart';
import 'package:budget/kerb/widgets/quick_categories.dart';
import 'package:flutter_test/flutter_test.dart';

QuickChoice c(String pk, String name, int order, {int uses = 0}) => QuickChoice(
    CategoryInfo(pk: pk, name: name, order: order, colourHex: '0xff4caf50'),
    icon: 'cutlery.png',
    uses: uses);

final stock = [
  c('1', 'Eating out', 0),
  c('2', 'Groceries', 1),
  c('3', 'Shopping', 2),
  c('4', 'Transport', 3),
  c('5', 'Entertainment', 4),
  c('6', 'Bills & Fees', 5),
];

/// Every symbol Kerb sends, checked against the names in SF Symbols 5.0 (iOS
/// 17) or earlier. Check a new one before adding it here.
const inIos17 = 'airplane arrow.left.arrow.right bag.fill banknote.fill '
    'beach.umbrella.fill bed.double.fill bicycle birthday.cake.fill bolt.fill '
    'book.fill briefcase.fill building.columns.fill bus.fill calendar '
    'camera.fill car.fill carrot.fill cart.fill chart.line.uptrend.xyaxis '
    'creditcard.fill cross.case.fill cup.and.saucer.fill desktopcomputer '
    'doc.text.fill drop.fill dumbbell.fill envelope.fill figure.run flame.fill '
    'fork.knife fuelpump.fill gamecontroller.fill gearshape.fill gift.fill '
    'globe graduationcap.fill headphones heart.fill house.fill iphone key.fill '
    'laptopcomputer leaf.fill lock.fill map.fill music.mic music.note '
    'parkingsign party.popper.fill pawprint.fill pencil person.fill phone.fill '
    'pills.fill popcorn.fill repeat scissors shippingbox.fill shoe.fill '
    'soccerball sofa.fill sparkles tag.fill target teddybear.fill '
    'theatermasks.fill ticket.fill tram.fill trash.fill trophy.fill tshirt.fill '
    'tv.fill umbrella.fill washer.fill wifi wineglass.fill '
    'wrench.and.screwdriver.fill';

void main() {
  List<String> names(List<QuickChoice> all) =>
      [for (final q in pickQuick(all)) q.info.name];

  test('a new install gets the four usual ones', () {
    expect(names(stock), ['Eating out', 'Groceries', 'Shopping', 'Transport']);
  });

  test('the ones he types into most win, and eating out stays', () {
    final used = [
      ...stock.take(4),
      c('5', 'Entertainment', 4, uses: 6),
      c('haircuts', 'Haircuts', 7, uses: 3),
      c('odd', 'Once', 8, uses: 1),
    ];
    expect(names(used), ['Eating out', 'Groceries', 'Entertainment', 'Haircuts']);
    // More use moves nothing.
    expect(
        names([
          ...stock.take(4),
          c('5', 'Entertainment', 4, uses: 6),
          c('haircuts', 'Haircuts', 7, uses: 30),
        ]),
        names(used));
  });

  test('deleted or renamed defaults, few categories, or none', () {
    expect(names([c('9', 'Work', 1), c('8', 'Beauty', 0)]), ['Beauty', 'Work']);
    expect(names([]), isEmpty);
    expect(names([c('1', 'Takeaways', 0)]), ['Takeaways']);
  });

  test('json: colour, and food marks what counts as eating out', () {
    final now = DateTime(2026, 6, 1);
    expect(quickJson(stock[0], FoodRules({}), now), {
      'pk': '1',
      'name': 'Eating out',
      'symbol': 'fork.knife',
      'colour': 'B98040',
      'food': true
    });
    final shop = quickJson(stock[2], FoodRules({}), now);
    expect((shop['colour'], shop['food']), ('4CAF50', false));
    const plain = QuickChoice(CategoryInfo(pk: 'x', name: 'Mine'));
    final mine = quickJson(plain, FoodRules({'mine cash'}), now);
    expect((mine['symbol'], mine['food']), ('tag.fill', true));
  });

  test('every category picture has a symbol iOS 17 can draw', () {
    final icons = [
      for (final f in Directory('assets/categories').listSync())
        if (f.path.endsWith('.png')) f.uri.pathSegments.last
    ];
    expect(icons.length, greaterThan(200));
    final known = inIos17.split(' ').toSet();
    for (final i in [...icons, null, '', 'gone.png']) {
      expect(known, contains(symbolFor(i)), reason: '$i');
    }
    expect(icons.where((i) => symbolFor(i) == fallbackSymbol).length,
        lessThan(20));
    for (final names in iconsBySymbol.values) {
      for (final n in names.split(' ')) {
        expect(icons, contains('$n.png'));
      }
    }
    for (int pounds = 1; pounds < 3000; pounds++) {
      for (final i in swapIdeas(pounds * 100,
          fund: (target: 100000, left: 9), goal: (target: 100000, left: 9))) {
        expect(known, contains(i.symbol));
      }
    }
  });
}
