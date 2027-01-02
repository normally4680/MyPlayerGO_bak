import type { HistoryEntry, MediaItem } from '../types/app';
import { isSpecialFile, nextUp } from './nextUp';
import type { ShelfUnit } from './shelf';

/* The home's big picture: works picked at random once a run. */

export const HERO_MAX = 6;

export function shuffled<T>(list: T[], random: () => number = Math.random): T[] {
  const out = [...list];
  for (let i = out.length - 1; i > 0; i--) {
    const j = Math.floor(random() * (i + 1));
    [out[i], out[j]] = [out[j], out[i]];
  }
  return out;
}

/** The files that can stand for a poster, best first: a show's episode to go
 * on with (nextUp), the one last played, its first one, its newest. */
export function heroFiles(u: ShelfUnit, playedAt: Map<string, number>, watched: (m: MediaItem) => number): MediaItem[] {
  if (!u.show) return [u.item];
  const eps = u.show.episodes;
  let last: MediaItem | undefined;
  let newest = eps[0];
  for (const e of eps) {
    if ((playedAt.get(e.path) ?? 0) > (last ? playedAt.get(last.path)! : 0)) last = e;
    if ((e.modTime ?? 0) > (newest.modTime ?? 0)) newest = e;
  }
  const next = eps[nextUp(eps.map(watched), (i) => playedAt.get(eps[i].path) ?? 0, (i) => isSpecialFile(eps[i].path))];
  return [...new Set([next, last, eps[0], newest])].filter((e): e is MediaItem => Boolean(e));
}

export function playedTimes(history: HistoryEntry[]): Map<string, number> {
  const out = new Map<string, number>();
  for (const h of history) out.set(h.path, Math.max(h.playedAt, out.get(h.path) ?? 0));
  return out;
}

/** The first file with a backdrop of each unit, one per work, up to max;
 * work is '' for a file without a backdrop. */
export function pickHero(units: MediaItem[][], work: (m: MediaItem) => string, max = HERO_MAX): MediaItem[] {
  const seen = new Set<string>();
  const out: MediaItem[] = [];
  for (const files of units) {
    if (out.length >= max) break;
    const m = files.find((f) => work(f));
    if (!m || seen.has(work(m))) continue;
    seen.add(work(m));
    out.push(m);
  }
  return out;
}

/** The files of ids that are (still) in the library, in the order of ids. */
export function stillThere(ids: string[], files: MediaItem[]): MediaItem[] {
  const at = new Map(ids.map((id, i) => [id, i]));
  const out: MediaItem[] = [];
  let left = at.size;
  for (let i = 0; i < files.length && left > 0; i++) {
    const n = at.get(files[i].id);
    if (n === undefined || out[n]) continue;
    out[n] = files[i];
    left--;
  }
  return out.filter(Boolean);
}

/** The same picks, not starting with the work that came first last time. */
export function notFirst(picks: MediaItem[], work: (m: MediaItem) => string, last: string): MediaItem[] {
  return picks.length > 1 && last && work(picks[0]) === last ? [...picks.slice(1), picks[0]] : picks;
}
