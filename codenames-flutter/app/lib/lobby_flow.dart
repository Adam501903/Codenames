import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:codenames_game/codenames_game.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

const _muted = Color(0xFFB4C3DA);

/// Lifts text off the background.
const _onPattern = TextStyle(shadows: [
  Shadow(color: Color(0xE60A1220), blurRadius: 6, offset: Offset(0, 2)),
]);
const _pink = Color(0xFFFFB3B8);
const _seats = 8;

class LobbyBrowserPage extends StatefulWidget {
  const LobbyBrowserPage({super.key});

  @override
  State<LobbyBrowserPage> createState() => _LobbyBrowserPageState();
}

class _LobbyBrowserPageState extends State<LobbyBrowserPage> {
  final _backend = TextEditingController(
    text: const String.fromEnvironment(
      'BACKEND',
      defaultValue: 'http://localhost:3050',
    ),
  );
  // Two tabs must not open with the same player.
  final _playerId = TextEditingController(
    text: 'player-${1000 + Random().nextInt(9000)}',
  );
  final _playerName = TextEditingController(text: 'Player');
  bool _isPrivate = false;
  List<Map<String, dynamic>> _lobbies = [];
  String? _error;
  bool _busy = false;
  bool _loadingLobbies = false;
  late final Timer _lobbyPoller;

  @override
  void initState() {
    super.initState();
    _refreshLobbies();
    _lobbyPoller = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _refreshLobbies(),
    );
  }

  @override
  void dispose() {
    _lobbyPoller.cancel();
    _backend.dispose();
    _playerId.dispose();
    _playerName.dispose();
    super.dispose();
  }

  Uri? _backendUri() {
    final uri = Uri.tryParse(_backend.text.trim());
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      setState(() => _error = 'Enter a valid backend URL.');
      return null;
    }
    return uri;
  }

  Uri _lobbiesUri(
    Uri backend, [
    String? lobbyId,
    String? action,
  ]) =>
      backend.replace(
        path:
            '/api/dev/lobbies${lobbyId == null ? '' : '/$lobbyId'}${action == null ? '' : '/$action'}',
        query: null,
      );

  Future<Map<String, dynamic>> _send(
    Uri uri, {
    Map<String, Object?>? body,
  }) async {
    final response = body == null
        ? await http.get(uri).timeout(const Duration(seconds: 8))
        : await http
            .post(
              uri,
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode(body),
            )
            .timeout(const Duration(seconds: 8));
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('The backend returned an invalid response.');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final message = decoded['message'];
      throw StateError(message is String ? message : 'Lobby request failed.');
    }
    return decoded;
  }

  Future<void> _refreshLobbies() async {
    if (_loadingLobbies) return;
    final backend = _backendUri();
    if (backend == null) return;
    setState(() {
      _loadingLobbies = true;
      _error = null;
    });
    try {
      final response = await _send(_lobbiesUri(backend));
      final lobbies = response['lobbies'];
      if (lobbies is! List) {
        throw const FormatException('The backend did not return a lobby list.');
      }
      if (mounted) {
        setState(() {
          _lobbies = lobbies
              .whereType<Map>()
              .map((lobby) => Map<String, dynamic>.from(lobby))
              .toList();
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = 'Could not load lobbies: $error');
    } finally {
      if (mounted) setState(() => _loadingLobbies = false);
    }
  }

  Future<void> _createLobby() async {
    final backend = _backendUri();
    if (backend == null) return;
    final playerId = _playerId.text.trim();
    final name = _playerName.text.trim();
    if (playerId.isEmpty || name.isEmpty) {
      setState(() => _error = 'Enter your player ID and display name.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final lobby = await _send(
        _lobbiesUri(backend),
        body: {
          'playerId': playerId,
          'name': name,
          'isPrivate': _isPrivate,
        },
      );
      if (mounted) _openLobby(backend, lobby);
    } catch (error) {
      if (mounted) setState(() => _error = 'Could not open the table: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _joinLobby(Map<String, dynamic> lobby) async {
    final backend = _backendUri();
    if (backend == null) return;
    final playerId = _playerId.text.trim();
    final name = _playerName.text.trim();
    if (playerId.isEmpty || name.isEmpty) {
      setState(() => _error = 'Enter your player ID and display name.');
      return;
    }
    String? passcode;
    if (lobby['isPrivate'] == true) {
      passcode = await _askPasscode();
      if (passcode == null) return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final joined = await _send(
        _lobbiesUri(backend, lobby['id'] as String, 'join'),
        body: {
          'playerId': playerId,
          'name': name,
          if (passcode != null) 'passcode': passcode,
        },
      );
      // They typed it to get in, so keep it: they may need to invite others if they become the host.
      if (mounted) {
        _openLobby(backend, {
          ...joined,
          if (passcode != null) 'passcode': passcode,
        });
      }
    } catch (error) {
      await _refreshLobbies();
      if (mounted) setState(() => _error = 'Could not join the table: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _askPasscode() async {
    final controller = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Private lobby'),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: TextInputType.number,
          maxLength: 4,
          decoration: const InputDecoration(labelText: '4-digit passcode'),
          onSubmitted: (value) => Navigator.of(context).pop(value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text.trim()),
            child: const Text('Join'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (code == null) return null;
    if (!RegExp(r'^\d{4}$').hasMatch(code)) {
      setState(() => _error = 'The passcode must be 4 digits.');
      return null;
    }
    return code;
  }

  void _openLobby(Uri backend, Map<String, dynamic> lobby) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => LobbyWaitingPage(
          backend: backend,
          lobby: lobby,
          playerId: _playerId.text.trim(),
          playerName: _playerName.text.trim(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: TableBackdrop(
        child: Material(
          type: MaterialType.transparency,
          child: DefaultTextStyle.merge(
              style: _onPattern,
              child: SafeArea(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final wide = constraints.maxWidth >= 860;
                    return SingleChildScrollView(
                      padding: EdgeInsets.symmetric(
                        horizontal: wide ? 48 : 16,
                        vertical: wide ? 30 : 16,
                      ),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 1060),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const _Banner(),
                              const SizedBox(height: 22),
                              _player(wide),
                              const SizedBox(height: 18),
                              if (_error != null) ...[
                                Text(_error!,
                                    style: const TextStyle(color: _pink)),
                                const SizedBox(height: 14),
                              ],
                              if (wide)
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  spacing: 26,
                                  children: [
                                    Expanded(flex: 6, child: _newGame()),
                                    Expanded(flex: 5, child: _openGames()),
                                  ],
                                )
                              else ...[
                                _newGame(),
                                const SizedBox(height: 18),
                                _openGames(),
                              ],
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              )),
        ),
      ),
    );
  }

  Widget _player(bool wide) {
    Widget field(TextEditingController controller, String label) => TextField(
          controller: controller,
          decoration: InputDecoration(
            labelText: label,
            isDense: true,
            filled: true,
            fillColor: const Color(0xFF152238),
            border:
                UnderlineInputBorder(borderRadius: BorderRadius.circular(16)),
          ),
        );
    final fields = [
      field(_playerName, 'Your name'),
      field(_playerId, 'Player ID'),
      field(_backend, 'Server'),
    ];
    return wide
        ? Row(
            spacing: 14,
            children: [for (final each in fields) Expanded(child: each)],
          )
        : Column(spacing: 10, children: fields);
  }

  Widget _newGame() {
    return _Panel(
      title: 'New game',
      children: [
        SwitchListTile(
          value: _isPrivate,
          onChanged:
              _busy ? null : (value) => setState(() => _isPrivate = value),
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          activeThumbColor: gold,
          title: const Text(
            'Private game',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          subtitle: const Text(
            'Your friends join with a 4-digit code',
            style: TextStyle(color: _muted, fontSize: 12),
          ),
        ),
        const SizedBox(height: 10),
        _MainButton(
          _busy ? 'PLEASE WAIT…' : 'CREATE GAME',
          _busy ? null : _createLobby,
        ),
      ],
    );
  }

  Widget _openGames() {
    return _Panel(
      title: 'Open games',
      action: IconButton(
        tooltip: 'Refresh games',
        onPressed: _loadingLobbies ? null : _refreshLobbies,
        icon: const Icon(Icons.refresh_rounded, color: gold),
      ),
      children: [
        if (_lobbies.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 18),
            child: Text(
              'Nobody is waiting right now.',
              style: TextStyle(color: _muted),
            ),
          )
        else
          for (final lobby in _lobbies) _gameRow(lobby),
      ],
    );
  }

  Widget _gameRow(Map<String, dynamic> lobby) {
    final players = _playersOf(lobby);
    final host = players
        .where((player) => player['id'] == lobby['ownerId'])
        .map((player) => player['name'])
        .firstOrNull;
    // Bots give up their seats to people.
    final people = players.where((player) => player['isBot'] != true).length;
    final full = people >= _seats;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        spacing: 12,
        children: [
          SizedBox(
            width: 38,
            child: Text(
              '$people',
              semanticsLabel: '$people players',
              style: const TextStyle(
                color: gold,
                fontSize: 24,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  spacing: 6,
                  children: [
                    Flexible(
                      child: Text(
                        '$host',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                    if (lobby['isPrivate'] == true)
                      const Icon(Icons.lock_rounded, color: _muted, size: 15),
                  ],
                ),
                Text(
                  players
                      .where((player) => player['isBot'] != true)
                      .map((player) => player['name'])
                      .join(', '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: _muted, fontSize: 12),
                ),
              ],
            ),
          ),
          FilledButton(
            onPressed: _busy || full ? null : () => _joinLobby(lobby),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF3A5A8C),
              foregroundColor: Colors.white,
            ),
            child: Text(full ? 'Full' : 'Join'),
          ),
        ],
      ),
    );
  }
}

List<Map<String, dynamic>> _playersOf(Map<String, dynamic> lobby) =>
    (lobby['players'] as List? ?? const [])
        .whereType<Map>()
        .map((player) => Map<String, dynamic>.from(player))
        .toList();

class LobbyWaitingPage extends StatefulWidget {
  const LobbyWaitingPage({
    super.key,
    required this.backend,
    required this.lobby,
    required this.playerId,
    required this.playerName,
  });

  final Uri backend;
  final Map<String, dynamic> lobby;
  final String playerId;
  final String playerName;

  @override
  State<LobbyWaitingPage> createState() => _LobbyWaitingPageState();
}

class _LobbyWaitingPageState extends State<LobbyWaitingPage> {
  late Map<String, dynamic> _lobby = widget.lobby;
  late final Timer _poller;
  String? _error;
  bool _busy = false;
  bool _openingGame = false;
  String? _openedGameId;

  @override
  void initState() {
    super.initState();
    _openIfStarted();
    _poller = Timer.periodic(
      const Duration(seconds: 2),
      (_) => _refreshLobby(),
    );
  }

  @override
  void dispose() {
    _poller.cancel();
    // Leaving the waiting room frees the seat and hands ownership to the next player.
    unawaited(
      http
          .post(
            _lobbyUri('leave'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'playerId': widget.playerId}),
          )
          .then<void>((_) {}, onError: (_) {}),
    );
    super.dispose();
  }

  Uri _lobbyUri([String? action]) => widget.backend.replace(
        path:
            '/api/dev/lobbies/${widget.lobby['id']}${action == null ? '' : '/$action'}',
        query: null,
      );

  Future<Map<String, dynamic>> _send(
    Uri uri, {
    Map<String, Object?>? body,
  }) async {
    final response = body == null
        ? await http.get(uri).timeout(const Duration(seconds: 8))
        : await http
            .post(
              uri,
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode(body),
            )
            .timeout(const Duration(seconds: 8));
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('The backend returned an invalid response.');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final message = decoded['message'];
      throw StateError(message is String ? message : 'Lobby request failed.');
    }
    return decoded;
  }

  Future<void> _refreshLobby() async {
    if (_busy || _openingGame) return;
    try {
      final lobby = await _send(_lobbyUri());
      if (!mounted) return;
      setState(() {
        _lobby = lobby;
        _error = null;
      });
      _openIfStarted();
    } catch (error) {
      if (mounted) setState(() => _error = 'Could not refresh lobby: $error');
    }
  }

  /// Adds or removes the bots, or changes this player's own team and role.
  Future<void> _change(String action,
      [Map<String, Object?> what = const {}]) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final lobby = await _send(_lobbyUri(action),
          body: {'playerId': widget.playerId, ...what});
      if (mounted) setState(() => _lobby = lobby);
    } catch (error) {
      if (mounted) {
        setState(() =>
            _error = error is StateError ? error.message : 'Failed: $error');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _startGame() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final lobby = await _send(
        _lobbyUri('start'),
        body: {'playerId': widget.playerId},
      );
      if (!mounted) return;
      setState(() => _lobby = lobby);
      _openIfStarted();
    } catch (error) {
      if (mounted) setState(() => _error = 'Could not start game: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _openIfStarted() {
    final gameId = _lobby['gameId'];
    if (_openingGame ||
        gameId is! String ||
        gameId == _openedGameId ||
        !mounted) {
      return;
    }
    _openingGame = true;
    _openedGameId = gameId;
    Navigator.of(context)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => CodenamesScreen(
              launch: GameLaunchConfig(
                gameId: gameId,
                backendOrigin: widget.backend,
                viewerId: widget.playerId,
                viewerName: widget.playerName,
                role: GameViewerRole.player,
              ),
              host: StandaloneGameHost(
                playerId: widget.playerId,
                onReturn: () => Navigator.of(context).pop(),
              ),
            ),
          ),
        )
        .then((_) => _returnedFromGame());
  }

  /// Players who chose Play again stay for the rematch; players who left the game leave this room too.
  Future<void> _returnedFromGame() async {
    _openingGame = false;
    await _refreshLobby();
    if (!mounted) return;
    final players = _lobby['players'] as List? ?? const [];
    final stillIn = players.whereType<Map>().any(
          (player) => player['id'] == widget.playerId,
        );
    if (_error != null || !stillIn) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final players = _playersOf(_lobby);
    final isOwner = _lobby['ownerId'] == widget.playerId;
    final ready = _lobby['canStart'] == true;
    final bots = players.any((player) => player['isBot'] == true);
    // Only the host and those who typed it know the code; later refreshes don't repeat it.
    final passcode = widget.lobby['passcode'];
    return Scaffold(
      body: TableBackdrop(
        child: Material(
          type: MaterialType.transparency,
          child: DefaultTextStyle.merge(
              style: _onPattern,
              child: SafeArea(
                child: Stack(
                  children: [
                    Center(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(20, 56, 20, 20),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 640),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            spacing: 22,
                            children: [
                              const Text(
                                'Choose your team',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: gold,
                                  fontSize: 30,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                spacing: 12,
                                children: [
                                  for (final team in const ['red', 'blue'])
                                    Expanded(child: _team(team, players)),
                                ],
                              ),
                              if (passcode != null)
                                Text(
                                  'Code $passcode',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontSize: 26,
                                    letterSpacing: 4,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              if (_error != null)
                                Text(
                                  _error!,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(color: _pink),
                                ),
                              _MainButton(
                                !ready
                                    ? 'EACH TEAM NEEDS 2 PLAYERS'
                                    : isOwner
                                        ? 'START'
                                        : 'WAITING FOR THE HOST',
                                ready && isOwner && !_busy ? _startGame : null,
                              ),
                              if (isOwner && (bots || !ready))
                                OutlinedButton.icon(
                                  onPressed: _busy
                                      ? null
                                      : () => _change(
                                          ready ? 'remove-bots' : 'bots'),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: Colors.white,
                                    backgroundColor: const Color(0xFF152238),
                                    minimumSize:
                                        const Size(double.infinity, 54),
                                    shape: const StadiumBorder(),
                                    side: const BorderSide(
                                        color: TableBackdrop.line, width: 2),
                                  ),
                                  icon: const Icon(Icons.smart_toy_rounded),
                                  label: Text(
                                      ready ? 'REMOVE BOTS' : 'FILL WITH BOTS'),
                                ),
                              OutlinedButton.icon(
                                onPressed: () => Navigator.of(context).pop(),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: Colors.white,
                                  backgroundColor: const Color(0xFF152238),
                                  minimumSize: const Size(double.infinity, 54),
                                  shape: const StadiumBorder(),
                                  side:
                                      const BorderSide(color: _pink, width: 2),
                                ),
                                icon: const Icon(Icons.logout_rounded),
                                label: const Text('LEAVE LOBBY'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Leave',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.arrow_back_rounded,
                          color: Colors.white),
                    ),
                  ],
                ),
              )),
        ),
      ),
    );
  }

  /// Who is in a team, and this player's way into it.
  Widget _team(String team, List<Map<String, dynamic>> players) {
    final members = players.where((player) => player['team'] == team).toList();
    Widget role(String label, IconData icon, {required bool spymaster}) {
      final here =
          members.where((player) => player['spymaster'] == spymaster).toList();
      final mine = here.any((player) => player['id'] == widget.playerId);
      // A bot makes way for a person.
      final taken =
          spymaster && here.any((player) => !mine && player['isBot'] != true);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          Row(
            spacing: 6,
            children: [
              Icon(icon, size: 18, color: Colors.white70),
              Flexible(
                child: Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white70)),
              ),
            ],
          ),
          for (final player in here)
            Row(
              spacing: 6,
              children: [
                if (player['isBot'] == true)
                  const Icon(Icons.smart_toy_rounded, size: 18),
                Flexible(
                  child: Text(
                    '${player['name']}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color:
                          player['id'] == widget.playerId ? gold : Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
          if (!mine && !taken)
            OutlinedButton(
              key: ValueKey('$team-${spymaster ? 'spymaster' : 'operative'}'),
              onPressed: _busy
                  ? null
                  : () =>
                      _change('role', {'team': team, 'spymaster': spymaster}),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: const BorderSide(color: Colors.white70),
                shape: const StadiumBorder(),
              ),
              child: const Text('Sit here'),
            ),
        ],
      );
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: TableBackdrop.of(team),
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          Text(
            team.toUpperCase(),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900),
          ),
          role('Spymaster', Icons.key_rounded, spymaster: true),
          role('Operatives', Icons.search_rounded, spymaster: false),
        ],
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner();

  @override
  Widget build(BuildContext context) => const FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          spacing: 14,
          children: [
            Icon(Icons.search_rounded, color: gold, size: 48),
            Text(
              'CODENAMES',
              style: TextStyle(
                fontSize: 46,
                letterSpacing: 3,
                fontWeight: FontWeight.w900,
              ),
            ),
          ],
        ),
      );
}

class _Panel extends StatelessWidget {
  const _Panel({required this.title, required this.children, this.action});

  final String title;
  final List<Widget> children;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Material(
        color: const Color(0xFF1B2B45),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(26),
          side: BorderSide(color: TableBackdrop.line.withValues(alpha: 0.4)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: 44,
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    if (action case final action?) action,
                  ],
                ),
              ),
              ...children,
            ],
          ),
        ),
      );
}

class _MainButton extends StatelessWidget {
  const _MainButton(this.label, this.onPressed);

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => FilledButton(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: gold,
          foregroundColor: TableBackdrop.ink,
          disabledBackgroundColor: const Color(0xFF2A3B57),
          disabledForegroundColor: Colors.white60,
          minimumSize: const Size(double.infinity, 54),
          shape: const StadiumBorder(),
          textStyle: const TextStyle(
            fontFamily: roundFont,
            fontSize: 16,
            letterSpacing: 1,
            fontWeight: FontWeight.w800,
          ),
        ),
        child: Text(label),
      );
}
