import { useEffect, useState, useSyncExternalStore } from 'react';
import type { CalendarArt, CalendarItem, CalendarShow, CalendarSource, CalendarState, MediaItem } from '../types/app';
import { desktopBridge, errorMessage, isMyGoDesktop, onDesktopEvent } from './bridge';
import { onForget } from './pages';

/* 日历: the week's anime (Go: service/calendar.go). Kept here, so that the
   page is there at once when it is opened again. */

const EMPTY: CalendarState = { items: [], at: 0, loading: true, signedIn: false };
let state = EMPTY;
const listeners = new Set<() => void>();
const arts = new Map<number, CalendarArt | null>(); // null: asked for

const emit = () => listeners.forEach((f) => f());
const put = (s: CalendarState) => {
  state = s;
  emit();
};

let subscribed = false;
let asked = false;

function subscribe(f: () => void) {
  listeners.add(f);
  if (!subscribed && isMyGoDesktop()) {
    subscribed = true;
    onDesktopEvent<CalendarState>('myplayergo:calendar', put);
  }
  return () => void listeners.delete(f);
}

function load() {
  const got = isMyGoDesktop() ? desktopBridge.calendarState() : preview<CalendarState>('state', EMPTY);
  got.then(put).catch((e) => put({ ...state, loading: false, error: errorMessage(e) }));
}

onForget(() => {
  // What is watched is the account's.
  if (asked) load();
});

export function useCalendar(): CalendarState {
  useEffect(() => {
    asked = true;
    load();
  }, []);
  return useSyncExternalStore(subscribe, () => state);
}

export function refreshCalendar() {
  put({ ...state, loading: true, error: undefined });
  if (!isMyGoDesktop()) return load();
  desktopBridge.calendarRefresh().then(put).catch((e) => put({ ...state, loading: false, error: errorMessage(e) }));
}

const ART_AGAIN = 4000; // longer each time

/** The big pictures of a few shows, as they come: one that is slow is left out
 * of the answer and asked for again. */
export function useCalendarArt(ids: number[]): Map<number, CalendarArt | null> {
  const [, tick] = useState(0);
  const [round, setRound] = useState(0);
  const key = ids.join(',');
  useEffect(() => setRound(0), [key]);
  useEffect(() => {
    const want = ids.filter((id) => !arts.has(id));
    if (!want.length) return;
    want.forEach((id) => arts.set(id, null));
    let here = true;
    let again = 0;
    const got = isMyGoDesktop() ? desktopBridge.calendarArt(want) : preview<CalendarArt[]>('art', []).then((l) => l.filter((a) => want.includes(a.id)));
    got
      .then((l) => l.forEach((a) => arts.set(a.id, a)))
      .catch(() => {})
      .finally(() => {
        const late = want.filter((id) => !arts.get(id));
        late.forEach((id) => arts.delete(id));
        if (!here) return;
        tick((n) => n + 1);
        if (late.length && round < 8) again = window.setTimeout(() => setRound((n) => n + 1), ART_AGAIN * (round + 1));
      });
    return () => {
      here = false;
      window.clearTimeout(again);
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [key, round]);
  return arts;
}

export function useCalendarShow(seed: CalendarItem): { show: CalendarShow | null; error: string } {
  const [show, setShow] = useState<CalendarShow | null>(null);
  const [error, setError] = useState('');
  const id = seed.id;
  useEffect(() => {
    let here = true;
    const take = (s: CalendarShow) => here && s.id === id && setShow(s);
    const off = isMyGoDesktop() ? onDesktopEvent<CalendarShow>('myplayergo:calendar-show', take) : () => {};
    const read = () => {
      const got = isMyGoDesktop() ? desktopBridge.calendarShow(id) : previewShow(seed);
      got.then(take).catch((e) => here && setError(errorMessage(e)));
    };
    read();
    // What was played or marked meanwhile shows at once.
    let soon = 0;
    const again = () => {
      window.clearTimeout(soon);
      soon = window.setTimeout(read, 400);
    };
    const offs = isMyGoDesktop() ? ['myplayergo:history-updated', 'myplayergo:watched-updated'].map((e) => onDesktopEvent(e, again)) : [];
    return () => {
      here = false;
      off();
      window.clearTimeout(soon);
      offs.forEach((f) => f());
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [id]);
  return { show, error };
}

/* ---------- Browser preview ---------- */

function preview<T>(name: string, none: T): Promise<T> {
  return fetch(`/_cal/${name}.json`)
    .then((r) => (r.ok && r.headers.get('content-type')?.includes('json') ? (r.json() as Promise<T>) : none))
    .catch(() => none);
}

async function previewShow(it: CalendarItem): Promise<CalendarShow> {
  const real = await preview<CalendarShow | null>('show', null);
  if (real?.id === it.id) return real;
  const art = (await preview<CalendarArt[]>('art', [])).find((a) => a.id === it.id) ?? { id: it.id, genres: [] };
  const n = it.eps || 12;
  const item = (ep: number) => ({ id: `p${ep}`, title: it.title, path: `/${ep}.mkv`, serverId: 'local' }) as unknown as MediaItem;
  const some = (to: number) => Object.fromEntries(Array.from({ length: to }, (_, i) => [i + 1, item(i + 1)]));
  const last = it.ep || n;
  const sources: CalendarSource[] = it.have
    ? [
        { key: 'a', kind: 'share', name: 'NAS', protocol: 'SMB', serverId: 'a', episodes: some(last - 1), playedAt: 2 },
        { key: 'b', kind: 'server', name: '客厅 Jellyfin', protocol: 'Jellyfin', serverId: 'b', seriesId: 'x', episodes: some(last), playedAt: 1 },
        { key: 'c', kind: 'local', name: '本地', protocol: '本地', serverId: 'local', episodes: some(3), playedAt: 0 },
      ]
    : [];
  return {
    ...it,
    art,
    posterUrl: it.coverUrl,
    airs: it.at ? new Date(it.at).toISOString() : undefined,
    cast: ['种崎敦美', '市之濑加那', '小林千晃', '冈本信彦', '东地宏树', '上田燿司'].map((name) => ({ name, role: '' })),
    episodes: Array.from({ length: n }, (_, i) => ({ ep: i + 1, title: `第 ${i + 1} 话`, air: new Date((it.at || Date.now()) + (i + 1 - last) * 7 * 86400_000).toISOString().slice(0, 10), stillUrl: art.backdropUrl, seen: i < it.seen, progress: i === it.seen && it.have ? 0.4 : 0 })),
    sources,
    looking: false,
    bangumiUrl: `https://bgm.tv/subject/${it.id}`,
    tmdbUrl: it.tmdbId ? `https://www.themoviedb.org/tv/${it.tmdbId}` : undefined,
  };
}
