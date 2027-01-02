/** An episode watched this far counts as watched. */
export const WATCHED = 0.95;

/** The episode to go on with, by how far each was watched (0..1), in order:
 * the one left half way (the latest played), else the one after the last
 * finished, else the first. Specials come after the seasons: one watched in
 * between says nothing about where the show is, and isn't offered again. */
export function nextUp(progress: number[], playedAt: (i: number) => number, isSpecial: (i: number) => boolean = () => false): number {
  const special = progress.every((_, i) => isSpecial(i)) ? () => false : isSpecial;
  let half = -1;
  let done = -1;
  progress.forEach((x, i) => {
    if (x >= WATCHED) {
      if (!special(i)) done = i;
    } else if (x > 0.02 && (half < 0 || playedAt(i) > playedAt(half))) half = i;
  });
  if (half >= 0) return half;
  if (done < 0) return 0;
  let next = done + 1;
  while (next < progress.length && special(next) && progress[next] >= WATCHED) next++;
  return next < progress.length ? next : 0;
}

/** Whether a file is a special by its name or folder: "S00E01", "Specials/01". */
export const isSpecialFile = (path: string) => /(?:^|[^a-z0-9])s0{1,2}\s?e\d|[\\/](?:specials|season[\s._-]*0{1,2})[\\/][^\\/]*$/i.test(path);

/** Seasons in order, the specials (season 0) after them. */
export const bySeason = (a: number, b: number) => (a || Infinity) === (b || Infinity) ? 0 : (a || Infinity) - (b || Infinity);
