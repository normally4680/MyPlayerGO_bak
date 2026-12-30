import React, { useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import '../styles/calendar.css';
import { getLocale, useT } from '../i18n';
import { refreshCalendar, useCalendar, useCalendarArt } from '../lib/calendar';
import { clockOf, dayParts, dayPicks, inRange, weekDays, type CalendarDay } from '../lib/calendarDays';
import { useLogo } from '../lib/logo';
import { useRetryImage } from '../lib/retryImage';
import { useApp } from '../context/AppStore';
import { PageContext, takePlace, toPlace, useChanged, type Place } from '../lib/pages';
import { useWindowFocused } from '../lib/ticker';
import type { CalendarArt, CalendarItem } from '../types/app';
import { CalendarRangeButton } from '../components/CalendarRange';
import { CalendarShowPage } from '../components/CalendarShowPage';
import { Icon } from '../components/icons/Icon';
import { SectionHead } from '../components/Shelf';
import { Button, IconButton } from '../components/ui/Primitives';

const HERO_MAX = 5;
const HERO_MS = 8000;

/** The minute, so that what has aired moves over by itself. */
function useMinute(): Date {
  const [now, setNow] = useState(() => new Date());
  useEffect(() => {
    const id = window.setInterval(() => setNow(new Date()), 60_000);
    return () => window.clearInterval(id);
  }, []);
  return now;
}

/** 日历: which anime airs when this week, and what of it can be watched here. */
export const CalendarView: React.FC = () => {
  const [open, setOpen] = useState<CalendarItem | null>(null);
  const under = useRef<Place | undefined>(undefined);
  const was = useRef(open);
  const show = (it: CalendarItem | null) => {
    if (it) under.current = takePlace();
    setOpen(it);
  };
  useLayoutEffect(() => {
    if (open === was.current) return;
    was.current = open;
    toPlace(open ? undefined : under.current);
  }, [open]);
  return (
    <>
      {open && <CalendarShowPage key={open.id} item={open} onBack={() => show(null)} />}
      <div hidden={Boolean(open)}>
        <Week onOpen={show} />
      </div>
    </>
  );
};

const Week: React.FC<{ onOpen: (it: CalendarItem) => void }> = ({ onOpen }) => {
  const t = useT();
  const cal = useCalendar();
  const now = useMinute();
  const days = useMemo(() => weekDays(now), [now.getDate()]); // eslint-disable-line react-hooks/exhaustive-deps
  const today = days.find((d) => d.today)!.weekday;
  const [day, setDay] = useState(today);
  useChanged(() => setDay(today), [today]);
  const [mine, setMine] = useState(false);
  const only = mine && cal.signedIn;
  const { settings } = useApp();
  const hidden = settings.calendarHide;
  const shown = useMemo(() => (only ? cal.items.filter((it) => it.watching) : inRange(cal.items, hidden ?? [])), [cal.items, only, hidden]);
  const list = useMemo(() => shown.filter((it) => it.weekday === day), [shown, day]);
  const parts = useMemo(() => dayParts(list, day === today, now.getTime()), [list, day, today, now]);
  const first = !cal.at && cal.loading;

  if (!cal.items.length && cal.error)
    return (
      <div className="anim-fade flex flex-col items-center gap-3 pt-[22vh] text-center">
        <Icon name="calendar" size={40} level="hero" />
        <div className="t-md font-semibold">{t('calendar.failed')}</div>
        <div className="t-xs" style={{ color: 'var(--ink-3)' }}>
          {cal.error}
        </div>
        <Button icon="rotate-cw" loading={cal.loading} onClick={refreshCalendar}>
          {t('common.retry')}
        </Button>
      </div>
    );

  return (
    <div className="pb-14">
      <DayHero days={days} day={day} all={cal.items} items={shown} list={list} loading={first} onDay={setDay} onOpen={onOpen} mine={cal.signedIn ? only : undefined} onMine={setMine} />
      <div key={`${day}-${only}`} className="anim-fade space-y-9 px-6 pt-8">
        {first ? (
          <div className="cal-grid">
            {Array.from({ length: 12 }).map((_, i) => (
              <div key={i} className="skeleton aspect-[2/3] rounded-[var(--radius-card)]" />
            ))}
          </div>
        ) : list.length === 0 ? (
          <div className="t-base py-14 text-center" style={{ color: 'var(--ink-3)' }}>
            {only ? t('calendar.emptyMine') : t('calendar.empty')}
          </div>
        ) : (
          parts.map((g) => (
            <section key={g.part}>
              <SectionHead title={g.part === 'day' ? days[day - 1].date.toLocaleDateString(getLocale(), { weekday: 'long' }) : t(`calendar.${g.part}`)} meta={g.items.length} />
              <div className="cal-grid">
                {g.items.map((it, i) => (
                  <DayCard key={it.id} item={it} index={i} aired={g.part === 'aired'} onOpen={() => onOpen(it)} />
                ))}
              </div>
            </section>
          ))
        )}
        {cal.at > 0 && (
          <div className="t-xs pt-2" style={{ color: 'var(--ink-4)' }}>
            {t('calendar.data')}
          </div>
        )}
      </div>
    </div>
  );
};

/* ---------- The big picture, with the week in it ---------- */

const NO_ART = { genres: [] as string[] } as Partial<CalendarArt> & { genres: string[] };

const DayHero: React.FC<{
  days: CalendarDay[];
  day: number;
  /** The whole week, whatever is left out. */
  all: CalendarItem[];
  items: CalendarItem[];
  list: CalendarItem[];
  loading: boolean;
  onDay: (d: number) => void;
  onOpen: (it: CalendarItem) => void;
  /** Whether only what is watched shows; undefined without a sign-in. */
  mine?: boolean;
  onMine: (on: boolean) => void;
}> = ({ days, day, all, items, list, loading, onDay, onOpen, mine, onMine }) => {
  const t = useT();
  const page = React.useContext(PageContext);
  const picks = useMemo(() => dayPicks(list, HERO_MAX), [list]);
  const arts = useCalendarArt(picks.map((p) => p.id));
  const [index, setIndex] = useState(0);
  const [hovered, setHovered] = useState(false);
  const paused = !useWindowFocused() || hovered;
  useChanged(() => setIndex(0), [picks[0]?.id, day]);
  const n = picks.length;
  const item = picks[index % Math.max(1, n)];
  const art = (item && arts.get(item.id)) || NO_ART;
  const [logo, logoFailed] = useLogo(art.logoUrl);
  const d = days[day - 1];
  useEffect(() => {
    if (n < 2 || paused) return;
    const id = window.setTimeout(() => setIndex((i) => (i + 1) % n), HERO_MS);
    return () => window.clearTimeout(id);
  }, [index, n, paused, page]);

  return (
    <section
      className="home-hero cal-hero relative mx-5 overflow-hidden rounded-[22px]"
      onMouseEnter={() => setHovered(true)}
      onMouseLeave={() => setHovered(false)}
      onClick={(e) => {
        if (item && !(e.target as HTMLElement).closest('button')) onOpen(item);
      }}
    >
      {picks.map((p, i) => {
        const a = arts.get(p.id);
        const near = i === index || i === (index + 1) % n;
        return (
          <div key={p.id} className="hero-slide absolute inset-0" data-on={i === index || undefined}>
            {near && <HeroPicture backdrop={a?.backdropUrl} cover={p.coverUrl} />}
          </div>
        );
      })}
      <div className="detail-scrim absolute inset-0" />
      {n > 1 && (
        <>
          <span className="hero-arrow left-4">
            <IconButton glyph="chevron-left" label={t('common.previous')} size="lg" className="detail-glass" onClick={() => setIndex((i) => (i - 1 + n) % n)} />
          </span>
          <span className="hero-arrow right-4">
            <IconButton glyph="chevron-right" label={t('common.next')} size="lg" className="detail-glass" onClick={() => setIndex((i) => (i + 1) % n)} />
          </span>
        </>
      )}
      <div key={day} className="cal-date absolute top-6 left-9 flex items-end gap-3 text-white">
        <b>{d.date.getDate()}</b>
        <span className="t-sm pb-[3px] leading-[1.35] font-medium text-white/80">
          {d.today ? t('calendar.today') : d.date.toLocaleDateString(getLocale(), { weekday: 'long' })}
          <br />
          {d.date.toLocaleDateString(getLocale(), { year: 'numeric', month: 'long' })}
        </span>
      </div>
      <div className="absolute top-4 right-4 z-[7] flex items-center gap-2">
      {mine !== undefined && (
        <div className="hero-libs flex items-center gap-0.5 rounded-full p-[3px]">
          {[false, true].map((on) => (
            <button key={String(on)} type="button" className="hero-lib" data-on={mine === on || undefined} onClick={() => onMine(on)}>
              {on ? t('calendar.watching') : t('calendar.all')}
            </button>
          ))}
        </div>
      )}
        <CalendarRangeButton items={all} />
      </div>
      <div className="relative z-[1] flex h-full flex-col justify-end px-5 pb-5">
        {item && (
          <div key={item.id} className="hero-copy max-w-[620px] px-4">
            {logo ? (
              <img src={logo} onError={logoFailed} alt={item.title} draggable={false} className="mb-3.5 max-h-[96px] max-w-[min(380px,80%)] object-contain object-left" style={{ filter: 'drop-shadow(0 4px 18px rgba(0,0,0,0.45))' }} />
            ) : (
              <h2 className="mb-2 line-clamp-2 text-[34px] leading-[1.14] font-semibold tracking-[-0.02em] text-white" style={{ textShadow: '0 4px 24px rgba(0,0,0,0.4)' }}>
                {item.title}
              </h2>
            )}
            <div className="t-base t-num flex flex-wrap items-center gap-x-3.5 gap-y-1 font-medium text-white/80">
              <Score item={item} size={14} />
              {item.at > 0 && <span>{clockOf(item.at)}</span>}
              {item.ep > 0 && <span>{t('calendar.epN', { n: item.ep })}</span>}
              {art.genres.length > 0 && <span className="truncate">{art.genres.slice(0, 3).join(t('common.listSep'))}</span>}
            </div>
            {art.overview && <p className="t-base mt-2 line-clamp-2 max-w-[580px] leading-[1.65] text-white/70">{art.overview}</p>}
          </div>
        )}
        <div className="mt-4 mb-4 flex h-2 items-center gap-1.5 px-4">
          {n > 1 &&
            picks.map((p, i) => (
              <button key={p.id} type="button" aria-label={p.title} onClick={() => setIndex(i)} className="hero-dot" data-on={i === index || undefined}>
                {i === index && !paused && <span className="hero-dot-fill" style={{ animationDuration: `${HERO_MS}ms` }} />}
              </button>
            ))}
        </div>
        <div className="cal-week" style={{ '--day': day - 1 } as React.CSSProperties} role="tablist">
          <span className="cal-glide" aria-hidden="true" />
          {days.map((x) => {
            const its = items.filter((it) => it.weekday === x.weekday);
            const top = [...its].sort((a, b) => Number(b.watching) - Number(a.watching) || b.doing - a.doing).filter((it) => it.coverUrl).slice(0, 3);
            return (
              <button key={x.weekday} type="button" role="tab" aria-selected={x.weekday === day} className="cal-day" data-on={x.weekday === day || undefined} data-today={x.today || undefined} onClick={() => onDay(x.weekday)}>
                <span className="min-w-0">
                  <small className="truncate">{x.today ? t('calendar.today') : x.date.toLocaleDateString(getLocale(), { weekday: 'short' })}</small>
                  <b>{x.date.getDate()}</b>
                </span>
                <span className="cal-stack" aria-hidden="true">
                  {!loading && top.map((it) => <SmallCover key={it.id} url={it.coverUrl} />)}
                </span>
              </button>
            );
          })}
        </div>
      </div>
    </section>
  );
};

/** A slide: the backdrop, or the cover out of focus while there is none. */
const HeroPicture: React.FC<{ backdrop?: string; cover?: string }> = ({ backdrop, cover }) => {
  const wide = useRetryImage(backdrop);
  const small = useRetryImage(cover);
  return (
    <>
      {small.src && !wide.ok && <img src={small.src} onLoad={small.onLoad} onError={small.onError} alt="" draggable={false} className="cal-cover cal-pic absolute inset-0 h-full w-full object-cover" data-ok={small.ok || undefined} />}
      {wide.src && <img src={wide.src} onLoad={wide.onLoad} onError={wide.onError} alt="" draggable={false} className="cal-pic absolute inset-0 h-full w-full object-cover" data-ok={wide.ok || undefined} style={{ objectPosition: 'center 24%' }} />}
    </>
  );
};

const SmallCover: React.FC<{ url?: string }> = ({ url }) => {
  const img = useRetryImage(url);
  return <span>{img.src && <img src={img.src} onLoad={img.onLoad} onError={img.onError} alt="" draggable={false} className="cal-pic" data-ok={img.ok || undefined} />}</span>;
};

export const Score: React.FC<{ item: Pick<CalendarItem, 'score'>; size: number; ink?: boolean }> = ({ item, size, ink }) => {
  const t = useT();
  if (!item.score) return null;
  return (
    <span className="flex items-center gap-1 font-semibold" style={{ color: ink ? 'var(--ink-2)' : '#fff' }} aria-label={`${t('calendar.score')} ${item.score.toFixed(1)}`}>
      <Icon name="star" size={size} still color="#f5b400" />
      {item.score.toFixed(1)}
    </span>
  );
};

/* ---------- A show on its day ---------- */

const DayCard: React.FC<{ item: CalendarItem; index: number; aired: boolean; onOpen: () => void }> = ({ item, index, aired, onOpen }) => {
  const t = useT();
  const img = useRetryImage(item.coverUrl);
  const total = item.eps || item.ep;
  return (
    <div className="media-card cal-card anim-item" style={{ '--i': Math.min(index, 14) } as React.CSSProperties} data-aired={aired || undefined}>
      <div role="button" tabIndex={0} aria-label={t('detail.viewDetailAria', { title: item.title })} onClick={onOpen} onKeyDown={(e) => e.key === 'Enter' && onOpen()} className="media-frame relative aspect-[2/3] w-full overflow-hidden">
        {(!img.src || img.bad) && (
          <div className="poster-art media-art absolute inset-0 flex items-center justify-center" data-kind="video">
            <span className="poster-mark">
              <Icon name="film" size={34} still />
            </span>
          </div>
        )}
        {img.src && <img src={img.src} alt="" draggable={false} loading="lazy" decoding="async" onLoad={img.onLoad} onError={img.onError} className="media-art cal-pic relative h-full w-full object-cover" data-ok={img.ok || undefined} />}
        <div className="media-scrim pointer-events-none absolute inset-0" />
        {item.at > 0 && <span className="cal-time">{clockOf(item.at)}</span>}
        {item.watching && (
          <div className="cal-foot">
            {total ? t('calendar.seenOf', { n: item.seen, total }) : t('calendar.seenN', { n: item.seen })}
            {total > 0 && (
              <div className="cal-bar">
                <span style={{ width: `${Math.min(100, (item.seen / total) * 100)}%` }} />
              </div>
            )}
          </div>
        )}
      </div>
      <div className="mt-2.5 px-0.5">
        <div className="t-base truncate font-medium" title={item.title}>
          {item.title}
        </div>
        <div className="t-xs t-num mt-0.5 flex items-center gap-1.5" style={{ color: 'var(--ink-3)' }}>
          {item.have && <Icon name="play" size={12} still color="var(--accent-ink)" />}
          <span className="truncate">{item.ep > 0 ? t('calendar.epN', { n: item.ep }) : item.eps > 0 ? t('calendar.epsTotal', { n: item.eps }) : '\u00a0'}</span>
          <span className="ml-auto shrink-0">
            <Score item={item} size={12} ink />
          </span>
        </div>
      </div>
    </div>
  );
};

