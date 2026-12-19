import './seed';
import assert from 'node:assert/strict';
import { describe, it, mock } from 'node:test';
import { BadRequestException, ConflictException, ForbiddenException, HttpException, NotFoundException } from '@nestjs/common';
import { GameState } from '../src/domain/codenames';
import { ABANDONED_SOLO_MS, FINISHED_GAME_RETENTION_MS, GameService, LeftPlayer } from '../src/game/game.service';

const players = ['a', 'b', 'c', 'd'].map((id) => ({ id, name: id }));
const stateOf = (service: GameService, gameId: string) => (service as unknown as { games: Map<string, GameState> }).games.get(gameId)!;
const seats = (lobby: { players: { id: string; isBot?: boolean; team: string; spymaster: boolean }[] }) =>
  lobby.players.map(({ id, isBot, team, spymaster }) => `${isBot ? 'bot' : id}:${team}${spymaster ? '*' : ''}`);
/** A started match, and who gives the first clue and who guesses. */
function start(service: GameService) {
  const { gameId } = service.initialize({ matchId: 1, players }).data;
  const [giver, guesser] = stateOf(service, gameId).startingTeam === 'red' ? ['a', 'c'] : ['b', 'd'];
  return { gameId, giver, guesser };
}

describe('GameService', () => {
  it('initializes idempotently with valid teams and only known settings', () => {
    const service = new GameService();
    const initialize = (gameConfig: Record<string, unknown>, matchId = 9) => service.initialize({ matchId, players, gameConfig });
    const first = service.initialize({ matchId: 1, players });
    assert.equal(service.initialize({ matchId: 1, players }).data.gameId, first.data.gameId);
    assert.equal(stateOf(service, initialize({ turnTimeoutSeconds: 90 }, 2).data.gameId).turnTimeoutMs, 90_000);
    assert.throws(() => initialize({ turnTimeoutSeconds: 90 }, 1), ConflictException, 'the settings are part of the match');
    assert.throws(() => service.initialize({ matchId: 1, players: players.map((each, index) => ({ ...each, team: index < 2 ? 'red' : 'blue' })) }), ConflictException);
    assert.throws(() => initialize({ turnTimeoutSeconds: 5 }), BadRequestException);
    assert.throws(() => initialize({ mode: 'x' }), ConflictException);
    assert.throws(() => service.initialize({ matchId: 9, players: players.slice(1) }), BadRequestException);
    assert.throws(() => service.initialize({ matchId: 9, players: players.map((each) => ({ ...each, isBot: true })) }), BadRequestException);
    service.beforeApplicationShutdown();
  });

  it('lets players choose their team and role, and starts with two in each', () => {
    const service = new GameService();
    const lobby = service.createLobby('host', 'Host', true);
    const { id, passcode } = lobby;
    assert.throws(() => service.joinLobby(id, 'p2', 'P2', 'nope'), ForbiddenException);
    for (const each of ['p2', 'p3', 'p4']) service.joinLobby(id, each, each, passcode);
    assert.deepEqual(seats(service.getLobby(id)), ['host:red*', 'p2:blue*', 'p3:red', 'p4:blue']);
    assert.throws(() => service.chooseRole(id, 'p3', 'red', true), /already the spymaster/);
    assert.throws(() => service.chooseRole(id, 'stranger', 'red', false), ForbiddenException);
    assert.deepEqual(seats(service.chooseRole(id, 'host', 'red', false)), ['host:red', 'p2:blue*', 'p3:red*', 'p4:blue'], 'the role is handed on');
    const uneven = service.chooseRole(id, 'p4', 'red', false);
    assert.equal(uneven.canStart, false);
    assert.throws(() => service.startLobby(id, 'host'), ConflictException);
    service.chooseRole(id, 'host', 'blue', false);
    assert.throws(() => service.startLobby(id, 'p2'), ForbiddenException);
    const gameId = service.startLobby(id, 'host').gameId!;
    assert.deepEqual(stateOf(service, gameId).players.filter((player) => player.spymaster).map((player) => player.id).sort(), ['p2', 'p3']);
    assert.throws(() => service.chooseRole(id, 'p4', 'red', false), ConflictException);
    assert.equal('passcode' in service.getLobby(id), false);
    service.beforeApplicationShutdown();
  });

  it('fills up with bots, which make way for people', () => {
    const service = new GameService();
    const { id } = service.createLobby('host', 'Host');
    assert.deepEqual(seats(service.addBots(id, 'host')), ['host:red*', 'bot:red', 'bot:blue*', 'bot:blue']);
    assert.equal(service.addBots(id, 'host').players.length, 4);
    assert.equal(new Set(service.getLobby(id).players.map((player) => player.name)).size, 4);
    assert.deepEqual(seats(service.joinLobby(id, 'p2', 'P2')), ['host:red*', 'bot:red', 'bot:blue', 'p2:blue*']);
    assert.throws(() => service.addBots(id, 'p2'), ForbiddenException);
    assert.deepEqual(seats(service.removeBots(id, 'host')), ['host:red*', 'p2:blue*']);
    service.addBots(id, 'host');
    for (let person = 3; person <= 8; person += 1) service.joinLobby(id, `p${person}`, 'P');
    assert.equal(service.getLobby(id).players.some((player) => player.isBot), false);
    assert.throws(() => service.joinLobby(id, 'p9', 'P9'), ConflictException);
    service.leaveLobby(id, 'host');
    const left = service.getLobby(id);
    assert.equal(left.ownerId, 'p2');
    for (const team of ['red', 'blue']) assert.equal(left.players.filter((player) => player.team === team && player.spymaster).length, 1);
  });

  it('deduplicates moves and rejects stale ones', () => {
    const service = new GameService();
    const { gameId, giver, guesser } = start(service);
    const told = service.submitClue(gameId, giver, 'qqq', 2, 'clue_a_0001', 0);
    assert.equal(service.submitClue(gameId, giver, 'qqq', 2, 'clue_a_0001', 0), told);
    assert.throws(() => service.submitGuess(gameId, guesser, 0, 'guess_0001', 0), /Stale/);
    assert.throws(() => service.submitGuess(gameId, 'stranger', 0, 'guess_x_001', told), ForbiddenException);
    service.submitGuess(gameId, guesser, 0, 'guess_0002', told);
    assert.throws(() => service.submitGuess(gameId, guesser, 1, 'guess_0002', told), ConflictException, 'reused ID');
    assert.throws(() => service.submitGuess(gameId, guesser, 1, 'guess_0003', told), /Stale/, 'made before seeing the last card');
    service.beforeApplicationShutdown();
  });

  it('runs on the platform\'s clock, with more time for the first turn', () => {
    mock.timers.enable({ apis: ['setTimeout', 'Date'], now: 1_000_000 });
    try {
      const service = new GameService();
      const { gameId } = service.initialize({ matchId: 1, players, gameConfig: { turnTimeoutSeconds: 20 } }).data;
      const view = () => service.stateForPlayer(gameId, 'a');
      mock.timers.tick(49_000);
      assert.equal(view().turns.length, 1);
      mock.timers.tick(1_100);
      assert.equal(view().turns.length, 2);
      mock.timers.tick(20_100);
      assert.deepEqual(view().players.map((player) => player.suspended), [true, true, undefined, undefined]);
      service.resume(gameId, 'a', 'resume_a_01', 0);
      assert.equal(view().players[0].suspended, undefined);
      for (let second = 0; second < 600; second += 1) mock.timers.tick(1_000);
      assert.equal(view().phase, 'GAME_OVER', 'nobody came back');
      service.beforeApplicationShutdown();
    } finally {
      mock.timers.reset();
    }
  });

  it('plays on when one leaves, ends with a team\'s last, and reopens the table for a rematch', () => {
    const service = new GameService();
    const changes: LeftPlayer[][] = [];
    service.onGameChanged((_gameId, left) => changes.push(left));
    const { id } = service.createLobby('a', 'A');
    for (const each of ['b', 'c', 'd']) service.joinLobby(id, each, each);
    const gameId = service.startLobby(id, 'a').gameId!;
    assert.equal(service.leave(gameId, 'a').gameEnded, false);
    assert.deepEqual(changes.at(-1), [{ playerId: 'a', reason: 'ABANDON' }]);
    assert.throws(() => service.stateForPlayer(gameId, 'a'), ForbiddenException);
    assert.equal(service.leave(gameId, 'c').gameEnded, true);
    const over = service.stateForPlayer(gameId, 'b');
    assert.deepEqual([over.winnerTeam, over.endReason, over.ownerId], ['blue', 'forfeit', 'b']);
    assert.deepEqual(seats(service.rematch(gameId, 'b')), ['b:blue*'], 'those who pressed Ready');
    assert.deepEqual(seats(service.rematch(gameId, 'd')), ['b:blue*', 'd:blue'], 'in the same team');
    service.addBots(id, 'b');
    assert.ok(service.startLobby(id, 'b').gameId);
    service.leaveLobby(id, 'b');
    assert.deepEqual(service.leaveLobby(id, 'd'), { success: true, deleted: true });
    assert.throws(() => service.getLobby(id), NotFoundException);
    service.beforeApplicationShutdown();
  });

  it('lets someone play alone with bots, without a time limit', () => {
    mock.timers.enable({ apis: ['setTimeout', 'Date'], now: 1_000_000 });
    try {
      const service = new GameService();
      const { id } = service.createLobby('host', 'Host');
      service.addBots(id, 'host');
      service.chooseRole(id, 'host', 'red', false);
      const gameId = service.startLobby(id, 'host').gameId!;
      const view = () => service.stateForPlayer(gameId, 'host');
      for (let step = 0; view().phase !== 'GAME_OVER'; step += 1) {
        assert.ok(step < 300);
        if (!view().self.canAct) {
          mock.timers.tick(5_000);
          continue;
        }
        mock.timers.tick(3_600_000);
        assert.equal(view().self.canAct, true);
        service.submitGuess(gameId, 'host', stateOf(service, gameId).cards.findIndex((card) => card.color === 'red' && !card.open), `solo_${step}_xx`, view().revision);
      }
      assert.equal(view().winnerTeam, 'red');
      service.rematch(gameId, 'host');
      const again = service.startLobby(id, 'host').gameId!;
      while (!service.stateForPlayer(again, 'host').self.canAct) mock.timers.tick(5_000);
      service.dropFinishedGames(Date.now() + ABANDONED_SOLO_MS + 1);
      assert.equal(stateOf(service, again), undefined);
      assert.throws(() => service.getLobby(id), NotFoundException);
      service.beforeApplicationShutdown();
    } finally {
      mock.timers.reset();
    }
  });

  it('reports only the people of a match', () => {
    const service = new GameService();
    const { gameId } = service.initialize({ matchId: 1, players: players.map((each, index) => ({ ...each, isBot: index > 1 })) }).data;
    service.leave(gameId, 'a');
    assert.deepEqual(service.platformSummary(gameId)!.players, [
      { id: 'a', team: 'red', won: false, score: 0 }, { id: 'b', team: 'blue', won: true, score: 0 },
    ]);
    service.beforeApplicationShutdown();
  });

  it('drops finished games after an hour and locks a lobby against guessing its code', () => {
    const service = new GameService();
    const { gameId } = service.initialize({ matchId: 1, players }).data;
    for (const id of ['a', 'c']) service.leave(gameId, id);
    service.dropFinishedGames(Date.now() + FINISHED_GAME_RETENTION_MS + 1_000);
    assert.equal(stateOf(service, gameId), undefined);
    const lobby = service.createLobby('host', 'Host', true);
    const wrong = lobby.passcode === '0000' ? '0001' : '0000';
    for (let attempt = 0; attempt < 5; attempt += 1) assert.throws(() => service.joinLobby(lobby.id, `g${attempt}`, 'G', wrong), ForbiddenException);
    assert.throws(() => service.joinLobby(lobby.id, 'friend', 'Friend', lobby.passcode), (error: unknown) =>
      error instanceof HttpException && error.getStatus() === 429);
  });
});
