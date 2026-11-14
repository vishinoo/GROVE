/**
 * The rest of what they asked for.
 *
 * One sentence can ask for five things — "check my calendar, order dinner,
 * finish the presentation on my Mac, email it to my colleague, and put the
 * film back on" — and the model is good at this: asked for that, it comes
 * back with five tool calls, correctly split, each quoting the words that
 * asked for it, and routed to the right machine.
 *
 * The tool loop then ran the reads, reached the first thing that *does*
 * something, and returned. **The other three were dropped with nothing on
 * screen to say so**, which is the worst shape a failure can have here: it
 * looks exactly like Grove deciding those parts were not worth doing.
 *
 * So what is left is kept. This is the queue.
 *
 * WHY IT REPLAYS WORDS RATHER THAN RUNNING TOOLS
 *
 * A step is stored as **the words from their own sentence that asked for
 * it**, and carried out by handing those words back to `exchange` as though
 * they had just been said. Not because that is cheaper — it costs one model
 * call a step — but because the alternative is a second path that does
 * things, running beside the one that has always done them.
 *
 * Everything that guards an action lives on that path: the check that their
 * words actually asked for it, the confirmation, the press, the twenty-five
 * second expiry, the offer budget, the register. A queue that called
 * abilities directly would have to re-implement every one of them, and the
 * first one somebody forgot would be a plan that spent money without asking.
 * Replaying the words costs a model call and inherits all of it.
 *
 * WHAT A PLAN MAY NEVER DO
 *
 * - **Confirm anything.** `confirmed` is stripped on the way in and is never
 *   written on the way out. Every irreversible step stops and waits for its
 *   own press, exactly as it would if it had been the only thing asked for.
 *   A plan makes Grove finish a sentence; it does not make Grove trusted.
 * - **Survive the conversation.** A new sentence abandons it. "Prepare my
 *   evening" followed by "actually, what's the weather" is somebody changing
 *   their mind, not somebody queueing a sixth thing.
 * - **Outlive the moment.** It expires, because a queue left armed is the
 *   same booby trap as a confirmation left armed — and an evening prepared
 *   the next morning is not a feature.
 * - **Grow.** Capped, so a model having an enthusiastic afternoon cannot
 *   line up twenty actions off one sentence.
 */

/** A thing still to do, as the words that asked for it. */
export type Step = {
  /** The ability the model named. Kept for the harness and the screen. */
  tool: string;
  /** Their own words. This is what gets said back into the turn. */
  asked: string;
};

export type Plan = {
  steps: Step[];
  /** How many have been handed over. */
  at: number;
  /** When the sentence was said. */
  made: number;
  /**
   * What this sentence has already done, by `signature`. A step may never
   * repeat one of these, however the model quoted it.
   */
  done: string[];
};

/**
 * Four, so the five-part sentence this exists for finishes: the first action
 * runs in the turn itself and four wait. Past that it is not a request, it
 * is a model writing itself a to-do list.
 */
export const MOST_STEPS = 4;

/**
 * Eight minutes. Long enough for a step to need a press, be read back, and
 * be pressed; short enough that nothing from one conversation reaches the
 * next one.
 */
export const PLAN_LIFE_MS = 8 * 60_000;

/** Never set by a plan, whatever the model called the argument. */
const NEVER = new Set(['confirmed', 'draft', 'new_email']);

type Call = { name: string; args?: unknown };
type Known = { id: string; reads?: boolean };

/**
 * What is left of a turn's calls, as a plan, or null if nothing is.
 *
 * `rest` is everything the model asked for after the one the turn is about
 * to carry out. A call survives only if it names an ability that exists, is
 * allowed here, is not a pure read — the reads already ran inside the loop —
 * and quotes the words that asked for it. A step with no quote cannot be
 * replayed, and inventing one would be Grove putting words in their mouth.
 */
export function planFrom(
  rest: Call[],
  known: Known[],
  idFor: (name: string) => string | null,
  said = '',
  now = Date.now()
): Plan | null {
  const steps: Step[] = [];
  const seen = new Set<string>();
  for (const call of rest) {
    if (steps.length >= MOST_STEPS) break;
    const id = idFor(call.name);
    const ability = id ? known.find((a) => a.id === id) : null;
    if (!ability || ability.reads) continue;

    const args = (call.args ?? {}) as Record<string, unknown>;
    if (Object.keys(args).some((k) => NEVER.has(k.toLowerCase()))) {
      // A model that tried to confirm its own queue does not get a quieter
      // version of that; the step goes.
      continue;
    }
    const quoted = String(args.asked ?? '').trim();
    if (quoted.length < 3) continue;

    // Their words for *this* step rather than for the whole sentence. See
    // `wordsFor`: the model quotes the lot, and replaying the lot does the
    // first thing again instead of the next one.
    const asked = wordsFor(said, args, quoted);

    // The same action twice is one step — by what it does, not by how it was
    // quoted, since the quote is the part the model is careless with. A model
    // asked for five things sometimes names one of them twice, and doing it
    // twice is worse than not doing it at all when the thing is an order.
    const key = signature(ability.id, args);
    if (seen.has(key)) continue;
    seen.add(key);

    steps.push({ tool: ability.id, asked });
  }
  return steps.length ? { steps, at: 0, made: now, done: [] } : null;
}

/** The next thing to say back, or null if there is nothing left or it is stale. */
export function nextStep(plan: Plan | null, now = Date.now()): Step | null {
  if (!plan) return null;
  if (now - plan.made > PLAN_LIFE_MS) return null;
  return plan.steps[plan.at] ?? null;
}

/** Marks the current step handed over. */
export function advance(plan: Plan): Plan {
  return { ...plan, at: plan.at + 1 };
}

/** What is still owed, for the screen and for the model's own context. */
export function remaining(plan: Plan | null, now = Date.now()): Step[] {
  if (!plan || now - plan.made > PLAN_LIFE_MS) return [];
  return plan.steps.slice(plan.at);
}

/* --------------------------------------------------- their own words, narrowed */

/**
 * Which of their words asked for this one thing.
 *
 * `asked` is declared as "the words from their own sentence that asked for
 * this one", and the model fills it with **the whole sentence** — reliably,
 * on exactly the sentences this file exists for. Measured against the live
 * model with the real declarations: *"put gym at 7 and lunch at 12 and a
 * study block at 3 in my calendar today"* comes back as three correct
 * `calendar.add` calls (gym/7, lunch/12, study/3), and all three quote the
 * entire sentence.
 *
 * Replayed, that quote is the whole sentence said again — so the turn does
 * the **first** thing a second time and never reaches the other two. One
 * sentence asking for three events made two of the first one and none of the
 * rest, which from the outside is *"it created a ton of events at that
 * time"*.
 *
 * The arguments are the half the model gets right, so the words are found
 * from them: the sentence is cut into clauses, and the clause whose words
 * overlap this call's own arguments is the one that asked for it. Whole
 * words, never substrings — the rule this codebase keeps relearning.
 *
 * WHEN IT MAY NOT NARROW
 *
 * Cutting a sentence can cut something out of it, and the thing least
 * survivable is a message. *"Text Priya I'm three minutes late and I'll
 * bring the deck"* splits at "and", and either half is a text nobody wrote.
 * So a call carrying prose — any argument longer than four words — keeps the
 * whole sentence, and so does one whose arguments match no clause.
 *
 * The asymmetry is deliberate: a step left too wide repeats an action, which
 * `signature` below then refuses, and a step narrowed wrongly says words
 * nobody said, which nothing downstream can catch.
 */

/** Words that say nothing about which clause asked for something. */
const COMMON = new Set([
  'the', 'a', 'an', 'my', 'me', 'i', 'to', 'at', 'on', 'in', 'for', 'of', 'and', 'or',
  'then', 'also', 'it', 'that', 'this', 'please', 'can', 'could', 'you', 'your', 'is',
  'are', 'be', 'do', 'does', 'put', 'get', 'got', 'some', 'with', 'about', 'from',
  'into', 'up', 'am', 'pm', 'oclock', "o'clock", 'please', 'just', 'go', 'set',
]);

const partsOf = (text: string) =>
  text
    .toLowerCase()
    .split(/[^a-z0-9']+/)
    .filter((word) => word && !COMMON.has(word));

/**
 * A sentence cut where one request ends and the next begins.
 *
 * Over-cutting is cheap here — a clause that asked for nothing scores nothing
 * and is never chosen — and under-cutting is the whole bug, so "and", "then"
 * and a comma all count.
 */
export function clausesOf(sentence: string): string[] {
  return sentence
    .split(/[,;]|\s+(?:and then|and also|and|then|also|plus)\s+/i)
    .map((part) => part.trim().replace(/^[-–—\s]+|[-–—\s]+$/g, ''))
    .filter(Boolean);
}

/** The arguments a step is actually about: not the quote, not a confirmation. */
const ownArgs = (args: Record<string, unknown>) =>
  Object.entries(args)
    .filter(([name]) => name.toLowerCase() !== 'asked' && !NEVER.has(name.toLowerCase()))
    .map(([, value]) => String(value ?? '').trim())
    .filter(Boolean);

export function wordsFor(sentence: string, args: Record<string, unknown>, quoted: string): string {
  const whole = (quoted || sentence).trim();
  const said = sentence.trim();
  if (!said) return whole;
  const values = ownArgs(args);
  // Prose. Cutting it is how a half-written text gets sent.
  if (values.some((value) => value.split(/\s+/).length > 4)) return whole;

  const want = new Set(values.flatMap(partsOf));
  if (want.size === 0) return whole;

  const clauses = clausesOf(said);
  if (clauses.length < 2) return whole;

  let best = '';
  let most = 0;
  for (const clause of clauses) {
    const have = new Set(partsOf(clause));
    let hit = 0;
    for (const word of want) if (have.has(word)) hit += 1;
    if (hit > most) {
      most = hit;
      best = clause;
    }
  }
  // Two words at least: "at 3" on its own is not a request, it is a fragment,
  // and replaying it asks the model to guess what it is about.
  return most > 0 && best.split(/\s+/).length >= 2 ? best : whole;
}

/* ------------------------------------------------------------ done once */

/**
 * What an action *is*, so one sentence can never do it twice.
 *
 * The narrowing above is the fix; this is the guarantee. A step that could
 * not be narrowed still carries the whole sentence, and replaying the whole
 * sentence proposes the first action again — so the thing that stops a
 * second identical event is not a quote, it is a record of what this
 * sentence has already done.
 *
 * The quote is left out on purpose: two calls that differ only in how the
 * model quoted them are the same action. `confirmed` and the rest are left
 * out because an action and its confirmed re-run are also the same action.
 * Anything the person genuinely asked for twice differs in its arguments —
 * "gym at 7 and gym at 9" is two events — so the record never swallows one.
 *
 * Within one sentence only. Saying "add gym at 7" twice, in two sentences, is
 * somebody who meant it.
 */
export function signature(tool: string, args: Record<string, unknown>): string {
  const fields = Object.entries(args)
    .filter(([name]) => name.toLowerCase() !== 'asked' && !NEVER.has(name.toLowerCase()))
    .map(([name, value]) => [name.toLowerCase(), String(value ?? '').trim().toLowerCase()] as const)
    .filter(([, value]) => value)
    .sort((one, two) => (one[0] < two[0] ? -1 : one[0] > two[0] ? 1 : 0))
    .map(([name, value]) => `${name}=${value}`);
  return `${tool}(${fields.join('&')})`;
}

/** Whether this sentence has already done exactly this. */
export function alreadyDone(held: Plan | null, sig: string): boolean {
  return Boolean(held?.done?.includes(sig));
}

/** Records it, so the steps after it cannot do it again. */
export function record(held: Plan, sig: string): Plan {
  return held.done.includes(sig) ? held : { ...held, done: [...held.done, sig] };
}
