import 'dart:async';

import 'package:socket_io_client/socket_io_client.dart' as io;

import '../models/game_launch_config.dart';
import '../models/game_snapshot.dart';
import '../models/action_id.dart';

class GameSocketClient {
  GameSocketClient({
    required this.launch,
    required this.getToken,
    required this.onSnapshot,
    required this.onStatus,
    required this.onError,
    required this.onJoinRejected,
    required this.onKicked,
    required this.onPresence,
  });

  final GameLaunchConfig launch;

  /// Asked on every (re)connect, so an expired Firebase token is replaced instead of reused.
  final Future<String?> Function({bool forceRefresh}) getToken;
  final void Function(GameSnapshot snapshot) onSnapshot;
  final void Function(bool connected) onStatus;
  final void Function(String message) onError;

  /// The server refused to seat this player (e.g. FORBIDDEN after leaving, NOT_FOUND after a restart).
  final void Function(String code, String message) onJoinRejected;

  /// This player was removed from the table: `ABANDON` (they left).
  final void Function(String reason) onKicked;
  final void Function(String playerId, bool online) onPresence;
  io.Socket? _socket;
  bool _forceRefresh = false;
  bool _authRetried = false;

  /// The last move, until the server answers it. Sent again after a reconnect, which is safe: the
  /// server plays an actionId only once.
  (String, Map<String, Object>)? _unanswered;
  Timer? _answerTimer;

  /// A connection can die unnoticed, for instance while the device sleeps. No answer for this long
  /// means it has.
  static const _answerTimeout = Duration(seconds: 4);

  void connect() {
    final socket = io.io(
      launch.backendOrigin.toString(),
      io.OptionBuilder()
          .setTransports(['websocket', 'polling'])
          .setAuthFn((send) {
            final force = _forceRefresh;
            _forceRefresh = false;
            getToken(forceRefresh: force).then(
              (token) => send({'token': token ?? ''}),
              onError: (Object _) => send({'token': ''}),
            );
          })
          .enableForceNew()
          .enableReconnection()
          .build(),
    );
    _socket = socket;
    socket.onConnect((_) {
      _authRetried = false;
      onStatus(true);
      socket.emitWithAck(
        'join-game',
        {'gameId': launch.gameId, 'playerId': launch.viewerId},
        ack: (dynamic data) {
          if (data is Map && data['success'] == false) {
            onJoinRejected('${data['code']}', '${data['message']}');
          } else {
            _handleSnapshot(data);
            if (_unanswered case (final event, final payload)?) {
              _emitWithAck(event, payload);
            }
          }
        },
      );
    });
    socket.onDisconnect((_) {
      _answerTimer?.cancel();
      onStatus(false);
    });
    socket.onConnectError((error) {
      onStatus(false);
      onError('Connection failed: $error');
    });
    socket.on('game-state-sync', _handleSnapshot);
    socket.on('move-error', (dynamic data) {
      final message = _messageOf(data);
      onError(message is String ? message : 'That move was not accepted.');
    });
    socket.on('player-exited', (dynamic data) {
      if (data is Map && data['playerId'] == launch.viewerId) {
        onKicked('${data['reason']}');
      }
    });
    socket.on('player-disconnected', (dynamic data) {
      if (data is Map && data['playerId'] is String) {
        onPresence(data['playerId'] as String, false);
      }
    });
    socket.on('player-reconnected', (dynamic data) {
      if (data is Map && data['playerId'] is String) {
        onPresence(data['playerId'] as String, true);
      }
    });
    socket.on('error', (dynamic data) {
      final message = data is Map ? data['message'] : null;
      // The server refused the handshake token: retry once with a force-refreshed one.
      if (message == 'Unauthorized' && !_authRetried) {
        _authRetried = true;
        _forceRefresh = true;
        socket.connect();
        return;
      }
      onError(message is String
          ? message
          : 'The game server rejected the request.');
    });
  }

  void giveClue(String clue, int number, int revision) {
    _emitWithAck('give-clue', {
      'clue': clue,
      'number': number,
      'actionId': createActionId(),
      'expectedRevision': revision,
    });
  }

  void guessCard(int card, int revision) {
    _emitWithAck('guess-card', {
      'card': card,
      'actionId': createActionId(),
      'expectedRevision': revision,
    });
  }

  void endTurn(int revision) {
    _emitControl('end-turn', revision);
  }

  void resume(int revision) {
    _emitControl('resume-game', revision);
  }

  Future<void> leaveGame() =>
      _request('leave-game', 'The server did not confirm leaving the table.');

  /// Game over: Restart for the lobby owner, Ready for everyone else.
  Future<void> rematch() =>
      _request('rematch', 'The server did not accept the rematch.');

  Future<void> _request(String event, String fallbackError) async {
    final socket = _socket;
    if (socket == null || !socket.connected) {
      throw StateError('The table is disconnected.');
    }
    final completer = Completer<void>();
    socket.emitWithAck(
      event,
      {'gameId': launch.gameId},
      ack: (dynamic response) {
        if (response is Map && response['success'] == true) {
          completer.complete();
        } else {
          final message = response is Map ? response['message'] : null;
          completer.completeError(
              StateError(message is String ? message : fallbackError));
        }
      },
    );
    await completer.future.timeout(const Duration(seconds: 8));
  }

  void dispose() {
    _answerTimer?.cancel();
    _socket?.dispose();
    _socket = null;
  }

  void _emitWithAck(String event, Map<String, Object> payload) {
    final socket = _socket;
    if (socket == null || !socket.connected) {
      onError(
          'You are reconnecting. Wait for the table to sync before trying again.');
      return;
    }
    final move = _unanswered = (event, payload);
    _answerTimer?.cancel();
    _answerTimer = Timer(_answerTimeout, () {
      dispose();
      connect();
    });
    socket.emitWithAck(
      event,
      payload,
      ack: (dynamic response) {
        if (_unanswered == move) {
          _unanswered = null;
          _answerTimer?.cancel();
        }
        if (response is Map && response['success'] != true) {
          final message = _messageOf(response);
          onError(message is String
              ? message
              : 'The game server rejected the request.');
        }
      },
    );
  }

  /// The server's reason, except where it speaks of revisions.
  static Object? _messageOf(Object? reply) => reply is! Map
      ? null
      : reply['code'] == 'STALE_REVISION'
          ? 'Too late: the table has already moved on.'
          : reply['message'];

  void _emitControl(String event, int revision) {
    _emitWithAck(event, {
      'actionId': createActionId(),
      'expectedRevision': revision,
    });
  }

  void _handleSnapshot(dynamic data) {
    try {
      if (data is! Map) {
        throw const FormatException('Snapshot is not an object');
      }
      final snapshot = GameSnapshot.fromJson(
          data.map((key, value) => MapEntry(key.toString(), value)));
      if (snapshot.gameId != launch.gameId) {
        throw const FormatException('Snapshot belongs to another game');
      }
      onSnapshot(snapshot);
    } on FormatException catch (error) {
      onError(error.message);
    }
  }
}
