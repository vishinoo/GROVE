/**
 * Mail somebody is waiting for.
 *
 * "Track the email from Deloitte and let me know" had nowhere to go: every
 * mail ability answers about the inbox as it is now, and nothing in Grove
 * looked again later. So the request was answered with whatever was there at
 * that moment and then forgotten, and the reply arrived with nobody watching.
 *
 * A watch is the request, kept. It rides the same ninety-second check that
 * says "you need to leave now" (agent.tsx, `considerSpeaking`), which already
 * runs while Grove is in a pocket, and it is checked against Gmail at most
 * every two minutes, since a search is a network call and nobody needs to
 * know about an email within seconds of it landing.
 *
 * It is not an interruption Grove chose. They asked to be told, so it is said
 * whatever the interruption budget or the speaks-up switch says, and said
 * once: a watch that has fired is gone.
 *
 * Only mail that arrived after the watch was set counts. The email they were
 * already looking at when they asked is the one thing that must not set it off.
 */

import * as google from './google';
import { vault } from './vault';

export type Watch = {
  id: string;
  /** Who it should be from, in their words: "Deloitte", "ttaman@deloitte.ca". */
  from: string;
  /** What it should be about, if they said. */
  about: string;
  /** When it was set. Mail older than this never counts. */
  since: number;
  /** When to stop looking. A watch nobody remembers setting is noise. */
  until: number;
};

const KEY = 'grove:watches:v1';
/** Long enough to cover "let me know when they reply", short enough to lapse. */
export const WATCH_FOR_MS = 3 * 24 * 60 * 60_000;
const CHECK_EVERY_MS = 2 * 60_000;
const MOST = 5;

let lastChecked = 0;

function storageKey(uid: string): string {
  return `${KEY}:${uid}`;
}

export async function loadWatches(uid: string, now = Date.now()): Promise<Watch[]> {
  try {
    const raw = await vault.getItem(storageKey(uid));
    const parsed = raw ? (JSON.parse(raw) as Watch[]) : [];
    return Array.isArray(parsed) ? parsed.filter((w) => w.until > now) : [];
  } catch {
    return [];
  }
}

async function save(uid: string, watches: Watch[]): Promise<void> {
  await vault.setItem(storageKey(uid), JSON.stringify(watches.slice(-MOST)));
}

/** Writes go one at a time, so a fired watch and a new one cannot erase each other. */
let queue: Promise<unknown> = Promise.resolve();
function serial<T>(work: () => Promise<T>): Promise<T> {
  const next = queue.then(work, work);
  queue = next.catch(() => undefined);
  return next;
}

export function watchFor(uid: string, from: string, about: string, now = Date.now()): Promise<Watch> {
  return serial(async () => {
    const watch: Watch = {
      id: `${now.toString(36)}${Math.random().toString(36).slice(2, 6)}`,
      from: from.trim(),
      about: about.trim(),
      since: now,
      until: now + WATCH_FOR_MS,
    };
    const kept = (await loadWatches(uid, now)).filter(
      (w) => !(w.from.toLowerCase() === watch.from.toLowerCase() && w.about.toLowerCase() === watch.about.toLowerCase())
    );
    await save(uid, [...kept, watch]);
    return watch;
  });
}

/** Stops watching. With nothing named, every watch goes. Returns how many went. */
export function stopWatching(uid: string, who = ''): Promise<number> {
  return serial(async () => {
    const all = await loadWatches(uid);
    const name = who.trim().toLowerCase();
    const kept = name
      ? all.filter((w) => !`${w.from} ${w.about}`.toLowerCase().includes(name))
      : [];
    await save(uid, kept);
    return all.length - kept.length;
  });
}

export function forgetWatches(uid: string): Promise<void> {
  return serial(() => vault.removeItem(storageKey(uid)));
}

/** "Deloitte", or "Deloitte about the offer", or "about the offer". */
export function describeWatch(w: Pick<Watch, 'from' | 'about'>): string {
  if (w.from && w.about) return `${w.from} about ${w.about}`;
  return w.from || `anything about ${w.about}`;
}

/** The sender as a person would say it: the display name, not the address. */
function senderName(from: string): string {
  const named = from.replace(/<[^>]*>/g, '').replace(/"/g, '').trim();
  return named || from.replace(/[<>]/g, '').trim();
}

/**
 * The first watched email that has arrived, as a line to say, or null.
 *
 * Checked at most every two minutes. Nothing is removed here: the caller
 * calls `fired` once the line has actually been said, so an email that lands
 * while Grove is busy is said at the next quiet moment instead of being lost.
 */
export async function arrived(
  uid: string,
  now = Date.now()
): Promise<{ id: string; watch: string; say: string; message: google.MailMessage } | null> {
  if (now - lastChecked < CHECK_EVERY_MS) return null;
  lastChecked = now;
  const watches = await loadWatches(uid, now);
  if (watches.length === 0) return null;

  for (const watch of watches) {
    // Gmail's own window keeps the search small; the date check below is the
    // one that decides, because newer_than:1d still includes this morning.
    const found = await google
      .searchMail({ from: watch.from || undefined, about: watch.about || undefined, limit: 3, since: 'today' })
      .catch(() => null);
    if (!found) continue;
    const fresh = found.find((m) => {
      const at = Date.parse(m.date);
      return Number.isFinite(at) && at > watch.since;
    });
    if (!fresh) continue;

    const gist = (fresh.snippet || fresh.body).replace(/\s+/g, ' ').trim().slice(0, 220);
    const subject = fresh.subject ? ` — "${fresh.subject}"` : '';
    return {
      id: `watch:${watch.id}`,
      watch: watch.id,
      say: `${senderName(fresh.from)} just emailed${subject}. ${gist}`.trim(),
      message: fresh,
    };
  }
  return null;
}

/** The line was said; this watch is done. */
export function fired(uid: string, id: string): Promise<void> {
  return serial(async () => save(uid, (await loadWatches(uid)).filter((w) => w.id !== id)));
}

/** For tests: forget when the last check ran. */
export function resetWatchClock(): void {
  lastChecked = 0;
}
