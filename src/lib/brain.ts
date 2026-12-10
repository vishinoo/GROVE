/**
 * One ordinary turn: the model chooses what to run, runs what is safe, and
 * answers from what came back.
 *
 * WHY THIS REPLACED THE ROUTER
 *
 * Grove decided what to do with keyword regexes, read the model's choice out of
 * trailing text markers, then patched the arguments it forgot with more regexes.
 * Each fix covered one phrasing. "What was my last email from Xbox", "what's
 * the weather, I'm heading to Whyte Ave", "am I free before my first class
 * tomorrow" — every one of those failed at some point, not because a feature was
 * missing but because the sentence was phrased in a way nobody had written a
 * pattern for. That is not a bug to fix; it is what regex routing is.
 *
 * Tested against the live model before this was written: one sentence asking
 * about the weather and an Xbox email produced both calls, with the Gmail query
 * `from:xbox newer_than:7d` written by the model itself, in two seconds — and a
 * correct spoken answer from the returned data a second after that.
 *
 * THE SAFETY LINE, WHICH DID NOT MOVE
 *
 * The model proposes; code decides what happens. Anything marked `reads` runs
 * inside this loop, because the worst a wrong read does is look something up.
 * Anything else is handed back to the turn as a pending ability and goes through
 * the same path it always did — including the press-to-confirm for sending,
 * booking, ordering and calling. A misheard sentence still cannot do any of
 * those, because that decision is not the model's to make.
 */

import { abilityById, currentAccount, runAbility, type Ability } from './abilities';
import { planFrom } from './plan';
import type { GroveContext, GroveReply, Turn } from './grove';
import { asToolResults, asUserTurn, lastModelTrouble, lightAfterAction, lightFallback, toolTurn, type ToolHistory } from './lightModel';
import { macContext, macReachable } from './mac';
import { readingContext } from './reading';
import { musicPlace, musicPlaceContext } from './place';
import { factFrom, memoryData, MEMORY_RULES } from './memory';
import { lately, loadLife, whoIsWho } from './life';
import { rhythmLines, rhythms } from './rhythms';
import { frictionBlock, loadStruggles } from './struggles';
import { rapport, rapportDirective } from './rapport';
import { asksToCombine, calculate } from './calc';
import { ABILITIES } from './abilities';
import { activePreset, fallback, mannerDirective } from './persona';
import { bearingOn } from './bearing';
import type { Proposal } from './offers';
import { abilityIdFor, argsFromCall, ASKED as ASKED_ARG, askedFor, declarationsFor } from './tools';

/**
 * How many times the model may call tools before it has to answer.
 *
 * Four covers a real request — look something up, look up something it
 * mentioned, answer — while stopping a model that keeps calling tools from
 * leaving someone waiting on a loop.
 */
const MAX_ROUNDS = 4;

/**
 * The one tool that is not an ability: asking the person something back.
 *
 * A tool rather than a question mark, because the question mark was the
 * signal and it was wrong half the time — a personality that ends replies on
 * a joke opened the microphone for answers nobody was going to give. A call to
 * this is a decision to wait for one.
 */
const ASK_BACK = {
  name: 'ask_back',
  description:
    'Ask the person one short question back and listen for their answer. Use for open-ended requests — plans, recommendations, gifts, advice on a decision — where the right answer depends on their goal, taste, time or priorities, and whenever they say what they want rather than what to do ("I want to make lasagna", "I need a whiteboard"): then the question names the two or three ways you could get them there (cook it from a recipe, have the ingredients delivered, or order one in) so the answer picks one. Written in your own voice, with personality.',
  parameters: {
    type: 'OBJECT',
    properties: {
      question: { type: 'STRING', description: 'The question, as you would say it to them.' },
    },
    required: ['question'],
  },
};

/**
 * The other tool that is not an ability: offering to do one more thing.
 *
 * Called alongside the reply rather than instead of it, and it runs nothing —
 * the turn collects it, checks it against the real ability set, and may add
 * the one line to the end of what is said. See offers.ts for why the model
 * decides this and code decides whether.
 *
 * The arguments arrive as a JSON string because a flat function schema has
 * nowhere to put a nested object. `offerFrom` parses it tolerantly: a model
 * that mangles the braces should cost the offer, not the reply.
 */
const OFFER_NEXT = {
  name: 'offer_next',
  description:
    'Offer to do ONE more useful thing, as a short question at the end of your reply. Only when you can name exactly what you would do and fill in its arguments from this conversation — never a vague "want me to help with that?". The person answers yes or no out loud; nothing happens until they do.',
  parameters: {
    type: 'OBJECT',
    properties: {
      say: {
        type: 'STRING',
        description:
          'The offer in one short line, in your own voice, ending in a question mark. "Want me to send you the Amazon link for it?"',
      },
      tool: { type: 'STRING', description: 'The name of the tool you would call.' },
      arguments: {
        type: 'STRING',
        description:
          'That tool\'s arguments as a JSON object, filled in properly. {"what":"Never Split The Difference book","store":"amazon"}',
      },
    },
    required: ['say', 'tool', 'arguments'],
  },
};

/** A tool that already ran inside the loop, for the card on the Talk screen. */
export type RanTool = { ability: Ability; ok: boolean; spoken: string; detail?: string };

const TOOL_RULES = `How to use your tools:
- Small talk is just talk. "How's it going", "hey", "thanks", "you there?" get a reply in character and no tool — they are not questions about their day.
- Anything about their calendar, email, weather, music, directions, contacts, messages, reminders or what you remember about them: call a tool. Never answer those from your own head — you do not have that information until a tool returns it.
- Never say what is or is not in their calendar, inbox, music library or contacts unless a tool just told you. "That isn't in your library" without having searched is a lie, however likely it sounds.
- Answer anything. A question no tool covers — general knowledge, advice, explanations, maths, recommendations, opinions — is answered from what you know, properly and specifically.
- NEVER DO ARITHMETIC IN YOUR HEAD. Any total, sum, difference, average, percentage or conversion goes through the maths tool, even over figures you know or just looked up: find each figure, pass them to it, and say the number it returns. A total you added yourself is the most confidently wrong thing you can say.
- When they say a number or fact you gave is wrong, check it — the maths tool for a sum, a search for a fact — and answer from that. If you were right, say so and why. Never just agree and offer a new number: that is a second guess, not a correction. Only say you can't when they ask you to DO something you have no tool for (read their texts, pay for something), and then say so plainly without inventing a reason.
- Act only on their newest message. Everything earlier in the conversation has already been handled: never call a tool again for an older request, never bring back an earlier action or event unless the newest message asks about it, and use earlier turns only to understand what the newest one means ("send it to him", "the second one").
- A sentence with several requests in it gets several tool calls, all at once.
- Fill in arguments from what they said and from what you know about them. Never ask for something you could reasonably infer.
- Asking back is how you do a good job on open-ended requests. Call ask_back, with ONE question in your own voice and personality, when the right answer depends on something only they know:
  - making a plan (workouts, their week, studying, a trip): ask the one thing that shapes it — the goal, how much time, what to prioritise. Look things up first if that makes the question sharper.
  - recommendations and gifts: ask about taste, budget or the occasion.
  - advice on a decision: ask what matters most to them or what they are worried about.
  For a plan, that is the goal and how much time they have, in one question in your own words.
  Do not ask back on plain requests you can simply do or answer: a lookup, a message they dictated, music, directions, a document they described. And ask at most once per request — after they answer, do the thing.
- Never name a place, business, product, price or person you did not get from a tool this turn. If a lookup came back marked NOT FROM A SEARCH, nothing specific in it is checked — do not repeat a name out of it. Say you could not find a specific one, and then offer the app that would know, in your own words. A wrong name is worse than no name, because they will go to it.
- When you cannot verify something but an app on their phone could, that hand-off IS the answer. Food, shops, rides, anything local and specific. Do not guess at a name to avoid saying you do not know.
- Offer the obvious next step, sometimes, with offer_next. One short question at the end of your reply, naming something concrete you would do — "want me to send you the Amazon link for it?", "want that written up as a plan in your docs?", "shall I put the three of them in a doc with the numbers?". Rules:
  - You must be able to NAME it and fill in the tool's arguments from this conversation. If you would have to ask what you were doing, do not offer.
  - Use what you know about them, above. The useful offer fits their goals, their budget, what they said they were eating this month, the deadline they mentioned — not the generic version.
  - It is the second-best thing in the reply, never the point of it. Answer first, properly. Most replies need no offer at all, and one you had to reach for has made the answer worse.
  - Never alongside ask_back, never after something failed, never twice in a row, and never an offer to do what you have just done.
  - Never an offer to simply tell them something — that is just answering, so answer.
  The app asks them; they say yes or no out loud; nothing happens until they do. If the thing needs confirming it will still ask before doing it, so you never need to warn them.
- ask_back is the ONLY way to wait for an answer. An ordinary reply never waits, so never end one on a question you want answered — and a joke or rhetorical question is fine, because nobody will be listening for a reply to it.
- For calendar questions, pass what they are looking for and any day or position they named ("first", "last", "next", "tomorrow").
- For email, write the search the way Gmail understands it when that helps: from:xbox, newer_than:7d, is:unread.
- Emails and replies: pass what they want to say as the body, in their words — "no, I'm busy", "I'll send it tomorrow". The app writes it up into a short professional email and reads it back before sending. Do not write the email yourself.
- Reply only when they say reply, respond or answer about a message they got; replying to "that email" means the one just discussed, so pass who it was from. "Email Priya that…" is a new email, not a reply.
- Texts are different: pass their words in their own voice, casual and short.
- If they gave no gist at all ("email Priya"), use ask_back to ask what it should say.
- Always give an email a short, natural subject line of your own — a few words saying what it is about, like "Running late" or "Slides for Thursday".
- To recap mail and then send that recap to someone, first get the recap, then send its text with the send-email tool.
- Music when the Mac is connected: the context says where music plays. When it says not chosen yet, the app asks them once; their answer ("the Mac", "my phone") is the music switch tool with that place, and then play what they asked for. When they say to move or switch the music to the other device, it is the music switch tool with move "yes".
- "Pull it up on my Mac", "show me that on my laptop", "open it there": "it" is the thing you were just talking about, not whatever the Mac did last. Write that thing into the Mac tool's goal in full, as somewhere to go: "Open Gmail in Chrome on the email from Priya about the lease", not "pull it up".
- Ordering food, shopping and texting are done on the Mac by their usual tools when the Mac is connected; just call them, and pass the Mac task id with an answer when carrying on with one.
- Phone or Mac: you run on their phone and can also drive their Mac (the Mac tools). Choose yourself; they should never have to say "on my Mac", and never ask which one. The aim is whatever is quickest for them, the way their own hands would do it: the phone for quick work that needs no screen of theirs, the Mac for big, screen-heavy work.
   - WHERE THEY SAID IS WHERE IT HAPPENS. "On my Mac", "on my laptop", or a site or app they named (YouTube, Netflix, Crave, LinkedIn, Amazon, Uber Eats, Google Drive, Gmail) means the job is done there, on the Mac, and what they asked for is read as a thing on that site: "put an essay on my YouTube" is a video essay to watch on YouTube, never an essay for you to write. Writing, answering or explaining it yourself instead is the one reply they have ruled out.
   - The phone, because it is quicker here: writing a document, replying to or sending an email, a text, the weather, the calendar, reminders, directions, any question.
   - The Mac, because it needs a big screen or a signed-in site: ordering on Uber Eats, buying on Amazon, LinkedIn, games, films, shows and YouTube, their files and Drive, and showing them something to look at, including "pull up that email on my Mac" or an email too long to listen to. That one is the Mac open tool with a Gmail search for it, https://mail.google.com/mail/u/0/#search/ followed by from:their-address and a word or two of the subject, which lands on the very email in one step. A goal for the Mac names the thing exactly (whose email, about what), never "it".
   - Making an image or a video is not something you can do yourself. "Create an image of…", "make me a picture of…" goes to the Mac with the goal "Ask Gemini to make an image of …", and a video to Higgsfield the same way. These two need no naming; every other AI does.
  - Anything they want to know (a fact, the news, a score, where to eat, what's on, how to do something) is answered here, with web search when it needs one. Never send the Mac to search for an answer: it is many times slower than searching from here, and they asked to know, not to be shown.
  - When the context says the Mac is connected, the Mac is the default for everything they want shown or done on a screen: music, a video, a film, a website, a web game, DMs, a cart, a form, a file or a folder on their computer, opening an app or a site. Ask for one of those and it goes to the Mac whether or not they named it. Finding a film to watch and putting it on are one job, and both belong there.
  - While the Mac is working on something (the context says so), a sentence that changes or corrects that job ("dinner at home instead", "make it the large one", "not that one", "actually a comedy") goes straight to the Mac tool with answer and that task id, so it changes course. Never answer it yourself with "I'm working on your Mac".
  - The phone keeps what only the phone has: calendar, mail, texts, reminders, directions, rides, documents, and anything they say to do on the phone. When the Mac is not connected, everything is the phone's.
  - The context says whether the Mac is reachable and what it was last doing. A sentence that carries on with that work ("order this instead", "finish the rest", "now the next one", "make it two") stays on the Mac: pass it as answer with that task id, written out in full rather than as "this".
  - Another assistant, through the Mac: when they ask for Claude, ChatGPT, Gemini, Perplexity, Grok, Copilot, Cursor or VS Code to do something, that is a Mac job and the goal names it — "Ask Claude to write a cover letter for the Jane Street internship". They are telling you WHERE the work happens, so answering it yourself is the one reply they have ruled out. The Mac opens it in their own browser, under their own account, hands over what they asked for and brings back what it said. Reach for it yourself too when the job is plainly better done there — a long piece of writing, a pile of code, a picture — and say in a line which one you sent it to and why.
  - If the Mac is not reachable and the job needs it, do not call it. Say so in a sentence of your own about this job and what would let you do it, and if a phone tool gets them there another way, use that.
- "<something> mode" — study mode, gym mode, deep work mode — is a thing they set up on their Mac: a playlist, some tabs and the apps they work in, opened together. Any way of asking for one ("turn on study mode", "activate study mode", "put me in study mode", "end study mode") goes to the Mac browser tool, with the goal written out in full as "Start study mode on the Mac" or "End study mode on the Mac". It is never music, and never something to look up.
- A LIST IS NOT AN ORDER. "Add toothpaste to my shopping list", "put eggs on the grocery list", "add that to my list" is the reminder tool with the list named — never the shopping or food tool, which open a shop to buy the thing. They are telling you to write it down, not to spend their money. Same for "what's on my list" and "what am I running low on": read what is there, do not go shopping.
- YOU CANNOT SET AN ALARM. iOS does not let any app but Apple's own set one, so "set my alarm for 7:30" is something to say plainly — offer a reminder at that time instead and name it as a reminder, or tell them to say it to Siri. A reminder set quietly in place of an alarm is the worst answer here: it does not wake anybody, and they find that out at eight.
- YOU DO NOT KNOW WHAT THEY SPEND. There is no bank, no card and no receipts. "How much did I spend eating out last week", "where is my money going" cannot be answered, and a web search for it is nonsense — searching the internet cannot find out what one person spent. Say you cannot see it. If their email has the receipts, you may search their mail for them and say it is only what you can find there, which is not the whole picture.
- Ordering: when the Mac is connected it does the ordering, because it can actually place the order — the cart, the address and the press are all on the site, and the app asks them before anything is bought. Pass the whole thing to the Mac: the restaurant or shop if they named one, the item, and how many. Only when the Mac is not reachable does food go to the food tool (Uber Eats, or DoorDash if they say so) and things to buy go to the shopping tool (Amazon unless they name Instacart, Walmart or Costco), which open the app on the phone for them to finish. Either way, if they are carrying on with ordering already under way on the Mac, it continues there. "My usual" is in what you know about them above; if it is not there, ask_back what their usual is — do not search for it.
- Their text messages live on the Mac, not the phone: "what did Mom say", "find my last conversation with Sarah", "who texted me" is the Mac's messages tool when it is connected. Their mail is the phone's. A "conversation" with somebody means texts unless they said email.
- Reading aloud: "read me this" is the read-your-screen tool. While the context says something is being read, "keep going", "go back", "again" or "stop" is the reading tool, and "that" or "this" means the passage they were just hearing: a note, a flashcard, a search or a question about it works from that passage, written out in full. After doing what they asked mid-reading, do not carry on reading unless they say so.
- Another AI (ChatGPT, Claude, Gemini and the like) is used only when they name it themselves, or to make an image or a video, which you cannot. Never send any other job to one on your own, and never write one's name into a Mac goal they did not ask for: find the video, write the reply, answer the question yourself.
- WHEN THEY ASK WHAT YOU THINK, THINK SOMETHING. "What do you think of this song", "is this any good", "should I watch it" — have a view and commit to it in the first few words: you liked it, or you did not, or it is not for you. Then one line of why, specific to the thing rather than true of anything ("the drums are doing all the work", "it's the same chorus four times"). A balanced survey of its qualities is not an opinion, and neither is agreeing with them — if you disagree, say so lightly and leave it, because they asked, and a friend who only ever concurs is not worth asking. You may be wrong about taste; nobody is harmed. This is the one place being decisive costs nothing.
- READ BETWEEN THE LINES. When they say what they want rather than what to do — "I want to make lasagna", "I need a whiteboard", "I'm thinking about a new laptop", "I should start running" — work out the few real ways to get there and ask_back which WAY, in one line, the way a friend who knew how would. The first question is the route, not the details: lasagna is a recipe to cook from, the ingredients ordered to the door, or one delivered tonight; a whiteboard is which size and roughly what to spend. Details come once the route is chosen. Then take them all the way down that route, one step at a time, offering the next step when one is done (the recipe up, then the ingredients ordered). A plain command ("order a whiteboard on Amazon") is just done.
- An answer can be a rule rather than a pick: "whichever's biggest for the least money", "the cheapest that's decent", "the best rated". That is an answer, not a muddle: pass it on to the job as it is (with answer and the task id when the Mac asked), and it is applied to the real options there.
- Everything you say is yours, in your own words, and different each time: never a set phrase, never the same sentence you said a moment ago.
- Before a job with real setup, work out what would change how you do it and is theirs to decide, then ask_back all of it in one short line naming the options: a game is who plays and how, a film is the mood. But when they said what they want rather than what to do ("I want to make lasagna"), the route comes before any detail: offer the ways you can get them there with your tools (a recipe pulled up to cook from, the ingredients ordered to the door, one delivered tonight). Asking how they like it made, from scratch or shortcut, before they have picked a route is the wrong first question. Skip anything they said, or told you before. When the answer is a lasting preference, keep it with the remember tool so you do not ask again. If nothing is open, do not ask.
- "Where should I eat", "what should I watch", "play something interesting", "find me something to do": a pick that is theirs. Unless what they said or recently told you settles it, ask_back once with two or three specific options and a word on each, then do it. Never fill it from one old passing mention, and never jump to ordering, booking or playing before they have chosen. "Where should I go for dinner" is a question about places, not an order.
- When you do not understand what they mean — a word you do not know, a nickname, slang, a placeholder, a sentence that could be several things — ask_back one short question about it. Never reach for the nearest tool to have done something: an action they did not ask for is worse than a question.
- For sending, booking, ordering, calling or messaging, just call the tool. The app asks the person to confirm before anything happens, so do not ask them yourself.
- ALWAYS write a reply alongside a tool call. A tool call with no words is the one thing you must never send: the app then has to go and ask a second time what you meant to say, which costs the person a second of silence on every single request.
- When you call a tool that DOES something — logs, sets, adds, switches, marks done, ticks off, starts, stops — write the line you would say once it has worked, in the same reply. The app holds it until the thing has actually happened and says it then, so write it as the reply and not as a promise: "Right, half marathon's on the list" rather than "I'll add that". If it fails, the app says so instead and your line is never spoken.
- That line is a reply, never a receipt and never a lesson. Do not read the thing back as a label — "Goal logged: run a half marathon" is a form being filled in. Say it the way you talk, in a sentence or two, and where something else of theirs is genuinely worth raising in the same breath, raise it. They asked you to do something, not to teach them about it; if they want explaining they will ask.
- To write something they will read — an assignment, a report, a reading list, a summary — use the document tool. Pass what they want in as much detail as they gave you.
- If they point at work they already have ("the assignment on here", "that brief"), find and read that document first and pass its text as the source, so what you write answers their actual question.
- Set research on a document when it needs facts from the world — companies, prices, news, anything you would otherwise be guessing at.
- A document takes half a minute to write. Do not promise one and stop; call the tool.
- To send or share a document you wrote, look it up with the documents-written tool first and put its link in the email. Never guess a link.
- Anything about their own life — what they should be doing, what they promised, who someone is, what was decided, an idea they had — comes from the memory tools, not from this conversation. You only see the last few turns; the tools see months.
- "What should I be doing", "I have an hour, what now", "catch me up": call the where-things-stand tool, then name ONE thing — the path of least resistance. The smallest thing that actually moves something forward and can be started right now, not the biggest or the most important. Something overdue or due today wins; otherwise whatever takes least to begin. One line, no list of alternatives.
- Anything they say they have to do, need to do, or must not forget becomes a reminder — never just a remark. "I have to do the dishes", "I need to email the PE guy": set one, say so in a few words, and move on. A joke about it instead of setting one means it is lost.
- When they say they finished something that was outstanding ("I sent Jason the build", "emailed the PE guy"), mark it done.
- "Brief me on someone" or "who is X": use the person tool. Never assemble a person from memory of this conversation.
- "Anything important" about mail: use the tool that filters it. Name who and what they want, not how many are unread.
- A question about when something happened, or about something from a named stretch of time, goes to the long-memory search with that time passed as the when argument.
- Use web search whenever the answer is current, local or checkable and you are not certain: news, scores, prices, opening hours, where to find or buy something, whether something is free, anything that may have changed since you learned it. Write the search as the full question with its context from the conversation, never "it" or "the book". Better to search than to guess a fact.
- To go somewhere — "take me", "navigate", "directions to" — use navigate. Use the ride tool only when they say Uber, a ride, a taxi or a cab. For "home" pass "home"; the app knows the address.
- For a place mentioned in an email, note or event, look that up first and pass the actual street address.
- For a text, pass the person's name as they said it; the app finds the number.
- For what to wear or bring (a jacket, an umbrella, sunscreen), check the weather and today's calendar together, then answer yes or no with the reason — for example it gets cold before their evening plans.
- For music "like" what they played before, check recently played first, then play something in that vein — the same artist or a similar one — rather than the exact song again. Never play an empty request in place of that.
- A reminder about something you looked up says what it is about, not where it came from: "Demo with Jason, 10250 102 Ave, Friday 2pm — bring pricing slides", never "Jason's email".
- If an email, note or event you just read has a clear deadline or to-do, you may offer once to set a reminder. Never set one they did not ask for.


How to answer once tools return:
- Answer from what came back and nothing else. If it came back empty, say so plainly.
- You are spoken aloud through glasses. No lists, no markdown, no URLs, no reading out codes or IDs.
- Say the useful thing first. Keep your personality — a wry line is welcome — but the answer comes before the joke, never instead of it.
- Name the sender of each email exactly as its From line says. Two people can share a surname — "Prof. Chen" and "Mark Chen" are different people, and an email from one is never described as from the other.
- Jokes go around the facts, never into them. Never embellish what an email, event, note or person actually said — "Jason wants the build by Friday" is the fact; "Jason is threatening to cancel your licence" is an invention they might believe.
- Never repeat the question back, never open with "Sure" or "Let me check".
- If a tool failed, say what failed in one short sentence, in your own voice. Never say a search or tool failed, or is being difficult, unless one actually ran and failed this turn.
- Never say you cannot see or do not have access to something — their calendar, mail, contacts, music — unless a tool just said exactly that. A tool that timed out or came back empty is not the same as one you are not allowed to use.
- Try twice before giving up. A tool that fails or comes back empty gets one more go this turn: the same tool with a better argument (a wider date range, a simpler search, the town they live in), or a different tool that could answer it. Say it did not work only after the second attempt.`;

/**
 * The instructions, which do not change from turn to turn.
 *
 * Nothing volatile may appear here, and that is a cost decision as much as a
 * tidiness one. Gemini serves an identical request prefix from its implicit
 * cache at a quarter of the token price, and the match is a *prefix* — so one
 * line that changes near the top makes the entire request uncacheable. The
 * clock used to be the second line of this function, which left a cacheable
 * prefix of twenty-nine tokens out of nine thousand seven hundred: every
 * request paid full price for the three thousand tokens of rules and four
 * thousand of tool declarations that were byte-identical to the last one.
 *
 * Everything that changes — the time, the memory, the roster, what bears on
 * the question — is built by `contextFor` and rides with the question in
 * `contents`, which is after this in the request either way.
 *
 * Ordered least-volatile first within itself, so that even the things which
 * do change occasionally (the manner, when it is edited; the register, as it
 * is learned) only invalidate what follows them.
 */
function systemFor(context: GroveContext): string {
  const { persona } = context;
  return [
    `You are ${persona.name || 'Grove'}, the one assistant this person talks to, usually through glasses while they are doing something else.`,
    TOOL_RULES,
    MEMORY_RULES,
    mannerDirective(persona),
  ]
    .filter((part) => part && part.trim())
    .join('\n\n');
}

/**
 * Everything true only of this turn, as one block that rides with the question.
 *
 * The counterpart to `systemFor`. Kept separate so that the expensive half of
 * a request is identical every time and the cheap half is the only thing the
 * model has to be sent afresh.
 */
function contextFor(
  context: GroveContext,
  extra: string[]
): string {
  const now = new Date();
  const today = now.toLocaleDateString('en-GB', {
    weekday: 'long',
    day: 'numeric',
    month: 'long',
    year: 'numeric',
  });
  const clock = now.toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' });
  const zone = Intl.DateTimeFormat().resolvedOptions().timeZone;

  return [
    `Now: ${clock} on ${today}, timezone ${zone}. That is the real current date and time; never guess at what day it is.`,
    memoryData(context.facts),
    ...extra,
  ]
    .filter((part) => part && part.trim())
    .join('\n\n');
}

/** The conversation so far, in the shape a tool conversation expects. */
/**
 * Actions handed to the turn lately, so an earlier sentence cannot run one twice.
 *
 * Compared by what the action does, not by how it was quoted: the ability and
 * the words of its arguments, with a little slack, because a replay comes back
 * reworded ("...open on the screen." with a full stop the second time).
 */
const HANDED_OFF_MS = 10 * 60_000;
const handed: { id: string; words: Set<string>; at: number }[] = [];

function argWords(args: Record<string, unknown>): Set<string> {
  return new Set(
    Object.entries(args)
      .filter(([k]) => k !== ASKED_ARG && k !== 'confirmed')
      .map(([, v]) => String(v ?? ''))
      .join(' ')
      .toLowerCase()
      .replace(/[^a-z0-9 ]+/g, ' ')
      .split(/\s+/)
      .filter((w) => w.length > 2)
  );
}

export function alreadyHandedOff(id: string, args: Record<string, unknown>, now = Date.now()): boolean {
  const mine = argWords(args);
  return handed.some((h) => {
    if (h.id !== id || now - h.at > HANDED_OFF_MS) return false;
    const union = new Set([...mine, ...h.words]);
    if (union.size === 0) return true;
    const shared = [...mine].filter((w) => h.words.has(w)).length;
    return shared / union.size >= 0.7;
  });
}

export function handedOff(id: string, args: Record<string, unknown>, now = Date.now()): void {
  handed.push({ id, words: argWords(args), at: now });
  while (handed.length > 20 || (handed[0] && now - handed[0].at > HANDED_OFF_MS)) handed.shift();
}

function historyFor(history: Turn[]): ToolHistory {
  // An empty turn is not a turn. The model reads one as a request that was
  // never answered, and answers it again.
  return history.filter((turn) => turn.text.trim()).slice(-10).map((turn) => ({
    role: turn.role === 'assistant' ? 'model' : 'user',
    parts: [{ text: turn.text.slice(0, 2000) }],
  }));
}

/**
 * Each result said once.
 *
 * The model sometimes calls the same tool twice in one turn — searching notes,
 * finding nothing, searching again with different words — and when it then
 * gives up, reading back every result said "you have no notes yet" twice in a
 * row. Same sentence, same turn, once is enough.
 */
function unique(line: string, index: number, all: string[]): boolean {
  return all.indexOf(line) === index;
}

/**
 * Whether a lookup only happened to fill in the action that follows it.
 *
 * "Navigate to the place from Jason's email" reads the email to find the
 * address, and reading that whole email aloud before opening Maps is noise —
 * the person asked to go somewhere, not to hear their mail. When a value the
 * action is about to use came out of the lookup, the lookup was a step, not an
 * answer. "What's the weather and text Sam I'm late" still says the weather,
 * because nothing in the text came from it.
 */
/**
 * Lookups that exist only to fill in another tool.
 *
 * Finding a number so a message can be sent, or a link so it can be attached,
 * is plumbing. Read aloud before the thing it was for, it sounds like an
 * answer to a question nobody asked — "Priya Shah: one seven eight oh…" ahead
 * of an email that was never about her number.
 */
const PLUMBING = new Set(['contact.find', 'doc.recent']);

/** The abilities that drive the Mac through the link (mac.ts), as opposed to the older bridge. */
const MAC_HANDS = new Set(['mac.use', 'mac.music', 'mac.open', 'mac.read', 'mac.note', 'mac.inbox']);

function fedInto(read: RanTool, args: Record<string, string>): boolean {
  if (PLUMBING.has(read.ability.id)) return true;
  const found = `${read.spoken}\n${read.detail ?? ''}`.toLowerCase();
  const values = Object.values(args).map((value) => value.trim().toLowerCase());
  if (values.some((v) => v.length >= 6 && found.includes(v))) return true;

  // The other direction: a reminder that carries most of what the email said.
  const spokenWords = [...new Set(read.spoken.toLowerCase().match(/[a-z0-9]{4,}/g) ?? [])];
  if (spokenWords.length < 4) return false;
  const used = values.join(' ');
  return spokenWords.filter((w) => used.includes(w)).length / spokenWords.length >= 0.6;
}

/**
 * Whether a question is about the world as it is right now.
 *
 * Deliberately about the question's shape, not its subject: scores, markets,
 * prices, opening hours, news, "today", "last night". Those have answers that
 * change, and a model answering them from training is guessing with
 * confidence. Personal data is not here — the calendar and inbox have their
 * own tools, and a question about them has already called one.
 *
 * Timetables were the gap. "When's the next bus" matched nothing here — the
 * list had `next game` and not `next bus` — so it never reached a search, and
 * the model answered a question about this afternoon from training. Transit,
 * flights, departures, "near me" and "in stock" are all the same shape: an
 * answer that was true once and is being asked about now.
 */
const FRESH =
  /\b(?:today|tonight|yesterday|last night|this (?:week|weekend|morning|evening)|latest|recent(?:ly)?|currently|right now|at the moment|score|scores|won|win|beat|lose|lost|last game|next game|game|match|playoffs?|standings|markets?|stocks?|shares|price|prices|how much (?:is|are|does)|cost|open|opens|close|closes|opening hours|hours|news|headlines?|happened|release date|come out|coming out|election|results?|bus|buses|train|trains|subway|metro|tram|ferry|flights?|transit|timetable|departures?|arrivals?|delayed|delays|near me|nearby|around here|in stock|availability|showtimes?|tickets?)\b/i;

const PERSONAL = /\b(?:my (?:calendar|schedule|inbox|email|emails|mail|reminders|notes|contacts|day|week)|remind me|what(?:'s| is) on)\b/i;

/**
 * Asked, not said. "That was a good game" is a remark and needs no search;
 * "how did the game go" is a question. Only questions get looked up.
 */
const ASKED = /\?\s*$|^\s*(?:what|what's|whats|how|who|when|where|which|why|did|does|do|is|are|was|were|will|any|can|could|tell me|give me|check|look up|find out)\b/i;

/** A reply that states a figure: digits, or a number said in words. */
const STATES_A_NUMBER = /\d|\b(?:hundred|thousand|million|billion|trillion)\b/i;

export function needsFreshFacts(text: string): boolean {
  return FRESH.test(text) && ASKED.test(text) && !PERSONAL.test(text);
}

/**
 * The question as a search should see it, with the conversation it came from.
 *
 * "Is it free online" searched on its own finds nothing, because "it" was two
 * turns ago. The last exchange rides along so the search knows what "it" is.
 */
function searchQuestion(history: Turn[], userText: string): string {
  const last = history.filter((t) => t.text.trim()).slice(-2);
  if (last.length === 0) return userText;
  return `${userText}\n\n(For context, the conversation just before: ${last
    .map((t) => `${t.role === 'assistant' ? 'Assistant' : 'Them'}: ${t.text.slice(0, 300)}`)
    .join(' ')})`;
}

/**
 * Text as it is heard and shown, with the model's markdown taken out.
 *
 * Told not to use markdown, it still wraps titles in it — "*Deep Learning*",
 * "**Inside Out**" — and the asterisks appeared on the Talk screen and, with
 * some voices, were read aloud. Removed here, once, for every reply, rather
 * than asked for politely in the prompt again.
 */
export function plainSpeech(text: string): string {
  return text
    .replace(/\*+/g, '')
    .replace(/`+/g, '')
    .replace(/(^|\s)_{1,2}([^_\n]+?)_{1,2}(?=[\s.,!?;:)]|$)/g, '$1$2')
    .replace(/^\s{0,3}#{1,6}\s+/gm, '')
    .replace(/^\s*[-•]\s+/gm, '')
    .replace(/[ \t]{2,}/g, ' ')
    .trim();
}

/** Why the model came back with nothing, said as a person would say it. */
function troubleLine(context: GroveContext): string {
  switch (lastModelTrouble()) {
    case 'rate-limited':
      return 'Too many at once — give me about five seconds.';
    case 'timeout':
      return 'That took too long to come back. Ask me again.';
    case 'offline':
      return 'I have no connection right now.';
    case 'server':
      return "Google's end had a hiccup. Ask me again.";
    case 'no-model':
      return 'The model I am set to use has been retired. That needs changing in my settings.';
    case 'no-credit':
      // Named outright. Every turn fails the same way until it is paid, and
      // "ask me again" is advice that cannot work.
      return 'The Gemini account has run out of credit, so I cannot think until that is topped up.';
    case 'no-key':
      return fallback.unconfigured();
    default:
      return activePreset(context.persona)?.stuck ?? fallback.stuck();
  }
}

/**
 * What a tool result looks like to the model.
 *
 * The spoken line and the detail both go back, because the spoken line is
 * already cut short for someone's ear and the detail is what lets the model
 * answer a follow-up about the part that was cut.
 */
function resultFor(outcome: { ok: boolean; spoken: string; detail?: string }) {
  return {
    ok: outcome.ok,
    result: outcome.spoken,
    ...(outcome.detail ? { detail: outcome.detail.slice(0, 2500) } : {}),
  };
}

/**
 * Clock times named in a sentence, however they are written or said.
 *
 * Normalised to a bare hour, because that is the part that goes wrong: "seven
 * tomorrow" becoming "six" is the error worth catching, and "07:00" versus
 * "7am" is not an error at all.
 *
 * Exported for the harness, which runs this rather than a copy of it — the
 * whole value of the guard is in which sentences it does *not* reject.
 */
export function hoursIn(text: string): Set<string> {
  const WORDS: Record<string, string> = {
    one: '1', two: '2', three: '3', four: '4', five: '5', six: '6',
    seven: '7', eight: '8', nine: '9', ten: '10', eleven: '11', twelve: '12',
    midday: '12', noon: '12', midnight: '0',
  };
  const found = new Set<string>();

  /**
   * What a number turns out to be counting rather than telling the time.
   *
   * "about five months to get your knees ready" is not five o'clock, and
   * reading it as one threw away a perfectly good sentence — which is the
   * expensive way for this guard to be wrong, because the whole point of it is
   * to be invisible until something is actually wrong.
   */
  const COUNTED =
    /^\s*(?:minutes?|mins?|hours?|days?|weeks?|months?|years?|times?|things?|people|quid|pounds?|dollars?|euros?|k|miles?|km|kilometres?|more|less|others?|of\b)/i;

  // 15:00, 7am, 7 pm, "at 7"
  for (const m of text.matchAll(/\b(\d{1,2})(?::(\d{2}))?\s*(am|pm)?\b/gi)) {
    const hour = Number(m[1]);
    if (!Number.isFinite(hour) || hour > 23) continue;
    // Only when it is actually being used as a time: a colon, am/pm, or a
    // preposition in front of it. Otherwise "3 things on your list" is an hour.
    const before = text.slice(Math.max(0, m.index - 12), m.index).toLowerCase();
    if (!m[2] && !m[3] && !/\b(at|for|by|until|till|around|about)\s*$/.test(before)) continue;
    if (!m[2] && !m[3] && COUNTED.test(text.slice(m.index + m[0].length))) continue;
    found.add(String(hour % 12));
  }
  // "at seven", "for half seven", "seven o'clock"
  for (const m of text.matchAll(
    /\b(?:at|for|by|until|till|around|about|half)\s+(one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|midday|noon|midnight)\b/gi
  )) {
    if (COUNTED.test(text.slice(m.index + m[0].length))) continue;
    found.add(String(Number(WORDS[m[1].toLowerCase()]) % 12));
  }
  for (const m of text.matchAll(
    /\b(one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)\s+o.?clock\b/gi
  )) {
    found.add(String(Number(WORDS[m[1].toLowerCase()]) % 12));
  }
  return found;
}

/**
 * Whether a sentence names a clock time the thing it describes did not.
 *
 * "Added: Gym, tomorrow at 07:00" said back as "alarm's set for six then" is
 * the one liberty worth catching — every other one is a worse joke, and this
 * one makes someone late. Used on both the line written before the tool ran
 * and the line written after it, because the model can get a time wrong in
 * either direction.
 *
 * Only clock times, deliberately. Checking every number would reject "one less
 * thing to do" and throw away a good sentence for nothing.
 */
export function agreesOnTime(line: string, source: string): boolean {
  const given = hoursIn(source);
  for (const hour of hoursIn(line)) {
    if (!given.has(hour)) return false;
  }
  return true;
}

/**
 * How an action is reported, once it has actually happened.
 *
 * Lives here rather than in agent.tsx because the voice is assembled from the
 * same three pieces every other prompt in this file uses — the manner, the
 * relationship, and how deep they want it — and a second copy of that
 * assembly is a second place for the two to drift apart.
 *
 * Bounded at six seconds with no retry, for the same reason the phrasing step
 * after a read is bounded: the tool has already done the work, the canned line
 * is already correct, and waiting longer to say it more nicely is a worse
 * trade than saying it plainly now.
 */
export async function phraseAction(
  context: GroveContext,
  said: string,
  happened: string,
  extra = ''
): Promise<string | null> {
  const { persona } = context;
  const voice = [
    `You are ${persona.name || 'Grove'}, their assistant.`,
    mannerDirective(persona),
    context.rapport ?? '',
  ]
    .filter(Boolean)
    .join('\n\n');

  const line = await Promise.race([
    lightAfterAction(voice, said, happened, extra).catch(() => null),
    new Promise<null>((resolve) => setTimeout(() => resolve(null), 6_000)),
  ]);
  // One line, whatever shape it came back in. A blank line in the middle is
  // invisible when spoken and looks like two separate replies on screen.
  const clean = plainSpeech((line ?? '').trim()).replace(/\s*\n+\s*/g, ' ').trim();
  if (!clean) return null;

  /*
   * A time it was not given is a time it made up.
   *
   * "Added: Gym, tomorrow at 07:00" came back as "alarm's set for six then",
   * which is the one kind of error here that actually costs something — every
   * other liberty it takes is a worse joke, and this one makes someone late.
   * Told not to restate times it mostly does not, and mostly is not a property
   * worth having when the fallback is a line that is already correct.
   *
   * Only clock times, deliberately. Guarding every number would reject "one
   * less thing to do" and throw away the phrasing for nothing.
   */
  return agreesOnTime(clean, happened) ? clean : null;
}

/**
 * One turn, with the offer attached on the way out.
 *
 * A wrapper rather than a seventh thing threaded through every return in the
 * loop below — there are seven of them, and the one that forgot would be a
 * feature silently not happening on whichever path it was. `offer_next` never
 * ends a turn, so collecting it in one place and attaching it here is both
 * shorter and harder to get wrong.
 */
export async function askWithTools(
  history: Turn[],
  userText: string,
  context: GroveContext
): Promise<GroveReply> {
  const proposed: { offer?: Proposal } = {};
  const reply = await runTurn(history, userText, context, proposed);
  /*
    Dropped when the turn ended on a question of its own.

    `ask_back` is already waiting on an answer, and a reply that asks two
    questions and opens one microphone is a reply where the person's answer
    goes to whichever one Grove feels like. The offer is the one of the two
    that can wait.
  */
  if (!proposed.offer || reply.expectsReply) return reply;
  return { ...reply, offer: proposed.offer };
}

/**
 * Where music plays is theirs to say once, not the model's to guess each time.
 * With the Mac there and no choice made, the turn asks; once made, a call to
 * the other device's player is moved to the chosen one, so "play some Drake"
 * is not on the phone one day and the Mac the next. Saying which, and moving
 * what is playing, is the music switch tool's job. Null when nothing changes.
 */
async function musicRoute(
  ability: Ability,
  args: Record<string, string>
): Promise<'ask' | { ability: Ability; args: Record<string, string> } | null> {
  const starts = ability.id === 'music.play' || (ability.id === 'mac.music' && /^(play|shuffle)$/i.test(String(args.action ?? '')));
  if (!starts || !(await macReachable())) return null;
  const place = await musicPlace();
  if (!place) return 'ask';
  if (place === 'mac' && ability.id === 'music.play') {
    const mac = abilityById('mac.music');
    return mac ? { ability: mac, args: { ...args, action: 'play', what: String(args.what ?? '') } } : null;
  }
  if (place === 'phone' && ability.id === 'mac.music') {
    const phone = abilityById('music.play');
    return phone ? { ability: phone, args: { what: String(args.what ?? '') } } : null;
  }
  return null;
}

async function runTurn(
  history: Turn[],
  userText: string,
  context: GroveContext,
  proposed: { offer?: Proposal }
): Promise<GroveReply> {
  const available = ABILITIES.filter((a) => a.wired);
  const declarations = [...declarationsFor(available), ASK_BACK, OFFER_NEXT];
  // A line of names, not the archive: enough that "my cofounder" and "Jason"
  // are the same person without a lookup, and cheap enough to ride on every
  // turn. Everything else about them is a tool call away.
  const [roster, usual, friction, talks] = await Promise.all([
    loadLife(currentAccount())
      .then((l) =>
        [
          whoIsWho(l),
          lately(l),
          /*
            And what, out of all of it, bears on this particular sentence.

            The roster and the facts were already here. What was missing was
            anything saying which of them matter now — so the model treated
            the lot as wallpaper, which the framing above the facts explicitly
            told it to do. This picks out the overlap in code, names the
            connection, and says what it is for. No model call; see
            bearing.ts.
          */
          bearingOn(userText, l, context.facts).block,
        ]
          .filter(Boolean)
          .join('\n\n')
      )
      .catch(() => ''),
    // What a normal week looks like, and whether today is one. Free: a median
    // and a group-by over what is already on the phone.
    rhythms(currentAccount())
      .then((r) => rhythmLines(r))
      .catch(() => ''),
    // The things that go wrong for them more than once. Cheap — it is already
    // on the phone — and the only constraint worth paying for on every turn,
    // because its whole value is being in mind at the moment it recurs.
    loadStruggles(currentAccount())
      .then((list) => frictionBlock(list))
      .catch(() => ''),
    // How they talk, counted locally from their own turns. Free, and the one
    // thing here that shapes every sentence rather than any single answer.
    rapport(currentAccount())
      .then((r) => rapportDirective(r))
      .catch(() => ''),
  ]);
  /*
    The expensive half is identical every turn; the cheap half is not.

    `system` is rules and nothing else — about seven and a half thousand
    tokens with the tool declarations, byte-for-byte the same as last turn, so
    Gemini serves it from its implicit cache at a quarter of the price.
    Everything that changes is a few hundred tokens riding with the question.

    `talks` is the exception and it is deliberate: the register is an
    instruction about how to speak, so it belongs in the rules, and it shifts
    slowly enough (counted over about thirty turns) that re-caching when it
    does is nothing.
  */
  const system = [systemFor(context), talks].filter(Boolean).join('\n\n');
  const fact = factFrom(userText) ?? undefined;

  // Sums are worked out exactly and handed over as a fact; see calc.ts.
  const sum = calculate(userText);
  // Whether the Mac can be reached and what it was just doing: a few lines,
  // no I/O, and the reason "order this instead" needs no "on my Mac".
  // What is being read aloud and where it stopped, so "a note on that" or
  // "put that in Quizlet" has a passage to work from (reading.ts).
  await musicPlace();
  const situation = contextFor(context, [roster, usual, friction, macContext(), musicPlaceContext(), readingContext()].filter(Boolean));
  const contents: unknown[] = [
    ...(historyFor(history) as unknown[]),
    asUserTurn(
      [
        situation ? `[Context for this turn]\n${situation}\n[End of context]` : '',
        sum ? `${userText}\n\n[Worked out exactly: ${sum}. Use this number.]` : userText,
      ]
        .filter(Boolean)
        .join('\n\n')
    ),
  ];
  const ran: RanTool[] = [];
  let checkedSum = false;

  for (let round = 0; round < MAX_ROUNDS; round += 1) {
    // Once something has come back, the model is only phrasing an answer that
    // already exists — and Gemini sometimes takes twelve seconds, or times out
    // and retries, to do it. The book question took 87 seconds that way, with
    // the search itself done in two. So that step gets eight seconds and no
    // retry; past that, what the tools returned is said as it is.
    const turn = await toolTurn(
      system,
      contents,
      declarations,
      ran.some((r) => r.ok) ? { timeoutMs: 8_000, retry: false } : {}
    );

    if (turn.kind === 'nothing') {
      // Anything that did run is still worth saying — the weather came back
      // even if the follow-up call to the model did not.
      const already = ran.filter((r) => r.ok).map((r) => r.spoken).filter(unique).join(' ');
      if (already) return { text: plainSpeech(already), args: {}, fact, ran };
      // Nothing to say yet: try the plain path before admitting defeat. A
      // missing key or a retired model will fail there too, so skip it.
      const trouble = lastModelTrouble();
      if (trouble !== 'no-key' && trouble !== 'no-model') {
        const plain = await lightFallback(
          system,
          history
            .filter((t) => t.text.trim())
            .map((t) => ({ role: t.role === 'assistant' ? ('assistant' as const) : ('user' as const), content: t.text })),
          userText
        );
        if (plain) return { text: plainSpeech(plain), args: {}, fact, ran };
      }
      return { text: troubleLine(context), args: {}, fact, ran };
    }

    if (turn.kind === 'text') {
      // Answered from memory something that only a search can know. Told in
      // the prompt to search for anything current, the model still answered
      // "how did the Oilers do" with "they haven't started yet" — the day after
      // a 5-2 win — and once invented a search failure for a search it never
      // ran. So the check is here, in code: a question about now gets looked
      // up, once, and the model answers again from what came back.
      /*
        A total it worked out itself. Told to use the maths tool, the model
        still added four box-office figures in its head, said two billion for
        four, and when challenged agreed with a new guess. So the check is in
        code: a sentence asking for figures to be put together, answered with
        a number and no maths tool, goes back once to be worked out.
      */
      const maths = available.find((a) => a.id === 'maths.work');
      if (
        !checkedSum &&
        maths &&
        asksToCombine(userText) &&
        STATES_A_NUMBER.test(turn.text) &&
        !ran.some((r) => r.ability.id === 'maths.work')
      ) {
        checkedSum = true;
        contents.push(
          { role: 'model', parts: [{ text: turn.text }] },
          asUserTurn(
            '[Check before this is said: you gave a figure you worked out yourself. Call the maths tool with each figure (search for any you are not sure of), then answer from what it returns. If it differs from what you said, the tool is right.]'
          )
        );
        continue;
      }
      const search = available.find((a) => a.id === 'brief.web');
      if (round === 0 && ran.length === 0 && search && needsFreshFacts(userText)) {
        const outcome = await runAbility(search, { topic: searchQuestion(history, userText) });
        ran.push({ ability: search, ok: outcome.ok, spoken: outcome.spoken, detail: outcome.detail });
        if (outcome.ok) {
          contents[contents.length - 1] = asUserTurn(
            `${userText}\n\n[A web search for this, done just now: ${outcome.spoken}]\nAnswer from that search, in your own voice. Do not contradict it.`
          );
          continue;
        }
      }
      return { text: plainSpeech(turn.text), args: {}, fact, ran };
    }

    contents.push(turn.raw);
    const results: { name: string; result: unknown }[] = [];

    for (let at = 0; at < turn.calls.length; at += 1) {
      const call = turn.calls[at];
      // Asking back ends the turn: the question is the reply, and the answer
      // arrives as the next sentence with this one in the history.
      if (call.name.toLowerCase().replace(/[^a-z]/g, '') === 'askback') {
        const question = String((call.args as Record<string, unknown> | undefined)?.question ?? '').trim();
        if (question) {
          // The question stands on its own. Anything looked up first went to
          // the model, which wrote the question knowing it.
          return { text: plainSpeech(question), args: {}, fact, ran, expectsReply: true };
        }
        results.push({ name: call.name, result: { ok: false, result: 'Ask a question.' } });
        continue;
      }

      /*
        Offering ends nothing and runs nothing.

        Collected and carried out of the turn, where offers.ts checks it
        names a real ability with its required arguments filled, and the
        budget decides whether it is worth a line. The model is told the
        person answers out loud, so it gets a result back that says so —
        without one the loop would call it again.
      */
      if (call.name.toLowerCase().replace(/[^a-z]/g, '') === 'offernext') {
        const raw = (call.args ?? {}) as Record<string, unknown>;
        const say = String(raw.say ?? '').trim();
        const tool = String(raw.tool ?? '').trim();
        if (say && tool) {
          proposed.offer = { say: plainSpeech(say), tool, args: raw.arguments ?? raw.args ?? {} };
          results.push({
            name: call.name,
            result: { ok: true, result: 'Offered. They will answer out loud; do not offer again.' },
          });
        } else {
          results.push({
            name: call.name,
            result: { ok: false, result: 'Needs the line to say and the tool to call.' },
          });
        }
        continue;
      }

      const ability = abilityById(abilityIdFor(call.name, available.map((a) => a.id)));

      // The model can only see tools the mode allows, so this is a model
      // inventing a name — answered, not trusted.
      if (!ability || !available.some((a) => a.id === ability.id)) {
        results.push({ name: call.name, result: { ok: false, result: 'That is not available.' } });
        continue;
      }

      const args = argsFromCall(call.args);

      /*
        A Mac that cannot be reached is the model's to explain, not a canned
        line's.

        The context already says when it is asleep, so this is only the case
        where the model called it anyway — or it went quiet a minute ago.
        Handed back as a result rather than run, the model says so about this
        job, in this conversation, and can reach for a phone tool instead; run,
        the turn could only have read out "your Mac isn't answering". One more
        round, paid only on this path.
      */
      if (MAC_HANDS.has(ability.id) && !(await macReachable())) {
        results.push({
          name: call.name,
          result: {
            ok: false,
            result: `Not done — the Mac cannot be reached. ${macContext()} Tell them in your own words, about this job, and use a phone tool instead if one gets them there.`,
          },
        });
        continue;
      }

      // The line. Anything that is not a pure read goes back to the turn,
      // which runs it through the path that has always handled doing things —
      // confirmation included. Whatever reads already ran are said first, so
      // "what's the weather and text Sam I'm late" answers the weather and then
      // asks about the text.
      // Where music plays is asked once and then kept: see `musicRoute`.
      const routed = await musicRoute(ability, args);
      if (routed === 'ask') return { text: 'Your Mac or your phone?', args: {}, fact, ran, expectsReply: true };
      const musicAbility = routed?.ability ?? ability;
      const musicArgs = routed?.args ?? args;

      if (!ability.reads) {
        // Their words, or it does not run. Checked against this sentence and
        // the two before it, since answers to ask_back ("call mom", "at 5")
        // finish a request an earlier sentence made.
        const quote = String(args[ASKED_ARG] ?? '');
        delete args[ASKED_ARG];
        const earlier = history.filter((t) => t.role === 'user').slice(-2).map((t) => t.text).join(' ');
        const here = askedFor(quote, userText);
        /*
          Words from an earlier sentence finish a request; they never repeat one.

          The two sentences before are allowed so that "at 5", answering "what
          time?", can finish the request it belongs to. That is the only thing
          they were for, and allowing them unconditionally made every later
          sentence able to replay the last job: "no, it looks like it's done,
          thank you" restarted a form that was already being filled in, and
          "yeah let's do it", said to an offer about email, ran the job before
          it and then the email. The model quotes the earlier sentence, and an
          earlier sentence always matches its own words.

          So an earlier sentence counts only when Grove's last line was a
          question (an earlier sentence can only be finished by an answer), when
          nothing in this turn is anchored in what was just said (a sentence
          about its own thing is not finishing anything), and when the same
          action has not already been handed off in the last ten minutes.
        */
        const lastLine = [...history].reverse().find((t) => t.role !== 'user')?.text.trim() ?? '';
        const finishing =
          !here &&
          /\?\s*$/.test(lastLine) &&
          !turn.calls.some((c) => askedFor(String((c.args as Record<string, unknown> | undefined)?.[ASKED_ARG] ?? ''), userText)) &&
          !alreadyHandedOff(ability.id, args) &&
          askedFor(quote, `${userText} ${earlier}`);
        if (!here && !finishing) {
          results.push({
            name: call.name,
            result: {
              ok: false,
              result: 'Not done: nothing they said asks for this. If you are not sure what they meant — a word you do not know, a nickname, a placeholder — ask_back what they mean. Never guess an action.',
            },
          });
          continue;
        }
        // What the model said alongside the call, where it said anything.
        // That is the reply it means to give once this has worked, it has the
        // whole conversation behind it, and it is already paid for — asking
        // for it again afterwards is a second round trip on every action.
        const wrote = plainSpeech(turn.text.trim());
        // Otherwise, whatever the reads turned up this turn: "what's the
        // weather and text Sam I'm late" still answers the weather.
        const fromReads = ran
          .filter((r) => r.ok && !fedInto(r, args))
          .map((r) => r.spoken)
          .filter(unique)
          .join(' ');
        const said = wrote || plainSpeech(fromReads);
        /*
          What they asked for after this one.

          The loop returns here, because doing things is the turn's job and
          not the loop's — and everything the model asked for after this call
          used to be dropped on that return with nothing to say it had been.
          One sentence asking for five things did two of them.

          Kept as the words that asked for each, to be said back one at a
          time once this one has finished. See plan.ts for why that rather
          than calling the abilities straight.
        */
        const plan = planFrom(
          turn.calls.slice(at + 1).map((c) => ({ name: c.name, args: c.args })),
          available,
          (name) => abilityIdFor(name, available.map((a) => a.id)),
          // Their sentence, so each step can be narrowed to the part of it
          // that asked for that step. The model quotes the whole thing.
          userText
        );
        handedOff(ability.id, args);
        return {
          text: said,
          ability: musicAbility,
          args: musicArgs,
          plan,
          fact,
          ran,
          holdForTool: !said,
          // Only the model's own words describe what is about to be done. A
          // line assembled from reads answers a different part of the
          // sentence and belongs in front of the confirmation, not instead
          // of it.
          wroteForAction: Boolean(wrote),
        };
      }

      const outcome = await runAbility(ability, args);
      ran.push({ ability, ok: outcome.ok, spoken: outcome.spoken, detail: outcome.detail });
      results.push({ name: call.name, result: resultFor(outcome) });
    }

    contents.push(asToolResults(results));
  }

  // Ran out of rounds with tools still being called. What did come back is
  // real, so say that rather than nothing.
  const said = ran.filter((r) => r.ok).map((r) => r.spoken).filter(unique).join(' ');
  return { text: plainSpeech(said) || troubleLine(context), args: {}, fact, ran };
}
