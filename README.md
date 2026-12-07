# Grove

**A voice agent you wear.** Press a ring, say a sentence, and Grove answers into
a pair of Bluetooth glasses: it reads your mail, books the calendar, writes the
document, plays the song, or drives your Mac to do the rest. The phone stays in
your pocket.

Built solo. ~30k lines of TypeScript (React Native / Expo), ~10k lines of Swift
for the macOS companion and a native iOS audio module, 220 commits, and a
667-check verification harness that runs the real modules.

| | |
|---|---|
| **Phone** | Expo SDK 54, React Native, TypeScript, a local Swift module (`modules/grove-remote`) |
| **Mac** | Native Swift menu-bar/notch app, AppleScript and Chrome automation, an AES-GCM vault |
| **Model** | Gemini through one provider file, with tool calling, search grounding and prompt caching |
| **Google** | Gmail, Calendar, Docs, Drive, Contacts, called directly from the phone over PKCE OAuth |
| **Link** | Supabase Realtime broadcast between phone and Mac, no server of our own |

---

## What makes it interesting

**The model proposes; code decides.** Every ability is a typed function the
model can call, several at once. Reads run inside the loop; anything that sends,
books, buys or deletes comes back unrun and needs a physical press to confirm.
The harness proves the model can never supply that confirmation itself.

**It works around iOS, not against it.** No third-party app can receive a
Bluetooth ring's key presses in the background. So Grove holds an audio session
and becomes the system's "now playing" app, and a cheap ring that pairs as a
media remote reaches it locked and pocketed. The glasses are just a headset: there
is no Bluetooth code in the app, on purpose.

**One sentence, several jobs.** "Check my calendar, order dinner, finish the deck
on my Mac and email it to Priya" is split into steps, each replayed in the
person's own words so every safeguard runs again for each one.

**Memory that matters to the question.** Forty facts in every prompt, a searched
long-term memory of people, projects and dated episodes, and a rarity-weighted
(BM25-style) selector that surfaces only what bears on the sentence. Encrypted at
rest with a device-only key.

**An interruption budget.** Grove speaks first only when you would regret not
being told: leave now, the meeting starts in five minutes. It scores cost of
missing, confidence and perishability, spends at most three interruptions a day,
and can never ration a leave-by warning.

**Measured, not guessed.** Splitting the stable system prompt from the per-turn
context moved 84% of each request into Gemini's implicit cache and cut model
cost from $2.86 to $1.19 per user per month at 60 turns a day.

**The Mac is its hands.** A notch app that drives the person's own signed-in
Chrome with a read → decide → act → verify loop, a separate checker that must
agree a job is done, learned per-site routes, and hand-offs to ChatGPT, Gemini
or Claude Code when a job needs a bigger model.

---

## Architecture

```
ring / ⌘K ─▶ listen.ts ─▶ brain.ts (tool loop) ─────────────────▶ speak.ts
                              │
             ┌────────────────┼──────────────────────┐
         tools.ts        memory.ts / life.ts      plan.ts
     typed abilities     facts, entities,       multi-step
      (reads run,         episodes, goals       sentences
     acts confirm)            │
             │           bearing.ts
   ┌─────────┼───────────┬──────────────┐
 google.ts  device     lightModel.ts   mac.ts ──▶ Grove for Mac
 Gmail,     calendar,  every model     (Supabase   Agent.swift: Chrome,
 Calendar,  reminders, call, one       Realtime)   native apps, delegates
 Docs       music      provider
```

| Where | What |
|---|---|
| `src/lib/brain.ts`, `tools.ts` | A turn: the tool loop, abilities, confirmation |
| `src/lib/memory.ts`, `life.ts`, `consolidate.ts`, `bearing.ts` | Short and long memory, batch consolidation, relevance |
| `src/lib/attention.ts`, `interrupt.ts` | Speaking first, and the budget that limits it |
| `src/lib/offers.ts`, `plan.ts`, `closing.ts` | Offering the next step, multi-step plans, "that's all" |
| `src/lib/vault.ts` | AES-256 at rest, key in the Keychain, this device only |
| `modules/grove-remote` | Swift: audio session, remote commands, synthesised chimes |
| `mac/Sources/Grove` | The Mac app: notch UI, browser agent, link, vault |
| `scripts/verify.js` | 667 checks that run the real modules |

`AGENTS.md` is the long-form design record: every rule, why it exists, and the
bug that taught it.

---

## Running it

```bash
nvm use                  # Node 20
npm install
cp .env.example .env     # Gemini key and Google iOS OAuth client id
npm run set-key          # stores the model key in the Keychain
npm run verify           # the harness
npm start
```

Grove is a development build (`eas build --profile development --platform ios`).
In Expo Go it runs in a reduced mode: typing works, listening and the ring do not.
Every native dependency is probed at runtime, so every screen still bundles
without a device build.

The Mac app builds with the command-line tools alone: `mac/build.sh --run`.

```bash
npx tsc --noEmit && npx expo lint && npm run verify
```

---

## Honest limits

- iOS cannot wake a force-quit app, so the ring works backgrounded and locked,
  never after a force-quit.
- The audio session is kept alive by rendering silence. Fine for TestFlight; the
  first thing to argue for or replace before an App Store submission.
- The model key is bundled for a personal build and belongs behind a server
  before Grove reaches anyone else. Everything outside `lightModel.ts` is
  provider-agnostic, so that move is one file.
