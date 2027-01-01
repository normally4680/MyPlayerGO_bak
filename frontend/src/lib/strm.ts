/** A standalone pointer file has no video frames or offline media bytes of its own. */
export function isStrmPath(path?: string): boolean {
  if (!path) return false;
  if (!path.includes('://')) return /\.strm$/i.test(path);
  try {
    const url = new URL(path);
    const target = url.searchParams.get('path') || url.searchParams.get('target');
    const name = target && /^https?:\/\//i.test(target) ? new URL(target).pathname : target || url.pathname;
    return /\.strm$/i.test(name);
  } catch {
    return /\.strm$/i.test(path.split(/[?#]/, 1)[0]);
  }
}
