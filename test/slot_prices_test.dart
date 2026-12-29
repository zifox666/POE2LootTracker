import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poe2_loot_tracker/app_controller.dart';
import 'package:poe2_loot_tracker/l10n/app_localizations.dart';
import 'package:poe2_loot_tracker/slot_prices_window.dart';

const _message = <String, dynamic>{
  'language': 'zh',
  'area': {'x': 10, 'y': 20, 'width': 1920, 'height': 1080},
  'items': [
    {
      'x': 100,
      'y': 100,
      'width': 53.5,
      'height': 53,
      'price': '8.1C',
      'tier': 2,
      'junk': false,
      'step': 'regalExalt',
      'clicks': 1,
    },
    {
      'x': 160,
      'y': 100,
      'width': 10,
      'height': 10,
      'tier': 9,
      'junk': true,
      'clicks': 0,
    },
  ],
  'detail': {
    'title': '仪式石板',
    'price': '8.1C',
    'step': 'regalExalt',
    'clicks': 2,
    'now': '8.1C',
    'after': '20C',
    'cost': '1C',
    'tabletTotal': '1.2D',
    'lines': [
      {'text': '词缀 30', 'value': 0, 'from': 0, 'price': '8C', 'counts': true},
      {'property': 'packSize', 'value': 45, 'from': 40, 'counts': true},
      {
        'property': 'corrupted',
        'value': 0,
        'from': 0,
        'price': '3C',
        'counts': false,
      },
    ],
  },
};

Widget _app(SlotPrices prices) => MaterialApp(
  locale: Locale(prices.language),
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  home: Scaffold(body: SlotPricesSurface(prices: prices)),
);

void main() {
  test('a message without an area hides the labels', () {
    final prices = SlotPrices.fromJson(const {'items': <dynamic>[]});
    expect(prices.area, isNull);
    expect(prices.items, isEmpty);
    expect(prices.detail, isNull);
  });

  testWidgets('labels and details are drawn', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.5;
    addTearDown(tester.view.reset);
    final prices = SlotPrices.fromJson(_message);
    expect(prices.area, const Rect.fromLTWH(10, 20, 1920, 1080));
    expect(prices.items.first.rect.width, 53.5);

    await tester.pumpWidget(_app(prices));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('仪式石板'), findsOneWidget);
    expect(find.text('富豪石＋崇高石 ×2'), findsOneWidget);
    expect(find.text('怪群大小 45%'), findsOneWidget);
    expect(find.text('≥40%'), findsOneWidget);
    expect(find.text('已腐化'), findsOneWidget);
    expect(find.text('碑牌总价值'), findsOneWidget);
    expect(find.text('地图总价值'), findsNothing);
  });

  testWidgets('nothing is drawn without an area', (tester) async {
    await tester.pumpWidget(_app(const SlotPrices()));
    await tester.pumpAndSettle();
    expect(find.byType(SlotDetailPanel), findsNothing);
  });

  test('price pushes do not rebuild the main window', () {
    final app = AppController(startHost: false);
    addTearDown(app.dispose);
    var rebuilds = 0;
    app.addListener(() => rebuilds++);
    app.handleHostEvent({'type': 'slotPrices', 'payload': _message});
    expect(rebuilds, 0);
    expect(app.slotPrices.value['area'], isNotNull);
    // The host is gone: nobody would ever take the labels away again.
    app.handleHostEvent({
      'type': 'hostError',
      'payload': {'code': 'host_exited', 'message': '1'},
    });
    expect(app.slotPrices.value, isEmpty);
  });
}
