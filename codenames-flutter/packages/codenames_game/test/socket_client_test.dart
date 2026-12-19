import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:codenames_game/src/data/game_socket_client.dart';
import 'package:codenames_game/codenames_game.dart';

import 'support.dart';

void main() {
  test('a move on a connection that died unnoticed is sent again on a new one',
      () async {
    final snapshot = fixtureJson('01-clue-spymaster');
    final moves = <Object?>[];
    final answered = Completer<void>();
    var connections = 0;
    // Just enough of Socket.IO. The first connection never answers a move.
    final server = await HttpServer.bind('127.0.0.1', 0);
    addTearDown(() => server.close(force: true));
    server.transform(WebSocketTransformer()).listen((socket) {
      final dead = ++connections == 1;
      socket.add('0{"sid":"a","upgrades":[],"pingInterval":25000,'
          '"pingTimeout":20000,"maxPayload":100000}');
      socket.listen((data) {
        final text = data as String;
        if (text.startsWith('40')) socket.add('40{"sid":"b"}');
        final event = RegExp(r'^42(\d+)(.*)$').firstMatch(text);
        if (event == null) return;
        final [name, body] = jsonDecode(event[2]!) as List;
        if (name == 'join-game') {
          socket.add('43${event[1]}${jsonEncode([snapshot])}');
        } else {
          moves.add(body);
          if (dead) return;
          socket.add('43${event[1]}[{"success":true}]');
          answered.complete();
        }
      });
    });

    final joined = Completer<void>();
    final client = await HttpOverrides.runWithHttpOverrides(
        () async => GameSocketClient(
              launch: GameLaunchConfig(
                gameId: snapshot['gameId']! as String,
                backendOrigin: Uri.parse('http://127.0.0.1:${server.port}'),
                viewerId: alice,
                viewerName: 'Alice',
                role: GameViewerRole.player,
              ),
              getToken: ({forceRefresh = false}) async => 'dev:$alice',
              onSnapshot: (_) {
                if (!joined.isCompleted) joined.complete();
              },
              onStatus: (_) {},
              onError: (message) => fail(message),
              onJoinRejected: (_, message) => fail(message),
              onKicked: (_) {},
              onPresence: (_, __) {},
            )..connect(),
        _RealNetwork());
    addTearDown(client.dispose);
    await joined.future;
    client.giveClue('Galaxy', 2, 0);
    await answered.future.timeout(const Duration(seconds: 15));

    expect(connections, 2);
    expect(moves, hasLength(2));
    // The same actionId, so a server that did get the first one ignores the second.
    expect(moves[1], moves[0]);
  });
}

class _RealNetwork extends HttpOverrides {}
