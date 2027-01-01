/** An episode watched this far counts as watched. */
export const WATCHED = 0.95;

/** The episode to go on with, by how far each was watched (0..1), in order:
 * the one left half way (the latest played), else the one after the last
 * finished, else the first. */
export function nextUp(progress: number[], playedAt: (i: number) => number): number {
  let half = -1;
  let done = -1;
  progress.forEach((x, i) => {
    if (x >= WATCHED) done = i;
    else if (x > 0.02 && (half < 0 || playedAt(i) > playedAt(half))) half = i;
  });
  if (half >= 0) return half;
  return done >= 0 && done + 1 < progress.length ? done + 1 : 0;
}
