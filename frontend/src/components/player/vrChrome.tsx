import React, { useCallback, useEffect, useRef, useState } from 'react';
import { Icon, type IconName } from '../icons/Icon';
import type { TipRect } from '../ui/Tooltip';
import type { CardKind, PopupMessage } from './popupLayer';
import type { PlayerController } from './usePlayer';
import type { ChromeSurface } from './PlayerChrome';
import { primaryKbd } from '../../lib/shortcuts';
import { t, useT } from '../../i18n';
import type { VrMode } from '../../types/app';
import { vrActionAllowed, vrEscapeAction, vrFreeLookShouldExitOnFullscreen, vrInteractive, vrWantsMouseSpec, vrWantsPointerDown, vrWantsWheel, type VrInputSnap } from './vrInput';
import { EMPTY_VR_MODE, VR_WHEEL_FOV_STEP, VR_WHEEL_ROLL_STEP, nextVrPreset, useVrView, vrBadge, vrSummary } from './vrView';

function plainRect(r: DOMRect): TipRect {
  return { left: r.left, top: r.top, width: r.width, height: r.height, right: r.right, bottom: r.bottom };
}

type CardState = { kind: CardKind; anchor: TipRect } | null;

export interface VrChromeOptions {
  surface: ChromeSurface;
  fullscreen: boolean;
  transitioning: boolean;
  card: CardState;
  setCard: React.Dispatch<React.SetStateAction<CardState>>;
  setVisible: React.Dispatch<React.SetStateAction<boolean>>;
  flash: (text: string, icon?: IconName, big?: boolean) => void;
}

export interface VrChromeHandle {
  freeLook: boolean;
  state: VrMode;
  active: boolean;
  buttonVisible: boolean;
  openCard: () => void;
  startFreeLook: () => void;
  cyclePreset: () => void;
  setTarget: (videoBoxRef: React.RefObject<HTMLDivElement | null>, rootRef: React.RefObject<HTMLDivElement | null>) => void;
  onPopupMessage: (m: PopupMessage) => boolean;
  onAction: (act: string) => boolean;
  wantsMouse: (spec: string) => boolean;
  onMouseDown: (e: MouseEvent, spec: string) => boolean;
  onEscape: () => boolean;
  onPointerDown: (e: React.PointerEvent, setDragging: (v: boolean) => void, suppressClickUntil: React.MutableRefObject<number>) => boolean;
  onWheel: (e: React.WheelEvent, px: number) => boolean;
}

/**
 * Encapsulates all VR panoramic chrome state, input handling (drag, Pointer
 * Lock free-look, wheel FOV/roll, middle-click, shortcuts, popup messages) so
 * PlayerChrome stays minimally coupled to VR.
 */
export function useVrChrome(ctl: PlayerController, ctlRef: React.MutableRefObject<PlayerController>, opts: VrChromeOptions): VrChromeHandle {
  const { surface, fullscreen, transitioning, card, setCard, setVisible, flash } = opts;
  const s = ctl.snap;
  const [freeLook, setFreeLook] = useState(false);
  const state = s.vr ?? EMPTY_VR_MODE;
  const eligible = Boolean(ctl.prefs.vrExtOn) && !s.audio && !s.image && !s.discMenuActive;
  const active = eligible && Boolean(state.enabled);
  const buttonVisible = eligible && (active || Boolean(state.detected) || card?.kind === 'vr');

  const optsRef = useRef({ setCard, setVisible, flash });
  optsRef.current = { setCard, setVisible, flash };

  const targetRefs = useRef<{ videoBox: React.RefObject<HTMLDivElement | null> | null; root: React.RefObject<HTMLDivElement | null> | null }>({ videoBox: null, root: null });
  const targetEl = () => targetRefs.current.videoBox?.current ?? targetRefs.current.root?.current ?? null;

  const view = useVrView(
    ctl,
    eligible && !transitioning && (surface !== 'window' || !fullscreen),
    useCallback((on: boolean) => {
      setFreeLook(on);
      if (on) {
        optsRef.current.setCard(null);
        optsRef.current.setVisible(false);
        optsRef.current.flash(t('player.vr.freeLookOn'), 'globe');
      } else {
        optsRef.current.flash(t('player.vr.freeLookOff'), 'globe');
      }
    }, []),
  );
  const viewRef = useRef(view);
  viewRef.current = view;

  // Leaving or entering fullscreen while in free-look exits free-look and releases Pointer Lock.
  const fsSeen = useRef(fullscreen);
  useEffect(() => {
    const prev = fsSeen.current;
    fsSeen.current = fullscreen;
    if (vrFreeLookShouldExitOnFullscreen(prev, fullscreen, viewRef.current.freeLook)) {
      viewRef.current.exitFreeLook();
    }
  }, [fullscreen]);

  const inputSnap = (): VrInputSnap => {
    const c = ctlRef.current;
    return {
      vrExtOn: c.prefs.vrExtOn,
      vrEnabled: c.snap.vr?.enabled,
      vrDetected: c.snap.vr?.detected,
      audio: c.snap.audio,
      image: c.snap.image,
      discMenuActive: c.snap.discMenuActive,
    };
  };

  const openCard = useCallback(() => {
    const el = document.querySelector<HTMLElement>('[data-card="vr"], [data-card="aspect"], [data-card="enhance"]');
    if (el) optsRef.current.setCard({ kind: 'vr', anchor: plainRect(el.getBoundingClientRect()) });
  }, []);

  const startFreeLook = useCallback(() => {
    if (!ctlRef.current.snap.vr?.enabled) return;
    viewRef.current.toggleFreeLook(targetEl());
  }, [ctlRef]);

  const cyclePreset = useCallback(() => {
    const c = ctlRef.current;
    if (c.prefs.vrExtOn === false || c.snap.audio || c.snap.image || c.snap.discMenuActive) return;
    const next = nextVrPreset(c.snap.vr, c.prefs.vrDefaultFov || 100);
    c.setVrMode(next, true);
    optsRef.current.flash(vrSummary(next), 'globe');
  }, [ctlRef]);

  const setTarget = (videoBox: React.RefObject<HTMLDivElement | null>, root: React.RefObject<HTMLDivElement | null>) => {
    targetRefs.current.videoBox = videoBox;
    targetRefs.current.root = root;
  };

  const onPopupMessage = (m: PopupMessage): boolean => {
    if (m.type === 'vr-freelook') {
      optsRef.current.setCard(null);
      startFreeLook();
      return true;
    }
    if (m.type === 'open-vr') {
      openCard();
      return true;
    }
    return false;
  };

  const onAction = (act: string): boolean => {
    const c = ctlRef.current;
    const snap = inputSnap();
    const canUse = vrActionAllowed(snap);
    switch (act) {
      case 'vrPanel': {
        if (!canUse) return false;
        const el = document.querySelector<HTMLElement>('[data-card="vr"], [data-card="aspect"], [data-card="enhance"]');
        if (el) {
          const anchor = plainRect(el.getBoundingClientRect());
          optsRef.current.setCard((cur) => (cur?.kind === 'vr' ? null : { kind: 'vr', anchor }));
        }
        return true;
      }
      case 'vrCycle':
        if (!canUse) return false;
        cyclePreset();
        return true;
      case 'vrToggle': {
        if (!canUse) return false;
        const cur = c.snap.vr ?? EMPTY_VR_MODE;
        const next = cur.enabled
          ? { ...cur, enabled: false, geometry: 'flat' as const }
          : { ...cur, enabled: true, geometry: cur.geometry === 'flat' ? ('180' as const) : cur.geometry, stereo: cur.geometry === 'flat' ? ('sbs' as const) : cur.stereo };
        c.setVrMode(next, true);
        optsRef.current.flash(vrSummary(next), 'globe');
        return true;
      }
      case 'vrReset':
        if (!vrInteractive(snap)) return false;
        viewRef.current.reset();
        optsRef.current.flash(t('player.vr.viewReset'), 'globe');
        return true;
      case 'vrFreeLook':
        if (!vrInteractive(snap)) return false;
        viewRef.current.toggleFreeLook(targetEl());
        return true;
      default:
        return false;
    }
  };

  const wantsMouse = (spec: string): boolean => vrWantsMouseSpec(spec, inputSnap());

  const onMouseDown = (e: MouseEvent, spec: string): boolean => {
    if (!wantsMouse(spec)) return false;
    e.preventDefault();
    e.stopPropagation();
    viewRef.current.toggleFreeLook(targetEl());
    return true;
  };

  const onEscape = (): boolean => {
    const decision = vrEscapeAction(viewRef.current.freeLook, viewRef.current.freeLookExitedAt(), performance.now());
    if (decision === 'exit-freelook') {
      viewRef.current.exitFreeLook();
      return true;
    }
    return decision === 'swallow';
  };

  const onPointerDown = (e: React.PointerEvent, setDragging: (v: boolean) => void, suppressClickUntil: React.MutableRefObject<number>): boolean => {
    if (!vrWantsPointerDown(e.button, inputSnap())) return false;
    if (e.ctrlKey) {
      suppressClickUntil.current = performance.now() + 350;
      viewRef.current.toggleFreeLook(targetEl());
      return true;
    }
    if (viewRef.current.freeLook) return true;
    let x = e.clientX;
    let y = e.clientY;
    let far = false;
    const onMove = (ev: PointerEvent) => {
      if (!far && Math.hypot(ev.clientX - x, ev.clientY - y) < 4) return;
      if (!far) setDragging(true);
      far = true;
      viewRef.current.drag(ev.clientX - x, ev.clientY - y);
      x = ev.clientX;
      y = ev.clientY;
    };
    const done = () => {
      window.removeEventListener('pointermove', onMove);
      window.removeEventListener('pointerup', done);
      window.removeEventListener('pointercancel', done);
      if (far) suppressClickUntil.current = performance.now() + 350;
      setDragging(false);
    };
    try {
      e.currentTarget.setPointerCapture(e.pointerId);
    } catch {
      /* a click forwarded by the host has no live pointer */
    }
    window.addEventListener('pointermove', onMove);
    window.addEventListener('pointerup', done);
    window.addEventListener('pointercancel', done);
    return true;
  };

  const onWheel = (e: React.WheelEvent, px: number): boolean => {
    if (!vrWantsWheel(inputSnap())) return false;
    if (e.altKey) {
      const deg = viewRef.current.rollBy(px < 0 ? -VR_WHEEL_ROLL_STEP : VR_WHEEL_ROLL_STEP);
      optsRef.current.flash(t('player.vr.rollToast', { deg: deg > 0 ? `+${deg}` : `${deg}` }), 'rotate-cw');
      return true;
    }
    const fov = viewRef.current.zoomFov(px < 0 ? -VR_WHEEL_FOV_STEP : VR_WHEEL_FOV_STEP);
    optsRef.current.flash(t('player.vr.fovToast', { deg: fov }), 'globe');
    return true;
  };

  return {
    freeLook,
    state,
    active,
    buttonVisible,
    openCard,
    startFreeLook,
    cyclePreset,
    setTarget,
    onPopupMessage,
    onAction,
    wantsMouse,
    onMouseDown,
    onEscape,
    onPointerDown,
    onWheel,
  };
}

/** Bottom-bar VR projection pill (visible when VR is active, detected, or its card is open). */
export const VrButton: React.FC<{
  vr: VrChromeHandle;
  cardOpen: boolean;
  keys?: Record<string, string[]>;
  onToggle: (kind: CardKind, el: HTMLElement) => void;
}> = ({ vr, cardOpen, keys, onToggle }) => {
  const tr = useT();
  if (!vr.buttonVisible) return null;
  return (
    <button
      type="button"
      data-card="vr"
      data-tip={`${tr('player.cards.vr')} ${vrSummary(vr.state, tr)}`}
      data-tip-kbd={[primaryKbd(keys, 'vrCycle'), primaryKbd(keys, 'vrPanel')].filter(Boolean).join('  ')}
      aria-expanded={cardOpen}
      onClick={(e) => onToggle('vr', e.currentTarget)}
      onContextMenu={(e) => {
        e.preventDefault();
        vr.cyclePreset();
      }}
      className="btn pod-btn app-no-drag flex h-[34px] items-center gap-1.5 px-2.5"
      style={{
        background: cardOpen || vr.active ? 'color-mix(in srgb, var(--accent) 30%, transparent)' : undefined,
        color: '#fff',
        fontSize: 12,
        fontWeight: 600,
        fontVariantNumeric: 'tabular-nums',
      }}
    >
      <Icon name="globe" size={14} still color="currentColor" />
      <span>{vrBadge(vr.state)}</span>
    </button>
  );
};
