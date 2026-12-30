import type { CalendarEpisode, CalendarItem, CalendarSource } from '../types/app';

/* ---------- Where shows are from ---------- */

export const CALENDAR_REGIONS = ['jp', 'cn', 'west', 'other'] as const;

/** The hidden regions after a switch of one; the last one shown stays. */
export function toggleRegion(hidden: string[], r: string): string[] {
  if (hidden.includes(r)) return hidden.filter((x) => x !== r);
  const next = [...hidden, r];
  return CALENDAR_REGIONS.every((x) => next.includes(x)) ? hidden : next;
}

/** The shows of the regions wanted; one that is watched always stays. */
export function inRange(items: CalendarItem[], hidden: string[]): CalendarItem[] {
  return hidden.length ? items.filter((it) => it.watching || !hidden.includes(it.region || 'other')) : items;
}

/* ---------- Days and times ---------- */

export interface CalendarDay {
  /** 1 (Monday) to 7. */
  weekday: number;
  date: Date;
  today: boolean;
}

/** The days of this week, Monday first. */
export function weekDays(now: Date): CalendarDay[] {
  const today = now.getDay() || 7;
  return Array.from({ length: 7 }, (_, i) => ({ weekday: i + 1, date: new Date(now.getFullYear(), now.getMonth(), now.getDate() - today + 1 + i), today: i + 1 === today }));
}

export function clockOf(at: number): string {
  const d = new Date(at);
  return `${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}`;
}

export type DayPart = 'next' | 'aired' | 'day' | 'unknown';

/** A day's shows in the order of time: today what comes and what was, any
 * other day as one; those without a time last. */
export function dayParts(items: CalendarItem[], today: boolean, now: number): { part: DayPart; items: CalendarItem[] }[] {
  const order: DayPart[] = ['next', 'aired', 'day', 'unknown'];
  const by = new Map<DayPart, CalendarItem[]>(order.map((p) => [p, []]));
  for (const it of [...items].sort((a, b) => (a.at || Infinity) - (b.at || Infinity) || b.doing - a.doing)) {
    const part: DayPart = !it.at ? 'unknown' : !today ? 'day' : it.at > now ? 'next' : 'aired';
    by.get(part)!.push(it);
  }
  return order.map((part) => ({ part, items: by.get(part)! })).filter((g) => g.items.length > 0);
}

/** What the big picture shows of a day: the user's own first, then the most watched. */
export function dayPicks(items: CalendarItem[], max: number): CalendarItem[] {
  return items
    .filter((it) => it.tmdbId)
    .sort((a, b) => Number(b.watching) - Number(a.watching) || b.doing - a.doing)
    .slice(0, max);
}

/** Where an episode plays from: the chosen source, else the first that has it. */
export function sourceOf(sources: CalendarSource[], ep: number, chosen: string): CalendarSource | undefined {
  const own = sources.find((s) => s.key === chosen);
  return own?.episodes[ep] ? own : sources.find((s) => s.episodes[ep]);
}

/** The episode to go on with: one left half-way, else the first not seen that
 * can be played, else the last there is. */
export function nextEpisode(eps: CalendarEpisode[], sources: CalendarSource[]): CalendarEpisode | undefined {
  const there = eps.filter((e) => sources.some((s) => s.episodes[e.ep]));
  return there.find((e) => !e.seen && e.progress > 0.02) ?? there.find((e) => !e.seen) ?? there[there.length - 1];
}
