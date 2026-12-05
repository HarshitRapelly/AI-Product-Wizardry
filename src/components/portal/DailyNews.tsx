import React, { useCallback, useEffect, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { Icon, Spark } from '../aiw/Icon';
import { Starfield } from '../aiw/Art';
import { dismissNewsPopup, fetchTodaysNews, type NewsHeadline } from '../../services/adminService';
import { isSafeNewsUrl, istDay, newsAge, newsDayLabel, newsHost, sourceBadge } from '../../lib/newsAge';

/**
 * Dashboard news (public.news_today, migration 20261205003100): the day's 5 headlines, picked every morning at
 * 7:00 AM IST from public feeds. Free articles only; each headline opens the original article on the
 * publisher's site in a new tab. Headlines are shown in full, exactly as published.
 *
 *   NewsCard   right-hand card on the dashboard: numbered headline cards that show where a click goes
 *              ("Read on techcrunch.com ↗") on hover / focus, and "Opened in a new tab" after a click.
 *   NewsPopup  the first time a student opens the dashboard after new headlines arrive, they appear in a pop-up
 *              as a deck of cards, one headline at a time, moving on by itself (progress bars; arrows on the
 *              card's sides, swipe, ← → keys; it waits while the pointer or keyboard focus is on the card). Closing it
 *              records the day for this student (public.news_popup_dismiss), so it does not come back that day
 *              on any device; the card stays, and its "Today's 5" button opens the pop-up again.
 */

export type NewsState = { status: 'loading' } | { status: 'ready'; items: NewsHeadline[] } | { status: 'error'; unavailable: boolean };

const SLIDE_MS = 9000;
const FOCUSABLE = 'a[href], button:not([disabled]), [tabindex]:not([tabindex="-1"])';

const localKey = (userId: string, day: string) => `aiw:${userId}:newsPopupSeen:${day}`;
function seenHere(userId: string, day: string): boolean {
  try { return window.localStorage.getItem(localKey(userId, day)) === '1'; } catch { return false; }
}
function rememberHere(userId: string, day: string): void {
  try { window.localStorage.setItem(localKey(userId, day), '1'); } catch { /* storage unavailable: the database still knows */ }
}
const reducedMotion = () => typeof window !== 'undefined' && !!window.matchMedia?.('(prefers-reduced-motion: reduce)').matches;
const otherDialogOpen = () => !!document.querySelector('[aria-modal="true"]');
/** Focus from the keyboard (Tab), not from a mouse click on a button. */
function isKeyboardFocus(t: EventTarget): boolean {
  try { return t instanceof HTMLElement && t.matches(':focus-visible'); } catch { return false; }
}

const SourceBadge: React.FC<{ source: string; large?: boolean }> = ({ source, large }) => {
  const b = sourceBadge(source);
  return <span className={`nsrc ${b.tone}${large ? ' lg' : ''}`} aria-hidden="true">{b.initials}</span>;
};

/* ------------------------------------------------------------------ data + pop-up rule */

export const DailyNews: React.FC<{ userId: string | null }> = ({ userId }) => {
  const [news, setNews] = useState<NewsState>({ status: 'loading' });
  const [popupOpen, setPopupOpen] = useState(false);
  const autoShown = useRef(false);

  useEffect(() => {
    let alive = true;
    void fetchTodaysNews().then((r) => {
      if (!alive) return;
      setNews(r.ok
        ? { status: 'ready', items: (r.value ?? []).filter((n) => isSafeNewsUrl(n.url)) }
        : { status: 'error', unavailable: r.code === 'unavailable' });
    });
    return () => { alive = false; };
  }, []);

  const items = news.status === 'ready' ? news.items : [];
  const day = items[0]?.day ?? null;
  const seenInDb = items[0]?.popup_seen === true;

  // First visit after new headlines: open the pop-up once the dashboard has settled and no other dialog
  // (for example the cohort profile prompt) is open.
  useEffect(() => {
    if (autoShown.current || !day || !userId || seenInDb || seenHere(userId, day)) return undefined;
    let timer = 0;
    const tryOpen = () => {
      if (otherDialogOpen()) { timer = window.setTimeout(tryOpen, 1000); return; }
      autoShown.current = true;
      setPopupOpen(true);
    };
    timer = window.setTimeout(tryOpen, 700);
    return () => window.clearTimeout(timer);
  }, [day, userId, seenInDb]);

  const closePopup = useCallback(() => {
    setPopupOpen(false);
    autoShown.current = true;
    if (userId && day) {
      rememberHere(userId, day);
      void dismissNewsPopup(day);
    }
  }, [userId, day]);

  // The pop-up goes to the portal's root (.aiw, for the theme), outside the dashboard columns, so it covers the
  // whole page and the card stays the last panel of its column (equal-height layout in wizardry.css).
  const root = popupOpen ? document.querySelector('.aiw') : null;
  return (
    <>
      <NewsCard state={news} onOpenPopup={() => setPopupOpen(true)} />
      {popupOpen && items.length > 0 && root && createPortal(<NewsPopup items={items} onClose={closePopup} />, root)}
    </>
  );
};

/* ---------------------------------------------------------------------- dashboard card */

export const NewsCard: React.FC<{ state: NewsState; onOpenPopup: () => void }> = ({ state, onOpenPopup }) => {
  const [opened, setOpened] = useState<string | null>(null);
  useEffect(() => {
    if (!opened) return undefined;
    const t = window.setTimeout(() => setOpened(null), 2800);
    return () => window.clearTimeout(t);
  }, [opened]);

  const now = new Date();
  const items = state.status === 'ready' ? state.items : [];
  const fromToday = items.length > 0 && items[0].day === istDay(now);

  return (
    <section className="panel newsbox" aria-labelledby="ainews-card" data-testid="ai-news">
      <div className="news-head">
        <div>
          <p className="eyebrow">AI Product World</p>
          <h2 id="ainews-card" className="news-title">What&apos;s shipping in AI</h2>
        </div>
        {items.length > 0 && (
          <button type="button" className="news-replay" onClick={onOpenPopup} aria-haspopup="dialog" data-testid="ai-news-open">
            <Spark size={11} /> {fromToday ? 'Today’s 5' : 'Latest 5'}
          </button>
        )}
      </div>

      {state.status === 'loading' ? (
        <ul className="news-list" aria-label="Loading headlines" aria-busy="true">
          {[0, 1, 2].map((i) => <li key={i} className="news-skel" aria-hidden="true"><span /><span /><span /></li>)}
        </ul>
      ) : items.length > 0 ? (
        <>
          <p className="news-note" data-testid="ai-news-updated">
            {fromToday ? 'Fresh every morning at 7:00 AM IST · tap a headline to read it' : 'Yesterday’s headlines · today’s arrive at 7:00 AM IST'}
          </p>
          <ol className="news-list evscroll" data-testid="ai-news-list" tabIndex={-1} aria-label="AI news headlines">
            {items.map((n, i) => {
              const host = newsHost(n.url) || n.source;
              const done = opened === n.url;
              return (
                <li key={n.url} className="news-item" style={{ ['--i' as string]: i } as React.CSSProperties}>
                  <a
                    className={`news-card${done ? ' opened' : ''}`}
                    href={n.url}
                    target="_blank"
                    rel="noopener noreferrer"
                    title={`Opens ${host} in a new tab`}
                    onClick={() => setOpened(n.url)}
                  >
                    <span className="news-num" aria-hidden="true">{String(i + 1).padStart(2, '0')}</span>
                    <div className="news-body">
                      <div className="news-meta"><SourceBadge source={n.source} /><span>{n.source}</span><span aria-hidden="true">·</span><span>{newsAge(n.published_at, now)}</span></div>
                      <h3 className="news-h">{n.title}</h3>
                      <span className="news-go" aria-hidden="true">
                        {done
                          ? <>Opened in a new tab <Icon name="check" size={13} /></>
                          : <>Read on {host} <Icon name="external" size={13} /></>}
                      </span>
                      <span className="sr-only">(opens the full article on {n.source} in a new tab)</span>
                    </div>
                    <span className="news-arrow" aria-hidden="true"><Icon name="external" size={15} /></span>
                  </a>
                </li>
              );
            })}
          </ol>
        </>
      ) : state.status === 'error' && !state.unavailable ? (
        <p className="muted" style={{ fontSize: 14, marginTop: 10 }} data-testid="ai-news-error">
          We couldn’t load the news just now. Refresh the page to try again.
        </p>
      ) : (
        <p className="muted" style={{ fontSize: 14, marginTop: 10 }} data-testid="ai-news-soon">
          Curated news from the AI product world will appear here soon.
        </p>
      )}
    </section>
  );
};

/* ---------------------------------------------------------------------------- pop-up */

/** One headline card of the pop-up. A card that is on its way out is a copy without a link. */
const CardBody: React.FC<{ item: NewsHeadline; live: boolean }> = ({ item, live }) => {
  const host = newsHost(item.url) || item.source;
  const label = <>Read on {item.source} <Icon name="external" size={16} /></>;
  return (
    <>
      <div className="np-meta">
        <SourceBadge source={item.source} large />
        <span><b>{item.source}</b><span>{newsAge(item.published_at)}</span></span>
      </div>
      <h3 className="np-headline">{item.title}</h3>
      {live ? (
        <a className="np-read" href={item.url} target="_blank" rel="noopener noreferrer" title={`Opens ${host} in a new tab`}
          data-testid="news-popup-read">
          {label}
          <span className="sr-only">(opens in a new tab)</span>
        </a>
      ) : (
        <span className="np-read">{label}</span>
      )}
    </>
  );
};

export const NewsPopup: React.FC<{ items: NewsHeadline[]; onClose: () => void }> = ({ items, onClose }) => {
  const [reduced] = useState(reducedMotion);
  const [idx, setIdx] = useState(0);
  const [dir, setDir] = useState<1 | -1>(1);
  const [run, setRun] = useState(0);            // restarts the progress bar on every move
  const [hold, setHold] = useState(false);       // pointer over the card, or keyboard focus inside it
  const [leaving, setLeaving] = useState<{ item: NewsHeadline; dir: 1 | -1; key: number } | null>(null);
  const dialog = useRef<HTMLDivElement>(null);
  const swipeFrom = useRef<number | null>(null);
  const n = items.length;
  const cur = items[Math.min(idx, n - 1)];
  const fromToday = cur.day === istDay();
  const stopped = reduced || hold;

  // One card at a time: the current card leaves (off to the side, or back into the deck) while the next one
  // comes up from the deck.
  const go = useCallback((to: number, d: 1 | -1) => {
    const target = ((to % n) + n) % n;
    if (!reduced && target !== idx) setLeaving({ item: items[idx], dir: d, key: run });
    setDir(d);
    setIdx(target);
    setRun((r) => r + 1);
  }, [n, idx, items, run, reduced]);
  useEffect(() => {
    if (!leaving) return undefined;
    const t = window.setTimeout(() => setLeaving(null), 520);
    return () => window.clearTimeout(t);
  }, [leaving]);
  const next = useCallback(() => go(idx + 1, 1), [go, idx]);
  const prev = useCallback(() => go(idx - 1, -1), [go, idx]);

  const keys = useRef({ next, prev, close: onClose });
  useEffect(() => { keys.current = { next, prev, close: onClose }; }, [next, prev, onClose]);

  // Moves on by itself every SLIDE_MS, except while the pointer or keyboard focus is on the card (that time does not
  // count); the progress bar is the same length in CSS and pauses with it. Never with reduced motion.
  const elapsed = useRef(0);
  useEffect(() => { elapsed.current = 0; }, [run]);
  useEffect(() => {
    if (stopped) return undefined;
    let last = performance.now();
    const t = window.setInterval(() => {
      const now = performance.now();
      elapsed.current += now - last;
      last = now;
      if (elapsed.current >= SLIDE_MS) { elapsed.current = 0; keys.current.next(); }
    }, 100);
    return () => window.clearInterval(t);
  }, [stopped, run]);

  // Focus moves into the pop-up and stays there; Escape closes; ← → move; the page does not scroll behind it.
  useEffect(() => {
    const el = dialog.current;
    const before = document.activeElement as HTMLElement | null;
    el?.focus();
    const { overflow } = document.body.style;
    document.body.style.overflow = 'hidden';
    const onKey = (e: KeyboardEvent) => {
      if (e.key === 'Escape') { e.preventDefault(); keys.current.close(); return; }
      if (e.key === 'ArrowRight') { e.preventDefault(); keys.current.next(); return; }
      if (e.key === 'ArrowLeft') { e.preventDefault(); keys.current.prev(); return; }
      if (e.key !== 'Tab' || !el) return;
      const f = Array.from(el.querySelectorAll<HTMLElement>(FOCUSABLE));
      if (!f.length) return;
      const first = f[0], last = f[f.length - 1];
      const active = document.activeElement;
      if (!el.contains(active) || active === el) { e.preventDefault(); (e.shiftKey ? last : first).focus(); }
      else if (e.shiftKey && active === first) { e.preventDefault(); last.focus(); }
      else if (!e.shiftKey && active === last) { e.preventDefault(); first.focus(); }
    };
    document.addEventListener('keydown', onKey);
    return () => {
      document.removeEventListener('keydown', onKey);
      document.body.style.overflow = overflow;
      before?.focus?.();
    };
  }, []);

  const onPointerDown = (e: React.PointerEvent) => { if (e.pointerType !== 'mouse') swipeFrom.current = e.clientX; };
  const onPointerUp = (e: React.PointerEvent) => {
    const from = swipeFrom.current;
    swipeFrom.current = null;
    if (from === null) return;
    const dx = e.clientX - from;
    if (Math.abs(dx) > 45) { if (dx < 0) next(); else prev(); }
  };

  return (
    <div className="modal-bg newspop-bg" role="presentation" onMouseDown={(e) => { if (e.target === e.currentTarget) onClose(); }}>
      <div
        className="newspop"
        role="dialog"
        aria-modal="true"
        aria-labelledby="newspop-title"
        tabIndex={-1}
        ref={dialog}
        data-testid="news-popup"
      >
        <header className="np-head">
          <Starfield count={22} />
          <button type="button" className="np-x" onClick={onClose} aria-label="Close today’s headlines" data-testid="news-popup-close">
            <Icon name="x" size={18} />
          </button>
          <p className="np-eyebrow"><Spark size={12} color="#F2B33D" /> AI Product World · {newsDayLabel(cur.day)}</p>
          <h2 id="newspop-title" className="np-title">{fromToday ? 'Today’s 5 in AI' : 'The latest 5 in AI'}</h2>
          <div className="np-bars" role="group" aria-label="Choose a headline">
            {items.map((it, i) => (
              <button
                key={it.url}
                type="button"
                className={`np-bar${i < idx ? ' done' : ''}${i === idx ? ' on' : ''}${i === idx && stopped ? ' hold' : ''}`}
                onClick={() => go(i, i >= idx ? 1 : -1)}
                aria-label={`Headline ${i + 1} of ${n}`}
                aria-current={i === idx ? 'true' : undefined}
              >
                <span>
                  <i key={i === idx ? `run-${run}` : 'idle'} style={{ animationDuration: `${SLIDE_MS}ms` }} />
                </span>
              </button>
            ))}
          </div>
        </header>

        <div className="np-body">
          <div
            className="np-deck"
            onMouseEnter={() => setHold(true)}
            onMouseLeave={() => setHold(false)}
            onFocus={(e) => { if (isKeyboardFocus(e.target)) setHold(true); }}
            onBlur={(e) => { if (!e.currentTarget.contains(e.relatedTarget as Node | null)) setHold(false); }}
            onPointerDown={onPointerDown}
            onPointerUp={onPointerUp}
          >
            <button type="button" className="np-nav prev" onClick={prev} aria-label="Previous headline">
              <Icon name="left" size={26} />
            </button>
            {leaving && (
              <div key={`out-${leaving.key}`} className={`np-card np-out${leaving.dir > 0 ? ' fwd' : ' back'}`} aria-hidden="true">
                <CardBody item={leaving.item} live={false} />
              </div>
            )}
            <article
              key={`${idx}-${run}`}
              className={`np-card np-in${dir < 0 ? ' back' : ''}${run === 0 ? ' first' : ''}`}
              aria-roledescription="card"
              aria-label={`Headline ${idx + 1} of ${n}`}
            >
              <CardBody item={cur} live />
            </article>
            <button type="button" className="np-nav next" onClick={next} aria-label="Next headline">
              <Icon name="right" size={26} />
            </button>
          </div>
          {/* Screen readers hear the new headline when the student moves (not while it moves by itself). */}
          <p className="sr-only" aria-live="polite" aria-atomic="true">
            {stopped ? `Headline ${idx + 1} of ${n}: ${cur.title}, ${cur.source}` : ''}
          </p>
        </div>

        <footer className="np-foot">
          <button type="button" className="btn btn-dark btn-sm" onClick={onClose} data-testid="news-popup-done">
            <Icon name="check" size={15} /> Got it
          </button>
        </footer>
      </div>
    </div>
  );
};
