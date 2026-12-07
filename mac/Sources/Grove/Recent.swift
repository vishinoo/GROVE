/*
  What just happened on this Mac, for the next sentence to build on.

  Every ask used to be decided as though the conversation had just started.
  "Open YouTube", then "put on that Fred again set", and the second sentence
  knew nothing of the first: it opened YouTube again in another tab, or played
  the set in Music. People talk in layers — a thing, then more of it, then a
  change to it — and the second layer only means something against the first.

  So each exchange leaves a line: what they said, what Grove did with it, and
  how it ended (where, for a page). The sitting rides with the next decision
  and with the browser agent, which is what lets "put this video" mean "in the
  YouTube you just opened". Kept in memory only, for thirty minutes: like the
  phone's transcript, a sitting and not a record of the day.
*/

import Foundation

enum Recent {
  /*
    A conversation, not a receipt.

    This was five lines of "They said … → Answered: …" with the answer cut at
    two hundred characters, kept twenty minutes, under a heading that told the
    model to ask rather than build on it. So every sentence at the Mac was
    decided nearly from scratch: "why?" after an answer had a fifth of the
    answer to go on, "do it" after an offer had nothing, and a sentence said
    on the phone never reached here at all. Somebody could not hold a
    conversation with it, let alone hand it something in layers.

    So it keeps the sitting, the way the phone does (thirty minutes, and a new
    one after that): what they said and what Grove said back, whole, and how
    each job ended — from the phone as well as from here, because it is one
    Grove and one conversation. In memory only, gone when the app quits.
  */
  private struct Line { var at: Date; let phone: Bool; let words: String; var did: String }
  // Written from link callbacks and the main thread both, so behind a lock.
  nonisolated(unsafe) private static var lines: [Line] = []
  private static let lock = NSLock()
  /** A sitting, the same span as the phone's (agent.tsx): past this, a stray "yes" is not an answer to anything. */
  private static let keep: TimeInterval = 30 * 60

  /** A new exchange: what they said and what Grove decided to do with it. */
  static func said(_ words: String, did: String, from phone: Bool = false) {
    lock.lock(); defer { lock.unlock() }
    lines.append(Line(at: Date(), phone: phone, words: String(words.prefix(600)), did: String(did.prefix(1200))))
    trim()
  }

  /** A turn on the phone, said and answered there, so the next sentence here can follow on from it. */
  static func phone(heard: String, replied: String) {
    said(heard, did: "Answered: \(replied)", from: true)
  }

  /** How the latest exchange ended, appended to its line. */
  static func ended(_ outcome: String) {
    lock.lock(); defer { lock.unlock() }
    guard !lines.isEmpty else { return }
    lines[lines.count - 1].did += " — \(outcome.prefix(600))"
    lines[lines.count - 1].at = Date()
  }

  /** What they said lately, for choosing which of the memory bears on a follow-up ("why?" has no words of its own). */
  static var theirWords: String {
    lock.lock(); defer { lock.unlock() }
    trim()
    return lines.suffix(4).map(\.words).joined(separator: " ")
  }

  /**
    The conversation so far, oldest first, with how long ago. Empty when
    nothing is recent.

    **It says what it is for.** A bare list of what Grove just did reads as a
    menu, and a model that has not understood the sentence in front of it
    will take something off that menu rather than admit it: a misheard
    "goon session" became whatever the last task was. So the framing keeps
    that guard — and also says the opposite half, which the old one left out
    and which is most of what a conversation is: a follow-up follows on.
  */
  static var text: String {
    lock.lock(); defer { lock.unlock() }
    trim()
    let recent = lines.suffix(10).map { line in
      let mins = Int(Date().timeIntervalSince(line.at) / 60)
      let when = mins < 1 ? "just now" : "\(mins) min ago"
      return "[\(when)\(line.phone ? ", on the phone" : "")] They: \"\(line.words)\"\n  You: \(line.did)"
    }
    guard !recent.isEmpty else { return "" }
    return ([
      "This conversation so far, oldest first. It is one conversation across their Mac and their phone. Read what they say next as the next line of it: \"why\", \"and the other one?\", \"do it\", \"yes\", \"make it shorter\", \"what about tomorrow\" carry on from the last thing, and \"this\", \"that one\" and \"again\" point into it. Never start over as though you had not just been talking. It is not a list of things to do and not a pattern to copy, though: when what they say makes sense neither on its own nor as a follow-up, ask them what they mean — never reach for something from here instead.",
    ] + recent).joined(separator: "\n")
  }

  private static func trim() {
    lines.removeAll { Date().timeIntervalSince($0.at) > keep }
    if lines.count > 14 { lines.removeFirst(lines.count - 14) }
  }
}

extension Thinking {
  /**
    What a line about them may be made of. The same sentence as the phone's
    (mannerDirective in persona.ts), so the two Groves have one character.
    Told to be in a teasing manner and given a window title, it made things
    up — "still poking that wave like it's going to hatch", their posture —
    and every line was a dig. A friend who knows you jokes about what is
    true, and mostly does not need to.
  */
  static let groundRule = """
  Anything you say about them — a joke, a tease, a remark — comes only from what you actually know: what they just said, this conversation, what is in front of them, and what you remember about them. Never invent a habit, a body, a mood or a situation to make a line land (their posture, how they slept, what they have been doing all day, what they are avoiding). If you do not know it, do not say it. Be warm before you are clever: mostly just be good company and useful, tease rarely and lightly, never put them down, and match what they said — a hello gets a hello back, thanks gets a you're welcome.
  """

  /**
    When to ask before doing, shared by the decision and the browser agent so
    the two cannot drift. Asking well is a judgement about the job, not a list
    of jobs: the choices that are theirs (who plays, which of a few real
    options, anything that costs money) against the ones that are not (what
    is obvious, cheap to undo, or already said).
  */
  static let askRule = """
  Before a job with real setup, work out what would change how you do it and is theirs to decide, the way someone good at the job would before starting: for a game that has those choices, who plays and how (chess: you or them, against a bot or a person, how long) — a puzzle, a quiz or a daily game has none, so just open it; for a film, what they are in the mood for and where they watch; for an email, who it goes to if that is not clear; anything that spends money. Ask all of it at once, in one short spoken line that names the options, so there is one question and not three. Then get on with it. Ask about the thing itself, never about the plumbing: which app, service or device to use is yours to choose unless they care. Skip anything already settled by what they said, by what they told you before, or by what just happened. Never ask what is obvious or cheap to change afterwards, never ask whether to carry on, and if nothing is open, do not ask at all.
  """
}
