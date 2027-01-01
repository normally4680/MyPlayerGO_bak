import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { desktopBridge } from '../../lib/bridge';
import type { VrEye, VrGeometry, VrMode, VrStereo } from '../../types/app';
import type { PlayerController } from './usePlayer';
import { t, type TranslateFn } from '../../i18n';

export const DEFAULT_VR_FOV = 100;
export const VR_MIN_FOV = 20;
export const VR_MAX_FOV = 165;
export const VR_WHEEL_FOV_STEP = 4;
export const VR_WHEEL_ROLL_STEP = 3;
export const VR_MAX_ROLL = 45;

export const EMPTY_VR_MODE: VrMode = {
  enabled: false,
  geometry: 'flat',
  stereo: 'sbs',
  eye: 'left',
  fov: DEFAULT_VR_FOV,
  roll: 0,
  fisheyeFov: 180,
  sampling: 'linear',
};

export interface VrPreset {
  enabled: boolean;
  geometry: VrGeometry;
  stereo: VrStereo;
  eye: VrEye;
}

/** Six quick-cycle presets matching flat-screen VR conventions. */
export const VR_PRESETS: readonly VrPreset[] = [
  { enabled: false, geometry: 'flat', stereo: 'sbs', eye: 'left' },
  { enabled: true, geometry: '180', stereo: 'sbs', eye: 'left' },
  { enabled: true, geometry: '180', stereo: 'sbs', eye: 'right' },
  { enabled: true, geometry: 'fisheye', stereo: 'sbs', eye: 'left' },
  { enabled: true, geometry: '360', stereo: 'mono', eye: 'left' },
  { enabled: true, geometry: '360', stereo: 'tb', eye: 'left' },
];

export function vrSupportedStereos(g: VrGeometry): VrStereo[] {
  switch (g) {
    case '180':
    case 'fisheye':
    case 'eac':
      return ['mono', 'sbs'];
    case '360':
      return ['mono', 'sbs', 'tb'];
    case 'cylindrical':
      return ['mono'];
    default:
      return ['mono'];
  }
}

export function vrIsStereo(vr: VrMode): boolean {
  return vr.enabled && vr.stereo !== 'mono';
}

export function vrBadge(vr?: VrMode): string {
  if (!vr?.enabled) return 'VR';
  switch (vr.geometry) {
    case '180':
      return '180°';
    case '360':
      return '360°';
    case 'fisheye':
      return 'FE';
    case 'cylindrical':
      return 'CYL';
    case 'eac':
      return 'EAC';
    default:
      return 'VR';
  }
}

export function vrSummary(vr: VrMode | undefined, tr: TranslateFn = t): string {
  if (!vr?.enabled) return tr('player.vr.off');
  const geom =
    vr.geometry === '180'
      ? '180°'
      : vr.geometry === '360'
        ? '360°'
        : vr.geometry === 'fisheye'
          ? `${tr('player.vr.geomFisheye')} ${Math.round(vr.fisheyeFov || 180)}°`
          : vr.geometry === 'cylindrical'
            ? tr('player.vr.geomCylindrical')
            : vr.geometry === 'eac'
              ? 'EAC'
              : 'VR';
  if (vr.stereo === 'mono') return geom;
  const stereo = vr.stereo === 'tb' ? 'TB' : 'SBS';
  const eye = vr.eye === 'right' ? tr('player.vr.eyeRight') : vr.eye === 'both' ? tr('player.vr.eyeBoth') : tr('player.vr.eyeLeft');
  return `${geom} ${stereo} ${eye}`;
}

export function nextVrPreset(cur: VrMode | undefined, defaultFov = DEFAULT_VR_FOV): VrMode {
  const base: VrMode = { ...EMPTY_VR_MODE, fov: defaultFov, ...cur };
  let idx = 0;
  if (base.enabled) {
    idx = VR_PRESETS.findIndex((p, i) => i > 0 && p.geometry === base.geometry && p.stereo === base.stereo && (p.stereo === 'mono' || p.eye === base.eye));
    if (idx < 0) idx = VR_PRESETS.length - 1;
  }
  const next = VR_PRESETS[(idx + 1) % VR_PRESETS.length];
  return {
    ...base,
    enabled: next.enabled,
    geometry: next.geometry,
    stereo: next.stereo,
    eye: next.eye,
  };
}

const PITCH_LIMIT = (85 * Math.PI) / 180;
const BASE_DRAG_SENS = 0.0052;
const BASE_LOOK_SENS = 0.0052;

function normalizeYaw(a: number): number {
  let v = a;
  while (v > Math.PI) v -= 2 * Math.PI;
  while (v < -Math.PI) v += 2 * Math.PI;
  return v;
}

export function vrYawLimitRad(vr: VrMode, limit180: boolean): number {
  if (!limit180) return 0;
  if (vr.geometry === '180') return Math.PI / 2;
  if (vr.geometry === 'fisheye') {
    const f = vr.fisheyeFov > 0 ? vr.fisheyeFov : 180;
    if (f < 350) return Math.min(Math.PI, (f * Math.PI) / 360);
  }
  return 0;
}

function clampYaw(a: number, vr: VrMode, limit180: boolean): number {
  const v = normalizeYaw(a);
  const maxYaw = vrYawLimitRad(vr, limit180);
  return maxYaw > 0 ? Math.max(-maxYaw, Math.min(maxYaw, v)) : v;
}

function clampPitch(a: number): number {
  return Math.max(-PITCH_LIMIT, Math.min(PITCH_LIMIT, a));
}

function clampFov(f: number): number {
  return Math.max(VR_MIN_FOV, Math.min(VR_MAX_FOV, f));
}

function clampRollDeg(deg: number): number {
  return Math.max(-VR_MAX_ROLL, Math.min(VR_MAX_ROLL, deg));
}

export interface VrViewController {
  /** True while free-look mode (Pointer Lock or fallback) is active. */
  freeLook: boolean;
  /** Timestamp (performance.now()) when free-look last ended, so Esc won't also exit fullscreen. */
  freeLookExitedAt: () => number;
  /** Applies a drag delta in CSS pixels (press-and-drag). */
  drag: (dx: number, dy: number) => void;
  /** Adjusts FOV by deltaDeg and returns the rounded new FOV. */
  zoomFov: (deltaDeg: number) => number;
  /** Adjusts horizon roll by deltaDeg and returns the rounded new roll in degrees. */
  rollBy: (deltaDeg: number) => number;
  /** Enters or exits free-look mode, locking pointer to target when supported. */
  toggleFreeLook: (target?: HTMLElement | null) => boolean;
  exitFreeLook: () => void;
  /** Recenters yaw/pitch/roll and resets FOV to default. */
  reset: () => void;
}

/**
 * Interactive VR camera controller for PlayerChrome (both windowed and
 * full-screen overlay surfaces). Coalesces pointer movements while a camera RPC is pending.
 */
export function useVrView(ctl: PlayerController, active: boolean, onFreeLookChange?: (on: boolean) => void): VrViewController {
  const vr = ctl.snap.vr ?? EMPTY_VR_MODE;
  const enabled = active && Boolean(vr.enabled);
  const invert = Boolean(ctl.prefs.vrInvertMouse);
  const sensitivity = ctl.prefs.vrSensitivity && ctl.prefs.vrSensitivity >= 0.3 && ctl.prefs.vrSensitivity <= 3 ? ctl.prefs.vrSensitivity : 1;
  const limit180 = ctl.prefs.vrLimit180 !== false;
  const defaultFov = ctl.prefs.vrDefaultFov || DEFAULT_VR_FOV;

  const epoch = ctl.snap.vrEpoch ?? 0;
  const inputSeq = useRef(0);
  const cam = useRef({ epoch, yaw: 0, pitch: 0, roll: ((vr.roll ?? 0) * Math.PI) / 180, fov: vr.fov || defaultFov });
  const inFlight = useRef(false);
  const dirty = useRef(false);
  const [freeLook, setFreeLook] = useState(false);
  const freeLookRef = useRef(false);
  const freeLookExitedAtRef = useRef(0);
  const lockSkipEvents = useRef(0);
  const hadLock = useRef(false);
  const fallbackPos = useRef<{ x: number; y: number } | null>(null);

  const ctlRef = useRef(ctl);
  ctlRef.current = ctl;
  const vrModeRef = useRef(vr);
  vrModeRef.current = vr;
  const invertRef = useRef(invert);
  invertRef.current = invert;
  const sensitivityRef = useRef(sensitivity);
  sensitivityRef.current = sensitivity;
  const limit180Ref = useRef(limit180);
  limit180Ref.current = limit180;
  const defaultFovRef = useRef(defaultFov);
  defaultFovRef.current = defaultFov;
  const onFreeLookRef = useRef(onFreeLookChange);
  onFreeLookRef.current = onFreeLookChange;

  // Immediate latest-wins push: dispatches immediately with zero rAF frame delay,
  // and while one RPC is in flight coalesces all further pointer moves into a
  // single follow-up call so camera updates never pile up or lag behind.
  const pump = useCallback(() => {
    if (inFlight.current || !dirty.current) return;
    dirty.current = false;
    const res = ctlRef.current.setVrCamera({ ...cam.current });
    if (res && typeof (res as Promise<void>).finally === 'function') {
      inFlight.current = true;
      void (res as Promise<void>).finally(() => {
        inFlight.current = false;
        if (dirty.current) pump();
      });
    }
  }, []);

  const schedule = useCallback(() => {
    inputSeq.current++;
    dirty.current = true;
    pump();
  }, [pump]);

  const setFreeLookState = useCallback((on: boolean) => {
    if (freeLookRef.current === on) return;
    freeLookRef.current = on;
    if (!on) {
      freeLookExitedAtRef.current = performance.now();
      fallbackPos.current = null;
      hadLock.current = false;
    }
    setFreeLook(on);
    onFreeLookRef.current?.(on);
  }, []);

  const exitFreeLook = useCallback(() => {
    if (document.pointerLockElement) {
      try {
        document.exitPointerLock();
      } catch {
        /* ignore */
      }
    }
    setFreeLookState(false);
  }, [setFreeLookState]);

  // Sync camera from Go whenever VR activates, switches file, or moves between
  // windowed and fullscreen surfaces so orientation never jumps back to zero.
  useEffect(() => {
    dirty.current = false;
    if (cam.current.epoch !== epoch) {
      // A card in another window can reset the view without changing FOV.
      cam.current = { epoch, yaw: 0, pitch: 0, roll: 0, fov: vr.fov || defaultFovRef.current };
    }
    if (!enabled) {
      exitFreeLook();
      return;
    }
    if (ctlRef.current.kind !== 'mpv') {
      cam.current.fov = vr.fov || defaultFovRef.current;
      return;
    }
    const seq = inputSeq.current;
    let alive = true;
    void desktopBridge
      .mpvGetVrCamera()
      .then((c) => {
        if (!alive || !c || c.epoch !== epoch || seq !== inputSeq.current) return;
        cam.current = {
          epoch,
          yaw: c.yaw || 0,
          pitch: c.pitch || 0,
          roll: c.roll || 0,
          fov: c.fov > 0 ? c.fov : vr.fov || defaultFovRef.current,
        };
      })
      .catch(() => {});
    return () => {
      alive = false;
    };
  }, [enabled, epoch, ctl.snap.path, vr.geometry, vr.stereo, exitFreeLook]);

  // Keep local FOV & roll aligned when changed from the VR card sliders.
  useEffect(() => {
    if (vr.fov > 0 && Math.abs(cam.current.fov - vr.fov) > 0.5) {
      cam.current.fov = vr.fov;
    }
  }, [vr.fov]);

  useEffect(() => {
    const targetRad = ((vr.roll ?? 0) * Math.PI) / 180;
    if (Math.abs(cam.current.roll - targetRad) > 0.004) {
      cam.current.roll = targetRad;
    }
  }, [vr.roll]);

  // Clamp existing yaw immediately if 180° front limit turns on while looking back.
  useEffect(() => {
    if (!enabled) return;
    const clamped = clampYaw(cam.current.yaw, vrModeRef.current, limit180);
    if (Math.abs(clamped - cam.current.yaw) > 1e-4) {
      cam.current.yaw = clamped;
      schedule();
    }
  }, [enabled, limit180, vr.geometry, vr.fisheyeFov, schedule]);

  // Clear pending flag and release Pointer Lock on unmount (e.g. closing fullscreen overlay).
  useEffect(
    () => () => {
      dirty.current = false;
      if (freeLookRef.current && document.pointerLockElement) {
        try {
          document.exitPointerLock();
        } catch {
          /* ignore */
        }
      }
    },
    [],
  );

  // Free-look pointer movement (Pointer Lock movementX/Y + non-locked fallback).
  useEffect(() => {
    if (!freeLook || !enabled) return;
    const onLockChange = () => {
      if (document.pointerLockElement) {
        hadLock.current = true;
        // Guard against WebView2's occasional huge synthetic jump right on lock.
        lockSkipEvents.current = 1;
      } else if (hadLock.current) {
        hadLock.current = false;
        setFreeLookState(false);
      }
    };
    const onLockError = () => {
      // Pointer Lock rejected by WebView: stay in non-locked free-look fallback.
    };
    const onMove = (e: MouseEvent) => {
      if (!freeLookRef.current) return;
      let dx = 0;
      let dy = 0;
      if (document.pointerLockElement) {
        dx = e.movementX;
        dy = e.movementY;
        if (lockSkipEvents.current > 0) {
          lockSkipEvents.current -= 1;
          if (Math.abs(dx) > 200 || Math.abs(dy) > 200) return;
        }
      } else {
        if (fallbackPos.current) {
          dx = e.clientX - fallbackPos.current.x;
          dy = e.clientY - fallbackPos.current.y;
        }
        fallbackPos.current = { x: e.clientX, y: e.clientY };
      }
      if (dx === 0 && dy === 0) return;
      const sign = invertRef.current ? -1 : 1;
      const sens = BASE_LOOK_SENS * sensitivityRef.current * (cam.current.fov / DEFAULT_VR_FOV);
      cam.current.yaw = clampYaw(cam.current.yaw + dx * sens * sign, vrModeRef.current, limit180Ref.current);
      cam.current.pitch = clampPitch(cam.current.pitch - dy * sens * sign);
      schedule();
    };
    const onBlur = () => exitFreeLook();
    document.addEventListener('pointerlockchange', onLockChange);
    document.addEventListener('pointerlockerror', onLockError);
    window.addEventListener('mousemove', onMove);
    window.addEventListener('blur', onBlur);
    return () => {
      document.removeEventListener('pointerlockchange', onLockChange);
      document.removeEventListener('pointerlockerror', onLockError);
      window.removeEventListener('mousemove', onMove);
      window.removeEventListener('blur', onBlur);
    };
  }, [freeLook, enabled, schedule, setFreeLookState, exitFreeLook]);

  const drag = useCallback(
    (dx: number, dy: number) => {
      if (!enabled || (dx === 0 && dy === 0)) return;
      const sign = invertRef.current ? -1 : 1;
      const sens = BASE_DRAG_SENS * sensitivityRef.current * (cam.current.fov / DEFAULT_VR_FOV);
      cam.current.yaw = clampYaw(cam.current.yaw - dx * sens * sign, vrModeRef.current, limit180Ref.current);
      cam.current.pitch = clampPitch(cam.current.pitch + dy * sens * sign);
      schedule();
    },
    [enabled, schedule],
  );

  const zoomFov = useCallback(
    (deltaDeg: number): number => {
      const next = clampFov(cam.current.fov + deltaDeg);
      cam.current.fov = next;
      schedule();
      return Math.round(next);
    },
    [schedule],
  );

  const rollBy = useCallback(
    (deltaDeg: number): number => {
      const curDeg = (cam.current.roll * 180) / Math.PI;
      const nextDeg = Math.round(clampRollDeg(curDeg + deltaDeg));
      cam.current.roll = (nextDeg * Math.PI) / 180;
      schedule();
      return nextDeg;
    },
    [schedule],
  );

  const toggleFreeLook = useCallback(
    (target?: HTMLElement | null): boolean => {
      if (!enabled) return false;
      if (freeLookRef.current) {
        exitFreeLook();
        return false;
      }
      fallbackPos.current = null;
      hadLock.current = false;
      const el = target ?? document.body;
      if (typeof el?.requestPointerLock === 'function') {
        // Ask for raw unadjusted mouse deltas to bypass Windows pointer acceleration.
        const reqLock = (raw: boolean) => {
          const fn = el.requestPointerLock as (opts?: { unadjustedMovement?: boolean }) => Promise<void> | void;
          return raw ? fn.call(el, { unadjustedMovement: true }) : fn.call(el);
        };
        try {
          const res = reqLock(true);
          if (res && typeof res.catch === 'function') {
            void res.catch(() => {
              try {
                const retry = reqLock(false);
                if (retry && typeof retry.catch === 'function') {
                  void retry.catch(() => {});
                }
              } catch {
                /* fall back to non-locked free-look */
              }
            });
          }
        } catch {
          try {
            reqLock(false);
          } catch {
            /* fall back to non-locked free-look */
          }
        }
      }
      setFreeLookState(true);
      return true;
    },
    [enabled, exitFreeLook, setFreeLookState],
  );

  const reset = useCallback(() => {
    inputSeq.current++;
    cam.current = { epoch: cam.current.epoch, yaw: 0, pitch: 0, roll: 0, fov: defaultFovRef.current };
    dirty.current = false;
    ctlRef.current.resetVrCamera();
  }, []);

  return useMemo(
    () => ({
      freeLook,
      freeLookExitedAt: () => freeLookExitedAtRef.current,
      drag,
      zoomFov,
      rollBy,
      toggleFreeLook,
      exitFreeLook,
      reset,
    }),
    [freeLook, drag, zoomFov, rollBy, toggleFreeLook, exitFreeLook, reset],
  );
}
