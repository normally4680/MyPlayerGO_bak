import { useLayoutEffect, type RefObject } from 'react';

/** The steps a control bar gives way by: the network speed goes, then the
 * volume slider, then the buttons get smaller (index.css, [data-fit]). */
const STEPS = 3;

/**
 * Keeps every button of the bar in sight in a narrow window: `data-fit` on
 * the row is the first step at which all of it fits. Set on the element, not
 * through React: it is found while the window is being resized.
 */
export function useBarFit(row: RefObject<HTMLElement | null>, key: unknown) {
  useLayoutEffect(() => {
    const el = row.current;
    if (!el) return;
    const fit = () => {
      for (let n = 0; n <= STEPS; n++) {
        el.dataset.fit = String(n);
        if (el.scrollWidth <= el.clientWidth) return;
      }
    };
    fit();
    const ro = new ResizeObserver(fit);
    ro.observe(el);
    for (const c of el.children) if (c.hasAttribute('data-fit-part')) ro.observe(c);
    return () => ro.disconnect();
  }, [row, key]);
}
