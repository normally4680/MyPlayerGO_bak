import React, { useEffect, useState } from 'react';
import { useApp } from '../context/AppStore';
import { Button, Segmented, SettingRow, Slider, Switch, TextField } from './ui/Primitives';
import { Icon } from './icons/Icon';
import { Sheet } from './ui/Overlay';
import { extLabel, useT } from '../i18n';
import { splitKeywords } from './player/vrInput';
import type { ExtensionItem } from '../types/app';

/** VR 全景播放: auto-detect, default FOV, invert drag, 180° clamp and custom keywords. */
export const VrSettingsSheet: React.FC<{ open: boolean; onClose: () => void; onUninstall: () => void; ext?: ExtensionItem }> = ({ open, onClose, onUninstall, ext }) => {
  const tr = useT();
  const { settings, updateSettings } = useApp();
  const defaultFov = settings.vrDefaultFov && settings.vrDefaultFov >= 20 && settings.vrDefaultFov <= 165 ? Math.round(settings.vrDefaultFov) : 100;
  const sens = settings.vrSensitivity && settings.vrSensitivity >= 0.3 && settings.vrSensitivity <= 3 ? settings.vrSensitivity : 1;
  const [kwText, setKwText] = useState(() => (settings.vrKeywords ?? []).join(', '));
  useEffect(() => {
    if (open) setKwText((settings.vrKeywords ?? []).join(', '));
  }, [open]); // not on each change: it would take back the comma just typed
  const saveKeywords = (raw: string) => {
    setKwText(raw);
    updateSettings({ vrKeywords: splitKeywords(raw) });
  };
  return (
    <Sheet
      open={open}
      onClose={onClose}
      width={600}
      title={ext ? extLabel(ext.id, ext.name) : undefined}
      subtitle={tr('settings.lab.vr.sheetSubtitle')}
      leading={
        ext && (
          <span className="flex shrink-0 items-center justify-center rounded-full" style={{ width: 40, height: 40, background: 'var(--accent-soft)', color: 'var(--accent-ink)' }} data-kubai-trigger>
            <Icon name="globe" size={20} />
          </span>
        )
      }
      footer={
        <>
          <span className="flex-1" />
          <Button variant="primary" onClick={onClose}>
            {tr('common.done')}
          </Button>
        </>
      }
    >
      <div className="hairline overflow-hidden rounded-[14px]">
        <SettingRow
          icon="globe"
          label={tr('settings.lab.vr.autoDetectLabel')}
          control={<Switch checked={!settings.vrAutoDetectOff} onChange={(on) => updateSettings({ vrAutoDetectOff: !on })} ariaLabel={tr('settings.lab.vr.autoDetectLabel')} />}
        />
        <SettingRow
          icon="scan"
          label={tr('settings.lab.vr.auto2to1Label')}
          control={<Switch checked={Boolean(settings.vrAuto2to1)} onChange={(vrAuto2to1) => updateSettings({ vrAuto2to1 })} ariaLabel={tr('settings.lab.vr.auto2to1Label')} />}
        />
        <SettingRow
          icon="zoom-in"
          label={tr('settings.lab.vr.defaultFovLabel')}
          control={
            <Segmented<string>
              size="sm"
              value={String(defaultFov)}
              onChange={(v) => updateSettings({ vrDefaultFov: Number(v) })}
              options={[
                { value: '80', label: '80°' },
                { value: '100', label: '100°' },
                { value: '105', label: '105°' },
                { value: '120', label: '120°' },
              ]}
            />
          }
        />
        <SettingRow
          icon="rotate-cw"
          label={tr('settings.lab.vr.invertMouseLabel')}
          control={<Switch checked={Boolean(settings.vrInvertMouse)} onChange={(vrInvertMouse) => updateSettings({ vrInvertMouse })} ariaLabel={tr('settings.lab.vr.invertMouseLabel')} />}
        />
        <SettingRow
          icon="eye"
          label={tr('settings.lab.vr.limit180Label')}
          control={<Switch checked={!settings.vrLimit180Off} onChange={(on) => updateSettings({ vrLimit180Off: !on })} ariaLabel={tr('settings.lab.vr.limit180Label')} />}
        />
        <SettingRow
          icon="gauge"
          label={tr('settings.lab.vr.sensitivityLabel')}
          control={
            <div className="flex w-[190px] items-center gap-2.5">
              <Slider
                ariaLabel={tr('settings.lab.vr.sensitivityLabel')}
                min={3}
                max={30}
                value={Math.round(sens * 10)}
                onChange={(v) => updateSettings({ vrSensitivity: Math.round(v) / 10 })}
              />
              <span className="t-xs t-num w-9 text-right" style={{ color: 'var(--ink-2)' }}>
                {sens.toFixed(1)}×
              </span>
            </div>
          }
        />
        <SettingRow
          icon="tag"
          label={tr('settings.lab.vr.keywordsLabel')}
          control={
            <TextField
              mono
              containerClassName="w-[260px]"
              value={kwText}
              onChange={(e) => saveKeywords(e.target.value)}
              placeholder={tr('settings.lab.vr.keywordsPlaceholder')}
            />
          }
        />
        <SettingRow
          icon="trash"
          label={tr('settings.lab.vr.uninstallLabel')}
          last
          control={
            <Button size="sm" variant="danger" onClick={onUninstall}>
              {tr('common.uninstall')}
            </Button>
          }
        />
      </div>
    </Sheet>
  );
};
