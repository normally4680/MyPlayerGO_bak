import { useEffect, useRef, useState } from 'react';

const AGAIN = [1500, 4000, 10_000, 25_000, 60_000];

/** A picture that may fail to come (a slow network): asked for again a few
 * times. src is '' without one; ok once it is there, bad while it isn't. */
export function useRetryImage(url: string | undefined): { src: string; ok: boolean; bad: boolean; onLoad: () => void; onError: () => void } {
  const [st, setSt] = useState({ url, tries: 0, ok: false, bad: false });
  const timer = useRef(0);
  const cur = st.url === url ? st : { url, tries: 0, ok: false, bad: false };
  useEffect(() => () => window.clearTimeout(timer.current), [url]);
  return {
    src: url ? (cur.tries ? `${url}${url.includes('?') ? '&' : '?'}again=${cur.tries}` : url) : '',
    ok: cur.ok,
    bad: cur.bad,
    onLoad: () => setSt({ ...cur, ok: true, bad: false }),
    onError: () => {
      setSt({ ...cur, ok: false, bad: true });
      window.clearTimeout(timer.current);
      if (cur.tries < AGAIN.length) timer.current = window.setTimeout(() => setSt({ ...cur, tries: cur.tries + 1, ok: false, bad: true }), AGAIN[cur.tries]);
    },
  };
}
