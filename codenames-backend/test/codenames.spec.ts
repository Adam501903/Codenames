import './seed';
import assert from 'node:assert/strict';
import { randomInt } from 'node:crypto';
import { describe, it } from 'node:test';
import { botClue, botGuess } from '../src/domain/bot';
import {
  AWAY_MS, BOT_MS, clashes, Color, createGame, endTurn, expireTurn, GameState, giveClue, guessCard, leaveGame, otherTeam,
  projectForPlayer, refreshDeadline, resumeGame, Team,
} from '../src/domain/codenames';
import { meaningOf } from '../src/domain/word-vectors';
import { WORDS } from '../src/domain/words';

// r1 and b1 are the spymasters.
const roster = ['r1', 'b1', 'r2', 'b2', 'r3'].map((id) => ({ id, name: id }));
/** Red always starts. */
const table = (players: Parameters<typeof createGame>[0]['players'] = roster, practiceMode = false): GameState => {
  let first = true;
  return createGame({
    gameId: 'g', matchId: 1, players, practiceMode,
    random: (max) => {
      if (first) return (first = false), 0;
      return randomInt(max);
    },
  });
};
const find = (game: GameState, color: Color) => game.cards.findIndex((card) => card.color === color && !card.open);
const CLUE = 'qqq';
const turnOf = (game: GameState): Team => game.turns.at(-1)!.team;

describe('The table', () => {
  it('has 372 different words that the bot knows', () => {
    assert.equal(new Set(WORDS).size, WORDS.length);
    assert.ok(WORDS.length >= 100);
    for (const word of WORDS) assert.ok(meaningOf(word), word);
  });

  it('deals 9, 8, 7 and 1, with one more for the team that starts', () => {
    const starters = new Set<Team>();
    for (let deal = 0; deal < 40; deal += 1) {
      const game = createGame({ gameId: 'g', matchId: 1, players: roster });
      const count = (color: Color) => game.cards.filter((card) => card.color === color).length;
      assert.deepEqual([count(game.startingTeam), count(otherTeam(game.startingTeam)), count('neutral'), count('assassin')], [9, 8, 7, 1]);
      assert.equal(new Set(game.cards.map((card) => card.word)).size, 25);
      assert.equal(turnOf(game), game.startingTeam);
      starters.add(game.startingTeam);
    }
    assert.equal(starters.size, 2);
  });

  it('seats 4 to 8 players in two teams of at least 2', () => {
    const seats = (game: GameState) => game.players.map(({ team, spymaster }) => `${team}${spymaster ? '*' : ''}`);
    assert.deepEqual(seats(table()), ['red*', 'blue*', 'red', 'blue', 'red']);
    const named = (teams: (Team | undefined)[]) => teams.map((team, index) => ({ id: `p${index}`, name: 'x', team }));
    assert.deepEqual(seats(table(named(['red', 'red', 'blue', 'blue']))), ['red*', 'red', 'blue*', 'blue']);
    for (const bad of [
      roster.slice(0, 3), [...roster, ...named(Array(4).fill(undefined))], [roster[0], ...roster.slice(0, 3)],
      named(['red', 'red', 'red', 'blue']), named(['red', undefined, 'red', 'blue']), roster.map((each) => ({ ...each, isBot: true })),
    ]) assert.throws(() => table(bad), /INVALID_ROSTER/);
  });

  it('shows the colors only to spymasters until the game is over', () => {
    const game = table();
    const open = find(game, 'red');
    giveClue(game, 'r1', CLUE, 2);
    guessCard(game, 'r2', open);
    for (const id of ['r2', 'b2', 'r3']) {
      const view = projectForPlayer(game, id);
      assert.equal(view.self.key, undefined);
      assert.deepEqual(view.cards.flatMap((card, index) => (card.color ? [[index, card.color]] : [])), [[open, 'red']]);
      assert.equal(JSON.stringify(view).includes('assassin'), false);
    }
    for (const id of ['r1', 'b1']) assert.deepEqual(projectForPlayer(game, id).self.key, game.cards.map((card) => card.color));
    guessCard(game, 'r2', find(game, 'assassin'));
    assert.equal(projectForPlayer(game, 'b2').self.key!.length, 25);
  });
});

describe('A turn', () => {
  it('takes one word that is not on the table, and a number', () => {
    const game = table();
    const { word } = game.cards[0];
    assert.throws(() => giveClue(game, 'r2', CLUE, 1), /NOT_YOUR_TURN/);
    assert.throws(() => giveClue(game, 'b1', CLUE, 1), /NOT_YOUR_TURN/);
    assert.throws(() => guessCard(game, 'r2', 0), /WRONG_PHASE/);
    for (const clue of ['', '  ', 'two words', '-', '🔥', 'x'.repeat(31)]) assert.throws(() => giveClue(game, 'r1', clue, 1), /INVALID_CLUE/, clue);
    for (const number of [-1, 10, 1.5]) assert.throws(() => giveClue(game, 'r1', CLUE, number), /INVALID_NUMBER/);
    for (const clue of [word, word.toUpperCase(), `${word}s`, word.slice(0, 2)]) assert.throws(() => giveClue(game, 'r1', clue, 1), /CLUE_ON_TABLE/);
    assert.ok(clashes('Éagle', 'eagle'));
    giveClue(game, 'r1', ' été-like ', 2);
    assert.deepEqual([game.phase, game.turns], ['GUESS', [{ team: 'red', clue: 'été-like', number: 2, cards: [] }]]);
    assert.throws(() => giveClue(game, 'r1', CLUE, 1), /WRONG_PHASE/);
  });

  it('allows a word again once its card is open', () => {
    const game = table();
    const index = find(game, 'neutral');
    giveClue(game, 'r1', CLUE, 1);
    guessCard(game, 'r2', index);
    for (const card of game.cards) if (clashes(game.cards[index].word, card.word)) card.open = true;
    giveClue(game, 'b1', game.cards[index].word, 1);
    assert.equal(game.phase, 'GUESS');
  });

  it('allows one guess more than the number, by any operative', () => {
    const game = table();
    giveClue(game, 'r1', CLUE, 1);
    assert.equal(projectForPlayer(game, 'r2').guessesLeft, 2);
    assert.throws(() => endTurn(game, 'r2'), /GUESS_FIRST/);
    assert.throws(() => guessCard(game, 'r1', 0), /NOT_YOUR_TURN/);
    assert.throws(() => guessCard(game, 'b2', 0), /NOT_YOUR_TURN/);
    for (const card of [-1, 25, 0.5]) assert.throws(() => guessCard(game, 'r2', card), /INVALID_CARD/);
    const first = find(game, 'red');
    guessCard(game, 'r2', first);
    assert.throws(() => guessCard(game, 'r3', first), /CARD_OPEN/);
    assert.deepEqual([projectForPlayer(game, 'r3').self.canEndTurn, projectForPlayer(game, 'b2').self.canEndTurn], [true, undefined]);
    guessCard(game, 'r3', find(game, 'red'));
    assert.deepEqual([game.phase, turnOf(game)], ['CLUE', 'blue']);
  });

  it('has no limit at 0, until they stop', () => {
    const game = table();
    giveClue(game, 'r1', CLUE, 0);
    for (let guess = 0; guess < 5; guess += 1) guessCard(game, 'r2', find(game, 'red'));
    assert.deepEqual([game.phase, projectForPlayer(game, 'r2').guessesLeft], ['GUESS', undefined]);
    endTurn(game, 'r2');
    assert.deepEqual([game.phase, turnOf(game)], ['CLUE', 'blue']);
  });

  it('ends on a neutral or the other team\'s word', () => {
    for (const color of ['neutral', 'blue'] as const) {
      const game = table();
      giveClue(game, 'r1', CLUE, 3);
      guessCard(game, 'r2', find(game, color));
      assert.deepEqual([game.phase, turnOf(game)], ['CLUE', 'blue']);
      assert.equal(projectForPlayer(game, 'r1').remaining.blue, color === 'blue' ? 7 : 8);
    }
  });
});

describe('The end', () => {
  const end = (game: GameState) => [game.phase, game.winner, game.endReason];

  it('comes with the last word, whoever finds it', () => {
    for (const color of ['red', 'blue'] as const) {
      const game = table();
      game.cards.filter((card) => card.color === color).slice(1).forEach((card) => { card.open = true; });
      giveClue(game, 'r1', CLUE, 1);
      guessCard(game, 'r2', find(game, color));
      assert.deepEqual(end(game), ['GAME_OVER', color, 'words']);
      assert.throws(() => guessCard(game, 'r2', 0), /GAME_OVER/);
      assert.equal(projectForPlayer(game, 'r1').currentTeam, undefined);
    }
  });

  it('comes at once with the assassin', () => {
    const game = table();
    giveClue(game, 'r1', CLUE, 1);
    guessCard(game, 'r2', find(game, 'assassin'));
    assert.deepEqual(end(game), ['GAME_OVER', 'blue', 'assassin']);
  });

  it('comes when a team has nobody left; until then a bot stands in', () => {
    const game = table();
    leaveGame(game, 'r1');
    assert.equal(game.phase, 'CLUE');
    refreshDeadline(game, 0);
    assert.equal(game.deadlineMs, BOT_MS.CLUE);
    expireTurn(game, game.deadlineMs!);
    assert.equal(game.phase, 'GUESS', 'the bot gave the clue');
    refreshDeadline(game, 0);
    assert.equal(game.deadlineMs, 120_000, 'people still guess');
    leaveGame(game, 'r2');
    assert.equal(game.phase, 'GUESS');
    leaveGame(game, 'r3');
    leaveGame(game, 'r3');
    assert.deepEqual(end(game), ['GAME_OVER', 'blue', 'forfeit']);
  });
});

describe('Time and absence', () => {
  const runOut = (game: GameState, from = 0): number => {
    refreshDeadline(game, from);
    const at = game.deadlineMs!;
    const { revision } = game;
    expireTurn(game, at - 1);
    assert.equal(game.revision, revision, 'not early');
    expireTurn(game, at);
    return at;
  };

  it('gives the other team a word for a turn without a clue or a guess', () => {
    const game = table();
    assert.equal(runOut(game), 120_000);
    assert.deepEqual([turnOf(game), game.turns[0].missed, projectForPlayer(game, 'b1').remaining], ['blue', true, { red: 9, blue: 7 }]);
    assert.deepEqual(game.players.filter((player) => player.suspendedAt !== undefined).map((player) => player.id), ['r1']);
    giveClue(game, 'b1', CLUE, 1);
    runOut(game);
    assert.equal(projectForPlayer(game, 'b1').remaining.red, 8);
    refreshDeadline(game, 0);
    assert.equal(game.deadlineMs, AWAY_MS);
    assert.throws(() => giveClue(game, 'r1', CLUE, 1), /SUSPENDED/);
    resumeGame(game, 'r1');
    refreshDeadline(game, 1_000);
    assert.equal(game.deadlineMs, 121_000, 'their full time');
  });

  it('just ends the turn of those who have guessed', () => {
    const game = table();
    giveClue(game, 'r1', CLUE, 3);
    refreshDeadline(game, 0);
    guessCard(game, 'r2', find(game, 'red'));
    assert.equal(runOut(game, 50_000), 170_000, 'each guess has its own time');
    assert.deepEqual([turnOf(game), projectForPlayer(game, 'b1').remaining], ['blue', { red: 8, blue: 8 }]);
    assert.ok(game.players.every((player) => player.suspendedAt === undefined));
  });

  it('does not wait for someone away while a partner is there', () => {
    const game = table();
    game.players[2].suspendedAt = 1;
    giveClue(game, 'r1', CLUE, 1);
    refreshDeadline(game, 0);
    assert.equal(game.deadlineMs, 120_000);
    assert.throws(() => guessCard(game, 'r2', 0), /SUSPENDED/);
    guessCard(game, 'r3', find(game, 'red'));
  });

  it('always ends, even if everyone walks away, with or without bots', () => {
    for (const players of [roster, roster.map((each, index) => ({ ...each, isBot: index < 2 })), roster.map((each, index) => ({ ...each, isBot: index > 1 }))]) {
      const game = table(players);
      let now = 0;
      for (let step = 0; game.phase !== 'GAME_OVER'; step += 1) {
        assert.ok(step < 150);
        now = runOut(game, now);
      }
      assert.ok(game.winner);
    }
  });

  it('has no limit for someone alone with bots in a development game', () => {
    const solo = roster.map((each, index) => ({ ...each, isBot: index !== 0 }));
    const game = table(solo, true);
    refreshDeadline(game, 5);
    assert.deepEqual([game.deadlineMs, game.openEndedSince], [undefined, 5]);
    giveClue(game, 'r1', CLUE, 1);
    refreshDeadline(game, 5);
    assert.equal(game.deadlineMs, 5 + BOT_MS.GUESS);
    const real = table(solo);
    refreshDeadline(real, 5);
    assert.notEqual(real.deadlineMs, undefined);
  });
});

describe('The bot', () => {
  it('always gives a clue that the rules allow', () => {
    for (let deal = 0; deal < 30; deal += 1) {
      const game = table();
      const { clue, number } = botClue(game.cards, 'red', []);
      assert.notEqual(botClue(game.cards, 'red', [clue]).clue, clue, 'never the same one again');
      giveClue(game, 'r1', clue, number);
      assert.ok(number >= 1);
    }
  });

  it('goes by the meaning of the word, and by luck for one it does not know', () => {
    const words = ['Queen', 'Pizza', undefined, 'Rocket', 'Shark'];
    const guess = (clue: string, random = (max: number) => max - 1) => botGuess(words, clue, random);
    assert.deepEqual(['monarch', 'pasta', 'astronaut', 'fin'].map((clue) => guess(clue)), [0, 1, 3, 4]);
    assert.deepEqual([guess('asdfgh'), guess('asdfgh', () => 0)], [4, 0]);
  });

  it('understands its own clues better than luck, and plays whole games', () => {
    const score = { own: 0, guesses: 0 };
    for (let play = 0; play < 20; play += 1) {
      const game = table(roster.map((each, index) => ({ ...each, isBot: index > 0 })));
      game.players[0].left = true; // Everyone left is a bot.
      let now = 0;
      for (let step = 0; game.phase !== 'GAME_OVER'; step += 1) {
        assert.ok(step < 200);
        refreshDeadline(game, now);
        now = game.deadlineMs!;
        expireTurn(game, now);
      }
      for (const turn of game.turns) {
        score.guesses += turn.cards.length;
        score.own += turn.cards.filter((index) => game.cards[index].color === turn.team).length;
      }
    }
    assert.ok(score.own / score.guesses > 0.7, `${score.own} of ${score.guesses}`);
  });
});
