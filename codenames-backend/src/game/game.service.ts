import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  HttpException,
  HttpStatus,
  Injectable,
  NotFoundException,
  BeforeApplicationShutdown,
  ServiceUnavailableException,
} from '@nestjs/common';
import { createHash, randomInt, randomUUID } from 'node:crypto';
import {
  createGame,
  DEFAULT_TURN_TIMEOUT_MS,
  endTurn,
  expireTurn,
  FIRST_CONNECT_GRACE_MS,
  GameState,
  giveClue,
  guessCard,
  leaveGame,
  MAX_PLAYERS,
  otherTeam,
  projectForPlayer,
  refreshDeadline,
  resumeGame,
  Team,
  TEAMS,
} from '../domain/codenames';
import { RateLimiter } from '../common/rate-limiter';
import { InitializeGameDto } from './game.dto';

export interface LobbyPlayer {
  id: string;
  name: string;
  isBot?: boolean;
  team: Team;
  /** Always exactly one in a team that has players. */
  spymaster: boolean;
}

interface Lobby {
  id: string;
  ownerId: string;
  passcode?: string;
  /** Join order; the owner is always the earliest remaining joiner. */
  players: LobbyPlayer[];
  /** ENDED: its game is over and it waits for the owner's Restart; players' Ready is queued in `ready`. */
  status: 'WAITING' | 'STARTED' | 'ENDED';
  gameId?: string;
  previousGameId?: string;
  ready: string[];
}

/** A player who left a table. */
export interface LeftPlayer {
  playerId: string;
  reason: 'ABANDON';
}

export interface PlatformGameSummary {
  gameId: string;
  matchId: number;
  ended: boolean;
  players: { id: string; team: Team; won: boolean; score: number }[];
}

export type GameChangeListener = (gameId: string, left: LeftPlayer[]) => void;

const BOT_NAMES = ['Bot Lina', 'Bot Sami', 'Bot Nour', 'Bot Yanis'];
const TURN_TIMEOUT_LIMITS_SECONDS = { min: 10, max: 300 };
/** Finished games stay readable (end screen, internal-status, rematch) this long, then are dropped from memory. */
export const FINISHED_GAME_RETENTION_MS = 60 * 60 * 1000;
export const ABANDONED_SOLO_MS = 24 * 60 * 60 * 1000;

@Injectable()
export class GameService implements BeforeApplicationShutdown {
  private readonly games = new Map<string, GameState>();
  private readonly timers = new Map<string, NodeJS.Timeout>();
  private readonly changeListeners: GameChangeListener[] = [];
  private shuttingDown = false;
  private readonly matchGames = new Map<number, { fingerprint: string; gameId: string }>();
  private readonly actions = new Map<string, { fingerprint: string; revision: number }>();
  private readonly lobbies = new Map<string, Lobby>();
  // A 4-digit passcode has 10,000 values: after 5 wrong guesses a lobby refuses passcodes for the rest of the minute.
  private readonly passcodeFailures = new RateLimiter(5, 60_000);

  initialize(
    input: InitializeGameDto,
    practiceMode = false,
  ): { success: true; data: { gameId: string; matchId: number } } {
    const ids = input.players.map((player) => player.id);
    if (new Set(ids).size !== ids.length) throw new ConflictException('Player IDs must be unique');
    if (input.allowSpectating === true) throw new ConflictException('Spectator access is not available');
    if (input.players.length > 0 && input.players.every((player) => player.isBot)) throw new BadRequestException('A match needs a person');
    if (this.shuttingDown) throw new ServiceUnavailableException('The game server is shutting down');
    const turnTimeoutMs = this.parseGameConfig(input.gameConfig ?? {});
    const normalized = {
      players: input.players.map(({ id, name, isBot, team }) => ({ id, name, isBot: isBot === true, team })),
      allowSpectating: input.allowSpectating ?? false,
      practiceMode,
      turnTimeoutMs,
    };
    const fingerprint = createHash('sha256').update(JSON.stringify(normalized)).digest('hex');
    const existing = this.matchGames.get(input.matchId);
    if (existing) {
      if (existing.fingerprint !== fingerprint) throw new ConflictException('Match was initialized with a different roster');
      return { success: true, data: { gameId: existing.gameId, matchId: input.matchId } };
    }
    this.dropFinishedGames(Date.now());
    const gameId = randomUUID();
    let game: GameState;
    try {
      game = createGame({ gameId, matchId: input.matchId, players: normalized.players, practiceMode, turnTimeoutMs });
    } catch (error) {
      this.throwRuleError(error);
    }
    this.games.set(gameId, game);
    this.matchGames.set(input.matchId, { fingerprint, gameId });
    refreshDeadline(game, Date.now(), FIRST_CONNECT_GRACE_MS);
    this.schedule(game);
    return { success: true, data: { gameId, matchId: input.matchId } };
  }

  /**
   * Called after every change, from any source (socket, HTTP or timer). The gateway pushes snapshots from here;
   * platform sync reports lifecycle events.
   */
  onGameChanged(listener: GameChangeListener): void {
    this.changeListeners.push(listener);
  }

  /** Lifecycle facts for a match ElBat7a created through `initialize`; undefined for dev tables and unknown IDs. */
  platformSummary(gameId: string): PlatformGameSummary | undefined {
    const game = this.games.get(gameId);
    if (!game || game.practiceMode) return undefined;
    return {
      gameId,
      matchId: game.matchId,
      ended: game.phase === 'GAME_OVER',
      // Bots are not platform accounts and get no result.
      players: game.players.flatMap(({ id, team, bot, left }) => (bot ? [] : [{
        id,
        team,
        won: game.winner === team && !left,
        score: game.cards.filter((card) => card.color === team && card.open).length,
      }])),
    };
  }

  /** Platform matches still in play, for the session heartbeat. */
  activePlatformGameIds(): string[] {
    return [...this.games.values()]
      .filter((game) => !game.practiceMode && game.phase !== 'GAME_OVER')
      .map((game) => game.gameId);
  }

  isReady(): boolean {
    return !this.shuttingDown;
  }

  beforeApplicationShutdown(): void {
    this.shuttingDown = true;
    for (const timer of this.timers.values()) clearTimeout(timer);
    this.timers.clear();
  }

  listLobbies() {
    return {
      lobbies: [...this.lobbies.values()]
        .filter((lobby) => lobby.status === 'WAITING')
        .map((lobby) => this.lobbyView(lobby)),
    };
  }

  createLobby(playerId: string, name: string, isPrivate = false) {
    const lobby: Lobby = {
      id: randomUUID(),
      ownerId: playerId,
      passcode: isPrivate ? randomInt(10000).toString().padStart(4, '0') : undefined,
      players: [{ id: playerId, name, team: 'red', spymaster: true }],
      status: 'WAITING',
      ready: [],
    };
    this.lobbies.set(lobby.id, lobby);
    // Only the creator ever receives the passcode, so they can share it.
    return { ...this.lobbyView(lobby), ...(lobby.passcode ? { passcode: lobby.passcode } : {}) };
  }

  getLobby(lobbyId: string) {
    return this.lobbyView(this.getLobbyRecord(lobbyId));
  }

  joinLobby(lobbyId: string, playerId: string, name: string, passcode?: string) {
    const lobby = this.getLobbyRecord(lobbyId);
    if (lobby.passcode) {
      if (this.passcodeFailures.blocked(lobbyId)) {
        throw new HttpException('Too many wrong passcodes; try again in a minute', HttpStatus.TOO_MANY_REQUESTS);
      }
      if (passcode !== lobby.passcode) {
        this.passcodeFailures.hit(lobbyId);
        throw new ForbiddenException('Incorrect lobby passcode');
      }
    }
    if (lobby.status !== 'WAITING') throw new ConflictException('This lobby has already started');
    const existing = lobby.players.find((player) => player.id === playerId);
    if (existing) return this.lobbyView(lobby);
    this.seat(lobby, playerId, name);
    return this.lobbyView(lobby);
  }

  /** Bots fill each team up to two, until people take their places. */
  addBots(lobbyId: string, playerId: string) {
    const lobby = this.ownWaitingLobby(lobbyId, playerId);
    for (const team of TEAMS) {
      while (lobby.players.length < MAX_PLAYERS && lobby.players.filter((player) => player.team === team).length < 2) {
        const name = BOT_NAMES.find((each) => lobby.players.every((player) => player.name !== each)) ?? 'Bot';
        lobby.players.push({ id: `bot-${randomUUID()}`, name, isBot: true, team, spymaster: false });
      }
    }
    this.appointSpymasters(lobby);
    return this.lobbyView(lobby);
  }

  removeBots(lobbyId: string, playerId: string) {
    const lobby = this.ownWaitingLobby(lobbyId, playerId);
    lobby.players = lobby.players.filter((player) => !player.isBot);
    this.appointSpymasters(lobby);
    return this.lobbyView(lobby);
  }

  /** Players choose their own team and role. A bot gives up the spymaster's seat, a person doesn't. */
  chooseRole(lobbyId: string, playerId: string, team: Team, spymaster: boolean) {
    const lobby = this.getLobbyRecord(lobbyId);
    if (lobby.status !== 'WAITING') throw new ConflictException('This lobby has already started');
    const player = lobby.players.find((each) => each.id === playerId);
    if (!player) throw new ForbiddenException('Player is not part of this lobby');
    const current = lobby.players.find((each) => each !== player && each.team === team && each.spymaster);
    if (spymaster && current) {
      if (!current.isBot) throw new ConflictException(`${current.name} is already the spymaster`);
      current.spymaster = false;
    }
    player.team = team;
    player.spymaster = spymaster;
    this.appointSpymasters(lobby, player);
    return this.lobbyView(lobby);
  }

  /** The first player of a team without a spymaster becomes it, or the one who doesn't want to if they are alone. */
  private appointSpymasters(lobby: Lobby, unwilling?: LobbyPlayer): void {
    for (const team of TEAMS) {
      const members = lobby.players.filter((player) => player.team === team);
      if (members.length === 0 || members.some((player) => player.spymaster)) continue;
      (members.find((player) => player !== unwilling) ?? members[0]).spymaster = true;
    }
  }

  private canStart(lobby: Lobby): boolean {
    return TEAMS.every((team) => lobby.players.filter((player) => player.team === team).length >= 2);
  }

  private ownWaitingLobby(lobbyId: string, playerId: string): Lobby {
    const lobby = this.getLobbyRecord(lobbyId);
    if (lobby.ownerId !== playerId) throw new ForbiddenException('Only the lobby creator can change the bots');
    if (lobby.status !== 'WAITING') throw new ConflictException('This lobby has already started');
    return lobby;
  }

  startLobby(lobbyId: string, playerId: string) {
    const lobby = this.getLobbyRecord(lobbyId);
    if (lobby.ownerId !== playerId) throw new ForbiddenException('Only the lobby creator can start this game');
    if (lobby.status !== 'WAITING') return this.lobbyView(lobby);
    if (!this.canStart(lobby)) throw new ConflictException('Each team needs at least 2 players');
    const matchId = Date.now() * 1000 + randomInt(1000);
    // The rules take the first of each team as its spymaster.
    const roster = lobby.players
      .toSorted((a, b) => Number(b.spymaster) - Number(a.spymaster))
      .map(({ id, name, isBot, team }) => ({ id, name, isBot, team }));
    const game = this.initialize({ matchId, players: roster, allowSpectating: false }, true);
    lobby.status = 'STARTED';
    lobby.gameId = game.data.gameId;
    return this.lobbyView(lobby);
  }

  /** The lobby closes with its last person. */
  leaveLobby(lobbyId: string, playerId: string) {
    const lobby = this.getLobbyRecord(lobbyId);
    lobby.players = lobby.players.filter((player) => player.id !== playerId);
    lobby.ready = lobby.ready.filter((id) => id !== playerId);
    this.appointSpymasters(lobby);
    const heir = lobby.players.find((player) => !player.isBot);
    if (!heir) {
      this.lobbies.delete(lobbyId);
      return { success: true, deleted: true };
    }
    // Players stay in join order, so the earliest remaining joiner inherits ownership.
    if (lobby.ownerId === playerId) {
      lobby.ownerId = heir.id;
      // A new owner who already pressed Ready is waiting in the lobby, where there is no Restart button: restart for them.
      if (lobby.status === 'ENDED' && lobby.ready.includes(lobby.ownerId)) this.restartLobby(lobby);
    }
    return this.lobbyView(lobby);
  }

  /** A player leaves for good. The game goes on while their team has people left. */
  leave(gameId: string, playerId: string, reason = 'ABANDON', playerInitiated = true) {
    const game = this.getGame(gameId);
    const alreadyOver = game.phase === 'GAME_OVER';
    const alreadyLeft = game.players.some((player) => player.id === playerId && player.left);
    try {
      leaveGame(game, playerId);
    } catch (error) {
      this.throwRuleError(error);
    }
    this.removeFromLobby(gameId, playerId);
    this.endLobbyIfOver(game);
    // The platform's own internal-abandon is not echoed back to it as a player exit.
    if (!alreadyLeft) this.changed(game, playerInitiated ? [{ playerId, reason: 'ABANDON' }] : []);
    const ended = game.phase === 'GAME_OVER';
    return {
      success: true,
      ended,
      gameEnded: ended,
      redirectToLobby: true,
      data: { gameId, reason, outcome: alreadyOver ? 'already-complete' : ended ? 'forfeited' : 'left' },
    };
  }

  /**
   * Game over: the owner's Restart reopens the lobby with themselves plus everyone who already pressed Ready;
   * anyone else's Ready queues them, or joins them directly once the lobby is open again.
   */
  rematch(gameId: string, playerId: string) {
    const game = this.getGame(gameId);
    if (game.phase !== 'GAME_OVER') throw new ConflictException('The game is not over');
    if (!game.players.some((player) => player.id === playerId && !player.left)) {
      throw new ForbiddenException('Player is not part of this match');
    }
    const lobby = this.lobbyForGame(gameId);
    if (!lobby) throw new NotFoundException('Lobby not found');
    if (lobby.status === 'STARTED') throw new ConflictException('The rematch has already started');
    const inRoster = lobby.players.some((player) => player.id === playerId);
    if (lobby.status === 'ENDED') {
      if (!inRoster) throw new ForbiddenException('Player is not part of this lobby');
      if (lobby.ownerId === playerId) {
        this.restartLobby(lobby);
      } else if (!lobby.ready.includes(playerId)) {
        lobby.ready.push(playerId);
      }
    } else if (!inRoster) {
      const { name, team } = game.players.find((player) => player.id === playerId)!;
      this.seat(lobby, playerId, name, team);
    }
    return this.lobbyView(lobby);
  }

  stateForPlayer(gameId: string, playerId: string) {
    const game = this.getGame(gameId);
    const player = game.players.find((seat) => seat.id === playerId);
    if (!player) throw new ForbiddenException('Player is not part of this match');
    if (player.left) throw new ForbiddenException('You left this table');
    const lobby = this.lobbyForGame(gameId);
    return { ...projectForPlayer(game, playerId), ...(lobby ? { ownerId: lobby.ownerId } : {}) };
  }

  stateForSpectator(gameId: string): never {
    this.getGame(gameId);
    throw new ForbiddenException('Spectating is not enabled');
  }

  submitClue(gameId: string, playerId: string, clue: string, number: number, actionId: string, expectedRevision: number): number {
    return this.applyAction(gameId, playerId, actionId, expectedRevision, { type: 'clue', clue, number }, (game) => {
      giveClue(game, playerId, clue, number);
    });
  }

  submitGuess(gameId: string, playerId: string, card: number, actionId: string, expectedRevision: number): number {
    return this.applyAction(gameId, playerId, actionId, expectedRevision, { type: 'guess', card }, (game) => {
      guessCard(game, playerId, card);
    });
  }

  submitEndTurn(gameId: string, playerId: string, actionId: string, expectedRevision: number): number {
    return this.applyAction(gameId, playerId, actionId, expectedRevision, { type: 'end-turn' }, (game) => {
      endTurn(game, playerId);
    });
  }

  /** A suspended (AFK) player takes their seat back. */
  resume(gameId: string, playerId: string, actionId: string, expectedRevision: number): number {
    return this.applyAction(gameId, playerId, actionId, expectedRevision, { type: 'resume' }, (game) => {
      resumeGame(game, playerId);
    }, false);
  }

  status(gameId: string): { success: true; rejoinable: boolean; gameEnded: boolean } {
    const game = this.games.get(gameId);
    if (!game) return { success: true, rejoinable: false, gameEnded: true };
    const gameEnded = game.phase === 'GAME_OVER';
    return { success: true, rejoinable: !gameEnded, gameEnded };
  }

  delete(gameId: string): void {
    const game = this.games.get(gameId);
    if (!game) return;
    this.games.delete(gameId);
    this.matchGames.delete(game.matchId);
    clearTimeout(this.timers.get(gameId));
    this.timers.delete(gameId);
    for (const key of this.actions.keys()) {
      if (key.startsWith(`${gameId}:`)) this.actions.delete(key);
    }
  }

  /**
   * Runs on each new game, so memory stays bounded by recent traffic. A game its players walked away
   * from ends by itself and is dropped in time; a dropped game then reads as ended (internal-status) or not found (players), as after a restart.
   */
  dropFinishedGames(now: number): void {
    for (const game of [...this.games.values()]) {
      const idle = game.phase === 'GAME_OVER' && game.deadlineMs === undefined && game.endedAt !== undefined;
      if (idle && now - game.endedAt! > FINISHED_GAME_RETENTION_MS) this.delete(game.gameId);
      // A solo game has no limit to end it, so one left behind is dropped after a day.
      if (game.openEndedSince !== undefined && now - game.openEndedSince > ABANDONED_SOLO_MS) {
        const lobby = this.lobbyForGame(game.gameId);
        if (lobby) this.lobbies.delete(lobby.id);
        this.delete(game.gameId);
      }
    }
  }

  private applyAction(
    gameId: string,
    playerId: string,
    actionId: string,
    expectedRevision: number,
    payload: object,
    transition: (game: GameState) => void,
    // A move must have been made after the last clue, guess or change of turn, so two partners can't both guess on the same
    // table. Others leaving or resuming in the meantime doesn't make it stale, and resuming never is.
    turnAction = true,
  ): number {
    const game = this.getGame(gameId);
    if (!game.players.some((player) => player.id === playerId)) throw new ForbiddenException('Player is not part of this match');
    const key = `${gameId}:${playerId}:${actionId}`;
    const fingerprint = JSON.stringify(payload);
    const prior = this.actions.get(key);
    if (prior) {
      if (prior.fingerprint !== fingerprint) throw new ConflictException('Action ID was reused with a different command');
      return prior.revision;
    }
    if (turnAction && (expectedRevision < game.turnSince || expectedRevision > game.revision)) throw new ConflictException('Stale game revision');
    try {
      transition(game);
    } catch (error) {
      this.throwRuleError(error);
    }
    this.endLobbyIfOver(game);
    this.actions.set(key, { fingerprint, revision: game.revision });
    this.changed(game);
    return game.revision;
  }

  /** After every committed transition: restart the turn deadline if the wait changed, re-arm the timer, notify. */
  private changed(game: GameState, left: LeftPlayer[] = []): void {
    refreshDeadline(game, Date.now());
    this.schedule(game);
    for (const listener of this.changeListeners) listener(game.gameId, left);
  }

  private schedule(game: GameState): void {
    clearTimeout(this.timers.get(game.gameId));
    this.timers.delete(game.gameId);
    if (game.deadlineMs === undefined || this.shuttingDown) return;
    const timer = setTimeout(() => this.expire(game.gameId), Math.max(0, game.deadlineMs - Date.now()) + 25);
    timer.unref();
    this.timers.set(game.gameId, timer);
  }

  /** Timer callback. expireTurn re-checks the deadline itself, so a stale or early timer changes nothing. */
  private expire(gameId: string): void {
    this.timers.delete(gameId);
    const game = this.games.get(gameId);
    if (!game) return;
    const revision = game.revision;
    expireTurn(game, Date.now());
    this.endLobbyIfOver(game);
    if (game.revision === revision) {
      this.schedule(game);
      return;
    }
    this.changed(game);
  }

  /** In the team with fewer people unless one is given, in a bot's place if there is one. */
  private seat(lobby: Lobby, id: string, name: string, wanted?: Team): void {
    const people = (team: Team) => lobby.players.filter((player) => player.team === team && !player.isBot).length;
    const team = wanted ?? (people('blue') < people('red') ? 'blue' : 'red');
    const botIn = (side: Team) => lobby.players.findIndex((player) => player.team === side && player.isBot);
    let bot = botIn(team);
    if (bot < 0 && lobby.players.length >= MAX_PLAYERS) bot = botIn(otherTeam(team));
    if (bot < 0 && lobby.players.length >= MAX_PLAYERS) throw new ConflictException('This table is full');
    const spymaster = bot >= 0 && lobby.players[bot].team === team && lobby.players[bot].spymaster;
    if (bot >= 0) lobby.players.splice(bot, 1);
    // At the end, so people stay in join order.
    lobby.players.push({ id, name, team, spymaster });
    this.appointSpymasters(lobby);
  }

  private removeFromLobby(gameId: string, playerId: string): void {
    const lobby = this.lobbyForGame(gameId);
    if (lobby?.players.some((player) => player.id === playerId)) this.leaveLobby(lobby.id, playerId);
  }

  /** The turn limit in ms. ElBat7a may set `turnTimeoutSeconds`; other keys are rejected. */
  private parseGameConfig(config: Record<string, unknown>): number {
    const { turnTimeoutSeconds: seconds, ...unknown } = config;
    const unknownKeys = Object.keys(unknown);
    if (unknownKeys.length > 0) throw new ConflictException(`Unsupported Codenames configuration: ${unknownKeys.join(', ')}`);
    const { min, max } = TURN_TIMEOUT_LIMITS_SECONDS;
    if (seconds !== undefined && (!Number.isInteger(seconds) || (seconds as number) < min || (seconds as number) > max)) {
      throw new BadRequestException(`turnTimeoutSeconds must be an integer from ${min} to ${max}`);
    }
    return seconds === undefined ? DEFAULT_TURN_TIMEOUT_MS : (seconds as number) * 1000;
  }

  private throwRuleError(error: unknown): never {
    if (!(error instanceof Error)) throw error;
    switch (error.message) {
      case 'NOT_A_PLAYER':
        throw new ForbiddenException('Player is not part of this match');
      case 'INVALID_ROSTER':
        throw new BadRequestException('Codenames needs 4 to 8 players, at least 2 in each team, with a team for all of them or for none');
      case 'INVALID_CLUE':
        throw new BadRequestException('The clue must be one word of up to 30 letters');
      case 'INVALID_NUMBER':
        throw new BadRequestException('The number must be from 0 to 9');
      case 'CLUE_ON_TABLE':
        throw new BadRequestException('The clue is too close to a word on the table');
      case 'INVALID_CARD':
        throw new BadRequestException('There is no such card');
      case 'CARD_OPEN':
        throw new ConflictException('That card is already open');
      case 'GUESS_FIRST':
        throw new ConflictException('Guess at least one card first');
      case 'NOT_YOUR_TURN':
        throw new ConflictException('It is not your turn');
      case 'WRONG_PHASE':
        throw new ConflictException('That is not possible at this point of the turn');
      case 'SUSPENDED':
        throw new ConflictException('You are away from the table; resume first');
      case 'GAME_OVER':
        throw new ConflictException('The game is over');
      default:
        throw error;
    }
  }

  private getGame(gameId: string): GameState {
    const game = this.games.get(gameId);
    if (!game) throw new NotFoundException('Game instance not found');
    return game;
  }

  /** Reopen an ENDED lobby with the owner plus everyone who pressed Ready. */
  private restartLobby(lobby: Lobby) {
    lobby.players = lobby.players.filter((player) => player.isBot || player.id === lobby.ownerId || lobby.ready.includes(player.id));
    lobby.ready = [];
    lobby.status = 'WAITING';
    this.appointSpymasters(lobby);
  }

  private endLobbyIfOver(game: GameState) {
    const lobby = this.lobbyForGame(game.gameId);
    if (game.phase !== 'GAME_OVER' || !lobby || lobby.gameId !== game.gameId) return;
    lobby.status = 'ENDED';
    lobby.previousGameId = lobby.gameId;
    lobby.ready = [];
    delete lobby.gameId;
    // Only the owner can restart, so an owner who is away hands over to the earliest joiner who is here.
    const isAway = (id: string) => game.players.find((player) => player.id === id)?.suspendedAt !== undefined;
    if (isAway(lobby.ownerId)) lobby.ownerId = lobby.players.find((player) => !player.isBot && !isAway(player.id))?.id ?? lobby.ownerId;
  }

  private lobbyForGame(gameId: string): Lobby | undefined {
    for (const lobby of this.lobbies.values()) {
      if (lobby.gameId === gameId || lobby.previousGameId === gameId) return lobby;
    }
    return undefined;
  }

  private getLobbyRecord(lobbyId: string) {
    const lobby = this.lobbies.get(lobbyId);
    if (!lobby) throw new NotFoundException('Lobby not found');
    return lobby;
  }

  private lobbyView(lobby: Lobby) {
    return {
      id: lobby.id,
      ownerId: lobby.ownerId,
      maxPlayers: MAX_PLAYERS,
      isPrivate: lobby.passcode !== undefined,
      players: lobby.players,
      canStart: this.canStart(lobby),
      status: lobby.status,
      ...(lobby.gameId ? { gameId: lobby.gameId } : {}),
    };
  }
}
