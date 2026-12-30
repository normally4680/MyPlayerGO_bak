import React, { useRef, useState } from 'react';
import { useApp } from '../context/AppStore';
import { useT } from '../i18n';
import '../styles/calendar.css';
import { CALENDAR_REGIONS, toggleRegion } from '../lib/calendarDays';
import type { CalendarItem } from '../types/app';
import { IconButton, SettingGroup, SettingRow, Switch } from './ui/Primitives';
import { Popover } from './ui/Overlay';

/** 日历 › 范围: which shows it has, by where they are from. The same choice is
 * under the page's button and in 设置 › 首页与侧栏. */

export const CalendarRangeButton: React.FC<{ items: CalendarItem[] }> = ({ items }) => {
  const t = useT();
  const { settings, updateSettings } = useApp();
  const [open, setOpen] = useState(false);
  const btn = useRef<HTMLSpanElement | null>(null);
  const hidden = settings.calendarHide ?? [];
  return (
    <>
      <span ref={btn} className="relative inline-flex">
        <IconButton icon="sliders" label={t('calendar.range')} size="md" className="detail-glass cal-range-btn" aria-expanded={open} onClick={() => setOpen((o) => !o)} />
        {hidden.length > 0 && <span className="cal-narrowed" aria-hidden="true" />}
      </span>
      <Popover open={open} onClose={() => setOpen(false)} anchor={btn.current} width={228}>
        <div className="t-xs px-2.5 pt-1.5 pb-1 font-medium" style={{ color: 'var(--ink-3)' }}>
          {t('calendar.range')}
        </div>
        {CALENDAR_REGIONS.map((r) => (
          <label key={r} className="cal-range flex h-10 cursor-pointer items-center gap-2 rounded-[10px] px-2.5">
            <span className="t-base font-medium">{t(`calendar.region.${r}`)}</span>
            <span className="t-xs t-num flex-1" style={{ color: 'var(--ink-3)' }}>
              {items.filter((it) => it.region === r).length}
            </span>
            <Switch size="sm" checked={!hidden.includes(r)} onChange={() => updateSettings({ calendarHide: toggleRegion(hidden, r) })} ariaLabel={t(`calendar.region.${r}`)} />
          </label>
        ))}
      </Popover>
    </>
  );
};

export const CalendarRangeSettings: React.FC = () => {
  const t = useT();
  const { settings, updateSettings } = useApp();
  const hidden = settings.calendarHide ?? [];
  return (
    <SettingGroup title={t('nav.calendar')}>
      <SettingRow
        icon="calendar"
        label={t('calendar.range')}
        description={t('calendar.rangeDesc')}
        last
        control={
          <div className="flex gap-1.5">
            {CALENDAR_REGIONS.map((r) => {
              const on = !hidden.includes(r);
              return (
                <button key={r} type="button" className="cal-chip" aria-pressed={on} data-on={on || undefined} onClick={() => updateSettings({ calendarHide: toggleRegion(hidden, r) })}>
                  {t(`calendar.region.${r}`)}
                </button>
              );
            })}
          </div>
        }
      />
    </SettingGroup>
  );
};
