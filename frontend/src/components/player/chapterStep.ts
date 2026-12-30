/** The chapter a step goes to from `now` (-1: there are none). Back goes to
 * the start of the chapter playing, unless that only just began. */
export function chapterStep(chapters: { time: number }[], now: number, dir: 1 | -1): number {
  if (!chapters.length) return -1;
  let i = chapters.findIndex((c, n) => c.time <= now && (n === chapters.length - 1 || chapters[n + 1].time > now));
  if (dir === -1 && i >= 0 && now - chapters[i].time > 3) i += 1;
  return Math.max(0, Math.min(chapters.length - 1, i + dir));
}
