export interface Point {
  x: number;
  y: number;
}

/** Whether a click ended a drag. In full screen no window moves with the
 * mouse, and the browser calls that a click, too. from: where the button went
 * down, null for a click forwarded without it. */
export const wasDrag = (from: Point | null, x: number, y: number) => from !== null && Math.hypot(x - from.x, y - from.y) >= 5;
