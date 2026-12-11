import React, { useEffect, useRef, useState } from 'react';
import { Icon, type IconName } from '../aiw/Icon';

/**
 * Full-screen "working" screen for the Assignments page (submitting, AI marking preview): an animated ring, a short
 * message that changes every few seconds, and an optional success state before it closes. The page behind cannot be
 * used or scrolled while it is shown; motion is switched off for people who prefer reduced motion.
 */
export const BusyOverlay: React.FC<{
  title: string;
  /** Shown one after another (every ~2.6 s) while working. */
  messages: string[];
  note?: string;
  icon?: IconName;
  /** When set, shows the success state instead. */
  done?: { title: string; text?: string } | null;
  testId?: string;
}> = ({ title, messages, note, icon = 'doc', done = null, testId }) => {
  const box = useRef<HTMLDivElement>(null);
  const [i, setI] = useState(0);

  useEffect(() => {
    if (done || messages.length < 2) return undefined;
    const h = window.setInterval(() => setI((n) => (n + 1) % messages.length), 2600);
    return () => window.clearInterval(h);
  }, [done, messages.length]);

  useEffect(() => {
    const prev = document.activeElement as HTMLElement | null;
    const overflow = document.body.style.overflow;
    document.body.style.overflow = 'hidden';
    box.current?.focus();
    return () => { document.body.style.overflow = overflow; prev?.focus?.(); };
  }, []);

  return (
    <div className="asg-busy-bg" role="presentation">
      <div ref={box} tabIndex={-1} className={`asg-busy${done ? ' done' : ''}`} role="dialog" aria-modal="true"
        aria-labelledby="asg-busy-title" aria-describedby="asg-busy-msg" aria-busy={!done} data-testid={testId} data-done={!!done}>
        <div className="asg-busy-orb" aria-hidden="true">
          <span className="asg-busy-ring" />
          <span className="asg-busy-core"><Icon name={done ? 'check' : icon} size={34} /></span>
        </div>
        <h2 id="asg-busy-title">{done ? done.title : title}</h2>
        <p id="asg-busy-msg" key={done ? 'done' : i} className="asg-busy-msg" role="status" aria-live="polite">
          {done ? done.text : messages[i]}
        </p>
        {!done && <div className="asg-busy-bar" aria-hidden="true"><i /></div>}
        {!done && note && <p className="asg-busy-note">{note}</p>}
      </div>
    </div>
  );
};

export const pause = (ms: number) => new Promise<void>((r) => window.setTimeout(r, ms));
