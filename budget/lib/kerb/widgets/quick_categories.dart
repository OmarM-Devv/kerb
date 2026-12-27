// Kerb: the categories on the QuickAdd widget, picked for him so there is
// nothing to set up. Pure Dart, unit-tested directly.

import 'package:budget/kerb/categorise/categoriser.dart';
import 'package:budget/kerb/food/food.dart';
import 'package:budget/kerb/payday/kerb_data.dart';
import 'package:budget/kerb/review/review.dart';

/// An expense category that could go on the widget.
class QuickChoice {
  const QuickChoice(this.info, {this.icon, this.uses = 0});
  final CategoryInfo info;

  /// Cashew's picture for it: "cutlery.png". Null for an emoji.
  final String? icon;

  /// How often he has typed something into it lately.
  final int uses;
}

const int quickCount = 4;

/// Used this often, a category beats one of the usual ones.
const int _oftenEnough = 2;

const List<String> _usual = [
  CashewDefaultCategory.dining,
  CashewDefaultCategory.groceries,
  CashewDefaultCategory.transit,
  CashewDefaultCategory.shopping,
];

/// Eating out always, then the ones he uses most by hand, then the usual ones.
/// They stay in his category order, so a button doesn't move under his thumb
/// when the counts change.
List<QuickChoice> pickQuick(List<QuickChoice> all) {
  final List<QuickChoice> byUse = all
      .where((c) => c.uses >= _oftenEnough)
      .toList()
    ..sort((a, b) {
      final int n = b.uses.compareTo(a.uses);
      return n != 0 ? n : a.info.order.compareTo(b.info.order);
    });
  final List<QuickChoice> inOrder = List.of(all)
    ..sort((a, b) => a.info.order.compareTo(b.info.order));
  final Set<QuickChoice> picked = {
    ...all.where((c) => c.info.pk == CashewDefaultCategory.dining),
    ...byUse,
    for (final String pk in _usual) ...all.where((c) => c.info.pk == pk),
    ...inOrder,
  };
  final Set<QuickChoice> chosen = picked.take(quickCount).toSet();
  return inOrder.where(chosen.contains).toList();
}

/// The title a cash payment is saved under. Per category, because Review
/// keeps one need or want answer per title.
String cashTitle(CategoryInfo c) => '${c.name.trim()} (cash)';

Map<String, dynamic> quickJson(QuickChoice c, FoodRules rules, DateTime now) {
  final bool food = rules.matches(Entry(
      now, cashTitle(c.info), c.info.name, -1,
      categoryId: c.info.pk));
  final int? own = c.info.colourValue;
  return {
    'pk': c.info.pk,
    'name': c.info.name.trim(),
    'symbol': symbolFor(c.icon),
    // Amber is Kerb's colour for eating out.
    'colour': food
        ? 'B98040'
        : own == null
            ? '84908D'
            : (own & 0xffffff).toRadixString(16).padLeft(6, '0').toUpperCase(),
    'food': food,
  };
}

const String fallbackSymbol = 'tag.fill';

/// The SF Symbol for one of Cashew's category pictures.
String symbolFor(String? icon) =>
    _byIcon[icon?.replaceFirst('.png', '')] ?? fallbackSymbol;

final Map<String, String> _byIcon = {
  for (final MapEntry<String, String> e in iconsBySymbol.entries)
    for (final String icon in e.value.split(' ')) icon: e.key
};

/// SF Symbols, all in iOS 17 or earlier, and the pictures each stands for.
const Map<String, String> iconsBySymbol = {
  'fork.knife':
      'cutlery sandwich pizza spaghetti sushi taco noodles curry fried-egg '
      'fried-potatoes food-tray chef-hat grill sauces shrimp salad eggs '
      'raw-meat fast-food',
  'cup.and.saucer.fill':
      'coffee coffee-cup tea bubble-tea',
  'wineglass.fill':
      'bottles glass',
  'cart.fill':
      'groceries shopping-cart bread milk picnic',
  'carrot.fill':
      'apple fruit healthy-food organic-food pumpkin',
  'birthday.cake.fill':
      'cake cupcake cookies candy donut ice-cream-cup popsicle',
  'drop.fill':
      'fizzy-drink glass-of-water orange-juice water-bottle water-tap rain',
  'bag.fill':
      'shopping cap cowboy-hat high-heels sandals top-hat umbrella '
      'winter-hat school-backpack hiking-backpack necklace diamond watch '
      'vision',
  'tshirt.fill':
      'tshirt dress hoodie clothes-hanger tie',
  'shoe.fill':
      'sneakers',
  'tram.fill':
      'tram locomotive',
  'bus.fill':
      'school-bus',
  'car.fill':
      'car car(1) car(2) taxi(1) taxi(2) limousine flat-tire car-key',
  'bolt.fill':
      'car-charging-station battery-charge lightning-bolt socket',
  'fuelpump.fill':
      'fuel gas-station gasoline',
  'parkingsign':
      'parking',
  'bicycle':
      'bicycle motor-bike(1) motor-bike(2)',
  'airplane':
      'plane helicopter',
  'beach.umbrella.fill':
      'beach-umbrella coconut-tree snorkling',
  'map.fill':
      'map compass location-pin binoculars campfire lighthouse',
  'globe':
      'earth internet-globe',
  'popcorn.fill':
      'popcorn dvd media-content',
  'tv.fill':
      'television',
  'theatermasks.fill':
      'theatre magic-box',
  'ticket.fill':
      'tickets paper-ticket',
  'gamecontroller.fill':
      'gamepad portable-game-console dice cards chess checker-chess-board',
  'music.note':
      'music guitar piano speaker radio mixer',
  'music.mic':
      'microphone',
  'headphones':
      'headphones',
  'party.popper.fill':
      'balloons celebration confetti confetti(2)',
  'doc.text.fill':
      'bills bill paper-bill cash-bill-dollar clipboard essay note '
      'sticky-notes',
  'repeat':
      'subscription reload',
  'house.fill':
      'house house(1) home2 rent cabin cottage birdhouse',
  'key.fill':
      'key',
  'sofa.fill':
      'furniture fireplace',
  'bed.double.fill':
      'double-bed',
  'washer.fill':
      'washing-machine cleaning',
  'wifi':
      'wifi',
  'iphone':
      'smartphone sim-card tablet',
  'phone.fill':
      'oldschool-telephone',
  'laptopcomputer':
      'laptop keyboard code robot 3d-printer',
  'desktopcomputer':
      'desktop-computer',
  'flame.fill':
      'gas-valve extinguisher',
  'gift.fill':
      'gift gift-card bouquet christmas-tree',
  'heart.fill':
      'heart favourite',
  'sparkles':
      'flower make-up makeup makeup(1) skincare toiletries rainbow',
  'scissors':
      'haircut barber',
  'cross.case.fill':
      'healthcare-and-medical face-mask dental-care hearing-aid',
  'pills.fill':
      'multivitamin',
  'briefcase.fill':
      'briefcase',
  'wrench.and.screwdriver.fill':
      'construction-helmet safety-helmet gears',
  'banknote.fill':
      'money money-bag money-bag2 loan wallet atm-machine(1) atm-machine(2) '
      'coin dollar-coin piggy-bank safe-box security-box',
  'creditcard.fill':
      'credit-card',
  'building.columns.fill':
      'bank church',
  'chart.line.uptrend.xyaxis':
      'charts investment increase decrease crypto',
  'arrow.left.arrow.right':
      'exchange-arrows exchange-arrows-circle',
  'dumbbell.fill':
      'weight',
  'soccerball':
      'ball sports',
  'trophy.fill':
      'trophy',
  'figure.run':
      'baseball-player bowling cricket-bat golf golf-ball hockey-stick '
      'air-hockey snooker fishing-rod kite',
  'pawprint.fill':
      'dog cat hamster fish pet-bowl feathers butterfly',
  'leaf.fill':
      'plant tree cactus watering-can garden-hose recycling',
  'teddybear.fill':
      'teddy-bear feeding-bottle parents',
  'graduationcap.fill':
      'graduation science telescope',
  'book.fill':
      'bookshelf open-book',
  'pencil':
      'pen pencil color-palette',
  'camera.fill':
      'camera image',
  'shippingbox.fill':
      'box package delivery-truck',
  'envelope.fill':
      'envelope open-email',
  'calendar':
      'calendar',
  'person.fill':
      'user',
  'lock.fill':
      'padlock antivirus',
  'gearshape.fill':
      'settings',
  'trash.fill':
      'trash',
  'target': 'target',
};
