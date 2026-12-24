import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:poe2_loot_tracker/app_controller.dart';
import 'package:poe2_loot_tracker/app_theme.dart';
import 'package:poe2_loot_tracker/host_client.dart';
import 'package:poe2_loot_tracker/l10n/app_localizations.dart';
import 'package:poe2_loot_tracker/models.dart';
import 'package:poe2_loot_tracker/party_service.dart';
import 'package:poe2_loot_tracker/recent_loot_window.dart';
import 'package:poe2_loot_tracker/widgets/common.dart';
import 'package:poe2_loot_tracker/widgets/party_button.dart';

class _Host extends HostClient {
  List<Map<String, dynamic>> items = [
    {'key': 'orb', 'count': 3},
  ];
  List<int> kills = [1, 0, 0, 0];
  final applied = <List<Map<String, dynamic>>>[];

  @override
  Future<dynamic> request(
    String type, [
    Map<String, dynamic> payload = const {},
  ]) async {
    if (type == 'applyParty') applied.add(listOfMaps(payload['members']));
    return switch (type) {
      'getPartyState' => {
        'name': 'Me',
        'runs': [
          {'id': 'run', 'hash': 'H', 'kills': kills, 'items': items},
        ],
        'pickups': const [],
      },
      'updateSettings' => {'settings': payload},
      _ => null,
    };
  }
}

class _Connection implements PartyConnection {
  final controller = StreamController<PartyUpdate>();
  final sent = <Map<String, dynamic>>[];

  @override
  Stream<PartyUpdate> get updates => controller.stream;
  @override
  void send(Map<String, dynamic> message) => sent.add(message);
  @override
  Future<void> close() async {}
}

class _Service extends PartyService {
  final connections = <_Connection>[];
  String? refuse;
  bool offline = false;

  @override
  Future<PartyConnection> connect() async {
    if (offline) throw const PartyException('connection');
    final connection = _Connection();
    connections.add(connection);
    if (refuse case final reason?) {
      connection.controller.addError(PartyException(reason));
    } else {
      connection.controller.add(party());
    }
    return connection;
  }

  PartyUpdate party({bool withItems = true, int kills = 1}) =>
      PartyUpdate.fromJson({
        'code': 'ABC234',
        'self': 'me',
        'members': [
          {
            'id': 'friend',
            'name': 'Friend',
            'online': true,
            'host': true,
            'runs': [
              {
                'id': 'r',
                'hash': 'H',
                'itemsRev': '1',
                'kills': [kills, 0, 0, 0],
                if (withItems)
                  'items': [
                    {'key': 'rune', 'count': 1},
                  ],
              },
            ],
            'pickups': [
              {'seq': 5, 'hash': 'H', 'key': 'rune', 'count': 1},
            ],
          },
          {'id': 'me', 'name': 'Me', 'online': true, 'host': false},
        ],
      });
}

Widget _wrap(Widget child) {
  final theme = buildForuiTheme(true);
  return MaterialApp(
    locale: const Locale('zh'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: [
      AppLocalizations.delegate,
      ...FLocalizations.localizationsDelegates,
    ],
    theme: theme.toApproximateMaterialTheme(),
    builder: (context, child) =>
        FTheme(data: theme, platform: FPlatformVariant.macOS, child: child!),
    home: Scaffold(body: child),
  );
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

  testWidgets('members reach the host with their items, own changes are sent', (
    tester,
  ) async {
    await app.party.join(' abc234 ');
    await tester.pump();
    final connection = service.connections.single;
    expect(connection.sent.single['op'], 'join');
    expect(connection.sent.single['code'], 'ABC234');
    expect(app.settings['partyCode'], 'ABC234');
    expect(host.applied.last.single['name'], 'Friend');
    expect(host.applied.last.single['host'], isTrue);

    // The server leaves out items it already sent; the host still needs all of them.
    connection.controller.add(service.party(withItems: false, kills: 9));
    await tester.pump();
    final run = listOfMaps(host.applied.last.single['runs']).single;
    expect(run['kills'], [9, 0, 0, 0]);
    expect(run['items'], [
      {'key': 'rune', 'count': 1},
    ]);

    // Nothing changed: nothing is sent.
    await tester.pump(const Duration(seconds: 2));
    expect(connection.sent, hasLength(1));
    host.kills = [2, 0, 0, 0];
    await tester.pump(const Duration(milliseconds: 500));
    expect(connection.sent, hasLength(2));
    expect(
      listOfMaps(connection.sent.last['runs']).single.containsKey('items'),
      isFalse,
    );
    host.items = [
      {'key': 'orb', 'count': 4},
    ];
    app.party.pickedUp();
    await tester.pump();
    expect(
      listOfMaps(connection.sent.last['runs']).single['items'],
      host.items,
    );

    await app.party.leave();
    expect(connection.sent.last['op'], 'leave');
    expect(host.applied.last, isEmpty);
    expect(app.settings['partyCode'], '');
    app.dispose();
  });

  testWidgets('a lost connection is reopened with everything sent again', (
    tester,
  ) async {
    await app.party.create();
    service.offline = true;
    unawaited(service.connections.single.controller.close());
    await tester.pump();
    expect(app.party.error, 'connection');
    expect(app.party.active, isTrue);
    await tester.pump(const Duration(seconds: 1));
    service.offline = false;
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(app.party.error, isNull);
    final again = service.connections.last.sent.first;
    expect(again['rejoin'], isTrue);
    expect(listOfMaps(again['runs']).single['items'], host.items);
    app.dispose();
  });

  testWidgets('the button opens a dialog to join and shows the party', (
    tester,
  ) async {
    await tester.pumpWidget(_wrap(PartyButton(party: app.party)));
    await tester.tap(find.text('组队'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'abc-2345');
    await tester.pump();
    expect(find.text('ABC234'), findsOneWidget);

    service.refuse = 'party_not_found';
    await tester.tap(find.text('加入队伍'));
    await tester.pump();
    await tester.pump();
    expect(find.text('组队码不存在'), findsOneWidget);
    expect(app.party.active, isFalse);

    service.refuse = null;
    await tester.tap(find.text('加入队伍'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Me (我)'), findsOneWidget);
    expect(find.text('Friend'), findsOneWidget);
    expect(find.text('房主'), findsOneWidget);
    expect(find.text('ABC234 · 2'), findsOneWidget);
    await tester.tap(find.text('退出队伍'));
    await tester.pumpAndSettle();
    expect(find.text('加入队伍'), findsOneWidget);
    app.dispose();
  });

  testWidgets(
    'notifications name the member, the host cost cannot be changed',
    (tester) async {
      Map<String, dynamic> pickup(String player) => {
        'key': 'divine',
        'name': '神圣石',
        'count': 2,
        'unitEx': 1,
        'totalEx': 2,
        'priced': true,
        'iconUrl': '',
        'player': player,
        'pickedUpUtc': DateTime.now().toUtc().toIso8601String(),
      };
      final source = TrackerSnapshot.fromJson({
        'inMap': true,
        'costFromParty': true,
        'currentCostName': '六词缀',
        'currentCostEx': 12,
        'recentPickups': [pickup('Friend'), pickup('')],
      });
      // Through the same serialization the notification window receives.
      app.applyForwardedState({
        'settings': app.settings,
        'snapshot': snapshotToJson(source),
      });
      await tester.pumpWidget(
        _wrap(
          Column(
            children: [
              Expanded(
                child: RecentLootSurface(
                  app: app,
                  onIdle: () {},
                  onClose: () {},
                ),
              ),
              Builder(
                builder: (context) => CostPresetSelector(
                  presets: const [],
                  selectedId: 'party',
                  fixedCost: CostPresetSelector.partyCost(
                    AppLocalizations.of(context),
                    app.snapshot,
                  ),
                  onChanged: (_) {},
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Friend 拾取了 神圣石 ×2'), findsOneWidget);
      expect(find.text('神圣石 ×2'), findsOneWidget);
      expect(find.text('房主 · 六词缀 · 12 E'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      app.dispose();
    },
  );
}
