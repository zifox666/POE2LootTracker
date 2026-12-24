import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'app_controller.dart';
import 'models.dart';
import 'party_service.dart';

/// Connects the tracker host with those of the other party members.
///
/// The hosts do the actual work: each reports what its own player gained, and merges what the others
/// gained in the same maps into its statistics. This class only carries their states.
class PartyController extends ChangeNotifier {
  PartyController(this.app, {PartyService? service})
    : service = service ?? PartyService();

  /// How often the host is asked for changes. Pickups are sent at once, see [pickedUp].
  static const pollInterval = Duration(milliseconds: 500);
  static const _retryDelays = [1, 2, 5, 10];

  final AppController app;
  final PartyService service;

  String? code;
  String self = '';
  List<PartyMember> members = const [];

  /// A [PartyException.code], or null while everything works.
  String? error;

  /// Creating or joining.
  bool busy = false;

  PartyConnection? _connection;
  StreamSubscription<PartyUpdate>? _subscription;
  Completer<void>? _entered;
  Timer? _poll;
  Timer? _retry;
  int _failures = 0;
  bool _sending = false;
  bool _sendAgain = false;
  bool _isHost = false;
  bool _disposed = false;
  String _lastSent = '';
  final _sentItems = <String, String>{};
  final _receivedItems = <String, (String, dynamic)>{};

  bool get active => code != null;

  /// Continues the party this client was in when it was last closed.
  void resume() {
    final saved = app.settings['partyCode']?.toString() ?? '';
    if (saved.isEmpty || active) return;
    code = saved;
    _notify();
    unawaited(_reconnect());
  }

  Future<void> create() => _enter({'op': 'create'});

  Future<void> join(String code) =>
      _enter({'op': 'join', 'code': code.trim().toUpperCase()});

  Future<void> _enter(Map<String, dynamic> first) async {
    if (busy || active) return;
    busy = true;
    error = null;
    _isHost = false;
    _notify();
    try {
      if ((app.settings['partyKey']?.toString() ?? '').isEmpty) {
        await app.updateSettings({'partyKey': _newKey()});
      }
      await _open(first);
      if (code case final code?) await app.updateSettings({'partyCode': code});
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
    if (busy || !active) return;
    final connection = _connection;
    _detach();
    code = null;
    error = null;
    self = '';
    members = const [];
    _receivedItems.clear();
    _notify();
    try {
      connection?.send({'op': 'leave'});
    } catch (_) {
      // Not connected: the server drops members it no longer hears from.
    }
    unawaited(connection?.close());
    await app.updateSettings({'partyCode': ''});
    await app.host.request('applyParty', {'members': const []});
  }

  /// Sends the own state right away instead of at the next poll.
  void pickedUp() => unawaited(_send());

  /// Connects, enters the party and waits for the server's first answer.
  Future<void> _open(Map<String, dynamic> first) async {
    final state = await _state();
    final connection = await service.connect();
    if (_disposed) {
      unawaited(connection.close());
      return;
    }
    final entered = _entered = Completer<void>();
    _connection = connection;
    _sentItems.clear();
    _receivedItems.clear();
    _subscription = connection.updates.listen(
      (update) => _receive(connection, update),
      onError: (Object exception) => _lost(
        connection,
        exception is PartyException ? exception.code : 'connection',
      ),
      onDone: () => _lost(connection, 'connection'),
      cancelOnError: true,
    );
    connection.send({
      ...first,
      'key': app.settings['partyKey'],
      ..._withoutKnownItems(state),
    });
    _lastSent = jsonEncode(state);
    await entered.future.timeout(
      const Duration(seconds: 12),
      onTimeout: () {
        _detach();
        unawaited(connection.close());
        throw const PartyException('connection');
      },
    );
    _failures = 0;
    _poll = Timer.periodic(pollInterval, (_) => unawaited(_send()));
  }

  void _receive(PartyConnection connection, PartyUpdate update) {
    if (!identical(connection, _connection)) return;
    final before = _visibleState;
    code = update.code;
    self = update.self;
    members = update.members;
    error = null;
    _isHost = members.any((member) => member.id == self && member.host);
    if (!(_entered?.isCompleted ?? true)) _entered!.complete();
    if (before != _visibleState) _notify();
    unawaited(
      _apply(update).catchError((Object exception) {
        debugPrint('party: could not apply the update: $exception');
      }),
    );
  }

  Future<void> _apply(PartyUpdate update) async {
    final present = <String>{};
    final others = <Map<String, dynamic>>[];
    for (final member in update.members) {
      if (member.id == update.self) continue;
      final runs = <Map<String, dynamic>>[];
      for (final run in member.runs) {
        final id = '${member.id}/${run['id']}';
        final revision = run['itemsRev']?.toString() ?? '';
        present.add(id);
        if (run['items'] is List) _receivedItems[id] = (revision, run['items']);
        final known = _receivedItems[id];
        if (known == null || known.$1 != revision) continue;
        runs.add({...run, 'items': known.$2});
      }
      others.add({
        'id': member.id,
        'name': member.name,
        'host': member.host,
        'runs': runs,
        'pickups': member.pickups,
      });
    }
    _receivedItems.removeWhere((id, _) => !present.contains(id));
    // An empty list would tell the host that the party is over, which is also right for a party of
    // one: there is nobody whose costs would apply.
    await app.host.request('applyParty', {'members': others});
  }

  void _lost(PartyConnection connection, String reason) {
    if (!identical(connection, _connection)) return;
    _detach();
    unawaited(connection.close());
    final entered = _entered;
    if (entered != null && !entered.isCompleted) {
      entered.completeError(PartyException(reason));
      return;
    }
    error = reason;
    _notify();
    _scheduleReconnect();
  }

  void _scheduleReconnect() {
    if (_disposed || !active) return;
    final delay = _retryDelays[min(_failures++, _retryDelays.length - 1)];
    _retry?.cancel();
    _retry = Timer(Duration(seconds: delay), () => unawaited(_reconnect()));
  }

  Future<void> _reconnect() async {
    final current = code;
    if (current == null || _disposed) return;
    try {
      await _open({
        'op': 'join',
        'code': current,
        'rejoin': true,
        'host': _isHost,
      });
    } on PartyException catch (exception) {
      if (code != current) return;
      error = exception.code;
      _notify();
      _scheduleReconnect();
    } catch (exception) {
      debugPrint('party: reconnect failed: $exception');
      _scheduleReconnect();
    }
  }

  Future<void> _send() async {
    final connection = _connection;
    if (connection == null || _poll == null) return;
    if (_sending) {
      _sendAgain = true;
      return;
    }
    _sending = true;
    try {
      do {
        _sendAgain = false;
        final state = await _state();
        if (!identical(connection, _connection)) return;
        final encoded = jsonEncode(state);
        if (encoded == _lastSent) continue;
        connection.send({'op': 'state', ..._withoutKnownItems(state)});
        _lastSent = encoded;
      } while (_sendAgain);
    } catch (exception) {
      debugPrint('party: could not send the state: $exception');
    } finally {
      _sending = false;
    }
  }

  Future<Map<String, dynamic>> _state() async {
    final value = await app.host.request('getPartyState');
    final state = value is Map
        ? value.cast<String, dynamic>()
        : const <String, dynamic>{};
    return {
      'name': state['name'] ?? '',
      'runs': [
        for (final run in listOfMaps(state['runs']))
          {
            ...run,
            'itemsRev': sha1
                .convert(utf8.encode(jsonEncode(run['items'])))
                .toString()
                .substring(0, 16),
          },
      ],
      'pickups': state['pickups'] ?? const [],
    };
  }

  /// Leaves out item lists that already went over the current connection.
  Map<String, dynamic> _withoutKnownItems(Map<String, dynamic> state) {
    final runs = listOfMaps(state['runs']);
    final known = Map.of(_sentItems);
    _sentItems
      ..clear()
      ..addEntries([
        for (final run in runs)
          MapEntry(run['id'] as String, run['itemsRev'] as String),
      ]);
    return {
      ...state,
      'runs': [
        for (final run in runs)
          known[run['id']] == run['itemsRev']
              ? ({...run}..remove('items'))
              : run,
      ],
    };
  }

  void _detach() {
    _poll?.cancel();
    _poll = null;
    _retry?.cancel();
    unawaited(_subscription?.cancel());
    _subscription = null;
    _connection = null;
  }

  String get _visibleState => jsonEncode([
    code,
    error,
    self,
    for (final member in members)
      [member.id, member.name, member.online, member.host],
  ]);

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
    final connection = _connection;
    _detach();
    unawaited(connection?.close());
    service.close();
    super.dispose();
  }
}
