# Protocol v1

Socket.IO 4 on the default path and namespace, `auth: { token }`. HTTP uses `Authorization: Bearer <token>`. Tokens are Firebase ID tokens; `dev:<player-id>` works only with `DEV_AUTH_ENABLED=true` outside production. Every message carries a full snapshot for its recipient, never a delta.

## HTTP

| Route | Auth | Purpose |
|---|---|---|
| `POST /api/games/initialize` | HMAC | `{matchId, players[4-8]{id,name,isBot?,team?: "red"\|"blue"}, allowSpectating?: false, gameConfig?: {turnTimeoutSeconds?: 10–300}}`. Default 120. Give a `team` for all players or for none (then red, blue, red…); each needs 2. The first player of each team is its spymaster. At least one is a person. Idempotent per match; a different roster, order or config is 409. Returns `{success, data: {gameId, matchId}}` |
| `POST /api/games/:gameId/internal-status` | HMAC | `{}` → `{success, rejoinable, gameEnded}` |
| `POST /api/games/:gameId/internal-abandon` | HMAC | `{playerId, reason}`: that player leaves, which ends the game if their team has nobody left (`gameEnded`). Repeating it changes nothing |
| `DELETE /api/games/:gameId` | HMAC | `{}`. Idempotent rollback |
| `POST /api/games/internal/settlements`, `…/settlements/retry` | HMAC | Pending and exhausted platform reports; requeue the exhausted ones |
| `GET /api/games/:gameId/state` | Player | Own snapshot |
| `GET /api/games/:gameId/spectator-state` | Player | Always 403: spectating is not supported |
| `POST /api/games/:gameId/clue`, `/guess`, `/end-turn` | Player | Same bodies as `give-clue`, `guess-card` and `end-turn` |
| `GET /health/live`, `/health/ready` | None | Probes; ready turns 503 during shutdown |

Internal HMAC headers: `x-internal-timestamp` (Unix ms) and `x-internal-signature`, the hex HMAC-SHA256 of `${timestamp}.${JSON.stringify(body)}`.

## Socket events

| Direction | Event | Payload |
|---|---|---|
| → | `join-game`, `reconnect-game` | `{gameId, playerId}`. Ack: the snapshot plus `offlinePlayerIds` |
| → | `give-clue` | `{clue, number: 0–9, actionId, expectedRevision}`: the spymaster, in `CLUE`. 0 sets no limit |
| → | `guess-card` | `{card: 0–24, actionId, expectedRevision}`: an operative, in `GUESS`. Final |
| → | `end-turn` | `{actionId, expectedRevision}`: an operative, after at least one guess |
| → | `resume-game` | `{actionId, expectedRevision}`: an away player is back |
| → | `leave-game` | `{gameId}`: leaves for good |
| → | `rematch` | `{gameId}` after a lobby game. Owner = reopen the lobby, others = ready |
| ← | `game-state-sync` | Snapshot |
| ← | `game-ended` | Final snapshot |
| ← | `player-exited` | `{playerId, reason: "ABANDON"}`, only to the player who left |
| ← | `player-disconnected`, `player-reconnected` | `{playerId}` |
| ← | `action-accepted` | `{actionId, revision}` |
| ← | `move-error`, `error` | `{code, message, actionId?}` |

Commands are acknowledged with `{success: true, actionId, revision}` or `{success: false, code, message, actionId?}`. Codes: `INVALID_REQUEST`, `UNAUTHORIZED`, `FORBIDDEN`, `NOT_FOUND`, `CONFLICT`, `STALE_REVISION`, `RATE_LIMITED`, `UNAVAILABLE`, `INTERNAL`.

**Retries:** resending the same `actionId` returns the recorded answer; reusing it with other content is 409. **Concurrency:** a clue, guess or end of turn must carry a revision from after the last one, or it is `STALE_REVISION`: two operatives can't both open a card on the same table. Someone leaving, going away or resuming does not invalidate it. Resume ignores the revision.

**Limits:** 16 KB per message, 10 joins per minute and 40 commands per 10 s per socket.

## Snapshot

`protocolVersion`, `gameId`, `matchId`, `practiceMode`, `revision`, `phase`, `serverTimeMs`, `turnDeadlineMs?` (only while the table waits for people who are present, and never for someone alone with bots in a development game), and:

- `cards[25]`, row by row: `{word, color?}`. The color, `red`, `blue`, `neutral` or `assassin`, is there once the card is open.
- `startingTeam`, `currentTeam?` (until the game is over) and `remaining`: `{red, blue}`, the words still to find.
- `turns[]`, oldest first, the last being played: `{team, clue?, number?, cards[], missed?}`. `cards` are the indexes opened. `missed`: the time ran out, and the last card was opened for the other team.
- `guessesLeft?`: in `GUESS`, unless the clue sets no limit.
- `players[4-8]` in roster order: `{id, name, team, spymaster, bot?, suspended?, left?}`.
- `winnerTeam?`, `endReason?` (`words`, `assassin` or `forfeit`), and `ownerId?` for lobby games.
- `self`: `{playerId, key?, canAct?, canEndTurn?}`. `key` has all 25 colors.

Phases: `CLUE`, `GUESS`, `GAME_OVER`.

**The colors are secret:** `self.key` is only in the spymasters' snapshots until the game is over. Real examples are in `docs/fixtures/`; regenerate them with `UPDATE_FIXTURES=1 npm test`. The Flutter tests decode every one.

## Development lobby

`/api/dev/lobbies` exists only when `DEV_AUTH_ENABLED=true` and not in production. It is in memory and not a platform feature.

| Route | Body |
|---|---|
| `GET /` , `GET /:id` | Waiting lobbies; one lobby |
| `POST /` | `{playerId, name, isPrivate?}`. Only this response has a private lobby's 4-digit `passcode` |
| `POST /:id/join` | `{playerId, name, passcode?}`. Five wrong codes lock it for a minute |
| `POST /:id/role` | `{playerId, team, spymaster}`: a player's own choice. A bot gives up the spymaster's seat, a person doesn't |
| `POST /:id/bots`, `/:id/remove-bots` | `{playerId}`: the owner fills each team up to 2 with bots, or removes them. Someone joining takes a bot's place |
| `POST /:id/start` | `{playerId}`: the owner, once `canStart`: 2 players in each team |
| `POST /:id/leave` | `{playerId}`. The earliest remaining joiner inherits ownership, and the lobby closes with its last person |

## Reports to the platform

Only for matches made through `initialize`: a heartbeat every 30 s, `player-exit` for a player leaving, then `/matches/:id/finish` and `/game-sessions/end`. Each player gets `result`, `score` (their team's words found), `placement` (1 or 2) and `teamId` (`red` or `blue`). `statsAlreadyProcessed` is `false`: no stats are submitted. Bots are left out. A player who left has lost, whatever the score. Failed reports are retried with the identical body; the queue is in memory and lost on restart.
