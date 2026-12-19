# Asset and license inventory

## Sounds and artwork

The sounds in `codenames-flutter/packages/codenames_game/assets/codenames/` are synthesized by that package's `tool/generate_sounds.py`, without samples. The table is drawn in code. The word list was written for this project.

"Codenames" is also the name of a published board game by Czech Games Edition. **Open item:** settle the public name with the ElBat7a maintainer before a release.

## Dependencies

| Dependency | License | Use |
|---|---|---|
| `audioplayers` | MIT | Sound |
| `socket_io_client` | MIT | Transport |
| ConceptNet Numberbatch 19.08, shortened, in `codenames-backend/data/` (by Robyn Speer, Joshua Chin and Catherine Havasi) | CC BY-SA 4.0: keep this credit, and share changes to that data alike | The bot's understanding of words |
| Fredoka (font; licence beside it in `assets/fonts/`) | OFL-1.1 | Text |
| Flutter, Material icons | BSD-3-Clause / Apache-2.0 | Framework |
| `@nestjs/*`, `socket.io`, `class-validator`, `class-transformer` | MIT | Backend |
| `firebase-admin`, `rxjs`, `reflect-metadata` | Apache-2.0 | Backend |
| `dotenv` | BSD-2-Clause | Backend |

This project's own license has not been chosen yet.
