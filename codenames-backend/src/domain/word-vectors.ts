import { readFileSync } from 'node:fs';
import { join } from 'node:path';

/** What words mean, as points in space: related words lie in the same direction. Made by scripts/build_word_vectors.py. */
const SIZE = 64;
const DATA = join(__dirname, '..', '..', 'data');
const LITTLE_WORDS = new Set('the a an of your to in on it for and at is my with very really super so some this that i me'.split(' '));

let loaded: { places: Map<string, number>; vectors: Int8Array } | undefined;
function load() {
  const bytes = readFileSync(join(DATA, 'vectors.bin'));
  const places = new Map(readFileSync(join(DATA, 'words.txt'), 'utf8').split('\n').map((word, index) => [word, index]));
  return { places, vectors: new Int8Array(bytes.buffer, bytes.byteOffset, bytes.length) };
}

function lookUp(word: string): Int8Array | undefined {
  const { places, vectors } = (loaded ??= load());
  const place = places.get(word) ?? (word.endsWith('s') ? places.get(word.slice(0, -1)) : undefined);
  return place === undefined ? undefined : vectors.subarray(place * SIZE, (place + 1) * SIZE);
}

/** The meaning of a word or a few, or undefined if most of it is unknown. */
export function meaningOf(text: string): number[] | undefined {
  const words = text.normalize('NFD').toLowerCase().replace(/[̀-ͯ'’]/g, '').split(/[^a-z0-9]+/).filter(Boolean);
  const phrase = lookUp(words.join('_'));
  if (phrase) return unit([...phrase]);
  const big = words.filter((word) => !LITTLE_WORDS.has(word));
  const known = big.map(lookUp).filter((vector) => vector !== undefined);
  if (known.length * 2 <= big.length) return undefined;
  return unit(Array.from({ length: SIZE }, (_, index) => known.reduce((sum, vector) => sum + vector[index], 0)));
}

/** 1 for the same meaning, around 0 for unrelated ones. */
export const likeness = (a: readonly number[], b: readonly number[]): number => a.reduce((sum, value, index) => sum + value * b[index], 0);

function unit(vector: number[]): number[] {
  const length = Math.hypot(...vector) || 1;
  return vector.map((value) => value / length);
}
