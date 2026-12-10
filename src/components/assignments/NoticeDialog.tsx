import React, { useEffect, useRef } from 'react';
import { Icon } from '../aiw/Icon';

/**
 * A warning pop-up for the Assignments page (a file that is not a Word document, or a file that cannot be submitted).
 * Escape / the backdrop / Close dismiss it; focus moves into it and back to where it was.
 */
export const NoticeDialog: React.FC<{
  title: string;
  children: React.ReactNode;
  onClose: () => void;
  /** Optional main action, e.g. "Choose a Word file". */
  action?: { label: string; onClick: () => void };
  testId?: string;
}> = ({ title, children, onClose, action, testId }) => {
  const box = useRef<HTMLDivElement>(null);
  const closeRef = useRef(onClose);
  closeRef.current = onClose;
  useEffect(() => {
    const prev = document.activeElement as HTMLElement | null;
    box.current?.querySelector<HTMLElement>('[data-autofocus]')?.focus();
    const onKey = (e: KeyboardEvent) => { if (e.key === 'Escape') closeRef.current(); };
    window.addEventListener('keydown', onKey);
    return () => { window.removeEventListener('keydown', onKey); prev?.focus?.(); };
  }, []);
  return (
    <div className="modal-bg" role="presentation" onMouseDown={(e) => { if (e.target === e.currentTarget) onClose(); }}>
      <div ref={box} className="modal asg-notice" role="alertdialog" aria-modal="true" aria-labelledby="asg-notice-title"
        aria-describedby="asg-notice-body" data-testid={testId}>
        <button type="button" className="x" onClick={onClose} aria-label="Close"><Icon name="x" size={18} /></button>
        <span className="asg-notice-ic" aria-hidden="true"><Icon name="alert" size={26} /></span>
        <h2 id="asg-notice-title">{title}</h2>
        <div id="asg-notice-body" className="asg-notice-body">{children}</div>
        <div className="asg-actions" style={{ justifyContent: 'flex-end', marginTop: 20 }}>
          <button type="button" className="btn btn-line btn-sm" onClick={onClose} data-autofocus={action ? undefined : true}>
            {action ? 'Close' : 'OK'}
          </button>
          {action && (
            <button type="button" className="btn btn-primary btn-sm" onClick={() => { onClose(); action.onClick(); }} data-autofocus>
              {action.label}
            </button>
          )}
        </div>
      </div>
    </div>
  );
};
