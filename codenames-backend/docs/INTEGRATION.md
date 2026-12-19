# Integration handover

The Flutter side is in [`codenames-flutter/docs/INTEGRATION.md`](../../codenames-flutter/docs/INTEGRATION.md). Placeholders are deliberate: the ElBat7a maintainer assigns them.

```yaml
game:
  slug: codenames
  display_name: Codenames
  platform_game_type_id: <assigned-by-maintainer>
  rulebook: docs/GAME_RULES.md
  player_counts: [4, 5, 6, 7, 8]
  teams: true   # `team: red | blue` per player, or else roster order alternates red, blue; the first of each team is its spymaster
  score_direction: higher
  rounds_per_match: one table
  config_schema: "gameConfig: { turnTimeoutSeconds?: integer 10-300 }; other keys are rejected"
  config_defaults: { turnTimeoutSeconds: 120 }
capabilities: { spectators: false, bots: [one level], practice: true, tournaments: false }
backend:
  repository: ./codenames-backend
  runtime: Node.js >=22 (tested with 26.15.0)
  install_command: npm ci
  start_command: npm run build && npm run start
  test_command: npm test
  backend_origin_env: GAME_BACKEND_URL_DEV / GAME_BACKEND_URL_PROD
  platform_base_url_env: PLATFORM_URL_DEV / PLATFORM_URL_PROD (chosen by CURRENT_ENV; required in production)
  initialize_path: /api/games/initialize
  health_paths: [/health/live, /health/ready]
  socket_path: /socket.io
  socket_namespace: /
  protocol_version: 1
  protocol_document: docs/PROTOCOL.md
  persistence: process memory
  restart_policy: a restart loses games in play; they are never given a winner
  scaling_model: single process only
  settlement_reconciliation: POST /api/games/internal/settlements and /settlements/retry
flutter:
  repository: ./codenames-flutter
  flutter_version: 3.50.3
  package_name: codenames_game
  exported_entrypoint: lib/codenames_game.dart
  screen_constructor: CodenamesScreen({required launch, required host})
  standalone_command: cd app && flutter run -d web-server --web-port 8110
  test_command: flutter test (package, app and example_host)
  supported_platforms: [web]
  orientation: portrait and landscape
  locales: [en]
  asset_manifest: THIRD_PARTY_NOTICES.md
verification:
  test_report: .github/workflows/ci.yml runs lint, builds and all tests
  two_client_demo: test/gateway.spec.ts plays a match with four socket clients, one reconnecting
  embedded_host_demo: codenames-flutter/example_host
known_limitations:
  - operatives can't point at cards for each other; they need the platform's chat or a call
  - no spectators, tournaments, ranked stats or durable recovery
  - a player who leaves counts as having lost and cannot return to that match
  - English words only; clues are not filtered for bad language
  - reports are tested against the local stub, not the real platform
  - web only; native builds are untested
```
