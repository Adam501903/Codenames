import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';

enum SoundCue { clue, hit, miss, assassin, shatter, win }

/// Plays the table's sounds. Audio is decoration: a blocked or missing player never affects the game.
class TableSounds {
  final Map<SoundCue, AudioPlayer> _players = {};

  void play(SoundCue cue) => unawaited(_play(cue));

  Future<void> _play(SoundCue cue) async {
    try {
      final player = _players[cue] ??= AudioPlayer()
        ..audioCache =
            AudioCache(prefix: 'packages/codenames_game/assets/codenames/');
      await player.stop();
      await player.play(AssetSource('${cue.name}.wav'));
    } catch (error) {
      debugPrint('Codenames sound ${cue.name} failed: $error');
    }
  }

  void dispose() {
    for (final player in _players.values) {
      unawaited(player.dispose().catchError((Object _) {}));
    }
    _players.clear();
  }
}
