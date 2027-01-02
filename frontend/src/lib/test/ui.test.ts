import { isStrmPath } from '../strm';
import { chapterMarks, followsDrag } from '../../components/player/scrubMath';
import { VR_ESCAPE_GRACE_MS, splitKeywords, vrActionAllowed, vrEscapeAction, vrFreeLookShouldExitOnFullscreen, vrInteractive, vrSwitched, vrWantsMouseSpec, vrWantsPointerDown, vrWantsWheel } from '../../components/player/vrInput';
import { wasDrag } from '../../components/player/clickDrag';
import { heldOnly } from '../../components/player/keyRepeat';
import type { PluginInfo, VrMode } from '../../types/app';
import { accentInUse, LOOK_VARS, lookVars, pluginText, themeInUse } from '../pluginLook';
import type { CalendarEpisode, CalendarItem, CalendarSource, HistoryEntry, MediaItem, MetaView } from '../../types/app';
import { dateText, monthDays, moveTime, timeText, withDate, withTime } from '../../components/ticket/timeEdit';
import { bySeason, isSpecialFile, nextUp } from '../nextUp';
import { heroFiles, notFirst, pickHero, playedTimes, shuffled, stillThere } from '../heroPicks';
import { shouldAsk } from '../metaMiss';
import { shelfUnits } from '../shelf';
import { dayParts, inRange, nextEpisode, sourceOf, toggleRegion, weekDays } from '../calendarDays';
import { closePage, dropPages, firstPage, forgetAccount, KEEP_PAGES, onForget, openPage, type Page } from '../pages';

/* The home's cards, the kept pages, the scrubber's sums and the plugins' themes: `node src/lib/test/run.mjs` (frontend/). */

let failures = 0;
let passes = 0;
function eq<T>(name: string, got: T, want: T) {
  const a = JSON.stringify(got);
  const b = JSON.stringify(want);
  if (a === b) passes++;
  else {
    failures++;
    console.log(`FAIL ${name}: got ${a}, want ${b}`);
  }
}
const navs = (p: Page[]) => p.map((x) => x.nav);

export function run(): number {
  eq('local STRM with a hash', isStrmPath('D:/video/#1.strm'), true);
  eq('STRM case and query', isStrmPath('https://nas/film.STRM?token=x'), true);
  eq('STRM gateway path', isStrmPath('http://localhost/stream/smb/s?path=share%2Ffilm.strm'), true);
  eq('STRM nested WebDAV URL', isStrmPath('http://localhost/stream/webdav/s?target=https%3A%2F%2Fnas%2Ffilm.strm%3Fa%3Db'), true);
  eq('ordinary video in a STRM folder', isStrmPath('smb://nas/test.strm/film.mkv'), false);
  eq('ordinary video with a query', isStrmPath('https://nas/film.mkv?name=film.strm'), false);
  // The home's cards
  const file = (path: string, more: Partial<MediaItem> = {}) => ({ id: path, path, serverId: 'nas', ...more }) as MediaItem;
  const units = shelfUnits([file('/a/2.mp4', { showPath: '/a' }), file('/f/film.mkv'), file('/f/film-trailer.mp4', { extra: true }), file('/a/1.mp4', { showPath: '/a' })]);
  eq('a show is one card, a trailer none', units.map((u) => u.show?.episodes.map((e) => e.path) ?? u.item!.path), [['/a/1.mp4', '/a/2.mp4'], '/f/film.mkv']);

  // The home's big picture
  const paths = (l: MediaItem[]) => l.map((m) => m.path);
  const show = shelfUnits([file('/s/1.mkv', { showPath: '/s', modTime: 5 }), file('/s/2.mkv', { showPath: '/s', modTime: 9 }), file('/s/3.mkv', { showPath: '/s', modTime: 1 })])[0];
  const far = (of: Record<string, number>) => (m: MediaItem) => of[m.path] ?? 0;
  eq('an unseen show: the first, the newest', paths(heroFiles(show, new Map(), far({}))), ['/s/1.mkv', '/s/2.mkv']);
  const once = playedTimes([{ path: '/s/1.mkv', playedAt: 7 }] as HistoryEntry[]);
  eq('an episode finished: the one after it', paths(heroFiles(show, once, far({ '/s/1.mkv': 1 })))[0], '/s/2.mkv');
  eq('all of them finished: from the start', paths(heroFiles(show, once, far({ '/s/1.mkv': 1, '/s/2.mkv': 1, '/s/3.mkv': 1 })))[0], '/s/1.mkv');
  eq('two left half way: the one played last', nextUp([0.4, 1, 0.3, 0], (i) => [9, 20, 5, 0][i]), 0);
  eq('the specials come last', [0, 2, 1, 0, 10].sort(bySeason), [1, 2, 10, 0, 0]);
  const sp = (i: number) => i >= 3;
  eq('a special watched: the show goes on where it was', [nextUp([1, 0, 0, 1], () => 1, sp), nextUp([0, 0, 0, 1], () => 1, sp), nextUp([1, 1, 1, 1, 0], () => 1, sp), nextUp([1, 1, 1, 1], () => 1, sp), nextUp([1, 0], () => 1, () => true)], [1, 0, 4, 0, 1]);
  eq('specials by name', ['/a/Show.S00E01.mkv', '/a/Specials/01.mkv', '/a/Season 0/01.mkv', '/a/Show.S01E01.mkv', '/a/Season 10/01.mkv', '/Specials/Film/a.mkv', '/a/Bones00E1.mkv'].map(isSpecialFile), [true, true, true, false, false, false, false]);
  const mixed = shelfUnits([file('/m/S.S00E01.mkv', { showPath: '/m' }), file('/m/S.S01E01.mkv', { showPath: '/m' })])[0];
  eq('a card starts with the first season', mixed.show!.episodes.map((e) => e.path), ['/m/S.S01E01.mkv', '/m/S.S00E01.mkv']);
  eq('a glance is not a start', nextUp([1, 0.01, 0], () => 1), 1);
  eq('a show being watched: where one is', paths(heroFiles(show, playedTimes([{ path: '/s/3.mkv', playedAt: 7 }, { path: '/s/1.mkv', playedAt: 3 }] as HistoryEntry[]), far({ '/s/3.mkv': 0.5, '/s/1.mkv': 0.5 })))[0], '/s/3.mkv');
  const works: Record<string, string> = { '/1': 'a', '/2': 'a', '/3': '', '/4': 'b', '/5': 'c' };
  const work = (m: MediaItem) => works[m.path] ?? '';
  const picks = pickHero([[file('/3')], [file('/1')], [file('/2')], [file('/3'), file('/4')], [file('/5')]], work, 3);
  eq('one per work, with a backdrop', paths(picks), ['/1', '/4', '/5']);
  eq('no more than wanted', pickHero(picks.map((m) => [m]), work, 2).length, 2);
  eq('kept in their order, without those gone', paths(stillThere(['/5', '/9', '/1'], [file('/1'), file('/4'), file('/5')])), ['/5', '/1']);
  eq('not the same first', paths(notFirst(picks, work, 'a')), ['/4', '/5', '/1']);
  eq('another first anyway', paths(notFirst(picks, work, 'b')), ['/1', '/4', '/5']);
  eq('the only one', paths(notFirst(picks.slice(0, 1), work, 'a')), ['/1']);
  eq('shuffles all', [...shuffled([1, 2, 3, 4, 5], () => 0.4)].sort(), [1, 2, 3, 4, 5]);
  const firsts = new Set(Array.from({ length: 200 }, () => shuffled([1, 2, 3, 4])[0]));
  eq('any can be first', firsts.size, 4);

  // The times of a cinema ticket
  const when = new Date(2026, 11, 14, 21, 37, 20).getTime();
  const said = (ms: number | null) => (ms === null ? null : `${dateText(ms)} ${timeText(ms)}`);
  eq('dates typed', ['2026-12-01', '2025/2/28', '12-10', '2026年1月3日'].map((s) => said(withDate(when, s))), ['2026-12-01 21:37', '2025-02-28 21:37', '2026-12-10 21:37', '2026-01-03 21:37']);
  eq('no dates', ['', '2026-02-30', '2026-13-01', '7'].map((s) => withDate(when, s)), [null, null, null, null]);
  eq('times typed', ['9:05', '2105', '905', '21：05', '9'].map((s) => said(withTime(when, s))!.slice(11)), ['09:05', '21:05', '09:05', '21:05', '09:00']);
  eq('no times', ['', '24:00', '12:60', 'x'].map((s) => withTime(when, s)), [null, null, null, null]);
  const min = 60_000;
  eq('an earlier start leaves the end', moveTime({ start: when, end: when + 90 * min }, 'start', when - 30 * min), { start: when - 30 * min, end: when + 90 * min });
  eq('a start past the end takes it along', moveTime({ start: when, end: when + 90 * min }, 'start', when + 100 * min), { start: when + 100 * min, end: when + 190 * min });
  eq('an end before the start stays wrong', moveTime({ start: when, end: when + 90 * min }, 'end', when - min).end < when, true);
  eq('an end in the first minute fits', moveTime({ start: when, end: when + 90 * min }, 'end', when - 20_000).end, when);
  const dec = monthDays(2026, 11, 1);
  eq('a month in whole weeks', [dec.length, dateText(dec[0].getTime()), dateText(dec[34].getTime())], [35, '2026-11-30', '2027-01-03']);

  // Files without a match
  const found = { source: 'tmdb' } as MetaView;
  const own = { source: 'local' } as MetaView;
  const later = 16 * min;
  eq('asked once', [shouldAsk(undefined, undefined, 0), shouldAsk(null, 0, min), shouldAsk(own, 0, min), shouldAsk(found, 0, later)], [true, false, false, false]);
  eq('a miss again later', [shouldAsk(null, 0, later), shouldAsk(own, 0, later)], [true, true]);
  eq('a match taken away stays away', shouldAsk(null, undefined, later), false);

  // The calendar
  const week = weekDays(new Date(2027, 0, 3, 23, 30)); // a Sunday
  eq('the week begins on Monday', week.map((d) => `${d.date.getMonth() + 1}-${d.date.getDate()}${d.today ? '*' : ''}`), ['12-28', '12-29', '12-30', '12-31', '1-1', '1-2', '1-3*']);
  const it = (id: number, at: number, doing = 0) => ({ id, at, doing }) as CalendarItem;
  const partsOf = (today: boolean) => dayParts([it(1, 0), it(2, 300), it(3, 100), it(4, 200)], today, 200).map((g) => `${g.part} ${g.items.map((x) => x.id)}`);
  eq('today', partsOf(true), ['next 2', 'aired 3,4', 'unknown 1']);
  eq('another day', partsOf(false), ['day 3,4,2', 'unknown 1']);
  const src = (key: string, eps: number[]) => ({ key, episodes: Object.fromEntries(eps.map((n) => [n, file(`/${key}/${n}`)])) }) as unknown as CalendarSource;
  const both = [src('nas', [1, 2]), src('jf', [1, 2, 3])];
  eq('the chosen source, else one that has it', [1, 3, 4].map((n) => sourceOf(both, n, 'nas')?.key ?? '-'), ['nas', 'jf', '-']);
  const ep = (n: number, seen: boolean, progress = 0) => ({ ep: n, seen, progress }) as CalendarEpisode;
  eq('the next episode', [
    nextEpisode([ep(1, true), ep(2, false), ep(3, false, 0.4)], both)?.ep,
    nextEpisode([ep(1, true), ep(2, false), ep(3, false)], both)?.ep,
    nextEpisode([ep(1, true), ep(2, true), ep(3, true), ep(4, false)], both)?.ep,
    nextEpisode([ep(1, false)], [])?.ep,
  ], [3, 2, 3, undefined]);

  const from = (id: number, region: string, watching = false) => ({ id, region, watching }) as CalendarItem;
  const world = [from(1, 'jp'), from(2, 'cn'), from(3, 'cn', true), from(4, '')];
  eq('a region left out, what is watched stays', [[], ['cn'], ['cn', 'other']].map((h) => inRange(world, h).map((x) => x.id).join()), ['1,2,3,4', '1,3,4', '1,3']);
  eq('one region stays', [toggleRegion([], 'cn'), toggleRegion(['cn'], 'cn'), toggleRegion(['cn', 'west', 'other'], 'jp')], [['cn'], [], ['cn', 'west', 'other']]);

  // Opening and going back
  const home = firstPage('home');
  const two = openPage(home, 'server:a');
  eq('opens over', navs(two), ['home', 'server:a']);
  eq('keeps the page under it', two[0] === home[0], true);
  eq('the shown page again', openPage(two, 'server:a') === two, true);
  eq('back', closePage(two)[0] === home[0], true);
  eq('back at the first', closePage(home) === home, true);
  const again = openPage(two, 'home');
  eq('the same place anew is a page of its own', again[2].id !== again[0].id, true);
  let many = home;
  for (let i = 0; i < 9; i++) many = openPage(many, `server:${i}`);
  eq('keeps the last few', [many.length, many[many.length - 1].nav], [KEEP_PAGES, 'server:8']);

  // Something removed
  const gone = (n: string) => n === 'server:a';
  eq('removed while shown', navs(dropPages(two, gone, 'servers')), ['home', 'servers']);
  eq('removed underneath', navs(dropPages(openPage(two, 'settings'), gone, 'servers')), ['home', 'settings']);
  eq('nothing removed', dropPages(two, () => false, 'servers') === two, true);
  eq('the only page removed', navs(dropPages(firstPage('server:a'), gone, 'servers')), ['servers']);

  // Another account
  let kept = 1;
  onForget(() => (kept = 0));
  forgetAccount();
  eq('forgets', kept, 0);

  // Chapter marks
  eq('marks', chapterMarks([0, 600, 1200], 7200, 1000), [600, 1200]);
  eq('too close: the first stays', chapterMarks([600, 603, 606, 700], 7200, 1000), [600, 700]);
  eq('two at one time', chapterMarks([600, 600], 7200, 1000), [600]);
  eq('none at the ends', chapterMarks([10, 7190], 7200, 1000), []);
  eq('unknown length', chapterMarks([10], 0, 1000), []);

  // Following a drag
  eq('follows', followsDrag(100, 7200, true), true);
  eq('not into the end while playing', followsDrag(7197, 7200, true), false);
  eq('paused, to the end', followsDrag(7197, 7200, false), true);
  eq('a short clip', [followsDrag(8, 10, true), followsDrag(9.8, 10, true)], [true, false]);

  // A plugin's texts (as Go chooses them, plugin_test.go)
  const text = { 'zh-TW': '繁', 'en-US': 'en', fr: 'fr' };
  eq('texts', ['zh-CN', 'zh-TW', 'en-US'].map((l) => pluginText(text, l)), ['繁', '繁', 'en']);
  eq('any text', [pluginText({ ja: 'b', fr: 'a' }, 'zh-CN'), pluginText({ '': 'x' }, 'en-US'), pluginText({}, 'zh-CN'), pluginText(undefined, 'zh-CN')], ['a', 'x', '', '']);

  // Its themes
  const moss = { id: 'a.b/moss', name: { '': 'Moss' }, light: { accent: '#2f7d4f', window: '#e3eae1', raised: '#fcfefb' }, dark: {} };
  const pack = { id: 'a.b', enabled: true, broken: '', themes: [moss] } as unknown as PluginInfo;
  const set = { themePack: 'a.b/moss', accent: 'blue' };
  eq('in use', themeInUse(set, [pack])?.id, 'a.b/moss');
  eq('switched off, broken, gone, none', [themeInUse(set, [{ ...pack, enabled: false }]), themeInUse(set, [{ ...pack, broken: 'x' }]), themeInUse(set, []), themeInUse({}, [pack])].every((x) => x === undefined), true);
  eq('accents', [accentInUse(set, [pack], 'light'), accentInUse(set, [pack], 'dark'), accentInUse({ ...set, themeAccentOff: true }, [pack], 'light'), accentInUse({ accent: '' }, [pack], 'light')], ['#2f7d4f', 'blue', 'blue', 'graphite']);
  const vars = lookVars(moss.light, 'light');
  eq('only what it gives', [vars['--bg-window'], vars['--bg-raised'], vars['--bg-canvas'], vars['--bg-sunken'], vars['--field-bg-focus']], ['#e3eae1', '#fcfefb', undefined, undefined, '#fcfefb']);
  eq('nothing for the other appearance', [lookVars(moss.dark, 'dark'), lookVars(undefined, 'light')], [{}, {}]);
  eq('only known variables', Object.keys(vars).every((k) => (LOOK_VARS as readonly string[]).includes(k)), true);

  eq('a key held down', [heldOnly(true, 'playPause', ' '), heldOnly(false, 'playPause', ' '), heldOnly(true, 'volumeUp', 'ArrowUp'), heldOnly(true, undefined, 'x'), heldOnly(true, undefined, 'MediaPlayPause')], [true, false, false, false, true]);
  eq('a click, a drag, a click forwarded by the host', [wasDrag({ x: 100, y: 100 }, 103, 102), wasDrag({ x: 100, y: 100 }, 104, 104), wasDrag(null, 500, 500)], [false, true, false]);

  // VR off and on again: as the film was, whichever way it went flat
  const flat: VrMode = { enabled: false, geometry: 'flat', stereo: 'sbs', eye: 'left', fov: 100, fisheyeFov: 180, sampling: 'linear' };
  const last = { geometry: '360' as const, stereo: 'tb' as const, eye: 'right' as const };
  const shape = (m: VrMode) => [m.enabled, m.geometry, m.stereo, m.eye];
  eq('VR off', shape(vrSwitched({ ...flat, ...last, enabled: true }, false)), [false, 'flat', 'tb', 'right']);
  eq('VR on again', shape(vrSwitched({ ...flat, last }, true)), [true, '360', 'tb', 'right']);
  eq('VR on, nothing known', [undefined, { geometry: '' as const, stereo: '' as const, eye: '' as const }].map((l) => shape(vrSwitched({ ...flat, last: l }, true))), [[true, '180', 'sbs', 'left'], [true, '180', 'sbs', 'left']]);

  // VR chrome input guards: plain 2D video passthrough, Escape grace, and fullscreen exit during free-look
  const flatVideo = { vrExtOn: true, vrEnabled: false, audio: false, image: false, discMenuActive: false };
  const vrOffExt = { vrExtOn: false, vrEnabled: false, audio: false, image: false, discMenuActive: false };
  const vrActive = { vrExtOn: true, vrEnabled: true, audio: false, image: false, discMenuActive: false };
  eq('vr off leaves plain video mouse/wheel untouched', [vrInteractive(flatVideo), vrWantsMouseSpec('MouseMiddle', flatVideo), vrWantsPointerDown(0, flatVideo), vrWantsWheel(flatVideo)], [false, false, false, false]);
  eq('vr ext disabled blocks VR actions', [vrActionAllowed(vrOffExt), vrActionAllowed({ ...vrOffExt, vrDetected: true }), vrActionAllowed({ ...vrActive, audio: true }), vrActionAllowed({ ...vrActive, discMenuActive: true })], [false, false, false, false]);
  eq('the VR keys are a VR film\'s only', [vrActionAllowed(flatVideo), vrActionAllowed({ ...flatVideo, vrDetected: true }), vrActionAllowed(vrActive)], [false, true, true]);
  eq('keywords split at commas', splitKeywords('VR180, 全景，a (b,c)\n x ,,'), ['VR180', '全景', 'a (b', 'c)', 'x']);
  eq('a pattern keeps the commas in its brackets', splitKeywords('re:ab{2,3}-\\d+, x{1,2}, RE:[,;]y, z'), ['re:ab{2,3}-\\d+', 'x{1', '2}', 'RE:[,;]y', 'z']);
  eq('an escaped or open bracket takes no other word', [splitKeywords('re:a\\{b, c}'), splitKeywords('re:a{2, c')], [['re:a\\{b', 'c}'], ['re:a{2', 'c']]);
  eq('vr active captures middle click, left drag, and wheel only', [vrWantsMouseSpec('MouseMiddle', vrActive), vrWantsMouseSpec('MouseBack', vrActive), vrWantsPointerDown(0, vrActive), vrWantsPointerDown(2, vrActive), vrWantsWheel(vrActive)], [true, false, true, false, true]);
  eq('vr free-look Escape exits first, swallows grace window, then passes through', [vrEscapeAction(true, 0, 1000), vrEscapeAction(false, 1000, 1000 + VR_ESCAPE_GRACE_MS - 1), vrEscapeAction(false, 1000, 1000 + VR_ESCAPE_GRACE_MS), vrEscapeAction(false, 0, 100)], ['exit-freelook', 'swallow', 'passthrough', 'passthrough']);
  eq('exiting fullscreen during free-look forces free-look exit', [vrFreeLookShouldExitOnFullscreen(true, false, true), vrFreeLookShouldExitOnFullscreen(true, true, true), vrFreeLookShouldExitOnFullscreen(true, false, false), vrFreeLookShouldExitOnFullscreen(false, true, true)], [true, false, false, true]);

  console.log(`${passes} passed, ${failures} failed`);
  return failures;
}
