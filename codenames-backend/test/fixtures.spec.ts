/**
 * Protocol fixtures (guide §7): real snapshots built by the rules engine with a fixed clock, stored in docs/fixtures/.
 * The Flutter package decodes every one of them in its tests, so the client cannot drift from the server. Regenerate
 * after a protocol change with: UPDATE_FIXTURES=1 npm test
 */
import './seed';
import assert from 'node:assert/strict';
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, it } from 'node:test';
import { Color, createGame, FIRST_CONNECT_GRACE_MS, GameState, giveClue, guessCard, projectForPlayer, refreshDeadline } from '../src/domain/codenames';

const DIR = join(__dirname, '..', 'docs', 'fixtures');
const T = 1_797_120_000_000;
const [ALICE, BOB, CARA, DAN] = ['alice', 'bob', 'cara', 'dan'].map((name) => `firebase-uid-${name}`);

/** The same deal every time, whatever the tests before this one drew. */
function dealer(): (max: number) => number {
  let seed = 12;
  return (max) => {
    seed = (seed * 1103515245 + 12345) % 2147483648;
    return Math.floor((seed / 2147483648) * max);
  };
}

function build(): Record<string, unknown> {
  const fixtures: Record<string, unknown> = {};
  const game: GameState = createGame({
    gameId: 'opaque-backend-instance-id', matchId: 123, now: T, practiceMode: true, random: dealer(),
    players: [{ id: ALICE, name: 'Alice', team: 'red' }, { id: BOB, name: 'Bob', team: 'blue' }, { id: CARA, name: 'Cara', team: 'red' }, { id: DAN, name: 'Dan', team: 'blue' }],
  });
  assert.equal(game.startingTeam, 'red', 'the Flutter tests rely on it');
  const save = (name: string, id: string, at: number, extra = {}) => {
    refreshDeadline(game, at, at === T ? FIRST_CONNECT_GRACE_MS : 0);
    fixtures[name] = structuredClone({ ...projectForPlayer(game, id, at), ...extra });
  };
  const find = (color: Color) => game.cards.findIndex((card) => card.color === color && !card.open);
  save('01-clue-spymaster', ALICE, T);
  save('02-clue-waiting', CARA, T);
  giveClue(game, ALICE, 'Galaxy', 2);
  // join-game / reconnect-game ack: the snapshot plus who is currently offline. Lobby games also carry the owner.
  save('03-guess', CARA, T + 5_000, { ownerId: ALICE, offlinePlayerIds: [ALICE] });
  guessCard(game, CARA, find('red'));
  save('04-guess-again', CARA, T + 9_000, { ownerId: ALICE });
  guessCard(game, CARA, find('neutral'));
  save('05-other-team', CARA, T + 12_000, { ownerId: ALICE });
  giveClue(game, BOB, 'Melody', 1);
  guessCard(game, DAN, find('assassin'));
  save('06-game-over', CARA, T + 15_000, { ownerId: ALICE });
  fixtures['07-error-ack'] = { success: false, code: 'CONFLICT', message: 'It is not your turn', actionId: 'client-action-0001' };
  return fixtures;
}

describe('Protocol fixtures', () => {
  it('match what the server sends', () => {
    const fixtures = JSON.parse(JSON.stringify(build())) as Record<string, unknown>;
    if (process.env.UPDATE_FIXTURES === '1') {
      mkdirSync(DIR, { recursive: true });
      for (const [name, value] of Object.entries(fixtures)) writeFileSync(join(DIR, `${name}.json`), `${JSON.stringify(value, null, 2)}\n`);
    }
    for (const [name, value] of Object.entries(fixtures)) {
      const stored: unknown = JSON.parse(readFileSync(join(DIR, `${name}.json`), 'utf8'));
      assert.deepEqual(stored, value, `${name}.json is out of date; run UPDATE_FIXTURES=1 npm test`);
    }
  });
});
