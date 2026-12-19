import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:codenames_standalone/lobby_flow.dart';
import 'package:codenames_standalone/main.dart';

Map<String, dynamic> seat(String id, String team,
        {bool spymaster = false, bool bot = false}) =>
    {
      'id': id,
      'name': id.toUpperCase(),
      'team': team,
      'spymaster': spymaster,
      if (bot) 'isBot': true,
    };

Map<String, dynamic> room(List<Map<String, dynamic>> players,
        {bool canStart = false}) =>
    {
      'id': 'x',
      'ownerId': 'a',
      'status': 'WAITING',
      'canStart': canStart,
      'players': players,
    };

void main() {
  final pair = room([
    seat('a', 'red', spymaster: true),
    seat('b', 'blue', spymaster: true),
  ]);

  for (final size in const [Size(1280, 800), Size(390, 844)]) {
    void use(WidgetTester tester) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    testWidgets('a private game is created at $size', (tester) async {
      use(tester);
      Map<String, dynamic>? created;
      final server = MockClient((request) async {
        if (request.method == 'POST') {
          created = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response('{"message":"stop here"}', 409);
        }
        return http.Response(
            jsonEncode({
              'lobbies': [
                pair,
                room([for (var at = 0; at < 8; at++) seat('p$at', 'red')]),
              ]
            }),
            200);
      });
      await http.runWithClient(() async {
        await tester.pumpWidget(const CodenamesStandaloneApp());
        await tester.pumpAndSettle();
        expect(find.text('Join'), findsOneWidget);
        expect(find.text('Full'), findsOneWidget);
        for (final finder in [find.byType(Switch), find.text('CREATE GAME')]) {
          await tester.ensureVisible(finder);
          await tester.tap(finder);
          await tester.pumpAndSettle();
        }
        expect(created!['isPrivate'], isTrue);
        expect(find.textContaining('stop here'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      }, () => server);
    });

    testWidgets('players choose a seat and the host starts at $size',
        (tester) async {
      use(tester);
      final sent = <String>[];
      final server = MockClient((request) async {
        if (request.method == 'POST') {
          sent.add('${request.url.pathSegments.last} ${request.body}');
        }
        return http.Response(jsonEncode(pair), 200);
      });
      await http.runWithClient(() async {
        Future<void> open(String playerId, Map<String, dynamic> lobby) async {
          await tester.pumpWidget(MaterialApp(
              home: LobbyWaitingPage(
                  key: UniqueKey(),
                  backend: Uri.parse('http://localhost:1'),
                  playerId: playerId,
                  playerName: playerId,
                  lobby: lobby)));
          await tester.pump();
        }

        await open('b', {...pair, 'passcode': '4821'});
        expect(find.text('Code 4821'), findsOneWidget);
        expect(find.text('EACH TEAM NEEDS 2 PLAYERS'), findsOneWidget);
        expect(find.text('FILL WITH BOTS'), findsNothing, reason: 'not host');
        expect(find.byKey(const ValueKey('red-spymaster')), findsNothing,
            reason: 'a person sits there');
        await tester.tap(find.byKey(const ValueKey('red-operative')));
        await tester.pump();
        expect(
            sent.last, 'role {"playerId":"b","team":"red","spymaster":false}');

        await open('a', pair);
        await tester.ensureVisible(find.text('FILL WITH BOTS'));
        await tester.tap(find.text('FILL WITH BOTS'));
        await tester.pump();
        expect(sent.last, 'bots {"playerId":"a"}');

        final full = room([
          seat('a', 'red', spymaster: true),
          seat('bot-1', 'red', bot: true),
          seat('bot-2', 'blue', spymaster: true, bot: true),
          seat('b', 'blue'),
        ], canStart: true);
        await open('a', full);
        expect(find.text('START'), findsOneWidget);
        expect(find.text('REMOVE BOTS'), findsOneWidget);
        expect(find.byKey(const ValueKey('blue-spymaster')), findsOneWidget,
            reason: 'a bot makes way');
        await open('b', full);
        expect(find.text('WAITING FOR THE HOST'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      }, () => server);
    });

    testWidgets('someone who joined can leave again at $size', (tester) async {
      use(tester);
      final sent = <String>[];
      final server = MockClient((request) async {
        if (request.method == 'POST') {
          sent.add('${request.url.pathSegments.last} ${request.body}');
        }
        return http.Response(jsonEncode(pair), 200);
      });
      await http.runWithClient(() async {
        await tester.pumpWidget(MaterialApp(
            home: Builder(
                builder: (context) => TextButton(
                    onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                            builder: (_) => LobbyWaitingPage(
                                backend: Uri.parse('http://localhost:1'),
                                playerId: 'b',
                                playerName: 'b',
                                lobby: pair))),
                    child: const Text('lobby list')))));
        await tester.tap(find.text('lobby list'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('LEAVE LOBBY'));
        await tester.tap(find.text('LEAVE LOBBY'));
        await tester.pumpAndSettle();
        expect(find.text('lobby list'), findsOneWidget);
        expect(sent, ['leave {"playerId":"b"}']);
      }, () => server);
    });
  }
}
