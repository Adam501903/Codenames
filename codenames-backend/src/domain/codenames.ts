import { randomInt } from 'node:crypto';
import { botClue, botGuess } from './bot';
import { WORDS } from './words';

/** CLUE: the spymaster whose turn it is gives a word and a number. GUESS: their operatives touch cards. */
export type Phase = 'CLUE' | 'GUESS' | 'GAME_OVER';
export const TEAMS = ['red', 'blue'] as const;
export type Team = (typeof TEAMS)[number];
export type Color = Team | 'neutral' | 'assassin';
/** words: a team's last word was found. assassin: the losers touched it. forfeit: nobody is left on the losing team. */
export type EndReason = 'words' | 'assassin' | 'forfeit';

export interface Card {
  readonly word: string;
  readonly color: Color;
  open: boolean;
}

/** One team's turn, for the log. */
export interface Turn {
  readonly team: Team;
  /** Absent until the clue is given, or if it never was. */
  clue?: string;
  /** How many cards it is about; 0 sets no limit. */
  number?: number;
  /** The cards opened, in order. */
  readonly cards: number[];
  /** The time ran out without a clue or a guess, so the card opened is a present to the other team. */
  missed?: true;
}

export interface Player {
  readonly id: string;
  readonly name: string;
  readonly bot: boolean;
  readonly team: Team;
  readonly spymaster: boolean;
  /** Epoch ms when they went idle. The table doesn't wait for them until they resume. */
  suspendedAt?: number;
  left?: boolean;
}

export interface GameState {
  readonly gameId: string;
  readonly matchId: number;
  readonly practiceMode: boolean;
  readonly turnTimeoutMs: number;
  readonly players: readonly Player[];
  readonly cards: readonly Card[];
  readonly startingTeam: Team;
  readonly createdAt: number;
  phase: Phase;
  revision: number;
  /** Revision of the last clue, guess or change of turn. A move by someone who hadn't seen that is stale. */
  turnSince: number;
  /** The last one is being played. */
  readonly turns: Turn[];
  winner?: Team;
  endReason?: EndReason;
  endedAt?: number;
  deadlineMs?: number;
  /** Since when a solo game has been waiting for its player, without a limit. */
  openEndedSince?: number;
  deadlineKey?: string;
}

export interface GameView {
  readonly protocolVersion: 1;
  readonly gameId: string;
  readonly matchId: number;
  readonly practiceMode: boolean;
  readonly revision: number;
  readonly phase: Phase;
  readonly serverTimeMs: number;
  readonly turnDeadlineMs?: number;
  readonly startingTeam: Team;
  /** Whose turn it is; absent once the game is over. */
  readonly currentTeam?: Team;
  /** The 25 cards, row by row. The color is there once a card is open. */
  readonly cards: readonly { readonly word: string; readonly color?: Color }[];
  /** Words each team still has to find. */
  readonly remaining: Readonly<Record<Team, number>>;
  readonly turns: readonly Turn[];
  /** In GUESS, unless the clue sets no limit. */
  readonly guessesLeft?: number;
  readonly players: readonly {
    readonly id: string;
    readonly name: string;
    readonly team: Team;
    readonly spymaster: boolean;
    readonly bot?: true;
    readonly suspended?: true;
    readonly left?: true;
  }[];
  readonly winnerTeam?: Team;
  readonly endReason?: EndReason;
  readonly self: {
    readonly playerId: string;
    /** Every card's color: for spymasters, and for all once the game is over. */
    readonly key?: readonly Color[];
    /** The table waits for this player to give a clue or to guess. */
    readonly canAct?: true;
    /** They may also stop guessing. */
    readonly canEndTurn?: true;
  };
}

export type RandomInt = (maxExclusive: number) => number;

export const BOARD_SIZE = 25;
const STARTING_WORDS = 9;
const OTHER_WORDS = 8;
export const MAX_NUMBER = 9;
export const MAX_CLUE_LENGTH = 30;
export const MIN_PLAYERS = 4;
export const MAX_PLAYERS = 8;

export const DEFAULT_TURN_TIMEOUT_MS = 120_000;
/** Extra time on a new game's first deadline, so players can load the table before they can be timed out. */
export const FIRST_CONNECT_GRACE_MS = 30_000;
/** The pace at which the turns of people who are away are skipped. */
export const AWAY_MS = 2_000;
/** How long a bot takes. */
export const BOT_MS = { CLUE: 4_000, GUESS: 2_500 };

export const otherTeam = (team: Team): Team => (team === 'red' ? 'blue' : 'red');
const systemRandom: RandomInt = (max) => randomInt(max);
const currentTurn = (state: GameState): Turn => state.turns.at(-1)!;

function shuffled<T>(items: readonly T[], random: RandomInt): T[] {
  const deck = [...items];
  for (let index = deck.length - 1; index > 0; index -= 1) {
    const swap = random(index + 1);
    [deck[index], deck[swap]] = [deck[swap], deck[index]];
  }
  return deck;
}

/** Players without a team take turns: red, blue, red… The first player of each team is its spymaster. */
export function createGame(input: {
  gameId: string;
  matchId: number;
  players: readonly { id: string; name: string; isBot?: boolean; team?: Team }[];
  practiceMode?: boolean;
  turnTimeoutMs?: number;
  now?: number;
  random?: RandomInt;
}): GameState {
  if (!Number.isInteger(input.matchId) || input.matchId < 1) throw new Error('INVALID_MATCH_ID');
  const { players: roster, random = systemRandom } = input;
  if (roster.length < MIN_PLAYERS || roster.length > MAX_PLAYERS) throw new Error('INVALID_ROSTER');
  if (new Set(roster.map((player) => player.id)).size !== roster.length) throw new Error('INVALID_ROSTER');
  if (roster.every((player) => player.isBot)) throw new Error('INVALID_ROSTER');
  if (roster.some((player) => player.team) && !roster.every((player) => player.team)) throw new Error('INVALID_ROSTER');
  const teams = roster.map((player, index) => player.team ?? TEAMS[index % 2]);
  if (TEAMS.some((team) => teams.filter((each) => each === team).length < 2)) throw new Error('INVALID_ROSTER');
  const startingTeam = TEAMS[random(2)];
  const colors = shuffled<Color>([
    ...Array<Color>(STARTING_WORDS).fill(startingTeam),
    ...Array<Color>(OTHER_WORDS).fill(otherTeam(startingTeam)),
    ...Array<Color>(BOARD_SIZE - STARTING_WORDS - OTHER_WORDS - 1).fill('neutral'),
    'assassin',
  ], random);
  const words = shuffled(WORDS, random);
  return {
    gameId: input.gameId,
    matchId: input.matchId,
    practiceMode: input.practiceMode ?? false,
    turnTimeoutMs: input.turnTimeoutMs ?? DEFAULT_TURN_TIMEOUT_MS,
    players: roster.map(({ id, name, isBot }, index) => ({
      id, name, bot: isBot === true, team: teams[index], spymaster: teams.indexOf(teams[index]) === index,
    })),
    cards: colors.map((color, index) => ({ word: words[index], color, open: false })),
    startingTeam,
    createdAt: input.now ?? Date.now(),
    phase: 'CLUE',
    revision: 0,
    turnSince: 0,
    turns: [{ team: startingTeam, cards: [] }],
  };
}

const remaining = (state: GameState, team: Team): number => state.cards.filter((card) => card.color === team && !card.open).length;

/** The people whose move it is, present or away. A bot only plays where there are none. */
function movers(state: GameState): Player[] {
  if (state.phase === 'GAME_OVER') return [];
  const { team } = currentTurn(state);
  return state.players.filter((player) => player.team === team && player.spymaster === (state.phase === 'CLUE') && !player.bot && !player.left);
}

const present = (player: Player): boolean => player.suspendedAt === undefined;

/** Undefined when the clue sets no limit. */
function guessesLeft(state: GameState): number | undefined {
  const { number, cards } = currentTurn(state);
  return number ? number + 1 - cards.length : undefined;
}

function commit(state: GameState, phase: Phase): void {
  state.phase = phase;
  state.revision += 1;
  state.turnSince = state.revision;
}

function playerOf(state: GameState, playerId: string): Player {
  const player = state.players.find((each) => each.id === playerId);
  if (!player) throw new Error('NOT_A_PLAYER');
  return player;
}

function requireMove(state: GameState, playerId: string, phase: Phase): void {
  const player = playerOf(state, playerId);
  if (state.phase === 'GAME_OVER') throw new Error('GAME_OVER');
  if (state.phase !== phase) throw new Error('WRONG_PHASE');
  if (!movers(state).includes(player)) throw new Error('NOT_YOUR_TURN');
  if (!present(player)) throw new Error('SUSPENDED');
}

const plain = (word: string): string => word.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase();

/** A clue may not be, contain or be part of a word that still lies open on the table for guessing. */
export function clashes(clue: string, word: string): boolean {
  const [a, b] = [plain(clue), plain(word)];
  return a.includes(b) || b.includes(a);
}

export function giveClue(state: GameState, playerId: string, clue: string, number: number): void {
  requireMove(state, playerId, 'CLUE');
  const word = clue.trim();
  if (word.length > MAX_CLUE_LENGTH || !/^[\p{L}\p{N}][\p{L}\p{M}\p{N}'’-]*$/u.test(word)) throw new Error('INVALID_CLUE');
  if (!Number.isInteger(number) || number < 0 || number > MAX_NUMBER) throw new Error('INVALID_NUMBER');
  if (state.cards.some((card) => !card.open && clashes(word, card.word))) throw new Error('CLUE_ON_TABLE');
  tell(state, word, number);
}

function tell(state: GameState, clue: string, number: number): void {
  Object.assign(currentTurn(state), { clue, number });
  commit(state, 'GUESS');
}

export function guessCard(state: GameState, playerId: string, card: number, now = Date.now()): void {
  requireMove(state, playerId, 'GUESS');
  if (!Number.isInteger(card) || card < 0 || card >= BOARD_SIZE) throw new Error('INVALID_CARD');
  if (state.cards[card].open) throw new Error('CARD_OPEN');
  open(state, card, now);
}

function open(state: GameState, index: number, now: number): void {
  const turn = currentTurn(state);
  const { color } = state.cards[index];
  state.cards[index].open = true;
  turn.cards.push(index);
  if (color === 'assassin') {
    endGame(state, otherTeam(turn.team), 'assassin', now);
    return;
  }
  const done = TEAMS.find((team) => remaining(state, team) === 0);
  if (done) endGame(state, done, 'words', now);
  else if (color !== turn.team || guessesLeft(state) === 0) passTurn(state);
  else commit(state, 'GUESS');
}

/** At least one guess is owed for every clue. */
export function endTurn(state: GameState, playerId: string): void {
  requireMove(state, playerId, 'GUESS');
  if (currentTurn(state).cards.length === 0) throw new Error('GUESS_FIRST');
  passTurn(state);
}

function passTurn(state: GameState): void {
  state.turns.push({ team: otherTeam(currentTurn(state).team), cards: [] });
  commit(state, 'CLUE');
}

function endGame(state: GameState, winner: Team, reason: EndReason, now: number): void {
  state.winner = winner;
  state.endReason = reason;
  state.endedAt = now;
  commit(state, 'GAME_OVER');
}

/** A bot does what only this player could. A team without any people left gives the game to the other one. */
export function leaveGame(state: GameState, playerId: string, now = Date.now()): void {
  const player = playerOf(state, playerId);
  if (player.left) return;
  player.left = true;
  const empty = state.players.every((each) => each.team !== player.team || each.bot || each.left);
  if (state.phase !== 'GAME_OVER' && empty) endGame(state, otherTeam(player.team), 'forfeit', now);
  else state.revision += 1;
}

export function resumeGame(state: GameState, playerId: string): void {
  const player = playerOf(state, playerId);
  if (present(player)) return;
  delete player.suspendedAt;
  state.revision += 1;
}

/**
 * Restarts the deadline when the wait changes. Bots play, and the turns of people who are away are skipped, at a fixed pace.
 * A person alone with bots in a development game has no time limit.
 */
export function refreshDeadline(state: GameState, now: number, extraMs = 0): void {
  const people = movers(state);
  const solo = state.practiceMode && state.players.filter((player) => !player.bot && !player.left).length === 1;
  delete state.openEndedSince;
  if (state.phase === 'GAME_OVER' || (solo && people.length > 0)) {
    delete state.deadlineMs;
    delete state.deadlineKey;
    if (state.phase !== 'GAME_OVER') state.openEndedSince = now;
    return;
  }
  const wait = people.length === 0 ? 'bot' : people.some(present) ? 'people' : 'away';
  const key = `${state.turnSince}:${wait}`;
  if (key === state.deadlineKey) return;
  state.deadlineKey = key;
  state.deadlineMs = now + (wait === 'bot' ? BOT_MS[state.phase] : wait === 'away' ? AWAY_MS : state.turnTimeoutMs + extraMs);
}

/**
 * Once the deadline has passed. A bot makes its move. People who guessed something have simply finished. Otherwise they are marked
 * away and one of the other team's words is opened, so a game that is walked out on always ends.
 */
export function expireTurn(state: GameState, now: number, random: RandomInt = systemRandom): void {
  if (state.deadlineMs === undefined || now < state.deadlineMs || state.phase === 'GAME_OVER') return;
  const people = movers(state);
  const turn = currentTurn(state);
  if (people.length === 0) {
    playBot(state, now, random);
    return;
  }
  if (turn.cards.length > 0) {
    passTurn(state);
    return;
  }
  for (const player of people) player.suspendedAt ??= now;
  turn.missed = true;
  const presents = state.cards.flatMap((card, index) => (card.color === otherTeam(turn.team) && !card.open ? [index] : []));
  open(state, presents[random(presents.length)], now);
}

function playBot(state: GameState, now: number, random: RandomInt): void {
  const turn = currentTurn(state);
  if (state.phase === 'CLUE') {
    const { clue, number } = botClue(state.cards, turn.team, state.turns.flatMap((each) => each.clue ?? []));
    tell(state, clue, number);
    return;
  }
  // It is only told which words are still there, not their colors.
  const words = state.cards.map((card) => (card.open ? undefined : card.word));
  const card = turn.cards.length < Math.max(1, turn.number!) ? botGuess(words, turn.clue!, random) : undefined;
  if (card === undefined) passTurn(state);
  else open(state, card, now);
}

/** Everything this player may see. The colors stay with the spymasters until the game is over. */
export function projectForPlayer(state: GameState, playerId: string, now = Date.now()): GameView {
  const self = playerOf(state, playerId);
  const people = movers(state);
  const over = state.phase === 'GAME_OVER';
  const turn = currentTurn(state);
  const canAct = people.includes(self) && present(self);
  const left = state.phase === 'GUESS' ? guessesLeft(state) : undefined;
  return {
    protocolVersion: 1,
    gameId: state.gameId,
    matchId: state.matchId,
    practiceMode: state.practiceMode,
    revision: state.revision,
    phase: state.phase,
    serverTimeMs: now,
    ...(state.deadlineMs !== undefined && people.some(present) ? { turnDeadlineMs: state.deadlineMs } : {}),
    startingTeam: state.startingTeam,
    ...(over ? {} : { currentTeam: turn.team }),
    cards: state.cards.map(({ word, color, open: isOpen }) => ({ word, ...(isOpen ? { color } : {}) })),
    remaining: { red: remaining(state, 'red'), blue: remaining(state, 'blue') },
    turns: state.turns.map((each) => ({ ...each, cards: [...each.cards] })),
    ...(left !== undefined ? { guessesLeft: left } : {}),
    players: state.players.map((player) => ({
      id: player.id,
      name: player.name,
      team: player.team,
      spymaster: player.spymaster,
      ...(player.bot ? { bot: true as const } : {}),
      ...(present(player) ? {} : { suspended: true as const }),
      ...(player.left ? { left: true as const } : {}),
    })),
    ...(state.winner ? { winnerTeam: state.winner } : {}),
    ...(state.endReason ? { endReason: state.endReason } : {}),
    self: {
      playerId,
      ...(self.spymaster || over ? { key: state.cards.map((card) => card.color) } : {}),
      ...(canAct ? { canAct } : {}),
      ...(canAct && state.phase === 'GUESS' && turn.cards.length > 0 ? { canEndTurn: true as const } : {}),
    },
  };
}
