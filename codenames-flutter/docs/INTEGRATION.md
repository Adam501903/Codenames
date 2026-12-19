# Embedding the Codenames table

Add a path dependency on `packages/codenames_game` and open the screen:

```dart
CodenamesScreen(
  launch: GameLaunchConfig(
    gameId: backendGameId,
    matchId: matchId,
    backendOrigin: Uri.parse(gameBackendOrigin),
    viewerId: firebaseUid,
    viewerName: displayName,
    role: GameViewerRole.player,
  ),
  host: ElBat7aCodenamesHost(...),
)
```

Implement `GameHost`: `getIdToken` (called on every connect, with `forceRefresh: true` after a rejected token), `buildAvatar`, `onGameFinished`, `onLeaveRequested` and `onReturnToLobby`. `StandaloneGameHost` is for development only. `example_host/` embeds the screen with its own adapter and nothing from the standalone app; use it as the template.

Teams, roles and the turn limit are set by the platform's signed `initialize`, not here.

- **Layout:** one column that fills the space it gets, on phones and desktops. On a low screen it scrolls.
- **Input:** tapping a card selects it and a button opens it, as that can't be undone. Everything is reachable by keyboard and screen reader.
- **Motion:** an opened card fills and pops, and the assassin breaks the screen of the team that found it. With the system's reduced-motion setting the screen doesn't break.
- **Sound:** `launch.soundEnabled` is the starting setting, and the player can mute.
