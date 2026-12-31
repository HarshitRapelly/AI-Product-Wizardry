/**
 * AI marking (migration 20261210004800): plain words for the Edge Function's error codes (admins only). The mark and
 * the evaluation report are shown by EvaluationReport.tsx.
 */
export function aiErrorText(code: string | null | undefined): string {
  const c = code ?? '';
  if (c.startsWith('wait_no_key')) return 'AI marking is not set up yet (no Gemini API key).';
  if (c.startsWith('wait_key_rejected')) return 'Gemini rejected the API key. Check GEMINI_API_KEY.';
  if (c.startsWith('wait_model_unavailable')) return 'The Gemini model is not available for this key. Check GEMINI_MODEL.';
  if (c.startsWith('wait_no_credit')) return 'The prepaid Gemini credit has run out; marking continues automatically once credit is added.';
  if (c.startsWith('wait_daily_quota')) return 'The daily Gemini quota is used up; marking continues automatically later.';
  if (c.startsWith('wait_rate_limited')) return 'Gemini asked us to slow down; marking continues automatically in a moment.';
  if (c.startsWith('wait_')) return 'Gemini could not be reached; marking continues automatically.';
  if (c.startsWith('blocked')) return 'Gemini refused to mark this answer.';
  if (c.startsWith('bad_output')) return 'The AI reply was not a valid mark; it is tried again.';
  if (c === 'no_answer') return 'No typed answer was found in the file.';
  return c ? `Marking error (${c}).` : '';
}
