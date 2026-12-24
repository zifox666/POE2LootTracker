import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:poe2_loot_tracker/app_controller.dart';
import 'package:poe2_loot_tracker/app_theme.dart';
import 'package:poe2_loot_tracker/host_client.dart';
import 'package:poe2_loot_tracker/l10n/app_localizations.dart';
import 'package:poe2_loot_tracker/party_service.dart';
import 'package:poe2_loot_tracker/screens/party_tab.dart';

class _Host extends HostClient {
  List<Map<String, dynamic>> items = [
    {'key': 'orb', 'count': 3},
  ];

  @override
  Future<dynamic> request(
    String type, [
    Map<String, dynamic> payload = const {},
  ]) async => switch (type) {
    'getSessionItems' => items,
    'describeItems' => [
      for (final item in payload['items'] as List)
        {...item as Map, 'name': 'Item ${item['key']}', 'priced': true},
    ],
    'updateSettings' => {'settings': payload},
    _ => null,
  };
}

/// Plays the server's part for this client and one friend.
class _Service extends PartyService {
  final requests = <Map<String, dynamic>>[];
  final left = <String>[];
  String? failure;
  bool needItems = false;

  @override
  Future<PartyState> create(Map<String, dynamic> body) => sync('ABC234', body);

  @override
  Future<PartyState> sync(String code, Map<String, dynamic> body) async {
    requests.add(body);
    if (failure case final failure?) throw PartyException(failure);
    final known = body['known'] as Map;
    return PartyState.fromJson({
      'code': code,
      'self': 'me',
      'needItems': needItems,
      'members': [
        {
          'id': 'me',
          'name': body['name'],
          'online': true,
          'itemsRev': body['itemsRev'],
          'summary': {
            'totalProfitEx': 10,
            'mapCount': 2,
            'kills': [1, 0, 0, 0],
          },
          if (body['items'] != null) 'items': body['items'],
        },
        {
          'id': 'friend',
          'name': 'Friend',
          'online': true,
          'itemsRev': 'f1',
          'summary': {
            'totalProfitEx': 5,
            'mapCount': 1,
            'kills': [2, 0, 0, 1],
            'gameConnected': true,
            'inMap': true,
            'mapName': 'Backwash',
          },
          if (known['friend'] != 'f1')
            'items': [
              {'key': 'rune', 'count': 1},
              {'key': 'map', 'count': -2},
            ],
        },
      ],
    });
  }

  @override
  Future<void> leave(String code, String key) async => left.add(code);
}

void main() {
  late _Host host;
  late _Service service;
  late AppController app;

  setUp(() {
    host = _Host();
    service = _Service();
    app = AppController(startHost: false, host: host, partyService: service);
  });

  test('joining shares statistics and remembers the party', () async {
    await app.party.join('Me', ' abc234 ');

    expect(app.party.code, 'ABC234');
    expect(app.settings['partyCode'], 'ABC234');
    expect(app.settings['partyKey'], hasLength(32));
    expect(app.party.totalProfitEx, 15);
    expect(app.party.mapCount, 3);
    expect(app.party.kills, [3, 0, 0, 1]);
    expect(app.party.loot.map((e) => e.key), ['orb', 'rune', 'map']);

    await app.party.selectMember('friend');
    expect(app.party.loot.map((e) => e.key), ['rune', 'map']);

    await app.party.leave();
    expect(app.party.active, isFalse);
    expect(app.settings['partyCode'], '');
    expect(service.left, ['ABC234']);
    app.dispose();
  });

  test('a failed join reports the reason and stays outside', () async {
    service.failure = 'party_not_found';
    await app.party.join('Me', 'ABC234');
    expect(app.party.active, isFalse);
    expect(app.party.error, 'party_not_found');
    expect(app.settings['partyCode'], '');
    app.dispose();
  });

  testWidgets('items are only sent again when they changed or are missing', (
    tester,
  ) async {
    await app.party.create('Me');
    await tester.pump(const Duration(seconds: 3));
    expect(service.requests[0].containsKey('items'), isTrue);
    expect(service.requests[1].containsKey('items'), isFalse);
    expect(service.requests[1]['rejoin'], isTrue);
    expect(app.party.loot, hasLength(3));

    host.items = [
      {'key': 'orb', 'count': 4},
    ];
    service.needItems = true;
    await tester.pump(const Duration(seconds: 3));
    expect(service.requests[2]['items'], host.items);
    expect(app.party.loot.first.count, 4);
    await tester.pump(const Duration(seconds: 3));
    expect(service.requests[3]['items'], host.items);

    // An outage keeps the last statistics and recovers by itself.
    service.failure = 'connection';
    await tester.pump(const Duration(seconds: 3));
    expect(app.party.error, 'connection');
    expect(app.party.members, hasLength(2));
    service.failure = null;
    await tester.pump(const Duration(seconds: 3));
    expect(app.party.error, isNull);
    app.dispose();
  });

  testWidgets('the tab joins with a typed code and lists the members', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1180, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final theme = buildForuiTheme(true);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: [
          AppLocalizations.delegate,
          ...FLocalizations.localizationsDelegates,
        ],
        theme: theme.toApproximateMaterialTheme(),
        builder: (context, child) => FTheme(
          data: theme,
          platform: FPlatformVariant.macOS,
          child: child!,
        ),
        home: Scaffold(body: PartyTab(controller: app)),
      ),
    );
    await tester.enterText(find.byType(TextField).first, 'Me');
    await tester.enterText(find.byType(TextField).last, 'abc-2345');
    await tester.pump();
    expect(find.text('ABC234'), findsOneWidget);
    await tester.tap(find.widgetWithText(FButton, '加入队伍'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Me (我)'), findsOneWidget);
    expect(find.text('Friend'), findsOneWidget);
    expect(find.text('Backwash'), findsOneWidget);
    expect(find.text('Item rune'), findsOneWidget);
    await tester.tap(find.text('退出队伍'));
    await tester.pumpAndSettle();
    expect(find.text('加入队伍'), findsOneWidget);
    app.dispose();
  });
}
