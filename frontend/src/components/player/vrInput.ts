import type { VrMode } from '../../types/app';

/**
 * Pure VR input / Escape / fullscreen transition guards shared by vrChrome
 * and unit-tested directly under Node (src/lib/test/ui.test.ts).
 */

export const VR_ESCAPE_GRACE_MS = 180;

export interface VrInputSnap {
  vrExtOn?: boolean;
  vrEnabled?: boolean;
  /** Recognised as VR, or shown as VR before. */
  vrDetected?: boolean;
  audio?: boolean;
  image?: boolean;
  discMenuActive?: boolean;
}

/** Whether the VR keys (panel, cycle, toggle) work on this file: a VR film's only, any other keeps its Tab. */
export function vrActionAllowed(s: VrInputSnap): boolean {
  return Boolean(s.vrExtOn) && Boolean(s.vrEnabled || s.vrDetected) && !s.audio && !s.image && !s.discMenuActive;
}

/** Whether live VR camera interactions (drag, wheel, middle-click, reset, free-look) are active. */
export function vrInteractive(s: VrInputSnap): boolean {
  return Boolean(s.vrEnabled) && !s.audio && !s.image;
}

/** Whether an unbound mouse button spec should be intercepted by VR free-look. */
export function vrWantsMouseSpec(spec: string, s: VrInputSnap): boolean {
  return spec === 'MouseMiddle' && vrInteractive(s);
}

/** Whether a primary pointer-down on the video surface should be intercepted by VR. */
export function vrWantsPointerDown(button: number, s: VrInputSnap): boolean {
  return button === 0 && vrInteractive(s);
}

/** Whether an unbound wheel event should adjust VR FOV or horizon roll. */
export function vrWantsWheel(s: VrInputSnap): boolean {
  return vrInteractive(s);
}

/**
 * Decides how Escape behaves around VR free-look:
 * - 'exit-freelook': free-look is active; exit it without leaving fullscreen.
 * - 'swallow': Pointer Lock just exited within VR_ESCAPE_GRACE_MS; keep fullscreen intact.
 * - 'passthrough': let PlayerChrome handle Escape (close card / exit fullscreen).
 */
export function vrEscapeAction(freeLook: boolean, exitedAt: number, now: number): 'exit-freelook' | 'swallow' | 'passthrough' {
  if (freeLook) return 'exit-freelook';
  if (exitedAt > 0 && now - exitedAt < VR_ESCAPE_GRACE_MS) return 'swallow';
  return 'passthrough';
}

/** Exiting or entering fullscreen must leave VR free-look and release Pointer Lock. */
export function vrFreeLookShouldExitOnFullscreen(prevFullscreen: boolean, nextFullscreen: boolean, freeLook: boolean): boolean {
  return prevFullscreen !== nextFullscreen && freeLook;
}

/**
 * The words of the keyword field, split at commas and line breaks. A pattern
 * (re:…) keeps the commas inside its brackets: re:ab{2,3}, re:[,x].
 */
export function splitKeywords(raw: string): string[] {
  const out: string[] = [];
  let cur = '';
  let close = ''; // the bracket a pattern is inside of
  const end = () => {
    if (cur.trim()) out.push(cur.trim());
    cur = close = '';
  };
  for (let i = 0; i < raw.length; i++) {
    const ch = raw[i];
    const pattern = /^\s*re:/i.test(cur);
    if (pattern && ch === '\\' && i + 1 < raw.length) {
      cur += ch + raw[++i];
      continue;
    }
    if (ch === '\n' || (!close && (ch === ',' || ch === '，'))) {
      end();
      continue;
    }
    if (close && ch === close) close = '';
    else if (pattern && !close) {
      const pair = { '{': '}', '[': ']' }[ch];
      // Still being typed: a bracket that never closes takes no other word.
      if (pair && raw.indexOf(pair, i) > 0) close = pair;
    }
    cur += ch;
  }
  end();
  return out;
}

/** The film with VR switched off, or on again as it was; 180° side by side
 * when nothing is known of it. */
export function vrSwitched(cur: VrMode, on: boolean): VrMode {
  if (!on) return { ...cur, enabled: false, geometry: 'flat' };
  if (cur.geometry !== 'flat') return { ...cur, enabled: true };
  const was = cur.last;
  if (!was?.geometry || was.geometry === 'flat') return { ...cur, enabled: true, geometry: '180', stereo: 'sbs' };
  return { ...cur, enabled: true, geometry: was.geometry, stereo: was.stereo || cur.stereo, eye: was.eye || cur.eye };
}
