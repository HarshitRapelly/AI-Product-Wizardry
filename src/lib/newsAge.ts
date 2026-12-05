/** Dashboard news helpers (pure; unit tests in tests/newsAge.test.ts). */

const TZ = 'Asia/Kolkata';

/** How long ago a headline was published: "just now", "35 min ago", "6 h ago", "1 day ago", "3 days ago". */
export function newsAge(iso: string, now: Date = new Date()): string {
  const diff = now.getTime() - new Date(iso).getTime();
  if (!Number.isFinite(diff) || diff < 60_000) return 'just now';
  const min = Math.floor(diff / 60_000);
  if (min < 60) return `${min} min ago`;
  const h = Math.floor(min / 60);
  if (h < 24) return `${h} h ago`;
  const d = Math.floor(h / 24);
  return `${d} ${d === 1 ? 'day' : 'days'} ago`;
}

/** The calendar day of `now` in India (YYYY-MM-DD), to compare with the day of the headlines. */
export const istDay = (now: Date = new Date()): string => now.toLocaleDateString('en-CA', { timeZone: TZ });

/** Only https links are shown (the database already refuses anything else). */
export const isSafeNewsUrl = (url: string): boolean => /^https:\/\/\S+$/.test(url);

/** "techcrunch.com" from an article link, to say where a click goes ("" for an invalid link). */
export function newsHost(url: string): string {
  try {
    return new URL(url).hostname.replace(/^www\./, '');
  } catch {
    return '';
  }
}

/** Small square badge per source: initials and a colour tone (CSS class nsrc t / g / o). */
export function sourceBadge(source: string): { initials: string; tone: 't' | 'g' | 'o' } {
  const s = source.toLowerCase();
  if (s.includes('google')) return { initials: 'G', tone: 't' };
  if (s.includes('techcrunch')) return { initials: 'TC', tone: 'g' };
  const words = source.trim().split(/\s+/).filter(Boolean);
  const initials = words.length > 1 ? `${words[0][0]}${words[1][0]}` : (words[0] ?? '?').slice(0, 2);
  return { initials: initials.toUpperCase(), tone: 'o' };
}

/** "Friday, 5 December" for a headlines day (YYYY-MM-DD, IST); "" for anything else. */
export function newsDayLabel(day: string): string {
  const d = new Date(`${day}T12:00:00+05:30`);
  return /^\d{4}-\d{2}-\d{2}$/.test(day) && !Number.isNaN(d.getTime())
    ? d.toLocaleDateString('en-GB', { weekday: 'long', day: 'numeric', month: 'long', timeZone: TZ })
    : '';
}
