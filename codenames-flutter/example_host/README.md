# Codenames example host

A second host that embeds `codenames_game` with its own theme, navigation and `GameHost`.

```sh
flutter run -d web-server --web-port 8110 \
  --dart-define=BACKEND=http://localhost:3050 --dart-define=GAME_ID=<id> --dart-define=PLAYER_ID=alice
```

Get a `GAME_ID` from `npm run dev:launch` in `codenames-backend`.
