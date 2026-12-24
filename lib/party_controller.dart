import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'app_controller.dart';
import 'models.dart';
import 'party_service.dart';

/// Keeps this client's loot statistics and those of its party in step with the party server.
///
/// Only item keys and counts travel; every client names and prices them itself, so the whole party
/// list reads in one language and one set of prices no matter who picked an item up.
class PartyController extends ChangeNotifier {
  PartyController(
    this.app, {
    PartyService? service,
    this.interval = const Duration(seconds: 3),
  }) : service = service ?? PartyService();

  final AppController app;
  final PartyService service;
  final Duration interval;

  String? code;
  String self = '';
  List<PartyMember> members = const [];

  /// What the selected member (or everyone, when null) gained and spent.
  List<LootEntry> loot = const [];
  String? selectedMemberId;

  /// A [PartyException.code], or null while everything works.
  String? error;

  /// Creating, joining or leaving.
  bool busy = false;

  final _items = <String, List<Map<String, dynamic>>>{};
  final _revisions = <String, String>{};
  Timer? _timer;
  Future<void>? _syncing;
  String? _sentRevision;
  String _lootSignature = '';
  bool _disposed = false;

  bool get active => code != null;
  String get name => app.settings['partyName']?.toString() ?? '';

  double get totalProfitEx =>
      members.fold(0, (total, member) => total + member.totalProfitEx);
  double get perHourEx =>
      members.fold(0, (total, member) => total + member.perHourEx);
  int get mapCount =>
      members.fold(0, (total, member) => total + member.mapCount);
  List<int> get kills => [
    for (var rarity = 0; rarity < 4; rarity++)
      members.fold(
        0,
        (total, member) =>
            total + (rarity < member.kills.length ? member.kills[rarity] : 0),
      ),
  ];

  /// Continues the party this client was in when it was last closed.
  void resume() {
    final saved = app.settings['partyCode']?.toString() ?? '';
    if (saved.isEmpty || active) return;
    code = saved;
    notifyListeners();
    _schedule(Duration.zero);
  }

  Future<void> create(String name) => _enter(name, service.create);

  Future<void> join(String name, String code) => _enter(
    name,
    (body) => service.sync(code.trim().toUpperCase(), {...body}),
  );

  Future<void> _enter(
    String name,
    Future<PartyState> Function(Map<String, dynamic> body) request,
  ) async {
    if (busy || active) return;
    busy = true;
    error = null;
    notifyListeners();
    try {
      await app.updateSettings({
        'partyName': name.trim(),
        if ((app.settings['partyKey']?.toString() ?? '').isEmpty)
          'partyKey': _newKey(),
      });
      _reset();
      final body = await _body();
      final state = await request(body);
      if (_disposed) return;
      code = state.code;
      await _apply(state, body['itemsRev'] as String);
      _schedule(interval);
      await app.updateSettings({'partyCode': state.code});
    } on PartyException catch (exception) {
      error = exception.code;
    } catch (exception) {
      app.setError('party: $exception');
    } finally {
      busy = false;
      _notify();
    }
  }

  Future<void> leave() async {
    final current = code;
    if (busy || current == null) return;
    busy = true;
    _timer?.cancel();
    notifyListeners();
    try {
      // A sync still on its way would put this client straight back into the party.
      await _syncing;
      _timer?.cancel();
      code = null;
      error = null;
      _reset();
      await app.updateSettings({'partyCode': ''});
      await service.leave(current, app.settings['partyKey'].toString());
    } on PartyException {
      // Unreachable: the server drops members it no longer hears from.
    } catch (exception) {
      app.setError('party: $exception');
    } finally {
      busy = false;
      _notify();
    }
  }

  Future<void> selectMember(String? id) async {
    selectedMemberId = id;
    await _describe();
    _notify();
  }

  /// Re-prices the list, for changes the snapshot does not show such as a manual price.
  Future<void> refreshLoot() async {
    if (!active) return;
    _lootSignature = '';
    await _describe();
    _notify();
  }

  void _schedule(Duration delay) {
    _timer?.cancel();
    if (_disposed) return;
    _timer = Timer(delay, () => _syncing = _sync());
  }

  Future<void> _sync() async {
    final current = code;
    if (current == null) return;
    try {
      final body = await _body();
      final state = await service.sync(current, {...body, 'rejoin': true});
      if (_disposed) return;
      await _apply(state, body['itemsRev'] as String);
      error = null;
    } on PartyException catch (exception) {
      error = exception.code;
    } catch (exception) {
      debugPrint('party: sync failed: $exception');
    }
    _notify();
    if (!busy) _schedule(interval);
  }

  Future<Map<String, dynamic>> _body() async {
    final items = listOfMaps(
      await app.host.request('getSessionItems'),
    ).take(1000).toList();
    final revision = sha1
        .convert(utf8.encode(jsonEncode(items)))
        .toString()
        .substring(0, 16);
    final snapshot = app.snapshot;
    return {
      'key': app.settings['partyKey'],
      'name': name,
      'summary': {
        'league': app.leagueName,
        'mapName': snapshot.mapName,
        'inMap': snapshot.inMap,
        'gameConnected': snapshot.gameConnected,
        'totalProfitEx': snapshot.totalProfitEx,
        'perHourEx': snapshot.perHourEx,
        'mapCount': snapshot.mapCount,
        'activeMs': snapshot.activeTime.inMilliseconds,
        'kills': snapshot.kills,
      },
      'itemsRev': revision,
      if (revision != _sentRevision) 'items': items,
      'known': _revisions,
    };
  }

  Future<void> _apply(PartyState state, String sentRevision) async {
    _sentRevision = state.needItems ? null : sentRevision;
    self = state.self;
    members = state.members;
    final present = {for (final member in members) member.id};
    _items.removeWhere((id, _) => !present.contains(id));
    _revisions.removeWhere((id, _) => !present.contains(id));
    for (final member in members) {
      final items = member.items;
      if (items == null) continue;
      _items[member.id] = items;
      _revisions[member.id] = member.itemsRev;
    }
    if (!present.contains(selectedMemberId)) selectedMemberId = null;
    await _describe();
  }

  Future<void> _describe() async {
    final selected = selectedMemberId;
    final signature = jsonEncode([
      selected,
      _revisions,
      app.snapshot.priceUpdatedUtc?.toIso8601String(),
      app.settings['language'],
    ]);
    if (signature == _lootSignature) return;
    final lines = await app.host.request('describeItems', {
      'items': [
        for (final entry in _items.entries)
          if (selected == null || entry.key == selected) ...entry.value,
      ],
    });
    // Another member may have been selected while the host was answering.
    if (selected != selectedMemberId) return;
    loot = listOfMaps(lines).map(LootEntry.fromJson).toList();
    _lootSignature = signature;
  }

  void _reset() {
    self = '';
    members = const [];
    loot = const [];
    selectedMemberId = null;
    _items.clear();
    _revisions.clear();
    _sentRevision = null;
    _lootSignature = '';
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  static String _newKey() {
    final random = Random.secure();
    return [
      for (var i = 0; i < 16; i++)
        random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    service.close();
    super.dispose();
  }
}
