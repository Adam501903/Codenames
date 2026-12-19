import { Card, clashes, RandomInt, Team } from './codenames';
import { likeness, meaningOf } from './word-vectors';
import { WORDS } from './words';

const meanings = new Map<string, number[] | undefined>();
/** The meaning of a word on a card, looked up once. */
function known(word: string): number[] {
  if (!meanings.has(word)) meanings.set(word, meaningOf(word));
  return meanings.get(word)!;
}

/** A clue must be this much closer to a word than to any word that isn't the team's. */
const MARGIN = 0.05;
/** Words less alike than this have nothing to do with each other. */
const RELATED = 0.3;
const MOST_WORDS = 3;

/** A word from the deck that isn't on the table, close to as many of the team's words as it can be without risk. */
export function botClue(cards: readonly Card[], team: Team, used: readonly string[]): { clue: string; number: number } {
  const closed = cards.filter((card) => !card.open);
  let best = { clue: '', number: 1, score: -Infinity };
  for (const clue of WORDS) {
    if (used.includes(clue) || closed.some((card) => clashes(clue, card.word))) continue;
    const meaning = known(clue);
    let risk = -1;
    const own: number[] = [];
    for (const card of closed) {
      const alike = likeness(meaning, known(card.word));
      if (card.color === team) own.push(alike);
      else risk = Math.max(risk, card.color === 'assassin' ? alike + MARGIN : alike);
    }
    own.sort((a, b) => b - a);
    const safe = own.filter((alike) => alike > Math.max(risk + MARGIN, RELATED)).slice(0, MOST_WORDS);
    const score = safe.length > 0 ? 1 + safe.reduce((sum, alike) => sum + alike - risk, 0) : own[0] - risk;
    if (score > best.score) best = { clue, number: Math.max(1, safe.length), score };
  }
  return { clue: best.clue, number: best.number };
}

/** The card whose word is most like the clue, or any card for a clue it doesn't know. Open cards are undefined. */
export function botGuess(words: readonly (string | undefined)[], clue: string, random: RandomInt): number {
  const meaning = meaningOf(clue);
  const closed = words.flatMap((word, index) => (word === undefined ? [] : [{ index, word }]));
  if (!meaning) return closed[random(closed.length)].index;
  return closed
    .map(({ index, word }) => ({ index, alike: likeness(meaning, known(word)) }))
    .reduce((best, each) => (each.alike > best.alike ? each : best)).index;
}
