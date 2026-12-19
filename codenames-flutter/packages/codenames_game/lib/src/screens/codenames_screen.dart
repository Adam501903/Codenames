import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../audio/table_sounds.dart';
import '../host/game_host.dart';
import '../models/game_launch_config.dart';
import '../models/game_snapshot.dart';
import '../state/game_controller.dart';
import '../widgets/screen_break.dart';
import '../widgets/table_backdrop.dart';
import '../widgets/word_card.dart';

class CodenamesScreen extends StatefulWidget {
  const CodenamesScreen({
    super.key,
    required this.launch,
    required this.host,
    @visibleForTesting this.controller,
  });

  final GameLaunchConfig launch;
  final GameHost host;

  /// Tests inject a pre-filled controller so the table can be rendered without a server.
  final GameController? controller;

  @override
  State<CodenamesScreen> createState() => _CodenamesScreenState();
}

class _CodenamesScreenState extends State<CodenamesScreen>
    with SingleTickerProviderStateMixin {
  late final GameController _controller;
  final _sounds = TableSounds();
  late bool _soundOn = widget.launch.soundEnabled;
  late final Timer _countdown;
  final _clue = TextEditingController();

  /// How many cards the clue is about; 0 sets no limit.
  int _number = 1;

  /// The card this player is about to open. Opening can't be undone, so it takes a second tap.
  int? _selected;

  /// The last snapshot that was followed.
  GameSnapshot? _seen;

  /// The revision this player last moved at, so a double tap does not send two moves.
  int? _movedAt;

  /// The last card is seen before the result covers the table.
  bool _showPopup = false;
  Timer? _popupTimer;

  /// The assassin breaks the screen of the team that found it.
  late final _breaking =
      AnimationController(vsync: this, duration: ScreenBreak.duration);
  Timer? _breakTimer;
  final _screenKey = GlobalKey();
  final _cardsKey = GlobalKey();

  /// The screen as it was when it broke, until the player looks at the table again.
  ui.Image? _broken;
  Offset _impact = Offset.zero;

  /// The assassin's card has filled and popped by then.
  static const _strikeAfter = Duration(milliseconds: 800);

  static const _pink = Color(0xFFFFB3B8);
  static const _lookPause = Duration(milliseconds: 2200);

  @override
  void initState() {
    super.initState();
    final injected = widget.controller;
    _controller = (injected ??
        GameController(launch: widget.launch, host: widget.host))
      ..addListener(_onTableChanged);
    _seen = _controller.snapshot;
    _showPopup = _seen?.phase == 'GAME_OVER';
    if (injected == null) _controller.connect();
    // Repaint the countdown each second while the table is waiting on someone.
    _countdown = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_controller.snapshot?.turnDeadlineMs != null) _refresh();
    });
  }

  @override
  void dispose() {
    _countdown.cancel();
    _popupTimer?.cancel();
    _breakTimer?.cancel();
    _breaking.dispose();
    _broken?.dispose();
    _controller.removeListener(_onTableChanged);
    if (widget.controller == null) _controller.dispose();
    _sounds.dispose();
    _clue.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  void _play(SoundCue cue) {
    if (_soundOn) _sounds.play(cue);
  }

  void _onTableChanged() {
    final snapshot = _controller.snapshot;
    if (snapshot != null && !identical(snapshot, _seen)) {
      final before = _seen;
      _seen = snapshot;
      before == null
          ? _showPopup = snapshot.phase == 'GAME_OVER'
          : _follow(snapshot, before);
    }
    // Refused, or perhaps lost with the connection: they may try again.
    if (_controller.errorMessage != null ||
        _controller.connectionPhase != ConnectionPhase.connected) {
      _movedAt = null;
    }
    _refresh();
  }

  void _follow(GameSnapshot next, GameSnapshot before) {
    if (_selected case final card?
        when next.cards[card].open || next.phase != 'GUESS' || !next.canAct) {
      _selected = null;
    }
    if (next.turns.length != before.turns.length) {
      _clue.clear();
      _number = 1;
    }
    final opened = [
      for (final (index, card) in next.cards.indexed)
        if (card.open && !before.cards[index].open) card.color
    ];
    if (opened.isNotEmpty) {
      _play(opened.contains('assassin')
          ? SoundCue.assassin
          : next.winnerTeam != null
              ? SoundCue.win
              : opened.last == before.currentTeam
                  ? SoundCue.hit
                  : SoundCue.miss);
    } else if (next.phase == 'GUESS' && before.phase == 'CLUE') {
      _play(SoundCue.clue);
    }
    if (next.phase == 'GAME_OVER' && before.phase != 'GAME_OVER') {
      final breaks = next.endReason == 'assassin' &&
          next.winnerTeam != next.self.team &&
          !MediaQuery.disableAnimationsOf(context);
      if (breaks) _breakTimer = Timer(_strikeAfter, _breakScreen);
      final pause = next.endReason == 'forfeit'
          ? Duration.zero
          : breaks
              ? _strikeAfter + ScreenBreak.duration
              : _lookPause;
      _popupTimer = Timer(pause, () {
        _showPopup = true;
        _refresh();
      });
    }
  }

  void _breakScreen() {
    // Right after a frame, when everything on the screen has been painted.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _showPopup) return;
      final screen = _screenKey.currentContext!.findRenderObject()!
          as RenderRepaintBoundary;
      final cards = _cardsKey.currentContext?.findRenderObject() as RenderBox?;
      if (cards == null) return;
      final index = _controller.snapshot!.cards
          .indexWhere((card) => card.color == 'assassin');
      final card = cards.localToGlobal(
          Offset((index % 5 + 0.5) * cards.size.width / 5,
              (index ~/ 5 + 0.5) * cards.size.height / 5),
          ancestor: screen);
      setState(() {
        // The card may have been scrolled out of sight.
        _impact = Offset(card.dx.clamp(0, screen.size.width),
            card.dy.clamp(0, screen.size.height));
        _broken = screen.toImageSync(
            pixelRatio: MediaQuery.devicePixelRatioOf(context));
      });
      HapticFeedback.heavyImpact();
      _play(SoundCue.shatter);
      _breaking.forward(from: 0);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _seeTable() {
    setState(() {
      _showPopup = false;
      _broken?.dispose();
      _broken = null;
    });
  }

  void _move(VoidCallback send) {
    if (_waitingForServer) return;
    setState(() => _movedAt = _controller.snapshot!.revision);
    send();
  }

  void _giveClue() {
    final word = _clue.text.trim();
    if (word.isEmpty) return;
    _move(() => _controller.giveClue(word, _number));
  }

  bool get _waitingForServer =>
      _movedAt != null && _movedAt == _controller.snapshot?.revision;

  Future<void> _leave() async {
    final snapshot = _controller.snapshot;
    final playing = snapshot != null &&
        snapshot.phase != 'GAME_OVER' &&
        _controller.kickedReason == null &&
        _controller.connectionPhase != ConnectionPhase.failed;
    if (playing) {
      final self = snapshot.self;
      final last = snapshot.players.every((player) =>
          player.id == self.id ||
          player.team != self.team ||
          player.bot ||
          player.left);
      final sure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: TableBackdrop.panel,
          title: const Text('Leave the game?',
              style: TextStyle(color: Colors.white)),
          content: Text(
              last
                  ? 'The other team wins if you do.'
                  : "You can't come back. Your team plays on without you.",
              style: const TextStyle(color: Colors.white70)),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('STAY', style: TextStyle(color: gold))),
            TextButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('LEAVE', style: TextStyle(color: _pink))),
          ],
        ),
      );
      if (sure != true) return;
    }
    await _controller.leave();
  }

  // ---------------------------------------------------------------- layout

  @override
  Widget build(BuildContext context) {
    final snapshot = _controller.snapshot;
    final failed = _controller.kickedReason != null ||
        _controller.connectionPhase == ConnectionPhase.failed;
    final theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(
          textTheme: theme.textTheme.apply(fontFamily: roundFont)),
      child: Scaffold(
        backgroundColor: TableBackdrop.ink,
        body: DefaultTextStyle.merge(
          style: const TextStyle(color: Colors.white, fontFamily: roundFont),
          child: Stack(
            children: [
              RepaintBoundary(
                key: _screenKey,
                child: TableBackdrop(
                  child: SafeArea(
                    child: Column(
                      children: [
                        _header(snapshot),
                        Expanded(
                          child: failed
                              ? _failure()
                              : snapshot == null
                                  ? const Center(
                                      child: CircularProgressIndicator(
                                          color: gold))
                                  : _table(snapshot),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (_broken case final screen? when !failed)
                Positioned.fill(
                  child: AbsorbPointer(
                    child: ScreenBreak(
                        time: _breaking, screen: screen, impact: _impact),
                  ),
                ),
              if (snapshot != null && _showPopup && !failed)
                _gameOver(snapshot),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(GameSnapshot? snapshot) {
    final seconds = _controller.secondsToDeadline;
    final reconnecting =
        _controller.connectionPhase == ConnectionPhase.reconnecting;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
      child: Row(
        children: [
          IconButton(
              tooltip: 'Leave',
              onPressed: _leave,
              icon: const Icon(Icons.logout_rounded, color: Colors.white)),
          Expanded(
            child: Center(
              child: reconnecting
                  ? const Text('Reconnecting…', style: TextStyle(color: _pink))
                  : seconds == null
                      ? null
                      : Semantics(
                          label: '$seconds seconds left',
                          excludeSemantics: true,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 18, vertical: 6),
                            decoration: BoxDecoration(
                              color: seconds <= 10
                                  ? TableBackdrop.red
                                  : Colors.black26,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                                '${seconds ~/ 60}:${'${seconds % 60}'.padLeft(2, '0')}',
                                style: const TextStyle(
                                    fontSize: 17, fontWeight: FontWeight.w800)),
                          ),
                        ),
            ),
          ),
          IconButton(
            tooltip: _soundOn ? 'Mute' : 'Sound on',
            onPressed: () => setState(() => _soundOn = !_soundOn),
            icon: Icon(
                _soundOn ? Icons.volume_up_rounded : Icons.volume_off_rounded,
                color: Colors.white),
          ),
        ],
      ),
    );
  }

  Widget _failure() {
    final kicked = _controller.kickedReason != null;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 18,
          children: [
            Text(
                kicked
                    ? 'You left this game.'
                    : _controller.errorMessage ?? 'The game is not available.',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 17)),
            Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 12,
              children: [
                _button('BACK', _leave),
                if (!kicked && _controller.canRetry)
                  _button('TRY AGAIN', _controller.connect),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _table(GameSnapshot snapshot) {
    return LayoutBuilder(builder: (context, constraints) {
      final width = math.min(constraints.maxWidth - 16, 900.0);
      // Everything except the cards takes about this much height.
      final room = (constraints.maxHeight - 330) / 5;
      final height = math.max(46.0, math.min(room, width / 5 * 0.8));
      return SingleChildScrollView(
        child: Center(
          child: SizedBox(
            width: width,
            child: Column(
              children: [
                const SizedBox(height: 6),
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 10,
                    children: [
                      for (final team in teams)
                        Expanded(child: _team(snapshot, team)),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                _status(snapshot),
                const SizedBox(height: 10),
                Column(key: _cardsKey, children: [
                  for (var row = 0; row < 5; row++)
                    SizedBox(
                      height: height,
                      child: Row(
                        children: [
                          for (var column = 0; column < 5; column++)
                            Expanded(child: _card(snapshot, row * 5 + column)),
                        ],
                      ),
                    ),
                ]),
                const SizedBox(height: 12),
                ConstrainedBox(
                  // Always the same height, so the log stays in its place.
                  constraints:
                      const BoxConstraints(minHeight: 60, maxWidth: 480),
                  child: _controls(snapshot),
                ),
                if (_controller.errorMessage case final error?)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(error,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: _pink)),
                  ),
                const SizedBox(height: 12),
                _log(snapshot),
                const SizedBox(height: 16),
              ],
            ),
          ),
        ),
      );
    });
  }

  Widget _card(GameSnapshot snapshot, int index) {
    final card = snapshot.cards[index];
    final canOpen = snapshot.phase == 'GUESS' &&
        snapshot.canAct &&
        !card.open &&
        !_waitingForServer;
    return Padding(
      padding: const EdgeInsets.all(3),
      child: WordCard(
        key: ValueKey('card-$index'),
        word: card.word,
        color: card.color ?? snapshot.key?[index],
        open: card.open,
        selected: _selected == index,
        spymaster: snapshot.self.spymaster,
        onTap: canOpen
            ? () =>
                setState(() => _selected = _selected == index ? null : index)
            : null,
      ),
    );
  }

  /// A team's words to go, its spymaster and its operatives.
  Widget _team(GameSnapshot snapshot, String team) {
    final active = snapshot.currentTeam == team;
    String names({required bool spymaster}) => [
          for (final player in snapshot.players)
            if (player.team == team && player.spymaster == spymaster)
              player.left
                  ? '${player.name} (left)'
                  : player.suspended
                      ? '${player.name} (away)'
                      : _controller.offlinePlayerIds.contains(player.id)
                          ? '${player.name} (offline)'
                          : player.name
        ].join(', ');
    Widget line(IconData icon, String role, String text) => Row(
          spacing: 5,
          children: [
            Icon(icon, size: 14, color: Colors.white70, semanticLabel: role),
            Expanded(
              child: Text(text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12.5, height: 1.2)),
            ),
          ],
        );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: TableBackdrop.of(team).withValues(alpha: active ? 1 : 0.45),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: active ? gold : Colors.transparent, width: 3),
      ),
      child: Row(
        spacing: 10,
        children: [
          Text('${snapshot.remaining[team]}',
              key: ValueKey('remaining-$team'),
              semanticsLabel: '$team: ${snapshot.remaining[team]} words to go',
              style: const TextStyle(
                  fontSize: 32, height: 1, fontWeight: FontWeight.w900)),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: 3,
              children: [
                line(Icons.key_rounded, 'Spymaster', names(spymaster: true)),
                line(Icons.search_rounded, 'Operatives',
                    names(spymaster: false)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// The clue, and who the table waits for.
  Widget _status(GameSnapshot snapshot) {
    final turn = snapshot.turn;
    return Semantics(
      container: true,
      liveRegion: true,
      child: Column(
        children: [
          SizedBox(
            height: 42,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: turn.clue == null
                  ? const Icon(Icons.more_horiz_rounded,
                      color: Colors.white38, size: 34)
                  : Text(_clueText(turn),
                      style: const TextStyle(
                          fontSize: 34,
                          color: gold,
                          fontWeight: FontWeight.w900)),
            ),
          ),
          Text(_statusText(snapshot),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 15)),
        ],
      ),
    );
  }

  static String _clueText(TurnView turn) =>
      '${turn.clue!.toUpperCase()} · ${turn.number == 0 ? '∞' : turn.number}';

  String _statusText(GameSnapshot snapshot) {
    final team = snapshot.currentTeam;
    if (team == null) return _endText(snapshot);
    final self = snapshot.self;
    final mine = self.team == team;
    final whose = mine ? 'Your' : 'The $team';
    if (snapshot.phase == 'CLUE') {
      if (snapshot.canAct) {
        return 'Give one word that leads to your $team cards';
      }
      final before = snapshot.turns.reversed.elementAtOrNull(1);
      return [
        if (before != null && before.missed)
          'The ${before.team} team ran out of time and lost a card.',
        '$whose spymaster is thinking of a clue',
      ].join(' ');
    }
    final left = snapshot.guessesLeft;
    final guesses = left == null
        ? 'no limit'
        : '$left ${left == 1 ? 'guess' : 'guesses'} left';
    return snapshot.canAct
        ? 'Tap the card it leads to ($guesses)'
        : '$whose operatives are guessing ($guesses)';
  }

  static String _endText(GameSnapshot snapshot) {
    final winner = snapshot.winnerTeam!;
    final loser = teams.firstWhere((team) => team != winner);
    return switch (snapshot.endReason) {
      'assassin' => 'The $loser team found the assassin',
      'forfeit' => 'The $loser team left the game',
      _ => "All of the $winner team's words are found",
    };
  }

  Widget _controls(GameSnapshot snapshot) {
    if (snapshot.phase == 'GAME_OVER') {
      return _button('RESULT', () => setState(() => _showPopup = true),
          wide: true);
    }
    if (snapshot.self.suspended) {
      return Column(
        children: [
          const Text('You ran out of time, so the table plays on without you.',
              textAlign: TextAlign.center),
          const SizedBox(height: 8),
          _button('RESUME PLAYING', _controller.resume, wide: true),
        ],
      );
    }
    if (!snapshot.canAct) return const SizedBox.shrink();
    if (snapshot.phase == 'CLUE') return _clueForm();
    final selected = _selected;
    return Row(
      spacing: 8,
      children: [
        Expanded(
          child: _button(
              selected == null
                  ? 'CHOOSE A CARD'
                  : 'OPEN ${snapshot.cards[selected].word.toUpperCase()}',
              selected == null || _waitingForServer
                  ? null
                  : () => _move(() => _controller.guessCard(selected)),
              wide: true),
        ),
        if (snapshot.canEndTurn)
          OutlinedButton(
            onPressed:
                _waitingForServer ? null : () => _move(_controller.endTurn),
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.white,
              minimumSize: const Size(0, 52),
              side: const BorderSide(color: TableBackdrop.line, width: 2),
              shape: const StadiumBorder(),
              textStyle: const TextStyle(
                  fontFamily: roundFont,
                  fontSize: 14,
                  letterSpacing: 1,
                  fontWeight: FontWeight.w800),
            ),
            child: const Text('END TURN'),
          ),
      ],
    );
  }

  Widget _clueForm() {
    Widget step(IconData icon, String label, int to) => IconButton(
          tooltip: label,
          onPressed:
              to < 0 || to > 9 ? null : () => setState(() => _number = to),
          color: gold,
          disabledColor: Colors.white24,
          icon: Icon(icon),
        );
    return Column(
      spacing: 8,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _clue,
                maxLength: 30,
                textInputAction: TextInputAction.done,
                onChanged: (_) => _refresh(),
                onSubmitted: (_) => _giveClue(),
                style: const TextStyle(color: Colors.white, fontSize: 18),
                decoration: InputDecoration(
                  hintText: 'One word',
                  hintStyle: const TextStyle(color: Colors.white54),
                  counterText: '',
                  filled: true,
                  fillColor: TableBackdrop.panel,
                  enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: const BorderSide(color: TableBackdrop.line)),
                  focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: const BorderSide(color: gold, width: 2)),
                ),
              ),
            ),
            step(Icons.remove_circle_rounded, 'Fewer cards', _number - 1),
            SizedBox(
              width: 28,
              child: Text(_number == 0 ? '∞' : '$_number',
                  key: const ValueKey('number'),
                  semanticsLabel: _number == 0 ? 'No limit' : '$_number cards',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 26, fontWeight: FontWeight.w900)),
            ),
            step(Icons.add_circle_rounded, 'More cards', _number + 1),
          ],
        ),
        _button('GIVE CLUE',
            _clue.text.trim().isEmpty || _waitingForServer ? null : _giveClue,
            wide: true),
      ],
    );
  }

  /// Every clue so far, newest first, with the cards it opened.
  Widget _log(GameSnapshot snapshot) {
    final told = snapshot.turns.reversed
        .where((turn) => turn.clue != null || turn.cards.isNotEmpty);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 4,
      children: [
        for (final turn in told)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: TableBackdrop.of(turn.team).withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text.rich(
              TextSpan(children: [
                TextSpan(
                    text: turn.clue == null ? 'No clue' : _clueText(turn),
                    style: const TextStyle(fontWeight: FontWeight.w800)),
                for (final index in turn.cards) ...[
                  TextSpan(text: '   ${snapshot.cards[index].word} '),
                  WidgetSpan(
                    alignment: PlaceholderAlignment.middle,
                    child: Icon(
                        snapshot.cards[index].color == turn.team
                            ? Icons.check_rounded
                            : Icons.close_rounded,
                        size: 15,
                        color: Colors.white),
                  ),
                ],
              ]),
              semanticsLabel: [
                '${turn.team}:',
                turn.clue == null ? 'no clue' : '${turn.clue} ${turn.number}',
                for (final index in turn.cards)
                  '${snapshot.cards[index].word}, ${snapshot.cards[index].color}',
              ].join(' '),
              style: const TextStyle(fontSize: 13),
            ),
          ),
      ],
    );
  }

  Widget _button(String label, VoidCallback? onPressed, {bool wide = false}) =>
      FilledButton(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: gold,
          foregroundColor: TableBackdrop.ink,
          disabledBackgroundColor: const Color(0xFF2A3B57),
          disabledForegroundColor: Colors.white60,
          minimumSize: Size(wide ? double.infinity : 120, 52),
          shape: const StadiumBorder(),
          textStyle: const TextStyle(
              fontFamily: roundFont,
              fontSize: 16,
              letterSpacing: 1,
              fontWeight: FontWeight.w800),
        ),
        child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      );

  Widget _gameOver(GameSnapshot snapshot) {
    final winner = snapshot.winnerTeam!;
    final won = winner == snapshot.self.team;
    return Positioned.fill(
      child: ColoredBox(
        color: const Color(0xB3060A14),
        child: SafeArea(
            child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Container(
              constraints: const BoxConstraints(maxWidth: 380),
              padding: const EdgeInsets.all(26),
              decoration: BoxDecoration(
                color: TableBackdrop.panel,
                borderRadius: BorderRadius.circular(28),
                border: Border.all(color: TableBackdrop.of(winner), width: 4),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 12,
                children: [
                  Icon(
                      snapshot.endReason == 'assassin' && !won
                          ? Icons.dangerous_rounded
                          : Icons.emoji_events_rounded,
                      size: 58,
                      color: won ? gold : TableBackdrop.line),
                  Text(won ? 'YOUR TEAM WINS' : '${winner.toUpperCase()} WINS',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          fontSize: 28, fontWeight: FontWeight.w900)),
                  Text(_endText(snapshot), textAlign: TextAlign.center),
                  const SizedBox(height: 4),
                  if (snapshot.ownerId != null)
                    _button(
                        snapshot.ownerId == snapshot.selfPlayerId
                            ? 'RESTART'
                            : 'READY',
                        _controller.rematch,
                        wide: true),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 12,
                    children: [
                      for (final (label, act) in [
                        ('SEE THE TABLE', _seeTable),
                        ('LEAVE', _leave),
                      ])
                        TextButton(
                            onPressed: act,
                            child: Text(label,
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700))),
                    ],
                  ),
                  if (_controller.errorMessage case final error?)
                    Text(error,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: _pink)),
                ],
              ),
            ),
          ),
        )),
      ),
    );
  }
}
