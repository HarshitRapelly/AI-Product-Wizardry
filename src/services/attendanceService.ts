import { supabase } from '../lib/supabase';

/**
 * Attendance (migration 20261219006800), synced from the programme team's Google Sheet.
 * public.my_attendance() returns only the signed-in student's own classes.
 */
export interface MyAttendanceRow { class_date: string; session_code: string; present: boolean }

export type AttendanceResult<T> = { ok: true; value: T } | { ok: false; message: string; missing?: boolean };

const GENERIC = 'Your attendance could not be loaded. Please try again.';

export async function fetchMyAttendance(): Promise<AttendanceResult<MyAttendanceRow[]>> {
  if (!supabase) return { ok: false, message: 'The database is not configured.' };
  try {
    const { data, error } = await supabase.rpc('my_attendance');
    if (error) {
      // PGRST202 / 42883: the function does not exist yet (migration not applied) → treat as "nothing recorded".
      if (error.code === 'PGRST202' || error.code === '42883') return { ok: false, message: GENERIC, missing: true };
      return { ok: false, message: GENERIC };
    }
    if (!Array.isArray(data)) return { ok: false, message: GENERIC };
    const rows = (data as unknown[]).filter((r): r is MyAttendanceRow => {
      const x = r as Partial<MyAttendanceRow>;
      return typeof x?.class_date === 'string' && typeof x.session_code === 'string' && typeof x.present === 'boolean';
    });
    return { ok: true, value: rows };
  } catch {
    return { ok: false, message: GENERIC };
  }
}
