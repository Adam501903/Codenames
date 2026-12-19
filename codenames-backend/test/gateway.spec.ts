import './seed';
import assert from 'node:assert/strict';
import { once } from 'node:events';
import { AddressInfo } from 'node:net';
import { after, before, describe, it } from 'node:test';
import 'reflect-metadata';
import { INestApplication, ValidationPipe } from '@nestjs/common';
import { Test } from '@nestjs/testing';
import { io, Socket } from 'socket.io-client';
// Compiled by `npm test` into dist-test/ (Nest DI needs tsc's decorator metadata), never into dist/, which a
// running `npm run start:dev` serves from.
import { AppModule } from '../dist-test/app.module';
import { GameView } from '../src/domain/codenames';
import { signInternalRequest } from '../src/platform/platform.client';

const SECRET = 'gateway-test-secret';
type Ack = { success?: boolean; code?: string; message?: string; actionId?: string; revision?: number };

describe('HTTP and Socket.IO integration', () => {
  let app: INestApplication;
  let origin = '';
  const sockets: Socket[] = [];

  before(async () => {
    process.env.NODE_ENV = 'development';
    process.env.DEV_AUTH_ENABLED = 'true';
    process.env.INTERNAL_API_SECRET = SECRET;
    const moduleRef = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = moduleRef.createNestApplication();
    app.useGlobalPipes(new ValidationPipe({ whitelist: true, forbidNonWhitelisted: true, transform: true }));
    await app.listen(0, '127.0.0.1');
    origin = `http://127.0.0.1:${(app.getHttpServer().address() as AddressInfo).port}`;
  });

  after(async () => {
    sockets.forEach((socket) => socket.close());
    await app.close();
  });

  const signed = (path: string, body: object) => {
    const { payload, headers } = signInternalRequest(body, SECRET);
    return fetch(`${origin}/api/games${path}`, { method: 'POST', headers, body: payload });
  };
  let matchId = 5000;
  const initialize = async (prefix: string, gameConfig = {}) => {
    const ids = [1, 2, 3, 4].map((seat) => `${prefix}-${seat}`);
    const response = await signed('/initialize', { matchId: ++matchId, players: ids.map((id) => ({ id, name: id })), gameConfig });
    assert.equal(response.status, 201);
    const { data } = await response.json() as { data: { gameId: string } };
    // The two who move first: which team starts is drawn.
    const state = await fetch(`${origin}/api/games/${data.gameId}/state`, { headers: { Authorization: `Bearer dev:${ids[0]}` } });
    const first = (await state.json() as GameView).startingTeam === 'red' ? 0 : 1;
    return { ids, gameId: data.gameId, giver: ids[first], guesser: ids[first + 2] };
  };
  const connect = async (id: string) => {
    const socket = io(origin, { transports: ['websocket'], auth: { token: `dev:${id}` }, forceNew: true });
    sockets.push(socket);
    await once(socket, 'connect');
    return socket;
  };
  const ack = (socket: Socket, event: string, body: unknown) => socket.timeout(2000).emitWithAck(event, body) as Promise<Ack>;

  it('protects initialization, player state and the development lobby', async () => {
    const unsigned = await fetch(`${origin}/api/games/initialize`, {
      method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ matchId: 1, players: [] }),
    });
    assert.equal(unsigned.status, 401);
    assert.equal((await signed('/initialize', { matchId: 1, players: [{ id: 'x', name: 'x' }] })).status, 400);

    const { gameId, giver, guesser } = await initialize('http', { turnTimeoutSeconds: 60 });
    const state = (id: string) => fetch(`${origin}/api/games/${gameId}/state`, { headers: { Authorization: `Bearer dev:${id}` } });
    assert.equal((await state('stranger')).status, 403);
    const post = async (path: string, json: object, id: string) => {
      const response = await fetch(`${origin}/api/games/${gameId}${path}`, {
        method: 'POST', headers: { 'Content-Type': 'application/json', Authorization: `Bearer dev:${id}` }, body: JSON.stringify(json),
      });
      return { status: response.status, body: await response.json() as Ack };
    };
    assert.equal((await post('/clue', { clue: 'qqq', actionId: 'http_clue_1', expectedRevision: 0 }, giver)).status, 400, 'no number');
    const told = await post('/clue', { clue: 'qqq', number: 2, actionId: 'http_clue_2', expectedRevision: 0 }, giver);
    assert.equal(told.status, 201);
    assert.equal((await post('/guess', { card: 25, actionId: 'http_guess1', expectedRevision: told.body.revision }, guesser)).status, 400);
    const { key } = (await (await state(giver)).json() as GameView).self;
    const own = key!.indexOf(key!.filter((color) => color === 'red').length === 9 ? 'red' : 'blue');
    const guessed = await post('/guess', { card: own, actionId: 'http_guess2', expectedRevision: told.body.revision }, guesser);
    assert.equal(guessed.status, 201);
    assert.equal((await post('/end-turn', { actionId: 'http_end_01', expectedRevision: guessed.body.revision }, guesser)).status, 201);

    const lobby = async (path: string, body: object) => {
      const response = await fetch(`${origin}/api/dev/lobbies${path}`, {
        method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ playerId: 'lobby-host', ...body }),
      });
      return { status: response.status, body: await response.json() as { id: string; gameId?: string; players: object[] } };
    };
    const { id } = (await lobby('', { name: 'Host' })).body;
    assert.equal((await lobby(`/${id}/bots`, {})).body.players.length, 4);
    assert.equal((await lobby(`/${id}/role`, { team: 'green', spymaster: true })).status, 400);
    assert.equal((await lobby(`/${id}/role`, { team: 'blue', spymaster: true })).status, 201);
    assert.equal((await lobby(`/${id}/remove-bots`, {})).body.players.length, 1);
    await lobby(`/${id}/bots`, {});
    assert.ok((await lobby(`/${id}/start`, {})).body.gameId);

    process.env.NODE_ENV = 'production';
    const refused = await fetch(`${origin}/api/dev/lobbies`);
    process.env.NODE_ENV = 'development';
    assert.equal(refused.status, 403);
  });

  it('acknowledges every rejected request with a safe error code', async () => {
    const { ids, gameId, giver } = await initialize('err');
    const owner = await connect(giver);
    const stranger = await connect('err-stranger');
    assert.equal((await ack(stranger, 'join-game', { gameId, playerId: 'err-stranger' })).code, 'FORBIDDEN');
    assert.equal((await ack(stranger, 'join-game', { gameId: 'missing', playerId: 'err-stranger' })).code, 'NOT_FOUND');
    assert.equal((await ack(stranger, 'join-game', { gameId, playerId: ids[0] })).code, 'UNAUTHORIZED');
    assert.equal((await ack(stranger, 'end-turn', { actionId: 'nojoin_001', expectedRevision: 0 })).code, 'UNAUTHORIZED');
    await ack(owner, 'join-game', { gameId, playerId: giver });
    for (const body of [null, [], 'x', { clue: 5, number: 1, actionId: 'shape_0001', expectedRevision: 0 }, { clue: 'x', number: 1, actionId: 'shape_0002', expectedRevision: 0, extra: 1 }]) {
      assert.equal((await ack(owner, 'give-clue', body)).code, 'INVALID_REQUEST', JSON.stringify(body));
    }
    const stale = await ack(owner, 'give-clue', { clue: 'qqq', number: 1, actionId: 'stale_0001', expectedRevision: 99 });
    assert.deepEqual([stale.code, stale.actionId], ['STALE_REVISION', 'stale_0001']);
    assert.equal((await ack(owner, 'guess-card', { card: 5, actionId: 'early_0001', expectedRevision: 0 })).code, 'CONFLICT');
    const flood = await Promise.all(Array.from({ length: 45 }, (_, index) =>
      ack(owner, 'guess-card', { card: 5, actionId: `flood_${index}_x`, expectedRevision: 0 })));
    assert.ok(flood.some((reply) => reply.code === 'RATE_LIMITED'));
  });

  it('plays a full match between four clients, with one reconnecting midgame', async () => {
    const { ids, gameId } = await initialize('e2e');
    const latest = new Map<string, GameView>();
    const ended = new Set<string>();
    const clients = new Map<string, Socket>();
    const join = async (id: string, event: 'join-game' | 'reconnect-game') => {
      const socket = await connect(id);
      socket.on('game-state-sync', (view: GameView) => {
        const spymaster = view.players.find((player) => player.id === id)!.spymaster;
        if (!spymaster && view.phase !== 'GAME_OVER') assert.equal(view.self.key, undefined, 'operatives never receive the colors');
        latest.set(id, view);
      });
      socket.on('game-ended', () => ended.add(id));
      latest.set(id, await socket.emitWithAck(event, { gameId, playerId: id }) as GameView);
      clients.set(id, socket);
    };
    for (const id of ids) await join(id, 'join-game');
    const until = async (check: () => boolean, what: string) => {
      for (let waited = 0; !check(); waited += 5) {
        if (waited > 4000) throw new Error(`Timed out waiting for ${what}`);
        await new Promise((resolve) => setTimeout(resolve, 5));
      }
    };
    const dropped = once(clients.get(ids[0])!, 'player-disconnected');
    clients.get(ids[1])!.close();
    assert.deepEqual((await dropped)[0], { playerId: ids[1] });
    const back = once(clients.get(ids[0])!, 'player-reconnected');
    await join(ids[1], 'reconnect-game');
    await back;

    const view = () => latest.get(ids[0])!;
    const key = latest.get(ids[0])!.self.key!;
    for (let step = 0; view().phase !== 'GAME_OVER'; step += 1) {
      const id = ids.find((each) => latest.get(each)!.self.canAct)!;
      const { phase, currentTeam, cards, revision } = latest.get(id)!;
      const [event, body] = phase === 'CLUE'
        ? ['give-clue', { clue: 'qqq', number: 2 }]
        : ['guess-card', { card: key.findIndex((color, index) => color === currentTeam && !cards[index].color) }];
      const reply = await ack(clients.get(id)!, event as string, { ...body as object, actionId: `e2e_${step}_xxxxx`, expectedRevision: revision });
      assert.equal(reply.success, true, reply.message);
      await until(() => [...latest.values()].every((each) => each.revision >= reply.revision!), 'the move to reach everyone');
    }
    await until(() => ended.size === 4, 'everyone to see the end');
    assert.deepEqual([view().endReason, view().winnerTeam, view().remaining[view().winnerTeam!]], ['words', view().startingTeam, 0]);
  });
});
