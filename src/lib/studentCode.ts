/**
 * Permanent Student IDs (assigned only by the database; the app never creates one):
 *  - APWOF112600001 / APWON012700001: APW + OF|ON (Offline / Online) + registration month (MM) + year (YY)
 *    + 5-digit enrollment number — migration 20261130002100 (current format);
 *  - APWOF26001: APW + OF|ON + YY + number (at least 3 digits) — issued while only 20261130001900 was applied;
 *  - APW + 7 digits (e.g. APW4829175): students who registered before 20261130001900 keep theirs.
 */
export const STUDENT_CODE_RE = /^APW(?:\d{7}|O[FN](?:0[1-9]|1[0-2])\d{2}\d{5,}|O[FN]\d{2}\d{3,})$/;

export const isStudentCode = (v: unknown): v is string => typeof v === 'string' && STUDENT_CODE_RE.test(v);
