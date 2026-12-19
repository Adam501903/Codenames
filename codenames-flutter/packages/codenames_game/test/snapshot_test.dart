import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:codenames_game/src/audio/table_sounds.dart';

import 'support.dart';

void main() {
  test('every snapshot the server sends decodes', () {
    final names = fixtures
        .listSync()
        .map((file) => file.uri.pathSegments.last.replaceAll('.json', ''))
        .where((name) => fixtureJson(name).containsKey('protocolVersion'))
        .toList();
    expect(names, hasLength(6));
    for (final name in names) {
      expect(() => fixture(name), returnsNormally, reason: name);
    }
    final spymaster = fixture('01-clue-spymaster');
    expect((spymaster.key?.length, spymaster.canAct), (25, true));
    final waiting = fixture('02-clue-waiting');
    expect((waiting.key, waiting.canAct), (null, false));
    final guess = fixture('03-guess');
    expect((guess.turn.clue, guess.turn.number, guess.guessesLeft),
        ('Galaxy', 2, 3));
    expect(guess.offlinePlayerIds, [alice]);
    final again = fixture('04-guess-again');
    expect((again.cards[0].color, again.canEndTurn, again.remaining['red']),
        ('red', true, 8));
    final over = fixture('06-game-over');
    expect((over.winnerTeam, over.endReason, over.key?.length),
        ('red', 'assassin', 25));
  });

  test('malformed snapshots are refused', () {
    for (final change in <void Function(Map<String, Object?>)>[
      (json) => json['protocolVersion'] = 2,
      (json) => json['phase'] = 'DANCING',
      (json) => (json['cards']! as List).removeLast(),
      (json) => json['turns'] = <Object>[],
      (json) => ((json['cards']! as List).first as Map)['color'] = 'green',
      (json) => json['self'] = {'playerId': 'stranger'},
    ]) {
      expect(() => fixture('01-clue-spymaster', change), throwsFormatException);
    }
  });

  test('every sound has its file', () {
    final files = {
      for (final file in Directory('assets/codenames').listSync())
        file.uri.pathSegments.last
    };
    expect(files, {for (final cue in SoundCue.values) '${cue.name}.wav'});
  });
}
