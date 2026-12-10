/**
 * The ledger: everything Grove remembers, as one structured snapshot.
 *
 * What the phone already sends the Mac (`about` in mac.ts) is prose, written
 * for a model to read in one breath. That is right for a decision and wrong
 * for anything that has to point at a source: "what did I promise Priya" needs
 * the promise, when it was made and that it is still open, not a paragraph
 * that mentions her.
 *
 * So this is the same memory as records. People and projects with their
 * facts, dated episodes with whether a promise is still open, the facts and
 * goals from memory.ts, what keeps going wrong, the emails being waited for and
 * the documents Grove wrote. Each item keeps its id and its date, because a
 * sourced answer is an answer that can say which of these it came from.
 *
 * It goes to the Mac (sealed there, Vault "life"), which is what makes "you
 * walk into an office, mention something, and it is on your Mac" true; and
 * from the Mac to Noctus, which reads it to build the briefing, the
 * follow-through list and the answers about someone's own life. Nothing here
 * is a transcript: the privacy line transcript.ts draws still holds, so what
 * crosses is what things meant, never what was said.
 */
import { loadLife, type Life } from './life';
import { loadFacts, type Fact } from './memory';
import { loadStruggles, type Struggle } from './struggles';
import { loadWatches, type Watch } from './watches';
import { loadDocs, type WrittenDoc } from './docs';

export const LEDGER_VERSION = 1;
/** Episodes older than this are left out: the ledger is a working memory, not an archive. */
const EPISODE_DAYS = 120;
/**
 * The ceiling on what crosses in one broadcast. Realtime refuses large
 * payloads outright rather than truncating them, and a refused snapshot is a
 * Mac that silently keeps last week's.
 */
export const LEDGER_MAX_CHARS = 120_000;

export type Ledger = {
  v: number;
  at: string;
  people: {
    id: string;
    kind: string;
    name: string;
    relation?: string;
    summary: string;
    facts: { text: string; at: string; source?: string }[];
    lastSeen: string;
    mentions: number;
  }[];
  episodes: {
    id: string;
    kind: string;
    at: string;
    title: string;
    summary: string;
    about: string[];
    open?: boolean;
    source: string;
  }[];
  facts: { id: string; subject: string; value: string; source: string; at: string; open?: boolean }[];
  goals: { id: string; value: string; at: string }[];
  frictions: { id: string; what: string; about: string; raised: number; lastAt: string }[];
  watches: { id: string; from: string; about: string; since: string }[];
  docs: { title: string; url: string; at: string }[];
};

export function buildLedger(
  parts: { life: Life; facts: Fact[]; struggles: Struggle[]; watches: Watch[]; docs: WrittenDoc[] },
  now = new Date()
): Ledger {
  const cutoff = now.getTime() - EPISODE_DAYS * 86_400_000;
  const kindOf = (f: Fact) => f.kind;
  return {
    v: LEDGER_VERSION,
    at: now.toISOString(),
    people: parts.life.entities.map((e) => ({
      id: e.id,
      kind: e.kind,
      name: e.name,
      relation: e.relation,
      summary: e.summary,
      // A stale fact is one somebody corrected; sending it would be sending
      // the thing they said was wrong.
      facts: e.facts.filter((f) => !f.stale).map((f) => ({ text: f.text, at: f.at, source: f.source })),
      lastSeen: e.lastSeen,
      mentions: e.mentions,
    })),
    episodes: parts.life.episodes
      // An open promise is kept however old it is; it is the one thing a
      // follow-through list exists to not lose.
      .filter((ep) => ep.open || Date.parse(ep.at) >= cutoff)
      .map((ep) => ({
        id: ep.id,
        kind: ep.kind,
        at: ep.at,
        title: ep.title,
        summary: ep.summary,
        about: ep.about,
        open: ep.open,
        source: ep.source,
      })),
    facts: parts.facts
      .filter((f) => kindOf(f) !== 'goal')
      .map((f) => ({ id: f.id, subject: f.subject, value: f.value, source: f.source, at: f.at, open: f.open })),
    goals: parts.facts.filter((f) => kindOf(f) === 'goal').map((f) => ({ id: f.id, value: f.value, at: f.at })),
    frictions: parts.struggles
      .filter((s) => !s.gotItAt)
      .map((s) => ({ id: s.id, what: s.what, about: s.about, raised: s.raised, lastAt: s.lastAt })),
    watches: parts.watches.map((w) => ({ id: w.id, from: w.from, about: w.about, since: new Date(w.since).toISOString() })),
    docs: parts.docs.slice(0, 20),
  };
}

/**
 * The ledger as it will cross, shrunk to fit if it has to be.
 *
 * Shrinks the oldest closed episodes first, then the facts of the people seen
 * least recently: an open promise or a goal is never what gets dropped.
 */
export function serialiseLedger(ledger: Ledger, max = LEDGER_MAX_CHARS): string {
  let out = JSON.stringify(ledger);
  if (out.length <= max) return out;
  const copy: Ledger = { ...ledger, episodes: [...ledger.episodes], people: ledger.people.map((p) => ({ ...p })) };
  copy.episodes.sort((a, b) => Number(Boolean(b.open)) - Number(Boolean(a.open)) || Date.parse(b.at) - Date.parse(a.at));
  while (out.length > max && copy.episodes.length && !copy.episodes[copy.episodes.length - 1].open) {
    copy.episodes.pop();
    out = JSON.stringify(copy);
  }
  copy.people.sort((a, b) => Date.parse(b.lastSeen) - Date.parse(a.lastSeen));
  for (let i = copy.people.length - 1; i >= 0 && out.length > max; i--) {
    copy.people[i] = { ...copy.people[i], facts: copy.people[i].facts.slice(-2) };
    out = JSON.stringify(copy);
  }
  return out.length <= max ? out : JSON.stringify({ ...copy, people: copy.people.slice(0, 40) });
}

export async function loadLedger(uid: string, now = new Date()): Promise<string> {
  const [life, facts, struggles, watches, docs] = await Promise.all([
    loadLife(uid),
    loadFacts(uid).catch(() => [] as Fact[]),
    loadStruggles(uid).catch(() => [] as Struggle[]),
    loadWatches(uid).catch(() => [] as Watch[]),
    loadDocs(uid).catch(() => [] as WrittenDoc[]),
  ]);
  return serialiseLedger(buildLedger({ life, facts, struggles, watches, docs }, now));
}
