import 'dart:async';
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
    required this.host,
    this.runs = const [],
    this.pickups = const [],
  });

  final String id;
  final String name;
  final bool online;

  /// The host's costs apply to the maps the party runs together.
  final bool host;

  /// Passed on to the tracker host as they are, apart from the items the server leaves out when
  /// this client already has them.
  final List<Map<String, dynamic>> runs;
  final List<Map<String, dynamic>> pickups;

  factory PartyMember.fromJson(Map<String, dynamic> json) => PartyMember(
    id: json['id'] as String? ?? '',
    name: json['name'] as String? ?? '',
    online: json['online'] as bool? ?? false,
    host: json['host'] as bool? ?? false,
    runs: listOfMaps(json['runs']),
    pickups: listOfMaps(json['pickups']),
  );
}

class PartyUpdate {
  const PartyUpdate({
    required this.code,
    required this.self,
    required this.members,
  });
  final String code;
  final String self;
  final List<PartyMember> members;

  factory PartyUpdate.fromJson(Map<String, dynamic> json) => PartyUpdate(
    code: json['code'] as String? ?? '',
    self: json['self'] as String? ?? '',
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

/// One open connection to the party server.
abstract class PartyConnection {
  /// Ends when the connection is lost. Emits a [PartyException] when the server refuses.
  Stream<PartyUpdate> get updates;
  void send(Map<String, dynamic> message);
  Future<void> close();
}

class PartyService {
  PartyService({String baseUrl = partyServerUrl})
    : _url = baseUrl.replaceFirst(RegExp('^http'), 'ws');

  final String _url;
  HttpClient? _client;

  Future<PartyConnection> connect() async {
    try {
      // Created on first use, so it follows the system proxy set up at launch.
      final client = _client ??= HttpClient()
        ..connectionTimeout = const Duration(seconds: 8)
        ..userAgent = 'POE2LootTracker';
      final socket = await WebSocket.connect(
        '$_url/v2/party',
        customClient: client,
      ).timeout(const Duration(seconds: 12));
      // Also notices a connection that died without being closed.
      socket.pingInterval = const Duration(seconds: 15);
      return _SocketConnection(socket);
    } catch (_) {
      throw const PartyException('connection');
    }
  }

  void close() => _client?.close(force: true);
}

class _SocketConnection implements PartyConnection {
  _SocketConnection(this._socket);
  final WebSocket _socket;

  @override
  late final Stream<PartyUpdate> updates = _socket.map((message) {
    final json = (jsonDecode(message as String) as Map).cast<String, dynamic>();
    if (json['error'] case final String error) throw PartyException(error);
    return PartyUpdate.fromJson(json);
  });

  @override
  void send(Map<String, dynamic> message) => _socket.add(jsonEncode(message));

  @override
  Future<void> close() async {
    try {
      await _socket.close().timeout(const Duration(seconds: 2));
    } catch (_) {}
  }
}
