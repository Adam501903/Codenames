# SpyGame for ElBat7a

A word game for two teams of spies, for 4 to 8 players, with bots for empty seats. Built to [GAME_DEVELOPMENT_GUIDE.md](./GAME_DEVELOPMENT_GUIDE.md):

- [spygame-backend/](./spygame-backend/): the rules, words, bots and game server (NestJS, Socket.IO).
- [spygame-flutter/](./spygame-flutter/): the embeddable table (`packages/spy_game`), a standalone app and a second host that proves it embeds.

The rules are in [GAME_RULES.md](./spygame-backend/docs/GAME_RULES.md) and the API in [PROTOCOL.md](./spygame-backend/docs/PROTOCOL.md). To change the words, edit [words.ts](./spygame-backend/src/domain/words.ts) and run `UPDATE_FIXTURES=1 npm test`.

## Play locally

```sh
cd spygame-backend
cp .env.example .env     # then set INTERNAL_API_SECRET, and empty PLATFORM_URL_DEV to turn reporting off
npm ci && npm run build && npm start       # http://localhost:3050
```

```sh
cd spygame-flutter/app
flutter run -d web-server --web-port 8110  # http://localhost:8110
```

Create a game, then join it from other tabs or devices, each with a **different player ID**, or press **Fill with bots** to play alone.

## Checks

```sh
cd spygame-backend && npm run lint && npm run build && npm test
cd spygame-flutter/packages/spy_game && flutter analyze && flutter test
cd spygame-flutter/app && flutter analyze && flutter test && flutter build web
cd spygame-flutter/example_host && flutter analyze && flutter test && flutter build web
```
