import React from 'react';
import { Icon } from '../aiw/Icon';

/**
 * An AI mark with its feedback (migration 20261210004800). Students see it only after an admin releases marks; admins
 * see it in their student-view preview and on the admin submission page, where the AI's reasoning is added.
 */
export const AiResultCard: React.FC<{
  marks: number;
  total: number;
  feedback: string | null;
  strengths: string[];
  improvements: string[];
  /** Admins only. */
  rationale?: string | null;
  flagged?: boolean;
  title?: string;
  testId?: string;
}> = ({ marks, total, feedback, strengths, improvements, rationale, flagged, title = 'Your marks', testId }) => (
  <div className="asg-ai" data-testid={testId}>
    <div className="asg-ai-head">
      <div className="asg-ai-score" aria-label={`${marks} out of ${total} marks`}>
        <b>{fmt(marks)}</b><span>/ {fmt(total)}</span>
      </div>
      <div>
        <h3>{title}</h3>
        {feedback && <p>{feedback}</p>}
      </div>
    </div>
    {(strengths.length > 0 || improvements.length > 0) && (
      <div className="asg-ai-lists">
        {strengths.length > 0 && (
          <div>
            <h4><Icon name="check" size={15} /> What worked</h4>
            <ul>{strengths.map((s, i) => <li key={i}>{s}</li>)}</ul>
          </div>
        )}
        {improvements.length > 0 && (
          <div>
            <h4><Icon name="bulb" size={15} /> To improve</h4>
            <ul>{improvements.map((s, i) => <li key={i}>{s}</li>)}</ul>
          </div>
        )}
      </div>
    )}
    {flagged && (
      <p className="note warn" style={{ margin: '12px 0 0' }}><Icon name="alert" size={16} /><span>The answer seems to contain instructions aimed at the marker. The AI was told to ignore them; please check this one.</span></p>
    )}
    {rationale && (
      <p className="asg-ai-why"><b>Why this mark (admins only):</b> {rationale}</p>
    )}
  </div>
);

const fmt = (n: number) => (Number.isInteger(n) ? String(n) : n.toFixed(1));

/** Plain words for the marking error codes of the Edge Function (admins only). */
export function aiErrorText(code: string | null | undefined): string {
  const c = code ?? '';
  if (c.startsWith('wait_no_key')) return 'AI marking is not set up yet (no Gemini API key).';
  if (c.startsWith('wait_key_rejected')) return 'Gemini rejected the API key. Check GEMINI_API_KEY.';
  if (c.startsWith('wait_model_unavailable')) return 'The Gemini model is not available for this key. Check GEMINI_MODEL.';
  if (c.startsWith('wait_daily_quota')) return 'The daily Gemini quota is used up; marking continues automatically later.';
  if (c.startsWith('wait_rate_limited')) return 'Gemini asked us to slow down; marking continues automatically in a moment.';
  if (c.startsWith('wait_')) return 'Gemini could not be reached; marking continues automatically.';
  if (c.startsWith('blocked')) return 'Gemini refused to mark this answer.';
  if (c.startsWith('bad_output')) return 'The AI reply was not a valid mark; it is tried again.';
  if (c === 'no_answer') return 'No typed answer was found in the file.';
  return c ? `Marking error (${c}).` : '';
}
