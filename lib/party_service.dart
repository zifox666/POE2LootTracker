import 'dart:convert';
import 'dart:io';

import 'models.dart';

/// Overridable at build time to point a development build at a local server.
const partyServerUrl = String.fromEnvironment(
  'PARTY_URL',
  defaultValue: 'https://loot.newdoublex.space',
);

/// Codes are made of these letters: no 0/O or 1/I.
const partyCodeAlphabet = '23456789ABCDEFGHJKLMNPQRSTUVWXYZ';
const partyCodeLength = 6;

class PartyMember {
  const PartyMember({
    required this.id,
    required this.name,
    required this.online,
    required this.league,
    required this.mapName,
    required this.inMap,
    required this.gameConnected,
    required this.totalProfitEx,
    required this.perHourEx,
    required this.mapCount,
    required this.activeTime,
    required this.kills,
    required this.itemsRev,
    required this.items,
  });

  final String id;
  final String name;
  final bool online;
  final String league;
  final String mapName;
  final bool inMap;
  final bool gameConnected;
  final double totalProfitEx;
  final double perHourEx;
  final int mapCount;
  final Duration activeTime;
  final List<int> kills;
  final String itemsRev;

  /// `{key, count}` maps, or null when the server left them out because this client has them.
  final List<Map<String, dynamic>>? items;

  factory PartyMember.fromJson(Map<String, dynamic> json) {
    final summary = json['summary'] is Map
        ? (json['summary'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};
    return PartyMember(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      online: json['online'] as bool? ?? false,
      league: summary['league'] as String? ?? '',
      mapName: summary['mapName'] as String? ?? '',
      inMap: summary['inMap'] as bool? ?? false,
      gameConnected: summary['gameConnected'] as bool? ?? false,
      totalProfitEx: (summary['totalProfitEx'] as num?)?.toDouble() ?? 0,
      perHourEx: (summary['perHourEx'] as num?)?.toDouble() ?? 0,
      mapCount: (summary['mapCount'] as num?)?.toInt() ?? 0,
      activeTime: Duration(
        milliseconds: (summary['activeMs'] as num?)?.toInt() ?? 0,
      ),
      kills: intList(summary['kills']),
      itemsRev: json['itemsRev'] as String? ?? '',
      items: json['items'] is List ? listOfMaps(json['items']) : null,
    );
  }
}

class PartyState {
  const PartyState({
    required this.code,
    required this.self,
    required this.needItems,
    required this.members,
  });
  final String code;
  final String self;
  final bool needItems;
  final List<PartyMember> members;

  factory PartyState.fromJson(Map<String, dynamic> json) => PartyState(
    code: json['code'] as String? ?? '',
    self: json['self'] as String? ?? '',
    needItems: json['needItems'] as bool? ?? false,
    members: listOfMaps(json['members']).map(PartyMember.fromJson).toList(),
  );
}

class PartyException implements Exception {
  const PartyException(this.code);

  /// The server's error code, or `connection` when it could not be reached.
  final String code;
  @override
  String toString() => 'PartyException: $code';
}

class PartyService {
  PartyService({String baseUrl = partyServerUrl}) : _base = Uri.parse(baseUrl) {
    _client.connectionTimeout = const Duration(seconds: 8);
  }

  final Uri _base;
  final _client = HttpClient();

  Future<PartyState> create(Map<String, dynamic> body) async =>
      PartyState.fromJson(await _post('/v1/parties', body));

  Future<PartyState> sync(String code, Map<String, dynamic> body) async =>
      PartyState.fromJson(await _post('/v1/parties/$code/sync', body));

  Future<void> leave(String code, String key) =>
      _post('/v1/parties/$code/leave', {'key': key});

  Future<Map<String, dynamic>> _post(
    String path,
    Map<String, dynamic> body,
  ) async {
    try {
      return await _send(path, body).timeout(const Duration(seconds: 15));
    } on PartyException {
      rethrow;
    } catch (_) {
      throw const PartyException('connection');
    }
  }

  Future<Map<String, dynamic>> _send(
    String path,
    Map<String, dynamic> body,
  ) async {
    final request = await _client.postUrl(_base.resolve(path));
    request.headers.contentType = ContentType.json;
    request.headers.set(HttpHeaders.userAgentHeader, 'POE2LootTracker');
    request.add(utf8.encode(jsonEncode(body)));
    final response = await request.close();
    final value = jsonDecode(await utf8.decoder.bind(response).join());
    final result = (value as Map).cast<String, dynamic>();
    if (response.statusCode != HttpStatus.ok) {
      throw PartyException(result['error']?.toString() ?? 'connection');
    }
    return result;
  }

  void close() => _client.close(force: true);
}
