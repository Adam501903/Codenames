class PlayerView {
  const PlayerView({
    required this.id,
    required this.name,
    required this.team,
    required this.spymaster,
    this.bot = false,
    this.suspended = false,
    this.left = false,
  });

  final String id;
  final String name;

  /// 'red' or 'blue'.
  final String team;
  final bool spymaster;
  final bool bot;

  /// Away: the table doesn't wait for them until they resume.
  final bool suspended;
  final bool left;

  factory PlayerView.fromJson(Map<String, Object?> json) => PlayerView(
        id: _string(json['id']),
        name: _string(json['name']),
        team: _oneOf(teams, json['team']),
        spymaster: _bool(json['spymaster']),
        bot: json['bot'] == true,
        suspended: json['suspended'] == true,
        left: json['left'] == true,
      );
}

class CardView {
  const CardView({required this.word, this.color});

  final String word;

  /// Null until the card is open.
  final String? color;

  bool get open => color != null;

  factory CardView.fromJson(Map<String, Object?> json) => CardView(
        word: _string(json['word']),
        color: json['color'] == null ? null : _oneOf(colors, json['color']),
      );
}

/// One team's turn: the clue and the cards it opened.
class TurnView {
  const TurnView({
    required this.team,
    required this.cards,
    this.clue,
    this.number,
    this.missed = false,
  });

  final String team;
  final List<int> cards;
  final String? clue;

  /// 0 sets no limit.
  final int? number;

  /// The time ran out, so the card opened was a present to the other team.
  final bool missed;

  factory TurnView.fromJson(Map<String, Object?> json) => TurnView(
        team: _oneOf(teams, json['team']),
        cards: [for (final card in _list(json['cards'])) _card(card)],
        clue: json['clue'] as String?,
        number: json['number'] == null ? null : _int(json['number']),
        missed: json['missed'] == true,
      );
}

const teams = {'red', 'blue'};
const colors = {'red', 'blue', 'neutral', 'assassin'};
const boardSize = 25;

class GameSnapshot {
  const GameSnapshot({
    required this.gameId,
    required this.matchId,
    required this.revision,
    required this.phase,
    required this.serverTimeMs,
    required this.cards,
    required this.remaining,
    required this.turns,
    required this.players,
    required this.selfPlayerId,
    this.currentTeam,
    this.turnDeadlineMs,
    this.guessesLeft,
    this.key,
    this.canAct = false,
    this.canEndTurn = false,
    this.winnerTeam,
    this.endReason,
    this.ownerId,
    this.offlinePlayerIds = const [],
  });

  final String gameId;
  final int matchId;
  final int revision;

  /// 'CLUE', 'GUESS' or 'GAME_OVER'.
  final String phase;
  final int serverTimeMs;
  final List<CardView> cards;

  /// Words each team still has to find.
  final Map<String, int> remaining;

  /// Oldest first. The last one is being played.
  final List<TurnView> turns;
  final List<PlayerView> players;
  final String selfPlayerId;

  /// Null once the game is over.
  final String? currentTeam;

  /// Server epoch ms when whoever the table waits for is marked away.
  final int? turnDeadlineMs;

  /// Null outside GUESS, and for a clue without a limit.
  final int? guessesLeft;

  /// Every card's color: for spymasters, and for all once the game is over.
  final List<String>? key;

  /// The table waits for this player to give a clue or to guess.
  final bool canAct;
  final bool canEndTurn;
  final String? winnerTeam;

  /// 'words', 'assassin' or 'forfeit'.
  final String? endReason;

  /// The lobby owner, for games started from a lobby; null otherwise.
  final String? ownerId;

  /// Players whose connection dropped, as of joining (later changes arrive as presence events).
  final List<String> offlinePlayerIds;

  PlayerView get self =>
      players.firstWhere((player) => player.id == selfPlayerId);
  TurnView get turn => turns.last;

  factory GameSnapshot.fromJson(Map<String, Object?> json) {
    if (json['protocolVersion'] != 1) {
      throw const FormatException(
          'This game server uses an incompatible protocol');
    }
    final self = _object(json['self']);
    final remaining = _object(json['remaining']);
    final cards = [
      for (final card in _list(json['cards'])) CardView.fromJson(_object(card))
    ];
    final turns = [
      for (final turn in _list(json['turns'])) TurnView.fromJson(_object(turn))
    ];
    final players = [
      for (final player in _list(json['players']))
        PlayerView.fromJson(_object(player))
    ];
    final key = self['key'] == null
        ? null
        : [for (final color in _list(self['key'])) _oneOf(colors, color)];
    final selfId = _string(self['playerId']);
    if (cards.length != boardSize ||
        turns.isEmpty ||
        (key != null && key.length != boardSize) ||
        !players.any((player) => player.id == selfId)) {
      throw const FormatException('Snapshot table is invalid');
    }
    return GameSnapshot(
      gameId: _string(json['gameId']),
      matchId: _int(json['matchId']),
      revision: _int(json['revision']),
      phase: _oneOf(const {'CLUE', 'GUESS', 'GAME_OVER'}, json['phase']),
      serverTimeMs: _int(json['serverTimeMs']),
      cards: cards,
      remaining: {for (final team in teams) team: _int(remaining[team])},
      turns: turns,
      players: players,
      selfPlayerId: selfId,
      currentTeam: json['currentTeam'] == null
          ? null
          : _oneOf(teams, json['currentTeam']),
      turnDeadlineMs:
          json['turnDeadlineMs'] == null ? null : _int(json['turnDeadlineMs']),
      guessesLeft:
          json['guessesLeft'] == null ? null : _int(json['guessesLeft']),
      key: key,
      canAct: self['canAct'] == true,
      canEndTurn: self['canEndTurn'] == true,
      winnerTeam:
          json['winnerTeam'] == null ? null : _oneOf(teams, json['winnerTeam']),
      endReason: json['endReason'] as String?,
      ownerId: json['ownerId'] as String?,
      offlinePlayerIds: json['offlinePlayerIds'] == null
          ? const []
          : _list(json['offlinePlayerIds']).cast<String>(),
    );
  }
}

List<Object?> _list(Object? value) {
  if (value is! List) {
    throw const FormatException('Snapshot list is malformed');
  }
  return value;
}

String _oneOf(Set<String> known, Object? value) {
  if (!known.contains(value)) {
    throw const FormatException('Snapshot value is unknown');
  }
  return value! as String;
}

int _card(Object? value) {
  final card = _int(value);
  if (card < 0 || card >= boardSize) {
    throw const FormatException('Snapshot card is invalid');
  }
  return card;
}

Map<String, Object?> _object(Object? value) {
  if (value is! Map) {
    throw const FormatException('Snapshot object is malformed');
  }
  return value.map((key, item) => MapEntry(key.toString(), item));
}

String _string(Object? value) {
  if (value is! String) {
    throw const FormatException('Snapshot string is malformed');
  }
  return value;
}

int _int(Object? value) {
  if (value is! int) {
    throw const FormatException('Snapshot number is malformed');
  }
  return value;
}

bool _bool(Object? value) {
  if (value is! bool) {
    throw const FormatException('Snapshot flag is malformed');
  }
  return value;
}
