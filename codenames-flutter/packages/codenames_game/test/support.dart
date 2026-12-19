import 'dart:convert';
import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:codenames_game/src/models/game_snapshot.dart';
import 'package:codenames_game/src/state/game_controller.dart';
import 'package:codenames_game/codenames_game.dart';

/// Written by the backend from real game states (codenames-backend/test/fixtures.spec.ts).
final fixtures = Directory('../../../codenames-backend/docs/fixtures');

Map<String, Object?> fixtureJson(String name) =>
    jsonDecode(File('${fixtures.path}/$name.json').readAsStringSync())
        as Map<String, Object?>;

GameSnapshot fixture(String name,
    [void Function(Map<String, Object?> json)? change]) {
  final json = fixtureJson(name);
  change?.call(json);
  return GameSnapshot.fromJson(json);
}

const alice = 'firebase-uid-alice';
const cara = 'firebase-uid-cara';

/// A table without a server: shows whatever snapshot it is given and records the moves made.
class FakeTable extends GameController {
  FakeTable(GameSnapshot first)
      : super(
          launch: GameLaunchConfig(
            gameId: first.gameId,
            backendOrigin: Uri.parse('http://localhost'),
            viewerId: first.selfPlayerId,
            viewerName: first.self.name,
            role: GameViewerRole.player,
            soundEnabled: false,
          ),
          host: StandaloneGameHost(playerId: first.selfPlayerId),
        ) {
    snapshot = first;
    connectionPhase = ConnectionPhase.connected;
  }

  final moves = <String>[];

  void show(GameSnapshot next) {
    snapshot = next;
    notifyListeners();
  }

  @override
  void giveClue(String clue, int number) => moves.add('clue $clue $number');

  @override
  void guessCard(int card) => moves.add('guess $card');

  @override
  void endTurn() => moves.add('end');

  @override
  void resume() => moves.add('resume');

  @override
  Future<void> leave() async => moves.add('leave');
}

Future<FakeTable> pumpTable(WidgetTester tester, GameSnapshot first,
    {Size size = const Size(1280, 800)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final table = FakeTable(first);
  addTearDown(table.dispose);
  await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(fontFamily: 'Roboto'),
      home: CodenamesScreen(
          launch: table.launch, host: table.host, controller: table)));
  await tester.pump();
  return table;
}

/// Pumps frame by frame, so timers and animations interleave as they do on screen.
Future<void> run(WidgetTester tester, int milliseconds) async {
  for (var ms = 0; ms < milliseconds; ms += 20) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}
