/**
 * When a promise is due, read from its own words.
 *
 * "Send Maya the deck by Wednesday", said on a Monday, is due that Wednesday —
 * relative to when it was said, not to now, or a promise made last week would
 * slide forward a week every time it was read. Null when the words name no
 * time: most promises do not, and inventing a deadline would hold somebody to
 * a date they never set.
 *
 * The same reading as Noctus's engine/life.js, so the phone's nudge and the
 * follow-through page agree about what is late.
 */
const DAY = 86_400_000;
const WEEKDAYS = ['sunday', 'monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday'];
const MONTHS = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];

function endOf(d: Date | number): Date {
  const x = new Date(d);
  x.setHours(23, 59, 0, 0);
  return x;
}

export function dueFrom(text: string, madeAt: string | number | Date): Date | null {
  const t = String(text || '').toLowerCase();
  const base = new Date(madeAt);
  if (isNaN(base.getTime())) return null;
  if (/\b(tonight|today|by end of (the )?day|eod)\b/.test(t)) return endOf(base);
  if (/\btomorrow\b/.test(t)) return endOf(base.getTime() + DAY);
  if (/\b(end of (the )?week|this week|by the weekend)\b/.test(t)) {
    const d = new Date(base);
    d.setDate(d.getDate() + ((5 - d.getDay() + 7) % 7));
    return endOf(d);
  }
  if (/\bnext week\b/.test(t)) {
    const d = new Date(base);
    d.setDate(d.getDate() + ((5 - d.getDay() + 7) % 7) + 7);
    return endOf(d);
  }
  if (/\b(end of (the )?month|this month)\b/.test(t)) return endOf(new Date(base.getFullYear(), base.getMonth() + 1, 0));
  const wd = t.match(/\b(?:by|on|before|this|next|due)\s+(sunday|monday|tuesday|wednesday|thursday|friday|saturday)\b/);
  if (wd) {
    const d = new Date(base);
    let ahead = (WEEKDAYS.indexOf(wd[1]) - d.getDay() + 7) % 7;
    if (ahead === 0) ahead = 7;
    if (/^next\s/.test(wd[0]) && ahead < 7) ahead += 7;
    d.setDate(d.getDate() + ahead);
    return endOf(d);
  }
  const md =
    t.match(/\b(?:by|on|before|due)?\s*(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?\s+(\d{1,2})(?:st|nd|rd|th)?\b/) ||
    t.match(/\b(\d{1,2})(?:st|nd|rd|th)?\s+(?:of\s+)?(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\b/);
  if (md) {
    const [mon, dd] = isNaN(Number(md[1])) ? [md[1], Number(md[2])] : [md[2], Number(md[1])];
    const d = new Date(base.getFullYear(), MONTHS.indexOf(mon), dd);
    if (d.getTime() < base.getTime() - 30 * DAY) d.setFullYear(d.getFullYear() + 1);
    return endOf(d);
  }
  return null;
}
