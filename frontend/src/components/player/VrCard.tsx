import React from 'react';
import { Switch } from '../ui/Primitives';
import { FlatSlider } from './Scrubber';
import { PanelHead } from './PlayerPanels';
import { DEFAULT_VR_FOV, EMPTY_VR_MODE, VR_MAX_FOV, VR_MAX_ROLL, VR_MIN_FOV, vrSupportedStereos } from './vrView';
import type { PlayerController } from './usePlayer';
import type { VrEye, VrGeometry, VrMode, VrSampling, VrStereo } from '../../types/app';
import { useT } from '../../i18n';

const GEOMETRIES: { id: VrGeometry; key: 'off' | '180' | '360' | 'fisheye' | 'cylindrical' | 'eac' }[] = [
  { id: 'flat', key: 'off' },
  { id: '180', key: '180' },
  { id: '360', key: '360' },
  { id: 'fisheye', key: 'fisheye' },
  { id: 'cylindrical', key: 'cylindrical' },
  { id: 'eac', key: 'eac' },
];

const FISHEYE_FOVS = [180, 190, 200, 220];

const PillRow = <T extends string | number>({
  label,
  value,
  options,
  onChange,
}: {
  label: string;
  value: T;
  options: { value: T; label: string; disabled?: boolean }[];
  onChange: (v: T) => void;
}) => (
  <div className="flex w-full rounded-full p-[3px]" style={{ background: 'rgba(255,255,255,0.07)' }} role="radiogroup" aria-label={label}>
    {options.map((o) => {
      const on = o.value === value;
      return (
        <button
          key={String(o.value)}
          type="button"
          role="radio"
          aria-checked={on}
          disabled={o.disabled}
          onClick={() => !o.disabled && !on && onChange(o.value)}
          className="ease-ui flex h-7 flex-1 items-center justify-center rounded-full px-1.5 text-[12px] font-medium whitespace-nowrap disabled:opacity-30"
          style={{ background: on ? 'var(--accent)' : 'transparent', color: on ? 'var(--accent-fg)' : 'rgba(255,255,255,0.78)' }}
        >
          {o.label}
        </button>
      );
    })}
  </div>
);

/**
 * Floating VR panoramic projection card (geometry, stereo packing, eye,
 * fisheye lens angle, horizontal FOV, sampling filter and quick actions).
 */
export const VrCard: React.FC<{
  ctl: PlayerController;
  maxH: number;
  onClose: () => void;
  onFreeLook?: () => void;
}> = ({ ctl, maxH, onClose, onFreeLook }) => {
  const tr = useT();
  const defaultFov = ctl.prefs.vrDefaultFov || DEFAULT_VR_FOV;
  const vr: VrMode = { ...EMPTY_VR_MODE, fov: defaultFov, ...ctl.snap.vr };
  const supportedStereos = vrSupportedStereos(vr.geometry);

  const apply = (patch: Partial<VrMode>, remember = true) => {
    const next: VrMode = { ...vr, ...patch };
    if (patch.geometry && patch.geometry !== 'flat') {
      next.enabled = true;
      const allowed = vrSupportedStereos(patch.geometry);
      if (!allowed.includes(next.stereo)) {
        next.stereo = patch.geometry === '180' || patch.geometry === 'fisheye' ? 'sbs' : allowed[0];
      }
    } else if (patch.geometry === 'flat') {
      next.enabled = false;
    }
    ctl.setVrMode(next, remember);
  };

  const geomLabel = (k: (typeof GEOMETRIES)[number]['key']) => {
    switch (k) {
      case 'off':
        return tr('player.vr.geomFlat');
      case '180':
        return '180°';
      case '360':
        return '360°';
      case 'fisheye':
        return tr('player.vr.geomFisheye');
      case 'cylindrical':
        return tr('player.vr.geomCylindrical');
      case 'eac':
        return 'EAC';
    }
  };

  const fovVal = Math.round(vr.fov || defaultFov);
  const rollVal = Math.round(vr.roll ?? 0);
  const invertMouse = Boolean(ctl.prefs.vrInvertMouse);
  const sensVal = ctl.prefs.vrSensitivity && ctl.prefs.vrSensitivity >= 0.3 && ctl.prefs.vrSensitivity <= 3 ? ctl.prefs.vrSensitivity : 1;

  return (
    <div className="flex flex-col" style={{ maxHeight: maxH }}>
      <PanelHead title={tr('player.cards.vr')}>
        <Switch
          size="sm"
          checked={vr.enabled}
          onChange={(on) => apply(on ? { enabled: true, geometry: vr.geometry === 'flat' ? '180' : vr.geometry, stereo: vr.geometry === 'flat' ? 'sbs' : vr.stereo } : { enabled: false, geometry: 'flat' })}
          ariaLabel={tr('player.cards.vr')}
        />
      </PanelHead>
      <div className="scroll-area min-h-0 flex-1 space-y-3.5 px-3.5 pb-3.5" style={{ scrollbarGutter: 'auto' }}>
        {/* Projection geometry */}
        <div>
          <div className="t-xs mb-2 font-semibold tracking-[0.03em] text-white/45">{tr('player.vr.projection')}</div>
          <div className="grid grid-cols-3 gap-1">
            {GEOMETRIES.map((g) => {
              const on = (!vr.enabled && g.id === 'flat') || (vr.enabled && vr.geometry === g.id);
              return (
                <button
                  key={g.id}
                  type="button"
                  onClick={() => apply({ geometry: g.id, enabled: g.id !== 'flat' })}
                  className="ease-ui h-8 rounded-[9px] text-[12px] font-semibold"
                  style={{
                    background: on ? 'var(--accent)' : 'rgba(255,255,255,0.07)',
                    color: on ? 'var(--accent-fg)' : 'rgba(255,255,255,0.85)',
                  }}
                >
                  {geomLabel(g.key)}
                </button>
              );
            })}
          </div>
        </div>

        {vr.enabled && (
          <>
            {/* Stereo packing */}
            <div>
              <div className="t-xs mb-2 font-semibold tracking-[0.03em] text-white/45">{tr('player.vr.stereo')}</div>
              <PillRow<VrStereo>
                label={tr('player.vr.stereo')}
                value={vr.stereo}
                onChange={(stereo) => apply({ stereo, eye: stereo !== 'mono' && vr.eye === 'both' ? 'left' : vr.eye })}
                options={[
                  { value: 'mono', label: tr('player.vr.stereoMono'), disabled: !supportedStereos.includes('mono') },
                  { value: 'sbs', label: tr('player.vr.stereoSbs'), disabled: !supportedStereos.includes('sbs') },
                  { value: 'tb', label: tr('player.vr.stereoTb'), disabled: !supportedStereos.includes('tb') },
                ]}
              />
            </div>

            {/* Eye selection (only for stereo packings) */}
            {vr.stereo !== 'mono' && (
              <div>
                <div className="t-xs mb-2 font-semibold tracking-[0.03em] text-white/45">{tr('player.vr.eye')}</div>
                <PillRow<VrEye>
                  label={tr('player.vr.eye')}
                  value={vr.eye}
                  onChange={(eye) => apply({ eye })}
                  options={[
                    { value: 'left', label: tr('player.vr.eyeLeft') },
                    { value: 'right', label: tr('player.vr.eyeRight') },
                    { value: 'both', label: tr('player.vr.eyeBoth') },
                  ]}
                />
              </div>
            )}

            {/* Fisheye lens angle */}
            {vr.geometry === 'fisheye' && (
              <div>
                <div className="t-xs mb-2 font-semibold tracking-[0.03em] text-white/45">{tr('player.vr.fisheyeFov')}</div>
                <PillRow<number>
                  label={tr('player.vr.fisheyeFov')}
                  value={Math.round(vr.fisheyeFov || 180)}
                  onChange={(fisheyeFov) => apply({ fisheyeFov })}
                  options={FISHEYE_FOVS.map((deg) => ({ value: deg, label: `${deg}°` }))}
                />
              </div>
            )}

            {/* Viewing FOV */}
            <div>
              <div className="t-xs mb-1.5 flex items-center justify-between font-semibold tracking-[0.03em] text-white/45">
                <span>{tr('player.vr.fov')}</span>
                <span className="t-num text-[12px] font-medium text-white/85">{fovVal}°</span>
              </div>
              <div className="flex items-center gap-2">
                <span className="t-num text-[11px] text-white/40">{VR_MIN_FOV}°</span>
                <FlatSlider
                  ariaLabel={tr('player.vr.fov')}
                  value={fovVal - VR_MIN_FOV}
                  max={VR_MAX_FOV - VR_MIN_FOV}
                  onChange={(v) => apply({ fov: v + VR_MIN_FOV }, false)}
                  className="flex-1"
                />
                <span className="t-num text-[11px] text-white/40">{VR_MAX_FOV}°</span>
              </div>
            </div>

            {/* Horizon roll tilt */}
            <div>
              <div className="t-xs mb-1.5 flex items-center justify-between font-semibold tracking-[0.03em] text-white/45">
                <span>{tr('player.vr.roll')}</span>
                <button
                  type="button"
                  disabled={rollVal === 0}
                  onClick={() => apply({ roll: 0 }, false)}
                  className="t-num rounded px-1 text-[12px] font-medium text-white/85 hover:bg-white/10 disabled:pointer-events-none"
                >
                  {rollVal > 0 ? `+${rollVal}°` : `${rollVal}°`}
                </button>
              </div>
              <div className="flex items-center gap-2">
                <span className="t-num text-[11px] text-white/40">-{VR_MAX_ROLL}°</span>
                <FlatSlider
                  ariaLabel={tr('player.vr.roll')}
                  value={rollVal + VR_MAX_ROLL}
                  max={VR_MAX_ROLL * 2}
                  onChange={(v) => apply({ roll: v - VR_MAX_ROLL }, false)}
                  className="flex-1"
                />
                <span className="t-num text-[11px] text-white/40">+{VR_MAX_ROLL}°</span>
              </div>
            </div>

            {/* Sampling quality */}
            <div>
              <div className="t-xs mb-2 font-semibold tracking-[0.03em] text-white/45">{tr('player.vr.sampling')}</div>
              <PillRow<VrSampling>
                label={tr('player.vr.sampling')}
                value={vr.sampling}
                onChange={(sampling) => apply({ sampling }, false)}
                options={[
                  { value: 'linear', label: tr('player.vr.sampleLinear') },
                  { value: 'mitchell', label: 'Mitchell' },
                  { value: 'lanczos', label: 'Lanczos' },
                ]}
              />
            </div>

            {/* Free-look & invert mouse */}
            <div className="space-y-2 border-t border-white/10 pt-2.5">
              {onFreeLook && (
                <button
                  type="button"
                  onClick={() => {
                    onClose();
                    onFreeLook();
                  }}
                  className="ease-ui flex h-8 w-full items-center justify-center rounded-[9px] text-[12px] font-semibold text-white/90 hover:bg-white/15"
                  style={{ background: 'rgba(255,255,255,0.09)' }}
                >
                  {tr('player.vr.freeLookStart')}
                </button>
              )}
              <div className="flex items-center justify-between px-0.5 py-0.5">
                <span className="t-xs text-white/75">{tr('player.vr.invertMouse')}</span>
                <Switch size="sm" checked={invertMouse} onChange={(on) => ctl.setVrInvertMouse(on)} ariaLabel={tr('player.vr.invertMouse')} />
              </div>
              <div className="px-0.5">
                <div className="t-xs mb-1 flex items-center justify-between text-white/60">
                  <span>{tr('player.vr.sensitivity')}</span>
                  <span className="t-num font-medium text-white/85">{sensVal.toFixed(1)}×</span>
                </div>
                <div className="flex items-center gap-2">
                  <span className="t-num text-[11px] text-white/40">0.3×</span>
                  <FlatSlider
                    ariaLabel={tr('player.vr.sensitivity')}
                    value={Math.round((sensVal - 0.3) * 10)}
                    max={27}
                    onChange={(v) => ctl.setVrSensitivity(Math.round((0.3 + v / 10) * 10) / 10)}
                    className="flex-1"
                  />
                  <span className="t-num text-[11px] text-white/40">3.0×</span>
                </div>
              </div>
            </div>
          </>
        )}

        {/* Footer actions: reset camera + forget memory & redetect */}
        <div className="flex items-center justify-between gap-2 border-t border-white/10 pt-2.5">
          <button
            type="button"
            onClick={() => {
              ctl.redetectVr();
            }}
            className="ease-ui rounded-full px-2.5 py-1 text-[12px] font-medium text-white/70 hover:bg-white/10 hover:text-white"
          >
            {tr('player.vr.redetect')}
          </button>
          <button
            type="button"
            disabled={!vr.enabled}
            onClick={() => ctl.resetVrCamera()}
            className="ease-ui rounded-full px-2.5 py-1 text-[12px] font-medium text-white/80 hover:bg-white/10 disabled:opacity-30"
          >
            {tr('player.vr.resetView')}
          </button>
        </div>
      </div>
    </div>
  );
};
