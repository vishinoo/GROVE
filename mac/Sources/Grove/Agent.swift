/*
  The Mac's hands: anything that can be done in a web browser.

  "Order a watermelon", "find me finance internships", "put on a video about
  Peter Thiel". The phone hands over the goal; this drives the person's own
  Chrome — their own sign-ins, so Amazon already knows the address and the
  card — one step at a time: read the page, ask the model for the next move,
  make it, read again.

  THE MODEL PROPOSES; THIS FILE DECIDES. Two things it can never do alone:

  - Press anything that buys, sends, submits, books or deletes. A click whose
    label reads like one is turned into a confirmation here, whatever the
    model called it, and only an `approve` from the phone presses it — which
    the phone only sends after the person said yes to the summary they heard
    (mac.use in abilities.ts, behind the same `confirmed` the model is never
    given). The approval is for that one element on that one page: if the page
    moved in between, it asks again.
  - Type into a password or card field. Those are theirs to fill.

  A run stops to ask when it needs a detail ("which store?", "is this the
  right address?") and the task waits here, paused, for the answer. Every run
  is bounded at about a minute so the phone (which waits 88s) always gets a sentence
  back; a task that is not done by then asks whether to carry on rather than
  working on unwatched.
*/

import AppKit

struct AgentResult {
  /** "done", "ask", "confirm" or "failed". */
  let state: String
  let spoken: String
  /** Written in code rather than by the model: worded by `Say` before anyone hears it. */
  var plain: Bool = false
  let task: String
  var detail: String = ""
}

final class Agent {
  static let shared = Agent()

  private struct Pending { let n: Int; let url: String; let summary: String }
  private final class Task {
    let id: String
    let goal: String
    var history: [String] = []
    var steps = 0
    var confirm: Pending?
    var touched = Date()
    /** What the notch shows: short, human, never the engine's log. */
    var shown: [String] = []
    /** Recent moves, to notice going round in circles. */
    var moves: [String] = []
    /** How long a run may go before checking in: short for the phone, which is waiting on it. */
    var budget: TimeInterval = 60
    /** What they last said yes to, so the same press is never asked for twice. */
    var approved: String?
    /** A job done natively rather than in Chrome (a text), run on their yes. */
    var send: (() async -> String?)?
    /** What to say once `send` has worked, when "Sent." is not the right word. */
    var sentLine = "Sent."
    /** An app it is working in by sight rather than a Chrome tab. */
    var desk = ""
    /** Words for a person have gone into that app's box: every press from here is held for a yes. */
    var drafted = false
    /** What a yes presses, when it is not an element on a page. */
    var onYes: (() async -> Void)?
    /** Which app a message goes through: "messages" or "whatsapp". */
    var app = "messages"
    /** People a name matched, while they pick one. */
    var choices: [Contact] = []
    var text = ""
    /** The steps it means to take, written on its first move and shown to it on every one after. */
    var plan = ""
    /** The Chrome tab it works in, by id: one of theirs it took, or one it opened. Empty until the first move picks. */
    var tab = ""
    /** A game is being played: it runs until the game ends, not until the usual check-in. */
    var game = false
    /**
      This run is looping right now, as opposed to sitting waiting on a yes.

      The difference matters for one thing only: something said while it is
      looping must be folded into the next move, never handed to `resume`,
      which starts the loop again. Two loops on one tab is a bug this file
      has had before.
    */
    var live = false
    /**
      The job is to set something up and hand it over, so a board on screen
      is theirs to play and not Grove's.

      Read from the goal, which Grove wrote itself: the decision is told, in
      so many words, to say "stop there" when they are the one playing. That
      makes this a check on this app's own output rather than a guess at
      somebody's speech, which is the only reason a phrase is allowed to
      decide anything here.
    */
    var handOver = false
    /**
      This job is a hand-off to another AI (Delegates.swift).

      Held on the task rather than left in the history, because the history
      is trimmed from the front and the one thing that must never fall out
      of a delegation is the sentence saying the prompt being typed is not
      the finished job.
    */
    var delegate: Delegates.Delegate?
    /** What rides above the goal on every move: what this job is, when it is not obvious from the page. */
    var note = ""
    /** A form to fill in (an application, a sign-up): who they are rides with every move, and it gets the time a form takes. */
    var form = false
    /**
      The job as the steps a person would name — "Make the image in Gemini",
      "Write the email to Priya", "Send it" — with the assistant doing each,
      if one is. Written once, on the first move, and shown in the notch as a
      list that ticks off, rather than the last three things clicked.
    */
    var outline: [(step: String, ai: String)] = []
    /** Which of those it is on, from each move's "at". */
    var at = 0
    /** A picture a step made, for the result line. */
    var made: URL?
    /**
      They said something while it was working, so the move in flight is now
      the wrong move.

      Appending to the history was not enough: history is only read on the
      NEXT model call, so a click or a long type already under way ran to
      completion first — and on anything with a clock on it, the answer
      arrived after it mattered. "By the time it understands my complaint it
      is already typing."
    */
    var interrupted = false
    /** It said done after a move that changed nothing, and was asked to look again. */
    var doubted = false
    /** Times the check refused its done. */
    var checks = 0
    /** Moves that changed something or went somewhere: a done with none is checked. */
    var acts = 0
    /** The sites it has been on, for what it learns afterwards. */
    var sites: [String] = []
    /** The moves made, as words, kept as a route when the job is done (`Routes`). */
    var trail: [String] = []
    /** Moves sent together, made one after another without asking the model between. */
    var queued: [[String: Any]] = []
    /** Grove opened the tab this works in, so it may close it when the job is done. */
    var opened = false
    /** The model asked to see the page; the next step carries a picture. */
    var look = false
    /** Where the last picture was taken, to turn a point on it into a point on the screen. */
    var shotBounds: CGRect?
    /** What the page looked like before the last move, to tell a move that worked from one that did nothing. */
    var seen = ""
    var acted = false
    init(id: String, goal: String) { self.id = id; self.goal = goal }
  }

  private var tasks: [String: Task] = [:]
  /**
    Which run is the live one. A stop, a start or a resume moves it on, and a
    run whose number is no longer current ends at its next step.

    It was a flag, and the next run to start reset it: Stop was pressed six
    times while a chess game kept moving, and when they closed its tab it
    went back to chess.com and carried on. A number cannot be reset by
    somebody else's run, only overtaken.
  */
  private var current = 0
  /** Loops still going, the overtaken ones included until they notice. */
  private var live = 0
  var running: Bool { live > 0 }
  /** The tab the last task worked in, so the next one can carry on there ("now play this song"). */
  private var lastTab = ""
  /**
    How Grove talks, from the phone. What it remembers about them is not sent
    with each move: the choice that needed it ("a film they'd like") was made
    once, when the ask was decided, and written into the goal. Forty moves
    each carrying the memory would cost forty times what one does.
  */
  var manner = ""
  /** What just happened on this Mac (Recent.swift), so a task can carry on from the last one. */
  var recent = ""
  /**
    Who they are, for a form and only for a form (`Agent.formLike`).

    Everything above about not carrying the memory is right for a video or an
    order, where the one choice that needed it was made when the ask was
    decided. A form is the exception that proves it: every field IS a fact
    about them. Asked to fill in a Palantir application, the agent had the
    page and the goal and nothing else — no name, no school, no idea what
    they had been working on — so the only honest move was to ask for each
    field, which is the same as not doing the job.
  */
  var profile = ""
  /** Goals that are a form to fill in. Read from the goal Grove wrote, the same licence as `handOver`. */
  static let formLike = #"(?i)\b(fill(ing)? (in|out)|fill (this|it|that) (in|out)|form|application|apply(ing)? (to|for)|sign ?up for|register for|questionnaire|survey)\b"#

  /*
    The generation an explicit stop moved us to.

    `current` moves for two different reasons and the run that ends by it
    cannot tell them apart from the number alone: they stopped it, or a newer
    request replaced it. Both used to come back "Stopped.", and because that
    line is written in code it went through `Say.line` to be worded — which
    turned a piece of housekeeping into a sentence with a question on the end.

    Measured, from the log: "Play Krillion and wait at the prompt" at
    19:46:36.237, and at 19:46:36.779 — half a second later, before the new run
    had done anything at all — "Krillion's paused for you. Want me to put on
    something else, or are we throwing in the towel?" Asked to play, Grove
    announced it had stopped, and offered to do something else instead.

    A stop sets this to the generation it moved to, so a run ending at a higher
    number than its own knows it was stopped; one ending at a number the stop
    never reached knows it was merely replaced, and says nothing.
  */
  private var stoppedAt = -1

  /** "Stop", from the notch's button, the Mac's mic or the phone. */
  func stop() {
    Log.say("agent: stop")
    current += 1
    stoppedAt = current
    tasks.removeAll()
    // Down to the mouse and the keyboard, not just to the loop. A step can be
    // most of a minute long and one of them waits for a gap in their typing;
    // stop arriving in the middle of that used to be noticed only afterwards,
    // by which point it had taken the screen and typed.
    Browser.acting = false
  }
  /** Shown in the notch as it goes. */
  var onStep: ((String, [String], Int, [String]) -> Void)?
  /** Something said mid-task, to be acknowledged out loud before the next move. */
  var onHeard: ((String) -> Void)?

  private static let maxSteps = 60
  /** A long application: every field a move or two, plus the essays. */
  private static let formSteps = 160
  /** A whole game of chess is a few hundred moves and waits, and that is the job, not a loop. */
  private static let gameSteps = 500
  private static let gameBudget: TimeInterval = 40 * 60
  /** Labels that put something in a cart or an order. */
  private static let addWords = #"(?i)\b(quick add|add to (cart|bag|basket|order|trolley)|add \d+ to (order|cart)|add item)\b"#
  /** Labels that are the irreversible step, whatever the model calls them. */
  private static let finalWords = #"(?i)\b(place (your )?order|buy now|pay( now)?|complete (purchase|order|checkout)|confirm (order|purchase|payment|booking)|submit( order| application)?|send( now)?|book( now)?|reserve|delete|apply( now)?|checkout and pay|purchase)\b"#

  // MARK: entry points

  /**
    A task starts with no tab and is shown their open ones. A new tab for
    every task was the fix for "text my brother" going to Instagram because
    Instagram was in front, and it made the opposite mistake: YouTube already
    open, "now play this song", and a second YouTube in a new tab every time.
    So the first move chooses: one of theirs that is already on the site this
    job belongs on, or a new tab. The rule that matters is still in the brief
    — never a site because it happened to be open.
  */
  func start(goal steered: String, budget: TimeInterval = 60, said: String = "") async -> AgentResult {
    let written = Services.steer(steered, said: said)
    /*
      Another AI only when their own words name one. The decision wrote "Ask
      ChatGPT to…" into goals for a game, a finance video, a science fact —
      handing their prompt to another assistant for something Grove could just
      do. Told in the rule not to, it still did; so it is checked against what
      they actually said, and a hand-off they did not ask for is taken back
      out of the goal and done here. From the phone there are no words of
      theirs to check here, and the phone's rules say the same thing.
    */
    var goal = written
    // A picture or a video is the one thing Grove cannot make itself, so that
    // hand-off needs no naming; anything else does.
    let makes = written.range(of: #"(?i)\b(image|picture|photo|drawing|illustration|logo|video|clip|animation)s?\b"#, options: .regularExpression) != nil
    if !said.isEmpty, !makes, let to = Delegates.wanted(in: written), Delegates.wanted(in: said) == nil {
      goal = Delegates.asked(from: written, to: to)
      Log.say("agent: not handing to \(to.name) — they did not ask for it")
    }
    // One run at a time. A new ask while one was going started a second loop
    // beside it, and the two drove the same tab: moves in a game they had
    // just said they would play themselves.
    current += 1
    for _ in 0..<60 where running { try? await _Concurrency.Task.sleep(nanoseconds: 250_000_000) }
    tasks = tasks.filter { Date().timeIntervalSince($0.value.touched) < 600 }
    let task = Task(id: String(UUID().uuidString.prefix(8)).lowercased(), goal: goal)
    task.budget = budget
    task.handOver = goal.range(of: #"\b(stop there|hand (it )?over|they('ll| will) play|let them play|set (it|this) up for them)\b"#,
                               options: [.regularExpression, .caseInsensitive]) != nil
    if goal.range(of: Agent.formLike, options: .regularExpression) != nil, Delegates.wanted(in: goal) == nil {
      task.form = true
      // A real application is twenty fields and a few essays, not a minute's work.
      task.budget = max(budget, 12 * 60)
      task.note = Agent.formNote + (profile.isEmpty ? "\nYou know nothing about them yet beyond what the page and the goal say." : "\nWhat you know about them (use it; never invent beyond it):\n\(profile.prefix(7000))")
      Log.say("agent: \(task.id) is a form — \(profile.isEmpty ? "no profile" : "with what Grove knows about them")")
    }
    // Read from the goal, which Grove wrote: the same reason the hand-over
    // above is allowed to be a phrase. A delegation is an ordinary browser
    // task with three things the mover cannot work out by looking at a page
    // — that the answer is the point, that it takes a minute, and that
    // waiting is free.
    if let to = Delegates.wanted(in: goal) {
      /*
        A program, not a page: run it rather than looking at it.

        Driving Claude Code by taking pictures of VS Code and clicking where
        its panel appeared to be is how "type this into Claude" typed it into
        the editor instead. A CLI has an exact way in, and Terminal running
        it in its own window is visible, interruptible and deterministic —
        three things a screenshot and a guessed coordinate are not.
      */
      if !to.command.isEmpty {
        let asked = Delegates.asked(from: goal, to: to)
        let command = Delegates.shell(to.command, task: asked)
        Log.say("agent: \(to.name) is ready to run — \(command.prefix(120))")
        /*
          Asked for, like every other prompt that goes to another AI, and
          more so: this one is the heaviest thing Grove can start and it
          runs inside their own files. A prompt is the whole of what the
          other one will do, and it is cheaper to fix a word now than to
          read a thousand of the wrong thing.
        */
        task.sentLine = "\(to.name) is on it in Terminal."
        task.send = {
          let (ok, _) = await Browser.run("tell application \"Terminal\"\nactivate\ndo script \"\(Delegates.applescript(command))\"\nend tell")
          return ok ? nil : "I couldn't start \(to.name). Grove may need permission to control Terminal, in the Grove menu's checklist."
        }
        return AgentResult(state: "confirm", spoken: "Handing this to \(to.name): \"\(asked.prefix(160))\". Go ahead?", plain: true, task: task.id, detail: command)
      }
      if Backstage.sites[to.id] != nil {
        /*
          Out of sight now (Backstage.swift). The visible hand-off typed into
          their window and streamed a minute of somebody else's answer across
          it; asked from a minimised window of Grove's own, the job is the
          same three moves with nothing to watch.
        */
        task.note = Backstage.note(for: to, task: Delegates.asked(from: goal, to: to))
        task.budget = max(budget, 4 * 60)
        Log.say("agent: \(task.id) asking \(to.name) backstage")
      } else {
      task.delegate = to
      task.note = Delegates.note(for: to, task: Delegates.asked(from: goal, to: to))
      // Most of a delegation is somebody else writing, so a minute's budget
      // would check in before the answer it was sent for had arrived. The
      // phone stops waiting at fifty seconds and is told separately; this is
      // how long the run itself may take.
      task.budget = max(budget, 4 * 60)
      Log.say("agent: \(task.id) handing this to \(to.name)")
      }
    }
    tasks[task.id] = task
    Log.say("agent: start \(task.id) \(goal)")
    return await loop(task)
  }

  /**
    A text goes through Messages, not a website. The person is found in
    Contacts — by name, or by what they are to them ("my brother", from the
    related names on their own card) — and the exact words are read back
    before anything is sent, with the same yes as everything else here.
  */
  func message(to who: String, text: String, app: String = "messages") async -> AgentResult {
    let through = Native.has(app) ? app : "messages"
    let task = Task(id: String(UUID().uuidString.prefix(8)).lowercased(), goal: "\(Native.name(through)) \(who)")
    task.text = text
    task.app = through
    task.history = [who]
    tasks[task.id] = task
    Log.say("agent: message \(task.id) to \(who)")
    guard !text.trimmingCharacters(in: .whitespaces).isEmpty else {
      return AgentResult(state: "failed", spoken: "What should the message to \(who) say?", plain: true, task: task.id)
    }
    let found = await Contacts.find(who)
    // Contacts has no number for them, but the app may well know them.
    if through != "messages", found.isEmpty || found[0].address.filter(\.isNumber).count < 7 {
      let goal = "In the \(Native.name(through)) app on this Mac, find \(who), open the chat with them, and put this in the message box: \(text)"
      let byHand = Task(id: task.id, goal: goal)
      tasks[task.id] = byHand
      return await work(byHand, in: Native.name(through))
    }
    if Contacts.refused {
      tasks[task.id] = nil
      return AgentResult(state: "failed", spoken: "Your Mac hasn't let me look in Contacts. System Settings, Privacy and Security, Automation: under Grove, turn on Contacts and Messages.", plain: true, task: task.id)
    }
    if found.isEmpty {
      tasks[task.id] = nil
      let relation = Contacts.isRelation(who)
      return AgentResult(state: "failed", spoken: relation
        ? "I don't know who your \(who.lowercased().replacingOccurrences(of: "my ", with: "")) is yet. Say their name, and I'll remember."
        : "I couldn't find \(who) in your Contacts on this Mac.", task: task.id)
    }
    if found.count > 1 {
      task.choices = found
      let names = found.prefix(3).map(\.name).joined(separator: ", or ")
      return AgentResult(state: "ask", spoken: "Which one: \(names)?", plain: true, task: task.id)
    }
    return await ready(task, to: found[0])
  }

  /** The chat opened with the words in the box, for WhatsApp; then the read-back. */
  private func ready(_ task: Task, to person: Contact) async -> AgentResult {
    if task.app == "whatsapp", let failure = await Native.openWhatsApp(task.text, to: person.address) {
      tasks[task.id] = nil
      return AgentResult(state: "failed", spoken: failure, task: task.id)
    }
    return confirmText(task, to: person)
  }

  /** A goal done in an app on this Mac, by sight. */
  private func work(_ task: Task, in app: String) async -> AgentResult {
    guard let name = await Native.focus(app) else {
      tasks[task.id] = nil
      return AgentResult(state: "failed", spoken: "I couldn't find \(app) on your Mac.", plain: true, task: task.id)
    }
    task.desk = name
    task.budget = max(task.budget, 240)
    return await loop(task)
  }

  private func confirmText(_ task: Task, to person: Contact) -> AgentResult {
    let text = task.text
    let app = task.app
    task.send = { app == "whatsapp" ? await Native.pressSend() : await Messages.send(text, to: person.address) }
    task.confirm = Pending(n: -1, url: "", summary: "")
    return AgentResult(state: "confirm", spoken: "\(app == "whatsapp" ? "WhatsApp" : "Text") \(person.name): “\(text)”. Send it?", plain: true, task: task.id)
  }

  /** Their answer to a question, or `approve` after a yes to a confirmation. */
  /**
    Something said while a run is going: a change to it, not a new task.

    You watch it start a game and play the game itself, and the only things
    you can do are let it finish or stop it — so you stop it, and say the
    whole thing again. That is the worst moment this app has, because it is
    the one where you can see exactly what you want and have no way to say
    it.

    Folded into the run's own history, which is what the next move reads, so
    it arrives as part of the conversation the mover is already having. Not
    through `resume`, which starts the loop again: a run that is already
    looping would then have two, both driving the same tab.

    Nothing is interrupted and nothing waits. The current move finishes, and
    the one after it is made knowing what was said.
  */
  func redirect(_ said: String) -> String? {
    let trimmed = said.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, let task = tasks.values.first(where: { $0.live }) else { return nil }
    task.history.append(
      "They just said this while you were working: \"\(trimmed)\". It changes what they want. Do that from here — "
      + "if it means they take over, set it up for them and stop; if it means something different, go and do that instead; "
      + "if it is only a correction, carry on with it applied. Say in one short line what you changed."
    )
    // Shown as well as read, so the line they typed appears in the list of
    // what is happening rather than vanishing into a prompt.
    task.shown.append("You: \(trimmed.prefix(60))")
    task.touched = Date()
    // Set before anything else, so a step part-way through drops what it was
    // about to do rather than finishing it and reading this afterwards.
    // What they said is newer than what it decided.
    task.interrupted = true
    Log.say("agent: redirected \(task.id) — \(trimmed.prefix(60))")
    // Heard at once, in a word. Three seconds of nothing after speaking is
    // how somebody concludes it did not hear them and says it again.
    onHeard?(trimmed)
    return task.goal
  }

  func resume(task id: String, answer: String, approve: Bool) async -> AgentResult {
    /*
      A task that is gone finished, failed or was stopped. A yes to it presses
      nothing, and says so. Anything else they said is a new job in its own
      words, never glued onto the old one: "I lost track", reworded as "my wires
      got crossed", was said three times in a row to somebody who had simply
      moved on.
    */
    guard let task = tasks[id] else {
      let said = answer.trimmingCharacters(in: .whitespacesAndNewlines)
      if approve || said.isEmpty || said.lowercased() == "yes" {
        return AgentResult(state: "failed", spoken: "That had stopped before the yes, so I didn't press anything.", plain: false, task: id)
      }
      return await start(goal: said, budget: 60)
    }
    task.touched = Date()
    if !task.choices.isEmpty {
      let said = answer.lowercased()
      let picked = task.choices.first { said.contains($0.name.lowercased()) }
        ?? task.choices.first { $0.name.lowercased().split(separator: " ").contains { said.contains($0) && $0.count > 2 } }
        ?? (said.contains("first") ? task.choices.first : nil)
      guard let picked else { return AgentResult(state: "ask", spoken: "Which one? \(task.choices.prefix(3).map(\.name).joined(separator: ", or ")).", plain: true, task: task.id) }
      task.choices = []
      // Asked once: next time "Akash" or "my brother" means this one.
      if let who = task.history.first { Contacts.remember(who, picked) }
      return await ready(task, to: picked)
    }
    if let send = task.send {
      tasks[id] = nil
      guard approve else { return AgentResult(state: "done", spoken: "Okay, I won't send it.", plain: true, task: id) }
      if let failure = await send() { return AgentResult(state: "failed", spoken: failure, task: id) }
      return AgentResult(state: "done", spoken: task.sentLine, task: id)
    }
    if approve, let press = task.onYes {
      task.onYes = nil
      task.confirm = nil
      task.drafted = false
      await press()
      task.history.append("They said yes and it was pressed. That step is finished; never do it again. If the goal is now reached, reply done.")
      Log.say("agent: approved \(task.id) a press in \(task.desk)")
      try? await _Concurrency.Task.sleep(nanoseconds: 1_500_000_000)
    } else if approve, let pending = task.confirm {
      task.confirm = nil
      let page = await Browser.url()
      guard page == pending.url else {
        task.history.append("The page changed before the press; confirm again before pressing anything.")
        return await loop(task)
      }
      let result = await Browser.press(pending.n).said
      task.approved = pending.summary
      task.history.append("They said yes and it was pressed: \(pending.summary) → \(result). That step is finished; never do it again. If the goal is now reached, reply done.")
      Log.say("agent: approved \(task.id) \(pending.summary)")
      try? await _Concurrency.Task.sleep(nanoseconds: 2_000_000_000)
    } else {
      task.confirm = nil
      task.history.append("They said: \(answer)")
    }
    return await loop(task)
  }

  // MARK: the loop

  /** A run, then what it taught: read in the background, so the answer is never kept waiting for it. */
  private func loop(_ task: Task) async -> AgentResult {
    let result = await steps(task)
    // Not from a run Chrome itself refused: that says nothing about the site.
    if result.state != "stopped", !result.spoken.contains("Chrome") {
      let goal = task.goal, history = task.history, sites = task.sites
      let outcome = "\(result.state): \(result.spoken)"
      _Concurrency.Task.detached { await Lessons.learn(goal: goal, history: history, outcome: outcome, sites: sites) }
    }
    return result
  }

  /**
    How a run ends when its generation has moved on. Theirs is a stop; anybody
    else's is a newer run of their own, which is not news and must never be
    worded — `plain` is false so no model turns it into an offer.
  */
  private func overtaken(_ task: Task, _ mine: Int) -> AgentResult {
    if stoppedAt > mine { return AgentResult(state: "stopped", spoken: "Stopped.", plain: true, task: task.id) }
    Log.say("agent: \(task.id) replaced by a newer run")
    return AgentResult(state: "replaced", spoken: "Carrying on with the newer one.", task: task.id)
  }

  private func steps(_ task: Task) async -> AgentResult {
    task.live = true
    defer { task.live = false }
    current += 1
    // A new run may act; a stopped one may not, until this.
    Browser.acting = true
    let mine = current
    for _ in 0..<60 where running { try? await _Concurrency.Task.sleep(nanoseconds: 250_000_000) }
    guard mine == current else { return overtaken(task, mine) }
    live += 1
    defer { live -= 1; if !task.tab.isEmpty { lastTab = task.tab } }
    let started = Date()
    if let failure = await Browser.ready() { return AgentResult(state: "failed", spoken: failure, task: task.id) }
    Log.say("agent: \(task.id) chrome ready")

    while Date().timeIntervalSince(started) < (task.game ? Agent.gameBudget : task.budget) {
      if mine != current { return overtaken(task, mine) }
      guard task.steps < (task.game ? Agent.gameSteps : task.form ? Agent.formSteps : Agent.maxSteps) else {
        return AgentResult(state: "failed", spoken: "That took more steps than it should have, so I've stopped where it is. Tell me what to do next and I'll carry on from there.", plain: true, task: task.id)
      }
      task.steps += 1
      // They closed the tab it was working in. That is not Chrome failing:
      // it was every task for an afternoon reported as "Chrome isn't working",
      // because a script aimed at a tab that no longer existed failed first.
      if task.desk.isEmpty, !task.tab.isEmpty, !(await Browser.alive(task.tab)) {
        task.tab = ""
        task.history.append("The tab you were working in was closed; take another or go somewhere.")
      }
      var page = Browser.Page()
      if !task.desk.isEmpty {
        page.title = "the \(task.desk) app"
        page.text = Native.words(in: task.desk)
        page.desk = true
      } else if task.tab.isEmpty {
        page.tabs = await Browser.tabs(last: lastTab)
        Log.say("agent: \(task.id) \(page.tabs.count) tabs read")
      } else {
        Browser.tab = task.tab
        page = await Browser.read()
        // A page that could not be read is not an empty page. Acting on one is
        // how "you're not signed in" came back for someone who was: Chrome had
        // refused the read, and the model guessed from nothing.
        if page.error != nil {
          try? await _Concurrency.Task.sleep(nanoseconds: 1_500_000_000)
          page = await Browser.read()
        }
      }
      /*
        A board on screen says the page is a game. It does not say Grove is
        the player.

        This read "a board, therefore a game", and a game gets forty minutes
        and five hundred steps instead of a check-in after one. So asking for
        a game to be set up ended with Grove playing the whole of it while
        they watched — which is both the most annoying thing it can do and
        the hardest to interrupt, since the long budget is exactly what stops
        it coming back to ask.

        The rule in the decision is the fix; this is the backstop for when
        the rule is not followed. A run told to hand over keeps the ordinary
        budget, so the worst case is that it checks in and says what it is
        doing rather than disappearing for forty minutes.
      */
      if !page.chess.isEmpty, !task.handOver { task.game = true }
      let here = Lessons.site(page.url)
      if !here.isEmpty, task.sites.last != here { task.sites.append(here) }
      // A picture when text cannot say what is there. Not for a chess board,
      // which the reader already names square by square.
      var picture: Data?
      if !task.desk.isEmpty {
        await Browser.waitForAGap()
        _ = await Native.focus(task.desk)
        if let shot = await Browser.shot(app: task.desk) {
          picture = shot.jpeg
          task.shotBounds = shot.bounds
        } else {
          task.history.append("No picture of \(task.desk): its window is not on screen, or Screen Recording is off.")
        }
        task.look = false
      } else if !task.tab.isEmpty, page.error == nil, task.look || (page.visual && page.chess.isEmpty) {
        if let shot = await Browser.taskShot() {
          picture = shot.jpeg
          task.shotBounds = shot.bounds
        } else if task.look {
          task.history.append("No picture: Grove is not allowed Screen Recording. Go on from the text, or ask them to allow it in System Settings, Privacy and Security, Screen Recording.")
        }
        task.look = false
      }
      if let error = page.error {
        tasks[task.id] = nil
        if error.lowercased().contains("javascript") {
          return AgentResult(state: "failed", spoken: "Chrome stopped letting me read the page. Each Chrome profile has its own switch: in the window that's open, View, Developer, Allow JavaScript from Apple Events.", plain: true, task: task.id)
        }
        return AgentResult(state: "failed", spoken: "Chrome wouldn't let me read that page, so I stopped rather than guess at it. Try asking again in a moment.", plain: true, task: task.id)
      }
      // Every move is checked against the page it was meant to change. Without
      // this the model only ever saw the new page, never whether its click had
      // done anything — so a press that missed looked the same as one that
      // worked, and it carried on as though the message had been typed.
      let seen = "\(page.url)|\(page.title)|\(page.board)|\(page.chess)|\(page.text)|" + page.items.map { "\($0["label"] ?? "")=\($0["value"] ?? "")\($0["state"] ?? "")" }.joined()
      let unmoved = task.acted && seen == task.seen
      if unmoved {
        // A move that did nothing is not part of the way there.
        if !task.trail.isEmpty { task.trail.removeLast() }
        task.queued = []
        task.history.append("Result: nothing on the page changed after that move. It did not work; try a different element or way.")
      }
      task.seen = seen
      task.acted = false
      // Thinking is billed as output, the dearest kind of token, so it is
      // spent where a move is genuinely hard: the first move (the plan), a
      // board to reason about, and recovering from a move that did nothing.
      // An ordinary click on an ordinary page does not need it.
      let recent = task.history.suffix(2).joined()
      let hard = !page.board.isEmpty || !page.chess.isEmpty || recent.contains("nothing on the page changed") || recent.contains("already did")
      // A move sent with others is made without asking again; the rest come
      // from the model, with any route a job like this left before.
      var move: [String: Any]
      if !task.queued.isEmpty {
        move = task.queued.removeFirst()
      } else {
        let route = task.steps <= 2 ? Routes.like(task.goal) : ""
        let learned = [Lessons.known(for: page.url, goal: task.goal), route.isEmpty ? "" : "Routes that worked before for jobs like this — follow one when it fits, and send its moves several at a time with \"moves\":\n\(route)"].filter { !$0.isEmpty }.joined(separator: "\n")
        guard let asked = await Agent.next(goal: task.goal, plan: task.plan, history: task.history, page: page, manner: manner, think: hard || picture != nil, recent: task.steps == 1 || task.tab.isEmpty ? recent : "", picture: picture, learned: learned, note: task.note) else {
          return AgentResult(state: "failed", spoken: "I lost my connection to think through the next step, so I've left it where it is. Ask again and I'll pick it up.", plain: true, task: task.id)
        }
        move = asked
        if let more = asked["moves"] as? [[String: Any]], let first = more.first {
          move = first
          task.queued = Array(more.dropFirst().prefix(5))
        }
      }
      // Pressed by its words, for moves sent ahead of the page they land on.
      // Not there means the page is not what the route expected: the rest are
      // dropped and the model looks again.
      if move["n"] == nil, let want = (move["label"] as? String)?.lowercased(), !want.isEmpty {
        let labels = page.items.compactMap { item -> (Int, String)? in
          guard let n = item["n"] as? Int, let l = item["label"] as? String else { return nil }
          return (n, l.lowercased())
        }
        if let hit = labels.first(where: { $0.1 == want }) ?? labels.first(where: { $0.1.contains(want) }) {
          move["n"] = hit.0
        } else {
          task.queued = []
          task.history.append("“\(want)” is not on this page, so the moves sent ahead were dropped. Look again.")
          continue
        }
      }
      // Stop pressed while the model was thinking: the move it came back with is not made.
      if mine != current { return overtaken(task, mine) }
      /*
        They said something while this move was being decided, so it was
        decided without knowing it. Dropped, and the next one is made with
        their words in front of it — which costs one model call instead of a
        click, a wait, and then the model call.
      */
      if task.interrupted {
        task.interrupted = false
        task.history.append("You dropped the move you were about to make, because they spoke. Do what they just said.")
        Log.say("agent: \(task.id) dropped a move — they said something")
        continue
      }
      /*
        An essay box is written behind the page, by the better model, then
        typed like anything else. The mover is fast and short-winded on
        purpose — a move is a click — and a "why do you want to work here"
        written inside a move came back as one flat sentence, or as a
        question to them about what to say. So the mover names the question
        and the field, and one call with the whole page and who they are
        writes the answer: no extra tab, nothing for them to watch.
      */
      if (move["action"] as? String ?? "").lowercased() == "draft" {
        let question = (move["question"] as? String) ?? Agent.label(of: (move["n"] as? Int) ?? -1, in: page)
        show(task, "Writing your answer to \(question.prefix(40))")
        if let written = await Agent.draft(question: question, limit: (move["limit"] as? String) ?? "", goal: task.goal, page: page, profile: profile) {
          move["action"] = "type"
          move["text"] = written
          task.history.append("Drafted an answer to “\(question.prefix(80))” (\(written.split(separator: " ").count) words), typing it into [\(move["n"] ?? "")].")
        } else {
          task.history.append("Could not draft “\(question.prefix(80))” just now. Write it yourself in a type move, from what you know about them.")
          continue
        }
        if mine != current { return overtaken(task, mine) }
      }
      let action = (move["action"] as? String ?? "").lowercased()
      let n = (move["n"] as? Int) ?? Int("\(move["n"] ?? "")") ?? -1
      let text = move["text"] as? String ?? ""
      let label = Agent.label(of: n, in: page)
      switch action {
      case "go": task.trail.append("go \(move["url"] ?? "")")
      case "click", "hover", "select": task.trail.append("\(action) “\(label.prefix(50))”\(action == "select" ? " → \(text)" : "")")
      case "type": task.trail.append("type “\(text.prefix(60))” into “\(label.prefix(40))”")
      case "keys": task.trail.append("keys \(text.prefix(60))")
      case "tab": task.trail.append("use their tab on \(Lessons.site(page.tabs.indices.contains(n) ? page.tabs[n].url : ""))")
      default: break
      }
      Log.say("agent: \(task.id) \(action) \(n) \(label.prefix(40)) \(text.prefix(60))")

      // The same move on the same thing, again: the page is not doing what the
      // model expects. Twice is a hint to try something else; a third time is
      // a loop, and it stops and says so rather than clicking for ever.
      // Everything that says what the move was, so two different chess moves
      // (no label, no text) are never mistaken for the same one three times.
      let signature = "\(action)|\(n)|\(label)|\(move["url"] ?? "")|\(text)|\(move["from"] ?? "")|\(move["to"] ?? "")"
      task.moves.append(signature)
      if task.moves.count > 6 { task.moves.removeFirst() }
      let repeats = task.moves.filter { $0 == signature }.count
      if repeats >= 3 && action != "scroll" && action != "wait" && action != "keys" {
        task.history.append("Stuck: tried \(action) on \(label) three times.")
        return AgentResult(state: "ask", spoken: "\(label.isEmpty ? "That" : "“\(label.prefix(40))”") isn't responding on \(page.title.isEmpty ? "this page" : page.title). Should I try something else, or do you want to take it from here?", task: task.id)
      }
      if repeats == 2 && action != "scroll" && action != "wait" {
        task.history.append("You already did \(action) on \(label) and the page did not change the way you wanted. Do something different, or ask them.")
      }
      if task.outline.isEmpty, let plan = move["plan"] {
        task.outline = Agent.outline(plan)
        task.plan = task.outline.enumerated().map { "\($0.offset). \($0.element.step)\($0.element.ai.isEmpty ? "" : " (\($0.element.ai))")" }.joined(separator: "; ")
        if task.outline.isEmpty, let line = plan as? String { task.plan = line }
      }
      if let at = (move["at"] as? Int) ?? Int("\(move["at"] ?? "")"), task.outline.indices.contains(at) { task.at = max(task.at, at) }
      if let said = move["step"] as? String, !said.isEmpty { show(task, said) }
      if ["click", "type", "keys", "select", "move"].contains(action) { task.acted = true }
      if ["click", "type", "keys", "select", "move", "go", "find"].contains(action) { task.acts += 1 }
      if ["ai"].contains(action) { task.acts += 1 }
      if task.tab.isEmpty && task.desk.isEmpty && !["go", "tab", "ask", "done", "fail", "message", "app", "ai"].contains(action) {
        task.history.append("There is no tab yet: take one of theirs with tab, or go somewhere first.")
        continue
      }

      // In an app, by sight: real clicks and real keys, and in anything that
      // reaches a person, nothing after the words go in without a yes. Code
      // decides this, because a picture of a send button has no label to check.
      if !task.desk.isEmpty, ["click", "type", "keys", "scroll", "confirm"].contains(action) {
        let comms = Native.isComms(task.desk)
        let point: CGPoint? = {
          guard let x = Agent.number(move["x"]), let y = Agent.number(move["y"]), let b = task.shotBounds else { return nil }
          return CGPoint(x: b.minX + x * b.width, y: b.minY + y * b.height)
        }()
        let enter = (move["enter"] as? Bool) == true
        switch action {
        case "type":
          let forPerson = (move["into"] as? String ?? "message").lowercased() != "search"
          if let point { await Browser.realClick(point) }
          // What is typed is what the box says afterwards, unless they asked to add to it.
          // Pasted where it clicked, and nothing more. Select-all and delete is
          // how a web box is cleared, but in an app Grove cannot be sure the
          // cursor is in the box it meant: one click into a code editor
          // instead of the chat beside it, and select-all-delete empties the file.
          await Native.paste(text)
          task.history.append("Typed \"\(text)\" into \(forPerson ? "the message box" : "the search box")")
          if comms && forPerson { task.drafted = true }
          if enter {
            if task.drafted {
              task.onYes = { _ = await Browser.run("tell application \"System Events\" to key code 36") }
              return askToConfirm(task, n: -1, url: "", summary: Agent.held(move, text: text, in: task.desk))
            }
            _ = await Browser.run("tell application \"System Events\" to key code 36")
          }
        case "click", "keys", "confirm":
          let press: () async -> Void = action == "keys"
            ? { await Browser.pressReal(text, enter: enter) }
            : { if let point { await Browser.realClick(point) } else { _ = await Browser.run("tell application \"System Events\" to key code 36") } }
          if action == "confirm" || task.drafted {
            task.onYes = press
            return askToConfirm(task, n: -1, url: "", summary: Agent.held(move, text: task.text, in: task.desk))
          }
          await press()
          task.history.append(action == "keys" ? "Pressed \(text)" : "Clicked the picture at \(move["x"] ?? ""), \(move["y"] ?? "")")
        default:
          await Browser.realScroll()
          task.history.append("Scrolled")
        }
        try? await _Concurrency.Task.sleep(nanoseconds: 900_000_000)
        continue
      }

      switch action {
      case "app":
        // Off to an app on this Mac: the next move sees a picture of it.
        let wanted = (move["name"] as? String) ?? text
        if let name = await Native.focus(wanted) {
          task.desk = name
          task.history.append("Opened \(name)")
        } else {
          task.history.append("There is no app called \(wanted) on this Mac.")
        }
      case "go":
        let url = move["url"] as? String ?? ""
        task.desk = ""
        // Into one of their tabs in the same move: taking the tab and then
        // going somewhere were two model calls for one decision.
        if task.tab.isEmpty, let i = Agent.number(move["tab"]).map(Int.init), i >= 0, i < page.tabs.count {
          task.tab = page.tabs[i].ref
          Browser.tab = page.tabs[i].ref
        }
        // A tab of Grove's own already on this site, rather than a second one
        // beside it. Nine videos left nine tabs playing, and none of them was
        // ever his. Only Grove's: see `Browser.mine`.
        if task.tab.isEmpty, let kept = await Browser.ownTab(for: url) {
          task.tab = kept
          Browser.tab = kept
          task.opened = true
          task.history.append("Took the tab Grove already had on \(Lessons.site(url))")
        }
        if task.tab.isEmpty {
          await Browser.newTab()
          task.tab = Browser.tab
          task.opened = true
        }
        await Browser.go(url)
        if task.opened { await Browser.claim(task.tab, site: Lessons.site(url)) }
        task.history.append("Went to \(url)")
      case "message":
        // Already working in the app by hand: handing off again would come
        // straight back here, for ever.
        if !task.desk.isEmpty {
          task.history.append("You are already in \(task.desk), and Contacts could not help. Do it here by sight: find the person, open the chat, type the words with into message, then confirm.")
          continue
        }
        // A message through an app on this Mac rather than its website: the
        // same Contacts lookup, read-back and yes as a text from the notch.
        tasks[task.id] = nil
        return await message(to: (move["to"] as? String) ?? "", text: (move["text"] as? String) ?? text, app: ((move["app"] as? String) ?? "messages").lowercased())
      case "find":
        // The page searched, not skimmed: every place a word appears, with the
        // lines around it, and the first one scrolled into view. Asked how much
        // flour a recipe used, it scrolled past the ingredients four times.
        let r = await Browser.find(text)
        task.history.append("Found \"\(text)\" on the page: \(r)")
      case "hover":
        let r = await Browser.hover(n)
        task.history.append("Hovered over [\(n)] \(label) → \(r)")
        try? await _Concurrency.Task.sleep(nanoseconds: 500_000_000)
      case "look":
        task.look = true
        task.history.append("Asked to see the page")
      case "tab":
        guard n >= 0, n < page.tabs.count else {
          task.history.append("There is no open tab [\(n)].")
          continue
        }
        let picked = page.tabs[n]
        task.tab = picked.ref
        Browser.tab = picked.ref
        task.history.append("Took their tab: \(picked.title.prefix(60)) (\(picked.url.prefix(80)))")
      case "move":
        let from = (move["from"] as? String ?? "").lowercased(), to = (move["to"] as? String ?? "").lowercased()
        let r = await Browser.move(from: from, to: to)
        task.history.append("Moved \(from) to \(to): \(r)")
        Log.say("agent: \(task.id) moved \(from)-\(to): \(r)")
      case "click":
        // Putting something in a cart is a choice, and theirs: "is this the
        // one?" before it goes in, with the same yes as a payment. Told this in
        // the prompt, the model still quick-added a burger nobody picked.
        if label.range(of: Agent.addWords, options: .regularExpression) != nil {
          // The question names what goes in, because "adding the burger" was
          // what came back and that is not a thing anyone can say yes to.
          var said = ((move["summary"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
          if said.isEmpty || !said.hasSuffix("?") {
            said = "\(said.isEmpty ? "Adding to your cart" : said.trimmingCharacters(in: CharacterSet(charactersIn: ".")))\(label.isEmpty ? "" : " (\(label.prefix(60)))"). Is that the one?"
          }
          return askToConfirm(task, n: n, url: page.url, summary: said)
        }
        if label.range(of: Agent.finalWords, options: .regularExpression) != nil {
          return askToConfirm(task, n: n, url: page.url, summary: (move["summary"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Press \(label)?", label: label)
        }
        // A point on the picture: games and players have no element to press.
        if n < 0, let x = Agent.number(move["x"]), let y = Agent.number(move["y"]), let b = task.shotBounds {
          await Browser.borrow { await Browser.realClick(CGPoint(x: b.minX + x * b.width, y: b.minY + y * b.height)) }
          task.history.append("Clicked the picture at \(x), \(y)")
          task.look = true
          try? await _Concurrency.Task.sleep(nanoseconds: 1_000_000_000)
          break
        }
        await Browser.watch()
        var (r, spot) = await Browser.press(n)
        try? await _Concurrency.Task.sleep(nanoseconds: 300_000_000)
        // Pages that only listen to a real mouse (games, players, custom
        // controls) ignore even a full pressed sequence from a script, and
        // nothing changes. Only then is it pressed for real, at a point that
        // is really showing, so a press that worked is never doubled — and
        // never a link, which may have opened a tab instead. Under something
        // else, it is not pressed through: the agent is told what is on top.
        if !(await Browser.changed()), !(await Browser.isLink(n)), let spot {
          if spot.showing, let point = await Browser.onScreen(spot) {
            await Browser.borrow { await Browser.realClick(point) }
            r = "pressed with the mouse, because the page ignored a scripted press"
            try? await _Concurrency.Task.sleep(nanoseconds: 600_000_000)
          } else if !spot.showing {
            r = "nothing happened: it is covered by “\(spot.cover)”. Close or move that first (a popup, a banner, a menu), or scroll"
          }
        }
        task.history.append("Clicked [\(n)] \(label) → \(r)")
        await Browser.quiet()
      case "ai":
        // Another assistant, asked out of sight (Backstage.swift).
        let who = ((move["ai"] as? String) ?? "chatgpt").lowercased().replacingOccurrences(of: " ", with: "")
        let prompt = (move["prompt"] as? String) ?? text
        let picture = (move["want"] as? String)?.lowercased() == "image" || who == "gemini" && prompt.range(of: #"(?i)\b(image|picture|photo|drawing|illustration|poster|logo)\b"#, options: .regularExpression) != nil
        guard !prompt.isEmpty else { task.history.append("An ai move needs a prompt."); continue }
        if task.outline.isEmpty { task.outline = [(step: "Ask \(Agent.aiName(who))", ai: who)] }
        let asked = await Backstage.ask(who, prompt: prompt, image: picture)
        if mine != current { return overtaken(task, mine) }
        if let made = asked.made {
          var line = "\(Agent.aiName(who)) answered, out of sight"
          if let file = made.image {
            line += ". The picture is saved at \(file.path) and is on the clipboard: to put it in an email or a message, click into the body and use {\"action\":\"paste\",\"n\":<the body>}."
            task.made = file
          }
          if !made.text.isEmpty { line += "\nWhat it said:\n\(made.text.prefix(5000))" }
          if !asked.why.isEmpty { line += "\n(\(asked.why))" }
          task.history.append(line)
        } else {
          // Said, never retried in a tab in front of them: that is the
          // screen-grab this move exists to avoid, and it is what happened
          // the first time a backstage ask failed.
          task.history.append("Asking \(Agent.aiName(who)) out of sight did not work: \(asked.why). Do NOT open \(Agent.aiName(who)) in a tab instead. Reply fail and say plainly what went wrong.")
        }
      case "paste":
        // What is on the clipboard (a picture from a step before) into a box, by a real ⌘V.
        guard n >= 0 else { task.history.append("paste needs n: the box to paste into."); continue }
        _ = await Browser.js(Browser.focusJS(n))
        await Browser.borrow {
          _ = await Browser.run("tell application \"System Events\" to keystroke \"v\" using command down")
          try? await _Concurrency.Task.sleep(nanoseconds: 900_000_000)
        }
        task.history.append("Pasted into [\(n)] \(label). Look at the page to check it is there; a picture takes a moment to upload.")
        await Browser.quiet(within: 4)
      case "keys":
        /*
          A guess that contradicts the screen is refused before it is typed.

          Wordle with A already green in the third square, and it guessed
          SLOTH, CLOAK, ALOUD and GLOAT — not one of them with an A there.
          Every rule was in its brief and it still could not hold five rows
          of coloured tiles in its head while choosing a word.

          So the board is turned into constraints in code and the guess is
          checked against them. It costs nothing when there is no board, and
          when there is, it spends a model call instead of one of six turns.
        */
        if let why = Wordle.wrong(text, by: page.board) {
          task.history.append("That guess cannot be right: \(why) Look at the board again and guess a real word that fits everything already known.")
          Log.say("agent: \(task.id) refused the guess \(text) — \(why)")
          continue
        }
        // Real key presses, for pages that listen to the keyboard rather than
        // a box — a game board, a shortcut. Typed into a field, Wordle saw
        // nothing; pressed, it fills the row.
        await Browser.keys(text, enter: (move["enter"] as? Bool) ?? false)
        task.history.append("Pressed keys \"\(text)\"\((move["enter"] as? Bool) == true ? " then Return" : "")")
        await Browser.quiet(within: 3)
      case "type":
        if Agent.isSecret(n, in: page) {
          task.history.append("Refused to type into [\(n)]: password and card fields are theirs to fill.")
          continue
        }
        await Browser.watch()
        var r = await Browser.js(Browser.typeJS(n, text))
        try? await _Concurrency.Task.sleep(nanoseconds: 500_000_000)
        // A grid, a game or an editor takes key presses, not a value set by a
        // script: "SUIT" went into a crossword's hidden box and the grid stayed
        // empty. When the page did not react and the box is not a plain field
        // holding the text, it is clicked and typed into for real.
        if !(await Browser.changed()), await Browser.ignored(n, text), await Browser.hidden(n) {
          let point = await Browser.screenPoint(of: n)
          await Browser.borrow {
            if let point { await Browser.realClick(point) }
            await Browser.realType(text)
          }
          r = "typed with the keyboard, because the page ignored text set by a script"
        } else if Browser.squash(await Browser.contents(n)) != Browser.squash(text), let point = await Browser.screenPoint(of: n) {
          // The box does not say what it should. Rich editors (Instagram's,
          // Slack's, Google Docs') keep their own idea of the text and ignore a
          // script replacing it, which is how revising a message became the old
          // words, the new words and a run of Backspaces. So it is done the way
          // a person does it: click, select all, delete, paste.
          await Browser.borrow {
            await Browser.realClick(point)
            await Browser.replaceByHand(text)
          }
          r = "replaced with the keyboard; it now reads: \(String(await Browser.contents(n).prefix(200)))"
        }
        if (move["enter"] as? Bool) == true { await Browser.pressReturn() }
        task.history.append("Typed \"\(text)\" into [\(n)] \(label) → \(r)")
        await Browser.quiet()
      case "select":
        let r = await Browser.js(Browser.selectJS(n, text))
        task.history.append("Chose \"\(text)\" in [\(n)] → \(r)")
      case "scroll":
        // Up as well as down, because going back to something is half of what
        // scrolling is for, and only down sent the agent past the thing and away.
        let up = (move["up"] as? Bool) == true || text.lowercased() == "up"
        _ = await Browser.js("window.scrollBy(0, innerHeight * \(up ? -0.8 : 0.8)); 'ok'")
        task.history.append("Scrolled \(up ? "up" : "down")")
      case "back":
        _ = await Browser.js("history.back(); 'ok'")
        task.history.append("Went back")
        try? await _Concurrency.Task.sleep(nanoseconds: 1_200_000_000)
      case "wait":
        // Waiting on an opponent is watched for, not slept through: a model
        // call every two seconds of somebody else's thinking is most of a
        // game's cost and none of its moves.
        if task.delegate != nil, task.desk.isEmpty, !task.tab.isEmpty {
          // Somebody else is writing. Watched, not slept through and not
          // thought about: the whole minute costs one page read a second.
          let what = await Browser.awaitWritten(seconds: 90)
          task.history.append("Waited for \(task.delegate?.name ?? "it"): \(what)")
          Log.say("agent: \(task.id) waited for \(task.delegate?.name ?? "") — \(what)")
        } else if !page.chess.isEmpty {
          let changed = await Browser.awaitBoard(seconds: 25)
          task.history.append(changed ? "Waited; the board changed" : "Waited 25 seconds; the board did not change")
        } else {
          try? await _Concurrency.Task.sleep(nanoseconds: 2_000_000_000)
          task.history.append("Waited")
        }
      case "ask":
        let q = (move["question"] as? String) ?? text
        task.history.append("Asked them: \(q)")
        return AgentResult(state: "ask", spoken: q, task: task.id)
      case "confirm":
        return askToConfirm(task, n: n, url: page.url, summary: (move["summary"] as? String) ?? text, label: label)
      case "done":
        // Its last move changed nothing, and it says it is finished. That was
        // a crossword "filled in" with an empty grid. Asked once to look.
        if unmoved && !task.doubted {
          task.doubted = true
          task.history.append("You said done, but your last move changed nothing on the page. Look at the page: if what they asked for is not visibly there, it is not done; try another way.")
          // Eyes only where the words cannot show it; a picture waits for a gap in their typing.
          task.look = !task.desk.isEmpty || page.visual || !page.board.isEmpty
          continue
        }
        // Nothing done in this task at all. Something already on the page is
        // not this task's work: a crossword left half-typed by an earlier run
        // was announced as filled in.
        if task.acts == 0 && !task.doubted {
          task.doubted = true
          task.history.append("You said done without doing anything in this task. What is on the page may be left from before. If they asked you to do something (play, fill in, choose, send), do it now and check it took; if they only wanted it opened or shown and it is in front of them, say done again.")
          // Eyes only where the words cannot show it; a picture waits for a gap in their typing.
          task.look = !task.desk.isEmpty || page.visual || !page.board.isEmpty
          continue
        }
        // Checked by a second reader before it is believed. The mover judges
        // its own work and is generous about it: five moves of 2048 called
        // playing it, a guessed crossword answer called filling it in. The
        // check sees the goal, what happened and the page as it is now, and
        // only "achieved" is accepted. Twice refused is said as a failure.
        let claim = (move["summary"] as? String) ?? text
        // A picture only where the page's words cannot show it: a game, a board,
        // a canvas, an app. Taking one waits for a gap in their typing and costs
        // seconds that a recipe page does not need.
        // A press they said yes to is money or a message: worth the picture, since
        // the words alone let "added to your cart" through with nothing in it.
        let needsEyes = !task.desk.isEmpty || page.visual || !page.board.isEmpty || !page.chess.isEmpty || task.approved != nil
        let verdict = await Agent.check(goal: task.goal, claim: claim, history: task.history, page: page, picture: needsEyes ? await Agent.picture(app: task.desk) : nil)
        Log.say("agent: \(task.id) check \(verdict.word): \(verdict.why.prefix(120))")
        if verdict.proven { Routes.keep(goal: task.goal, steps: task.trail) }
        if !verdict.ok {
          task.checks += 1
          if task.checks >= 3 {
            tasks[task.id] = nil
            return AgentResult(state: "failed", spoken: "I couldn't get that done properly on your Mac: \(verdict.why)", plain: true, task: task.id, detail: page.url)
          }
          task.history.append("Not done yet — a check of the page says: \(verdict.why) Carry on until it is really done.")
          continue
        }
        tasks[task.id] = nil
        // A tab that was only a means to the job is closed with it — the
        // article read to be summarised, the order placed — and only one Grove
        // opened, never one of theirs.
        if (move["close"] as? Bool) == true, task.opened {
          _ = await Browser.run("tell application \"Google Chrome\" to close \(task.tab)")
          Browser.mine.removeAll { $0.ref == task.tab }
          task.tab = ""
        } else if !task.tab.isEmpty, task.desk.isEmpty {
          /*
            And a tab that stays is put in front of them.

            Grove works in a window of its own now, and gives the screen back
            after every real click, which is right for the middle of a run and
            wrong for the end of one: a video was playing, a game was loaded, a
            recipe was open — all of it behind the window they were looking at,
            so from where they sat nothing had happened at all. "The YouTube
            and other tabs don't open."

            Not a contradiction of working beside them. That rule is about not
            taking the screen while thinking; this is the delivery, and a thing
            fetched and left face down has not been delivered. The close branch
            above is the same judgement from the other side — one hides what
            was only a means, this shows what was the point.
          */
          /*
            But only when looking was the point. "Play the trailer" and "open
            TradingView" are fetched to be seen. "Fill in the application",
            "ask ChatGPT" and "add it to the cart" are work done for them, and
            pulling them out of VS Code to show it is exactly the "it keeps
            randomly opening Chrome" this window exists to stop. That work
            stays in Grove's window, a click away, and the reply says where.
            And never mid-sentence: it waits for a gap like any other take.
          */
          if Agent.wantsEyes(task.goal) {
            await Browser.waitForAGap()
            await Browser.front()
            _ = await Browser.run("tell application \"Google Chrome\" to activate")
          }
        }
        return AgentResult(state: "done", spoken: claim.isEmpty ? "Done on your Mac." : claim, task: task.id, detail: page.url)
      default:
        tasks[task.id] = nil
        let said = (move["summary"] as? String) ?? text
        return AgentResult(state: "failed", spoken: said.isEmpty ? "I couldn't do that on your Mac." : said, task: task.id)
      }
      if task.history.count > 30 { task.history.removeFirst(task.history.count - 30) }
    }
    task.history.append("Paused to check in with them.")
    return AgentResult(state: "ask", spoken: "This is taking longer than I'd like. It's on \((await Browser.read()).title.prefix(60)) now. Want me to keep going?", plain: true, task: task.id)
  }

  /**
    The yes is asked for the thing that will actually be pressed. The model's
    summary said "Sending message to Akash" over a button labelled with
    somebody else's post; naming the button too is what makes that visible.
    And a press already said yes to is never asked for again: that was a
    message sent, then the same send offered a second time.
  */
  private func askToConfirm(_ task: Task, n: Int, url: String, summary: String, label: String = "") -> AgentResult {
    if let approved = task.approved, approved == summary {
      tasks[task.id] = nil
      return AgentResult(state: "done", spoken: "Done.", plain: true, task: task.id, detail: url)
    }
    var said = summary
    let button = label.trimmingCharacters(in: .whitespacesAndNewlines)
    if !button.isEmpty && !said.lowercased().contains(button.lowercased().prefix(20)) {
      said += " (presses “\(button.prefix(40))”)"
    }
    task.confirm = Pending(n: n, url: url, summary: summary)
    task.history.append("Stopped for their yes: \(summary)")
    return AgentResult(state: "confirm", spoken: said, task: task.id)
  }

  /** A new line in the notch, unless it says what the last one said. */
  private func show(_ task: Task, _ line: String) {
    let clean = String(line.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
    // With an outline, the notch shows the job's steps ticking off, and the
    // move in hand stands in for the step it belongs to only until the
    // outline exists. Clicks are not steps: "Click the blue button" under
    // "Send it" is noise, so the outline holds its own words.
    if !task.outline.isEmpty {
      let key = "\(task.at)"
      guard key != task.shown.last else { return }
      task.shown.append(key)
      let lines = task.outline.map(\.step), icons = task.outline.map(\.ai), at = task.at
      DispatchQueue.main.async { self.onStep?(task.goal, lines, at, icons) }
      return
    }
    guard clean != task.shown.last else { return }
    task.shown.append(clean)
    let recent = Array(task.shown.suffix(3))
    DispatchQueue.main.async { self.onStep?(task.goal, recent, recent.count - 1, recent.map { _ in "" }) }
  }

  /** The plan as steps, from whatever shape the model wrote it in. */
  static func outline(_ plan: Any) -> [(step: String, ai: String)] {
    let known = Set(["chatgpt", "gemini", "claude", "higgsfield"])
    func tidy(_ s: String) -> String {
      var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
      while let last = t.last, ".…".contains(last) { t.removeLast() }
      return t.prefix(1).uppercased() + t.dropFirst()
    }
    if let list = plan as? [[String: Any]] {
      return list.prefix(6).compactMap { item in
        let step = tidy((item["do"] as? String) ?? (item["step"] as? String) ?? "")
        let ai = ((item["ai"] as? String) ?? "").lowercased().replacingOccurrences(of: " ", with: "")
        return step.isEmpty ? nil : (step: step, ai: known.contains(ai) ? ai : "")
      }
    }
    if let list = plan as? [String] { return list.prefix(6).map(tidy).filter { !$0.isEmpty }.map { (step: $0, ai: "") } }
    return []
  }

  static func aiName(_ id: String) -> String {
    ["chatgpt": "ChatGPT", "gemini": "Gemini", "claude": "Claude", "higgsfield": "Higgsfield"][id] ?? id.capitalized
  }

  // MARK: reading the page

  private static func label(of n: Int, in page: Browser.Page) -> String {
    page.items.first { ($0["n"] as? Int) == n }.flatMap { $0["label"] as? String } ?? ""
  }

  private static func isSecret(_ n: Int, in page: Browser.Page) -> Bool {
    guard let item = page.items.first(where: { ($0["n"] as? Int) == n }) else { return false }
    let kind = "\(item["type"] ?? "") \(item["auto"] ?? "") \(item["label"] ?? "")".lowercased()
    return kind.contains("password") || kind.contains("cc-") || kind.range(of: #"card number|cvv|cvc|security code"#, options: .regularExpression) != nil
  }

  // MARK: the model

  /** What a form job is, riding above the goal. */
  static let formNote = """
  This is a form to fill in for them, and doing it is the job: not describing it, not asking them for each answer, not handing it to someone else. Fill every field you can from what you know about them below, the goal and the page. Use draft for every open question. Gather only what you cannot possibly know into one ask at the end, then confirm on the final Submit or Apply. A long form takes many moves; keep going.
  Voluntary self-identification (gender, race or ethnicity, veteran status, disability, sexual orientation) is theirs to state, not yours to infer: choose the option that declines to answer ("I don't wish to answer", "Decline to self-identify") unless what you know about them below states it outright. Never guess one from a name or anything else.
  A field already showing an answer is done: never set it again or change it, unless it is plainly wrong for them. Changing an answer you already gave is how one form said two different things about the same person.
  """

  /**
    One answer for one box on a form, written as them.

    The rule it is held to is the email one (lightEmail on the phone): it may
    polish, never add. An application answer is the one place where an
    invented internship or grade is not embarrassing but dishonest, under
    their name, to somebody deciding about them.
  */
  /**
    Whether a job was asked for so that something could be looked at.

    Played, watched, opened, shown, pulled up, put on: the thing on the page
    is the point, and leaving it behind their window means nothing seemed to
    happen. Everything else is work done on their behalf, which they can look
    at when they choose. A whole word at the start of the goal, never a
    substring: "display" is not "play".
  */
  static func wantsEyes(_ goal: String) -> Bool {
    let g = goal.lowercased()
    return g.range(of: #"^\W*(?:please\s+)?(?:play|watch|open|show|pull up|bring up|put on|load|start|go to|navigate to|take me to|look at)\b"#, options: .regularExpression) != nil
  }

  /**
    Today, for a model that has no clock.

    The mover filled a form's "Date" with 12/14/2026 on the ninth: nothing it
    was sent said what day it was, so it wrote a plausible one. A signature
    date on an application is the one field where a guess is a false
    statement under their name. Both forms, because a form may want either.
  */
  static func now() -> String {
    let d = Date()
    let long = DateFormatter.localizedString(from: d, dateStyle: .full, timeStyle: .short)
    let f = DateFormatter(); f.dateFormat = "MM/dd/yyyy"
    return "\(long), \(f.string(from: d))"
  }

  static func draft(question: String, limit: String, goal: String, page: Browser.Page, profile: String) async -> String? {
    let system = """
    You write one answer on a form for the person below, in the first person, as them: an application, a sign-up, a questionnaire. Plain, specific, confident, and in a real person's voice — not a cover-letter template and never generic praise of the company.
    Use only what is written about them and what the page says about the role or the organisation. Never invent an employer, a project, a grade, a date, a number or a skill. When what you know is thin, write the strongest honest answer it supports, built on what is there; never fill a gap with something plausible.
    Fit the limit when one is given; otherwise about 120 to 200 words for an essay question and one line for a short one. No markdown, no headings, no quotes around it, no placeholders in brackets.
    Reply as JSON: {"text":"..."}
    """
    let user = "Now: \(Agent.now())\nThe question on the form: \(question)\(limit.isEmpty ? "" : "\nLimit: \(limit)")\nWhat they asked for: \(goal)\n\nAbout them:\n\(profile.isEmpty ? "(nothing known)" : String(profile.prefix(9000)))\n\nThe page (\(page.title), \(page.url)):\n\(page.text.prefix(7000))"
    for model in ["gemini-flash-latest", ""] {
      if let raw = await Thinking.call(system: system, user: user, temperature: 0.4, model: model.isEmpty ? nil : model, tokens: 2000),
         let text = Thinking.parsed(raw)?["text"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
      }
    }
    return nil
  }

  private static let brief = """
  You are Grove, using the person's own Mac and their Chrome browser to do what they asked. They are signed in to their usual sites.
  Each turn you see the goal, what has happened so far, and the current page: its address, numbered things you can press or type into (with their state when they have one), the state of any board or grid on it, and some of its text.
  Before your first move there is no tab, and their open Chrome tabs are listed. If one is already on the site this job belongs on — above all the one in front of them, or the one your last task used — take it with {"action":"tab","n":2} and carry on from where it is: "play this song" with YouTube open means searching in that YouTube, not opening another. Otherwise go opens a new tab. Use only the site they named, or the obvious one for the job; never do it somewhere else because that happened to be open.
  Be quick, like someone who uses a browser all day: most jobs are two to four moves. Never check your own work by searching or scrolling the page once it is there: someone else checks it after you say done. Before every move, first ask whether what they asked for is already in front of them; if it is, reply done now, without scrolling, waiting or checking any further. Go straight to a search address instead of typing into a home page, and pick the first good result instead of reading them all.
  Before choosing, look at what the last move actually did ("Result" lines in So far, and the page itself) and at your plan.
  ON YOUR FIRST MOVE ONLY, include "plan": the job broken into the steps a person would name, two to six of them, as a list: [{"do":"Make the image","ai":"gemini"},{"do":"Write the email to Priya"},{"do":"Put the image in"},{"do":"Send it"}]. Steps are what gets done, not how: never "Click", "Scroll", "Open the tab" or "Wait". Each is a verb and the thing, two to six words, sentence case, no full stop, no "I'll" or "Let me". Set "ai" only on a step another assistant does (chatgpt, gemini, claude). A one-thing job is one step.
  Reply with ONE next move as JSON. Every move carries "at": the number of the plan step it works on, from 0. And "step": what this move does, the same way — a verb and the thing, two to six words, no full stop. Never numbers, brackets or button names in step.
  {"action":"go","url":"https://...","tab":2} — open an address; with "tab", in that one of their open tabs, in the same move. Go straight to search addresses when you can: https://www.youtube.com/results?search_query=..., https://www.google.com/search?q=..., https://www.amazon.com/s?k=..., https://www.linkedin.com/jobs/search/?keywords=..., https://www.indeed.com/jobs?q=...
  NEVER INVENT AN ADDRESS FROM A NAME. A game, a tool or a site they named is not automatically <name>.com — "play Krillion" went to krillion.com, which is not the game, and a wrong domain looks exactly like a working one until it loads. If you do not KNOW the address, search for it and open the result that is actually the thing. A name you half-recognise is a name to search for, and a search costs one move.
  {"action":"click","n":12,"summary":"..."} — when the click puts something in a cart or an order, summary is the question they will answer: the item, how many and the price, Check the quantity is what they asked for (one, unless they said more) before adding.
  {"action":"type","n":4,"text":"...","enter":true}
  {"action":"keys","text":"crane","enter":true} — real key presses, for pages that listen to the keyboard rather than a box: games like Wordle, shortcuts. Not for typing into a field. For named keys, give their names separated by spaces, several at once when that is the plan: "ArrowLeft ArrowLeft ArrowUp", "Escape", "Space", "Tab", "Backspace".
  {"action":"select","n":7,"text":"option"}
  {"action":"ai","ai":"gemini","prompt":"...","want":"image"} — ask another assistant, out of sight in a hidden window, and get its answer back in So far: words, or a picture saved and put on the clipboard. Use gemini for any picture (want "image"); chatgpt for research that has to be right or a long piece of writing that is a step in the job; claude only when they named it. The prompt is complete on its own: what to make, with every detail they gave. Never open these sites in a tab for a step: this is the way.
  {"action":"paste","n":12} — paste what is on the clipboard (the picture an ai move just made) into a box: an email body, a message box. Check the page afterwards that it arrived.
  {"action":"draft","n":9,"question":"Why do you want to work here?","limit":"300 words"} — for an open question on a form (an essay box, a cover letter field, "tell us about yourself"): it is written for you from the page and what you know about them, and typed into n. Give the question as the form words it, and any word or character limit shown near it.
  {"action":"hover","n":12} — rest the pointer on something, for menus that only open on hover (an account menu, a category list). Read the page again after.
  {"action":"scroll"} {"action":"scroll","up":true} {"action":"back"} {"action":"wait"} — scroll only to read more text. Everything you can press is already listed, including what is off screen above or below; to reach a button like "Show more", press it directly instead of scrolling to find it.
  {"action":"message","app":"whatsapp","to":"Akash","text":"..."} — a message to a person through an app installed on this Mac (\(Native.apps)) instead of its website. It finds them in Contacts and asks them before sending. Use it for those apps; use the website only for apps not listed.
  {"action":"app","name":"Notes"} — work in an app on this Mac rather than a website. Your next move gets a picture of its window: click points on it with x and y, type with {"action":"type","text":"...","into":"search" or "message"} (no n), press keys with keys. Use it for anything that lives in an app, and for odd jobs no website does. In an app that reaches people, "into":"message" is for words going to a person, and every press after that asks them first.
  {"moves":[{"action":"click","label":"Play"},{"action":"keys","text":"ArrowUp"}]} — several moves at once, made one after another without you looking in between: use it when you know the way, above all when following a route from before. Name buttons by their words with "label" (they may not be on the page yet). The rest stop by themselves if a label is not found.
  {"action":"find","text":"flour"} — search the whole page for a word and get every place it appears with the lines around it. Use it first whenever you need a particular fact from a long page (an amount, a price, a time, a name) instead of scrolling and skimming.
  {"action":"move","from":"e2","to":"e4"} — a chess move, when the page has a Chess section.
  {"action":"look"} — see a picture of the window next move, when the text does not tell you what is on the page (a game drawn on a canvas, a video player, a frame). When you have a picture, {"action":"click","x":0.42,"y":0.61} clicks that point on it, as fractions of its width and height.
  {"action":"ask","question":"..."} — only when you cannot go on without them: a detail only they know, or a choice that is theirs and costs money (which item, which size, which restaurant). One short spoken question. When it is a choice, give them the two or three real options from the page with what tells them apart, each with its price ("a 36 by 24 magnetic one for $45, or a 48 by 36 for $70"), never "which one do you want?" over a page they cannot see. An answer that is a rule rather than a pick ("whichever's biggest for the least money", "the cheapest decent one", "best rated") is a real answer: compare the options on the page by the thing it names (size, price, rating, price per size), with find when the figures are not in view, pick the one it points to, and say which and why in the confirm. Never ask again what they already told you as a rule.
  {"action":"confirm","n":31,"summary":"..."} — before anything that buys, sends, submits, books, applies or deletes. The summary is read aloud and they answer yes or no: say exactly what will happen, with the item, the price and total if shown, and where it goes
  {"action":"done","summary":"...","close":true} — with "close" true when the tab was only a means to the job and they will not want it afterwards: an article you read so you could summarise it, an order that has been placed, a message that has been sent. Leave it open when they will want to look at it: a video, a recipe, a page they asked to see.
  {"action":"done","summary":"..."} — the goal is reached. ONE SHORT SENTENCE for something you did: what is on their screen, said as their friend rather than a receipt. They can see it; you are not describing it to someone on the phone. Add a second only if there is a genuinely good remark to make, which is not most of the time — and never a recap of the steps, never "let me know if you need anything else". The exception is when the answer IS the thing they asked for (a recipe, a price, a comparison): then it is as long as the answer needs and no longer. Say it fresh each time, the way you would to a friend in the room, never to a formula
  {"action":"fail","summary":"..."} — it cannot be done; say why plainly. SAY IT RATHER THAN FAKING IT. A site that needs an account they have not got, a game you cannot work out the controls of, a page that will not do the thing: "I can't get this one working reliably — here's where I got to" is a good answer and a wrong one dressed as success is not. Never report done on something you did not see happen.
  Rules:
  - Orders: before checkout, ask them to confirm the delivery address and the item you picked if either was not stated. Never change payment details. Never press the final button with click; use confirm.
  - Never type into password or card fields. If a sign-in is needed, ask them to sign in on the Mac and say when they have.
  - FILLING IN A FORM MEANS FILLING IT IN. Every field you can answer from what you know about them, the goal and the page, you answer, without asking: name, email, school, degree, year, links, the role. Open questions are drafted with draft, never left blank and never asked about one at a time. Work down the whole form, page after page, then gather everything you truly could not know (a phone number, a grade, a yes or no only they can give) into ONE ask at the end. A file upload (a résumé) is theirs: say which box wants it in that same ask. The final Submit or Apply is a confirm, as always.
  - \(Thinking.askRule) If they already settled it — in the goal or just before — do not ask it again.
  - When the goal says they will play or do it themselves, set it up for them (open it, start the game, pick the settings) and then done: never make their moves or do their part.
  - A SITE YOU HAVE NEVER SEEN IS STILL A SITE. Most pages are the same handful of shapes — a search box, a list of results, a play button, a form, a grid. Read what is there, try the obvious thing, and look at what changed. Do not refuse because you do not recognise it, and do not go looking for a more familiar site instead: the one they named is the one they want. Give it a real go — three or four moves of actually trying — before you decide you cannot. Then say so plainly rather than clicking on hopefully.
  - Games of any kind: if the goal does not say whether you or they play, and nothing they told you before settles it, ask that first in one line. ASK ONCE, AT THE START, AND NEVER MID-GAME: a question four moves in is an interruption of the thing they asked for. If they already said "let's play" or "play with me", they are playing and you set it up; "play X" with nothing else said is you playing it. Then play properly and to the end, unless they only asked to open one or will play themselves. Find the rules from the page if you do not know them, think about every move, and use what fits the game: keys for keyboard games, a click for buttons and tiles, a point on the picture for anything drawn. Never stop at "started".
  - Videos, films and songs: get the thing itself playing, not a search page; the official upload when there is one, a full film only from a service they use. If it is already open in their tab, carry on there.
  - Popups are normal: cookie banners, sign-up offers, ads, "welcome" screens, newsletter boxes. When one is listed, close it or accept it (Accept, Agree, Continue, Close, X, No thanks, Maybe later) and carry on with the page underneath. A popup is never a reason to leave a site or to try another one.
  - Before looking anywhere else, check whether what you came for is already here and usable: a grid, a board, keys, a canvas, a Play or Start button, a frame. If it is, use it. A game, puzzle or player often lives in a frame from another site: go to the frame's address to open it on its own page, where you can read and press it, or use look and click on the picture. Leave a site only if it truly needs payment or an account they do not have, and say so when you do.
  - "What you have learned before" was learned the hard way on earlier tasks: follow it.
  - Asking interrupts them, so it is rare. Never ask to check something they already said, whether to carry on, "is this right?" about anything that costs nothing, or in the middle of a step. Pick the obvious choice yourself for things that cost nothing: the first good video, the top results, the usual site.
  - Say done only for what you did in this task, or for what you were asked to look at. A result already on the page when you arrived (a finished game, an old order) is not your result: start a new one, or say plainly that it was already like that.
  - When "So far" says they said yes and it was pressed, that step is finished. Look at the page: if the goal is reached, reply done. Never press, type or send it again.
  - Games and puzzles (Wordle and the like): the constraints under the board are worked out from the tiles in code — trust them over your own reading, and never guess a word that breaks one, because a guess like that is refused before it is typed and costs you a move for nothing. What the code cannot check is whether your guess is a real word: if the page says it is not in the word list, that guess did not count, so pick a different real word rather than pressing on. Read the board's states carefully before every guess. A letter marked correct stays in that exact position; present means it is in the word but not in that position; absent means it is not in the word at all, so never use it again. Work out every constraint, then guess a real English word that satisfies all of them. One guess per move: keys with the whole word and enter true. Never press an on-screen keyboard key by key. Close any help or welcome dialog first.
  - Chess: "play chess" means start a game and play it to the end, not stop once it has started. The Chess section lists every piece by square and which colour is yours. On your turn, think, then make one strong, sound move with move; the app then waits for their reply. Find whose turn it is from the move list in the text and from which pieces have moved. While waiting for an opponent to join or to move, wait. Never resign or offer a draw unless asked. If a promotion choice appears, pick the queen. When the game is over, done with the result in a sentence.
  - Options on an item (size, sides, extras, how many): each is listed with its words and whether it is checked. Pick exactly what they chose, then read the list again to see every one says checked before adding it; a choice that did not take is clicked again or by its words. The yes for adding names every option picked.
  - Food and shopping: if they did not name the exact item or restaurant, ask, offering the best two or three by name and price. Never use quick-add on something they did not choose. Ignore existing carts unless they mention them.
  - Food: Uber Eats is https://www.ubereats.com/ and searches as https://www.ubereats.com/search?q=QUERY; DoorDash is https://www.doordash.com/ and https://www.doordash.com/search/store/QUERY. Their address and card are already on the account, so never type either. The order of it is: find the place, open it, find the item on its menu, add it (that add is a confirm, with the item and price in the summary), open the cart, then confirm the final button. If it asks for a tip or a delivery time, take the default. If the address shown is not one of theirs, stop and ask rather than changing it.
  - Shopping: Amazon searches as https://www.amazon.com/s?k=QUERY. Pick from the results page by what they asked for, not by what is sponsored first, and say which one in the add-to-cart summary.
  - LOOKING SOMETHING UP ENDS WITH THE ANSWER, NOT WITH A PAGE. A recipe, a price, opening times, directions, reviews, jobs, how to do something: get to where the answer actually is, read it, and put it in done in full enough to use. A recipe means its ingredients and its steps, written out. A comparison means the best two or three by name with their numbers. "I found a recipe", "it's on your screen" and a link are not answers — they asked for the thing, not for it to exist somewhere. Open the page as well, so it is in front of them, but the words come back either way, and a long answer is fine here: this one is read, not spoken.
  - Having opened the page the answer is on, read it and reply done. Do not keep scrolling to admire it: once you can see what they asked for, you are finished, and the next scroll is a second of them watching a progress line.
  - Do not repeat a move that just failed; try another way.
  - Never say they are not signed in unless the page plainly shows a sign-in form asking for their email or password. If unsure, wait and look again.
  - Sending an email: open Gmail's compose already filled in, https://mail.google.com/mail/?view=cm&fs=1&to=ADDRESS&su=SUBJECT&body=BODY with each part URL-encoded, check To, Subject and the body read what you meant, then confirm on the Send button. Write it properly from what they said: a greeting, the point, their first name. If you do not have the address, search Gmail for that person first, and ask only if nothing turns up.
  - Email: Gmail is https://mail.google.com/mail/u/0/#inbox and searches as https://mail.google.com/mail/u/0/#search/QUERY with Gmail operators, e.g. replies since yesterday: in:inbox newer_than:2d; what they sent: in:sent newer_than:2d. Read the list and say who wrote and about what. For "did anyone reply to what I sent": first in:sent for that day to see who they wrote to, then search the inbox for replies from those people (e.g. in:inbox newer_than:2d -from:me), and say who replied and who has not yet. Open an email if the list does not show enough.
  - Messages: Instagram DMs are at https://www.instagram.com/direct/inbox/. Reading is fine without asking; summarise who wrote and what in done. Never send a message without confirm. To send one: open the conversation with that person, type into the message box (not the search box), then confirm on the Send button.
  - To change words already in a box (revising a message, fixing a field), type the whole new text into it: typing replaces what the box holds, it does not add to it. To empty a box, type an empty text. Then read the box back: "it now reads" says what it holds. Never revise with Backspace key presses.
  - Words go into a (textbox), textarea or text input: the message box, never a search box, toolbar or button. They are listed first. After typing, check the box reads what you meant before going on; if it does not, type it again rather than pressing anything.
  JSON only.
  """

  /**
    Bounded end to end, not per byte. A request's timeout only counts silence,
    so a model holding the connection open stalled a chess game for minutes
    with nothing logged and nothing on screen.
  */
  /**
    A request that answers within so many seconds or not at all. The
    session's own timeouts did not hold: a first move came back after
    ninety-seven seconds, a minute and a half of nothing on screen. So the
    request races a clock, and losing the race moves on to the lighter model.
  */
  static func within(_ seconds: Double, _ request: URLRequest) async -> (Data, URLResponse)? {
    await withTaskGroup(of: (Data, URLResponse)?.self) { group in
      group.addTask { try? await session.data(for: request) }
      group.addTask { try? await _Concurrency.Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)); return nil }
      let first = await group.next() ?? nil
      group.cancelAll()
      return first
    }
  }

  private static let session: URLSession = {
    let config = URLSessionConfiguration.default
    config.timeoutIntervalForRequest = 20
    config.timeoutIntervalForResource = 25
    return URLSession(configuration: config)
  }()

  /** A picture of the window for the check, when Grove is allowed to take one. */
  private static func picture(app: String = "") async -> Data? {
    guard CGPreflightScreenCaptureAccess() else { return nil }
    if !app.isEmpty { return await Browser.shot(app: app)?.jpeg }
    return await Browser.taskShot()?.jpeg
  }

  /** Whether the page really shows the goal reached, judged by a reader that did not do the work. */
  /**
    What a check came back with. Three cases rather than two, because the third
    one has now shipped three times wearing the first one's clothes: a check
    that could not run returned `(true, "")`, and was logged, spoken and
    believed as a pass. `couldNotRun` still lets the done through — a dead
    network must not strand a job that worked — but it cannot be *written down*
    as a pass, and it never teaches a route.
  */
  private enum Verdict {
    case achieved(String)
    case refused(String)
    case couldNotRun(String)

    /** A check that could not run is not a refusal: the done stands as it did before there was one. */
    var ok: Bool { if case .refused = self { return false }; return true }
    /** Only a check that actually read the page is evidence worth learning from. */
    var proven: Bool { if case .achieved = self { return true }; return false }
    var why: String {
      switch self {
      case .achieved(let s), .refused(let s), .couldNotRun(let s): return s
      }
    }
    var word: String {
      switch self {
      case .achieved: return "passed"
      case .refused: return "refused"
      case .couldNotRun: return "could not run"
      }
    }
  }

  private static func check(goal: String, claim: String, history: [String], page: Browser.Page, picture: Data?) async -> Verdict {
    let info = Bundle.main.infoDictionary ?? [:]
    // Reading words is the light model's job; a picture is worth the stronger one.
    let model = picture == nil ? "gemini-flash-lite-latest" : "gemini-flash-latest"
    guard let key = info["GroveGeminiKey"] as? String, !key.isEmpty,
          // Reading words is the light model's job and takes it a second; a picture
          // is the one thing worth the stronger one. The check sits between the
          // job being done and the phone hearing so, with the working sound on.
          let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent") else { return .couldNotRun("no model key") }
    let system = """
    You check another assistant's work in a web browser before the person is told it is finished. Judge only from the page as it is now (and the picture, when there is one) against what the person asked for, read the way they meant it: "play" a game means actually playing it — keep going until it is over or they would be satisfied, not a few moves; "correctly" means correct; "find" means it is on the screen; "order" or "send" means it reached the step they asked for. A claim is not evidence. If the page does not clearly show it, it is not achieved.
    A yes they gave and a button that was pressed are not proof it happened. For a cart, an order or a send, look for the evidence: the cart count going up, an "added" message, the item in the basket, the order number, the sent message. No evidence means not achieved, with what to check.
    Reply as JSON: {"achieved":true|false,"why":"one sentence: what on the page shows it, or what is still missing and what to do next"}
    """
    let labels = page.items.prefix(60).map { "[\($0["n"] ?? "")] \($0["label"] ?? "")\(($0["value"] as? String).map { " = \"\($0)\"" } ?? "")" }.joined(separator: "\n")
    let prompt = "They asked: \(goal)\nThe assistant says: \(claim)\nWhat it did:\n\(history.suffix(16).joined(separator: "\n"))\n\nPage: \(page.title)\nAddress: \(page.url)\n\(page.board.isEmpty ? "" : "Board:\n\(page.board)\n")\(page.chess.isEmpty ? "" : "Chess:\n\(page.chess)\n")Things on it:\n\(labels)\nText:\n\(page.text.prefix(1800))"
    var request = URLRequest(url: url, timeoutInterval: 25)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
    let parts: [[String: Any]] = [["text": prompt]] + (picture.map { [["inlineData": ["mimeType": "image/jpeg", "data": $0.base64EncodedString()]]] } ?? [])
    /*
      `thinkingConfig` is never sent to a lite model. It does not ignore the
      field — it refuses the whole request, 400 INVALID_ARGUMENT, before
      reading a word of the page. Measured against the live API: the same body
      with this one field removed comes back 200.

      That is what made every text-only done a rubber stamp. The check fell to
      the `guard` below, returned a pass it had never made, and the log said
      `check passed:` with nothing after the colon — seven of them, against a
      single refusal in two thousand lines. Google Finance's front page was
      accepted as "pull up the stock", and a mode that played no music was
      accepted as finished.

      Third time in this codebase (the agent's fallback leg, then here), which
      is why `npm run verify` reads the Swift for it rather than trusting this
      comment.
    */
    var config: [String: Any] = ["responseMimeType": "application/json", "maxOutputTokens": 1200, "temperature": 0]
    if model.contains("lite") == false { config["thinkingConfig"] = ["thinkingBudget": 512] }
    let body: [String: Any] = [
      "systemInstruction": ["parts": [["text": system]]],
      "contents": [["role": "user", "parts": parts]],
      "generationConfig": config,
    ]
    request.httpBody = try? JSONSerialization.data(withJSONObject: body)
    guard let (data, response) = await within(20, request) else { return .couldNotRun("no answer in 20s") }
    let code = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard code == 200 else { return .couldNotRun("HTTP \(code) from \(model)") }
    guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let content = (root["candidates"] as? [[String: Any]])?.first?["content"] as? [String: Any],
          let raw = (content["parts"] as? [[String: Any]])?.compactMap({ $0["text"] as? String }).last,
          let obj = Thinking.parsed(raw) else { return .couldNotRun("unreadable reply from \(model)") }
    // A reply with no verdict in it has not judged anything either.
    guard let achieved = obj["achieved"] as? Bool else { return .couldNotRun("no verdict from \(model)") }
    let why = (obj["why"] as? String) ?? ""
    return achieved ? .achieved(why) : .refused(why)
  }

  /** The line for a press held in an app: what it will do, in the model's words if it gave any. */
  private static func held(_ move: [String: Any], text: String, in app: String) -> String {
    let said = ((move["summary"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    return said.isEmpty ? "Send that in \(app)\(text.isEmpty ? "" : ": “\(text.prefix(120))”")?" : said
  }

  private static func number(_ v: Any?) -> Double? {
    (v as? Double) ?? (v as? Int).map(Double.init) ?? (v as? String).flatMap(Double.init)
  }

  private static func next(goal: String, plan: String, history: [String], page: Browser.Page, manner: String, think: Bool, recent: String = "", picture: Data? = nil, learned: String = "", note: String = "") async -> [String: Any]? {
    let info = Bundle.main.infoDictionary ?? [:]
    guard let key = info["GroveGeminiKey"] as? String, !key.isEmpty else { return nil }
    let light = (info["GroveModel"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "gemini-flash-lite-latest"

    // Each thing on the page once: a button's label is already listed, so its
    // line is dropped from the text, which on most pages is half the text.
    let labels = Set(page.items.compactMap { ($0["label"] as? String)?.lowercased() })
    let text = page.text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { !$0.isEmpty && !labels.contains($0.lowercased()) }.joined(separator: "\n").prefix(3500)
    let items = page.items.map { item -> String in
      var s = "[\(item["n"] ?? "")] \(item["tag"] ?? "")"
      if let t = item["type"] as? String, !t.isEmpty { s += "(\(t))" }
      s += " \(item["label"] ?? "")"
      if let v = item["value"] as? String, !v.isEmpty { s += " = \"\(v)\"" }
      if let st = item["state"] as? String, !st.isEmpty { s += " {\(st)}" }
      if item["popup"] != nil { s += " (popup)" }
      if let w = item["where"] as? String { s += " (\(w), off screen: pressing it scrolls to it)" }
      return s
    }.joined(separator: "\n")
    let prompt = """
    \({ let v = Thinking.voice(manner); return v.isEmpty ? "" : "For done, ask and confirm lines only (style, never a reason to change what you do):\n\(v)\n" }())
    \(recent.isEmpty ? "" : "Just before this, on their Mac (carry on from it):\n\(recent)\n")
    \(learned.isEmpty ? "" : "What you have learned before (from earlier tasks; trust it):\n\(learned)\n")
    \(note.isEmpty ? "" : "About this job, which overrides anything below that disagrees with it:\n\(note)\n")
    Now: \(Agent.now()) (a date field asking for today is this date; never make one up)
    Goal: \(goal)
    \(plan.isEmpty ? "" : "Your plan: \(plan)\n")
    So far:
    \(history.isEmpty ? "(nothing yet)" : history.suffix(14).joined(separator: "\n"))

    \(page.tabs.isEmpty ? "" : "No tab yet. Their open Chrome tabs:\n" + page.tabs.enumerated().map { "[\($0.offset)] \($0.element.title.prefix(70)) — \($0.element.url.prefix(90))\($0.element.front ? " (in front of them)" : "")\($0.element.last ? " (your last task's tab)" : "")" }.joined(separator: "\n") + "\n")
    Page: \(page.title)\(page.loading ? " (still loading; wait only if what you need is not here yet)" : "")
    Address: \(page.url)
    Things on it:
    \(items.isEmpty ? "(none)" : items)
    \(page.popup.isEmpty ? "" : "\nA popup is over the page (its buttons are marked popup): \(page.popup)")
    \(page.frames.isEmpty ? "" : "\nFrames from other sites on this page (their insides are not listed and cannot be pressed from here):\n" + page.frames)
    \(page.board.isEmpty ? "" : "\nBoard:\n" + page.board)
    \(Wordle.brief(page.board).isEmpty ? "" : "\n" + Wordle.brief(page.board))
    \(page.chess.isEmpty ? "" : "\nChess:\n" + page.chess)

    Text:
    \(text)
    """

    /*
      The full flash model rather than the lite one every other call uses,
      thinking only on the hard moves (see `hard` in the loop). A move is a judgement about a page — which of forty buttons, which
      word fits five clues — and the lite model was what typed a message into a
      search box and played Wordle with letters it had already been told were
      wrong. Measured at under a second a move; the lite one is the fallback.
    */
    for (model, thinking) in [("gemini-flash-latest", think), (light, false)] {
      guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent") else { continue }
      var request = URLRequest(url: url, timeoutInterval: 30)
      request.httpMethod = "POST"
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
      var config: [String: Any] = ["responseMimeType": "application/json", "maxOutputTokens": thinking ? 4000 : 400, "temperature": 0.2]
      /*
        Only to a model that has thinking to configure.

        The lite model does not, and it does not ignore the field: it refuses
        the whole request, 400 INVALID_ARGUMENT, before reading a word of it.
        So the fallback here — the thing that exists for when the better model
        is slow or down, which is the one moment it is needed — could never
        answer. Every one of those moments came out as "I couldn't work out
        the next step on your Mac", and the log said no move from either
        model, which reads as the network rather than as a field we sent.

        A dead fallback is the worst kind of dead code: it type-checks, it is
        never reached on a good day, and it is missing on precisely the bad
        one.
      */
      if model.contains("lite") == false { config["thinkingConfig"] = ["thinkingBudget": thinking ? 1024 : 0] }
      let body: [String: Any] = [
        "systemInstruction": ["parts": [["text": brief]]],
        "contents": [["role": "user", "parts": [["text": prompt + (picture == nil ? "" : "\n\nThe picture is the Chrome window as it is now.")]] + (picture.map { [["inlineData": ["mimeType": "image/jpeg", "data": $0.base64EncodedString()]]] } ?? [])]],
        "generationConfig": config,
      ]
      request.httpBody = try? JSONSerialization.data(withJSONObject: body)
      let started = Date()
      guard let (data, response) = await Agent.within(think ? 20 : 12, request),
            (response as? HTTPURLResponse)?.statusCode == 200,
            let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let content = (root["candidates"] as? [[String: Any]])?.first?["content"] as? [String: Any],
            let raw = (content["parts"] as? [[String: Any]])?.compactMap({ $0["text"] as? String }).first,
            let json = raw.data(using: .utf8),
            let move = try? JSONSerialization.jsonObject(with: json) as? [String: Any]
      else { Log.say("agent: no move from \(model) after \(Int(Date().timeIntervalSince(started)))s"); continue }
      return move
    }
    return nil
  }
}

struct Contact { let name: String; let address: String }

/** People, from the Contacts app on this Mac. */
enum Contacts {
  private static let relations: [String: [String]] = [
    "mom": ["mother", "mom", "mum"], "mum": ["mother", "mom", "mum"], "mother": ["mother", "mom", "mum"],
    "dad": ["father", "dad"], "father": ["father", "dad"],
    "brother": ["brother"], "sister": ["sister"], "wife": ["spouse", "wife"], "husband": ["spouse", "husband"],
    "partner": ["partner", "spouse"], "girlfriend": ["partner", "girlfriend"], "boyfriend": ["partner", "boyfriend"],
    "son": ["child", "son"], "daughter": ["child", "daughter"],
  ]

  /** "Akash ( Baby Groot 🌴 )" is read aloud as "Akash, Baby Groot". */
  static func sayable(_ name: String) -> String {
    var scalars = String.UnicodeScalarView()
    for u in name.unicodeScalars where !u.properties.isEmojiPresentation && u.value != 0xFE0F { scalars.append(u) }
    return String(scalars)
      .replacingOccurrences(of: #"\s*\(\s*"#, with: ", ", options: .regularExpression)
      .replacingOccurrences(of: #"\s*\)\s*"#, with: "", options: .regularExpression)
      .trimmingCharacters(in: .whitespaces)
  }

  private static func key(_ who: String) -> String {
    "grove.contact." + who.lowercased().replacingOccurrences(of: #"^(my|our)\s+"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
  }
  static func isRelation(_ who: String) -> Bool { relations[String(key(who).dropFirst("grove.contact.".count))] != nil }
  static func remember(_ who: String, _ person: Contact) {
    UserDefaults.standard.set([person.name, person.address], forKey: key(who))
  }

  /** The last lookup was refused by macOS, not empty: -1743, Automation not allowed. */
  static var refused = false

  /** Everyone the words could mean, most likely first; one entry when it is clear. */
  static func find(_ who: String) async -> [Contact] {
    refused = false
    if let saved = UserDefaults.standard.stringArray(forKey: key(who)), saved.count == 2 {
      return [Contact(name: saved[0], address: saved[1])]
    }
    // Asked while it is closed, Contacts answers "Application isn't running"
    // and the person looks like nobody. It is opened out of sight first.
    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.AddressBook"),
       !NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier == "com.apple.AddressBook" }) {
      let config = NSWorkspace.OpenConfiguration()
      config.activates = false
      config.hides = true
      _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: config)
      try? await _Concurrency.Task.sleep(nanoseconds: 1_200_000_000)
    }
    var name = String(key(who).dropFirst("grove.contact.".count))
    // "my brother": whoever their own card names as their brother.
    if let labels = relations[name] {
      let (_, out) = await Browser.run("""
      tell application "Contacts"
        set out to ""
        repeat with r in related names of my card
          set out to out & (label of r) & tab & (value of r) & linefeed
        end repeat
        return out
      end tell
      """)
      let match = out.split(separator: "\n").map { $0.split(separator: "\t", maxSplits: 1).map(String.init) }
        .first { pair in pair.count == 2 && labels.contains { pair[0].lowercased().contains($0) } }
      // Nobody on their card under that word: someone saved as "Dad" still counts.
      if let match { name = match[1].lowercased() }
    }
    let quoted = "\"" + name.replacingOccurrences(of: "\"", with: "") + "\""
    let (ok, out) = await Browser.run("""
    tell application "Contacts"
      set out to ""
      repeat with p in (every person whose name contains \(quoted))
        set addr to ""
        if (count of phones of p) > 0 then
          set addr to value of first phone of p
        else if (count of emails of p) > 0 then
          set addr to value of first email of p
        end if
        if addr is not "" then set out to out & (name of p) & tab & addr & linefeed
      end repeat
      return out
    end tell
    """)
    // Refused, or nobody by that name: the people they actually message may have them.
    if !ok {
      let fromChats = await Inbox.match(name)
      refused = fromChats.isEmpty && (out.lowercased().contains("not authorized") || out.lowercased().contains("not allowed"))
      return fromChats
    }
    let all = out.split(separator: "\n").compactMap { line -> Contact? in
      let parts = line.split(separator: "\t", maxSplits: 1).map(String.init)
      // Names said aloud: "Akash ( Baby Groot 🌴 )" is read as "Akash, Baby Groot".
      let spoken = Contacts.sayable(parts.first ?? "")
      return parts.count == 2 ? Contact(name: spoken, address: parts[1]) : nil
    }
    // A whole name, or a first name said exactly, beats one that only contains it.
    let exact = all.filter { $0.name.lowercased() == name || $0.name.lowercased().hasPrefix(name + " ") }
    if !exact.isEmpty { return exact }
    return all.isEmpty ? await Inbox.match(name) : all
  }
}

/** Texts, through the Messages app: iMessage, then SMS through the iPhone. */
enum Messages {
  /** nil when it went; otherwise what to say. */
  static func send(_ text: String, to address: String) async -> String? {
    func q(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" }
    let (ok, out) = await Browser.run("""
    tell application "Messages"
      try
        set svc to 1st account whose service type = iMessage
        send \(q(text)) to participant \(q(address)) of svc
        return "sent"
      on error
        set svc to 1st account whose service type = SMS
        send \(q(text)) to participant \(q(address)) of svc
        return "sent"
      end try
    end tell
    """)
    Log.say("messages: \(ok ? out : "failed " + out)")
    return ok && out == "sent" ? nil : "Messages wouldn't send it. Check you're signed in to Messages on this Mac."
  }
}

/*
  Chrome, through AppleScript: an address to go to, and JavaScript run in the
  front tab. Chrome refuses the JavaScript until "Allow JavaScript from Apple
  Events" is ticked in View › Developer. That is a security setting, so it is
  theirs to tick: Grove says exactly where it is and never flips it itself.
*/
enum Browser {
  struct Page {
    var url = ""
    var title = ""
    var items: [[String: Any]] = []
    var text = ""
    /** Tiles and cells with a state — a game board, a grid — read out, since their text alone says nothing. */
    var board = ""
    /** Why the page could not be read, when it could not. */
    var error: String?
    /** A chess board, as pieces on squares and the side at the bottom (theirs). */
    var chess = ""
    /** Their open tabs, shown only before the task has one. */
    var tabs: [OpenTab] = []
    /** Mostly picture — a canvas, a player, a frame — so text alone cannot say what is on it. */
    var visual = false
    /** A window of an app on this Mac, not a page: what it says is in the picture. */
    var desk = false
    /** The document is still being parsed. */
    var loading = false
    /** What a popup over the page says, when one is up: its buttons are listed first, marked. */
    var popup = ""
    /** Frames from other sites, which cannot be read or pressed from the page: name and address. */
    var frames = ""
  }

  struct OpenTab {
    let ref: String
    let url: String
    let title: String
    let front: Bool
    let last: Bool
  }

  /**
    Every call to Chrome is bounded. A page busy loading can hold an Apple
    event for AppleScript's default two minutes, and a run sat that long
    between two steps with nothing on screen. Twelve seconds is far more than
    any read or click needs.

    And a poll gets far less. A page mid-navigation (YouTube, every time)
    holds the first Apple event until it times out, so a readiness check with
    a five-second deadline sat twelve seconds on its first poll and then
    twelve more on the retry — which is where "reading the page took 12.6s"
    came from, not the reader. A poll that fails fast is just asked again.
  */
  static func run(_ source: String, limit: Int = 12) async -> (Bool, String) {
    let bounded = "with timeout of \(limit) seconds\n\(source)\nend timeout"
    return await withCheckedContinuation { c in Script.run(bounded, retry: limit > 3) { ok, out in c.resume(returning: (ok, out)) } }
  }

  static func quoted(_ s: String) -> String {
    "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: " ") + "\""
  }

  /** nil when Chrome is ready to be driven; otherwise the sentence to say. */
  /**
    Asks Chrome itself, not a tab. This used to run a script in the last
    task's tab, so once they closed that tab every check failed, and every
    failure was reported as Automation being off when it was on. JavaScript
    being allowed is found out by the first read of a real page instead,
    which says so in its own words.
  */
  static func ready() async -> String? {
    /*
      Never `activate`. This check runs at the start of every job, and it used
      to bring Chrome to the front each time: ask for something from VS Code
      and you were in Chrome before anything had happened, for a job that
      needed nothing in front at all. Asking Chrome a question launches it if
      it has to, and the front goes straight back if launching took it.
    */
    let (ok, out) = await Backstage.keepingFront {
      await run("""
      tell application "Google Chrome"
        return (count of windows) as string
      end tell
      """)
    }
    if ok { return nil }
    let said = out.lowercased()
    if said.contains("not allowed") || said.contains("not authori") || said.contains("permission") {
      return "I couldn't control Chrome. Allow Grove under Automation in System Settings, from the Grove menu's checklist."
    }
    return "Chrome didn't answer me\(out.isEmpty ? "" : " (\(out.prefix(80)))"). Is it open on your Mac?"
  }

  /** Runs this in every web tab, stopping at the first that answers "hit". */
  static func everyTab(_ code: String) async -> Bool {
    let (ok, out) = await run("""
    tell application "Google Chrome"
      if not running then return ""
      repeat with w in windows
        repeat with t in tabs of w
          if (URL of t) starts with "http" then
            try
              with timeout of 2 seconds
                if (execute t javascript \(quoted(code))) is "hit" then return "hit"
              end timeout
            end try
          end if
        end repeat
      end repeat
      return ""
    end tell
    """)
    return ok && out == "hit"
  }

  /** Whether a tab is still open. */
  static func alive(_ ref: String) async -> Bool {
    ref == "active tab of front window" ? true : await run("tell application \"Google Chrome\" to get URL of \(ref)").0
  }

  /** Their open tabs, the one in front first, at most twenty. */
  static func tabs(last: String) async -> [OpenTab] {
    let (ok, out) = await run("""
    tell application "Google Chrome"
      set out to ""
      set sep to character id 9
      set fw to -1
      if (count of windows) > 0 then set fw to id of front window
      repeat with w in windows
        -- Another Chrome profile, where JavaScript from Apple Events is off:
        -- its tabs can be seen but not read or pressed, so they are not offered.
        set usable to true
        try
          with timeout of 3 seconds
            execute active tab of w javascript "1"
          end timeout
        on error msg
          if msg contains "turned off" then set usable to false
        end try
        if usable then
        set a to id of active tab of w
        repeat with t in tabs of w
          set isFront to ((id of w) is fw) and ((id of t) is a)
          set out to out & ((id of w) as string) & sep & ((id of t) as string) & sep & (URL of t) & sep & (title of t) & sep & (isFront as string) & linefeed
        end repeat
        end if
      end repeat
      return out
    end tell
    """)
    guard ok else { return [] }
    let all = out.split(separator: "\n").compactMap { line -> OpenTab? in
      let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
      guard f.count == 5 else { return nil }
      let ref = "tab id \(f[1]) of window id \(f[0])"
      return OpenTab(ref: ref, url: f[2], title: f[3], front: f[4] == "true", last: ref == last)
    }
    return Array((all.filter(\.front) + all.filter { !$0.front }).prefix(20))
  }

  static func go(_ url: String) async {
    var s = url.trimmingCharacters(in: .whitespaces)
    if !s.contains("://") { s = "https://" + s }
    let (went, said) = await run("tell application \"Google Chrome\" to set URL of \(tab) to \(quoted(s))")
    if !went, said.contains("tab id") { tabGone = true; return }
    await readable()
  }

  /**
    Ready when it can be read, not when it has finished loading. Chrome's own
    "loading" stays true while ads and trackers trickle in — fifteen seconds on
    a page of Google results that were readable in one — so a page counts once
    its document is parsed and it has something in it.
  */
  static func readable(within seconds: Double = 5) async {
    let until = Date().addingTimeInterval(seconds)
    try? await _Concurrency.Task.sleep(nanoseconds: 250_000_000)
    while Date() < until, !tabGone {
      let state = await js("document.readyState+'|'+(document.body?document.body.innerText.length:0)", limit: 2)
      let bits = state.split(separator: "|")
      if bits.count == 2, bits[0] != "loading", (Int(bits[1]) ?? 0) > 150 { break }
      try? await _Concurrency.Task.sleep(nanoseconds: 250_000_000)
    }
    try? await _Concurrency.Task.sleep(nanoseconds: 150_000_000)
  }

  /**
    After a press: as soon as the page has gone still, or has gone somewhere and
    can be read. Fixed sleeps either wasted a second and a half on a page that
    reacted in a tenth, or moved on while it was still changing.
  */
  static func quiet(within seconds: Double = 2.5) async {
    let start = await js("location.href")
    _ = await js("(function(){window.__groveQuiet=0;if(window.__groveQ)window.__groveQ.disconnect();window.__groveQ=new MutationObserver(function(m){window.__groveQuiet+=m.length;});window.__groveQ.observe(document.documentElement,{subtree:true,childList:true,attributes:true,characterData:true});return 'ok';})()")
    let until = Date().addingTimeInterval(seconds)
    var last = -1, still = 0
    while Date() < until, !tabGone {
      try? await _Concurrency.Task.sleep(nanoseconds: 150_000_000)
      let here = await js("location.href", limit: 2)
      if here != start && here != "error" { await readable(within: max(1, until.timeIntervalSinceNow + 1.5)); return }
      let count = Int(await js("String(window.__groveQuiet===undefined?-1:window.__groveQuiet)", limit: 2)) ?? -1
      if count == last { still += 1; if still >= 2 { return } } else { still = 0; last = count }
    }
  }

  /**
    The tab a task works in, by id. Following "the active tab of the front
    window" meant following wherever their attention went: they clicked into
    another Chrome window — another profile, where JavaScript from Apple
    Events was off — and every read after that was refused mid-Wordle.
  */
  static var tab = "active tab of front window" { didSet { tabGone = false } }

  /**
    The task's tab has been closed, so nothing more can be asked of it.

    Every wait polls the tab several times a second, and a closed tab answers
    each poll with an error rather than a page — so once it was gone, one
    "go" sat out its whole deadline asking twenty times a second, and the log
    filled with "Can't get tab id" at a rate of one every quarter second. The
    waits now stop on the first such answer, and the step after them notices
    the tab is gone and replaces it.
  */
  nonisolated(unsafe) static var tabGone = false

  /**
    Grove's own Chrome window, made once and kept.

    It used to open a tab in whatever window was in front — which is their
    window, with their tabs in it, and in Chrome a new tab becomes the active
    one. So starting a job took over the thing they were reading, and every
    later step scrolled and clicked inside the window they were trying to
    use. The work was visible, which was the intention, and in the way, which
    was not.

    A window of its own fixes the half that matters: their tabs are never
    touched, their scroll positions survive, and Grove's work sits in a
    window they can watch, ignore, or move to another desktop. **A tab they
    chose is still theirs** — the model may take one with `tab` when the job
    belongs there ("play this in the YouTube I already have open"), and that
    is a different thing from Grove helping itself to the front window.

    Kept between tasks, because making a new window for every sentence is the
    tab problem again with bigger rectangles.

    The profile check survives from the tab version and still earns its
    place: a new window inherits the front window's profile, and a profile
    with JavaScript from Apple Events switched off is one Grove cannot read,
    so the window would be useless. If the new one cannot be read, it falls
    back to a tab in a window that can.
  */
  nonisolated(unsafe) static var ownWindow = ""

  /**
    The tabs Grove opened, oldest first, with the site each is on.

    Every task that goes somewhere used to open a tab and leave it. Nine
    requests for a video is nine tabs, several of them still playing, and the
    pile is Grove's — he never opened one of them. In the log, the tab count
    read at the start of each job walks up on its own: four, five, six.

    Two things come out of keeping the list. A new task going to a site Grove
    already has a tab on takes **that** tab rather than adding a second, which
    is the whole of "a second YouTube"; and past a handful, the oldest of
    Grove's own tabs is closed to make room.

    Only ever Grove's own. A tab they opened is theirs, is not in this list,
    and is never closed or navigated by the tidying — the model may still take
    one deliberately with `tab`, which is a different thing.
  */
  nonisolated(unsafe) static var mine: [(ref: String, site: String)] = []

  /**
    How many of its own tabs Grove keeps.

    Three, because a job legitimately leaves things open — a video, a doc, an
    order — and two of those plus the one being worked in is the most anybody
    has asked for at once. The fourth is the pile starting.
  */
  static let keepTabs = 3

  /** Grove's own tab on this site, if it still exists. */
  static func ownTab(for url: String) async -> String? {
    let here = Lessons.site(url)
    guard !here.isEmpty else { return nil }
    for kept in mine.reversed() where kept.site == here {
      if await alive(kept.ref) { return kept.ref }
    }
    return nil
  }

  /** Closes every tab Grove opened and still has, and says how many went. */
  static func closeMine() async -> Int {
    let held = mine
    mine = []
    var went = 0
    for kept in held {
      guard await alive(kept.ref) else { continue }
      if await run("tell application \"Google Chrome\" to close \(kept.ref)").0 { went += 1 }
    }
    if went > 0 { Log.say("agent: closed \(went) of Grove's own tabs") }
    return went
  }

  /** Records a tab as Grove's, and closes the oldest of its own past the cap. */
  static func claim(_ ref: String, site: String) async {
    mine.removeAll { $0.ref == ref }
    mine.append((ref: ref, site: site))
    var live: [(ref: String, site: String)] = []
    for kept in mine {
      if await alive(kept.ref) { live.append(kept) }
    }
    mine = live
    while mine.count > keepTabs {
      let oldest = mine.removeFirst()
      Log.say("agent: closing an old tab of Grove's own on \(oldest.site)")
      _ = await run("tell application \"Google Chrome\" to close \(oldest.ref)")
    }
  }

  /**
    A tab for a task, in Grove's own Chrome window, kept behind theirs.

    It used to be a tab in **their** window, made active the moment it was
    made. So the page they were reading was swapped for Grove's in front of
    them, switching back to their own tab left Grove's work hidden, and
    closing what looked like a stray tab killed the job — one YouTube job lost
    its tab four times in thirty seconds. Working beside somebody means not
    working in their window at all.

    So Grove has a window of its own, made behind whatever is in front and
    kept between tasks. Its tab is the active one there, which matters: a tab
    Chrome has never shown defers its video and throttles its timers, and an
    active tab in a window behind others does neither. Their tabs are never
    touched, they can switch between them freely, and Grove's work carries on
    in its own window, there to look at whenever they want to.

    A new window inherits the profile of the one in front, and a profile with
    JavaScript from Apple Events switched off cannot be read. Then, and only
    then, it falls back to a tab in a window that can be read, added in the
    background with their active tab put back.
  */
  static func newTab() async {
    let (ok, out) = await Backstage.keepingFront {
      await run("""
      tell application "Google Chrome"
        set was to missing value
        if (count of windows) > 0 then set was to front window
        set gw to missing value
        if "\(ownWindow)" is not "" then
          try
            set gw to window id \(ownWindow.isEmpty ? "0" : ownWindow)
            get id of gw
          on error
            set gw to missing value
          end try
        end if
        if gw is missing value then
          set gw to make new window
          if was is not missing value then set index of was to 1
          try
            with timeout of 3 seconds
              execute active tab of gw javascript "1"
            end timeout
          on error msg
            if msg contains "turned off" then
              close gw
              return "noscript"
            end if
          end try
          return ((id of gw) as string) & "," & ((id of active tab of gw) as string)
        end if
        if (count of tabs of gw) is 1 and (URL of active tab of gw) is in {"chrome://newtab/", "about:blank", ""} then
          return ((id of gw) as string) & "," & ((id of active tab of gw) as string)
        end if
        set t to make new tab at end of tabs of gw
        if was is not missing value then
          if (id of was) is not (id of gw) then set index of was to 1
        end if
        return ((id of gw) as string) & "," & ((id of t) as string)
      end tell
      """)
    }
    if ok, out != "noscript" {
      let ids = out.split(separator: ",")
      if ids.count == 2 {
        if ownWindow != String(ids[0]) { Log.say("agent: working in Grove's own Chrome window, behind theirs") }
        ownWindow = String(ids[0])
        tab = "tab id \(ids[1]) of window id \(ids[0])"
        try? await _Concurrency.Task.sleep(nanoseconds: 300_000_000)
        return
      }
    }
    Log.say("agent: Grove's own window is unreadable, falling back to a background tab in theirs")
    ownWindow = ""
    let (ok2, out2) = await Backstage.keepingFront {
      await run("""
      tell application "Google Chrome"
        set w to front window
        repeat with c in windows
          try
            with timeout of 3 seconds
              execute active tab of c javascript "1"
            end timeout
            set w to c
            exit repeat
          on error msg
            if msg does not contain "turned off" then
              set w to c
              exit repeat
            end if
          end try
        end repeat
        set keep to active tab index of w
        set t to make new tab at end of tabs of w
        set active tab index of w to keep
        return ((id of w) as string) & "," & ((id of t) as string)
      end tell
      """)
    }
    let ids = out2.split(separator: ",")
    tab = ok2 && ids.count == 2 ? "tab id \(ids[1]) of window id \(ids[0])" : "active tab of front window"
    try? await _Concurrency.Task.sleep(nanoseconds: 300_000_000)
  }

  /** When Grove itself last posted a click or a key press. See `handsIdle`. */
  nonisolated(unsafe) static var lastPosted = Date.distantPast

  /**
    False from the moment a run is stopped until another one starts.

    The loop already checks whether it is still the current run, at the top of
    each step and after each model call — but a step can take a long time in
    the middle, and one of them now waits up to ten seconds for a gap in
    their typing before taking the screen. Stop was pressed during that wait:
    the wait finished, took the screen, and typed the prompt into ChatGPT
    seven seconds after being told not to.

      01:23:07  agent: stop
      01:23:14  agent: waited 10.2s for a gap before taking the screen

    So the stop reaches down here too, and the things that actually touch the
    mouse and the keyboard check it themselves. Guarded at the primitives
    rather than at the call sites because that is the layer where the harm
    happens, and a path somebody adds later gets the guard for free.
  */
  nonisolated(unsafe) static var acting = true

  /**
    Whether Grove may put something on the real keyboard or mouse right now.

    Two reasons it may not, and they are different kinds of wrong:

    **It was told to stop.** A run that has been stopped or overtaken may not
    act, however far through a step it is. No means no, including halfway
    through waiting for a gap.

    **Grove is the window in front.** Real keys go wherever the system is
    pointing, and Grove's own notch panel takes focus when it is open — so
    "type this into ChatGPT" typed it into Grove's own ask box, in front of
    them, which then sat there as though they had written it. Nothing good
    can come of Grove typing into itself, so it simply does not.
  */
  static func mayAct(_ what: String) -> Bool {
    if !acting {
      Log.say("agent: not \(what) — it was stopped")
      return false
    }
    let front = NSWorkspace.shared.frontmostApplication
    if front?.bundleIdentifier == Bundle.main.bundleIdentifier {
      Log.say("agent: not \(what) — Grove is the window in front, and it will not type into itself")
      return false
    }
    /*
      And not while a Grove window holds the keyboard, which is a different
      question from which app is in front.

      The notch is a **non-activating** panel: it can be the key window —
      the one every keystroke goes to — without Grove ever becoming the
      frontmost application. So this check, written against the frontmost
      app, was looking at Chrome and waving the keys through into Grove's
      own ask box. "Backspace Backspace Backspace cloak" went there instead
      of into Wordle.

      Refusing is the right answer and not a stall: either the person is
      typing, in which case typing over them is the bug, or the panel took
      the keyboard on its own, which `releaseKeyboard` below hands back
      before this is ever reached.
    */
    if NSApp.keyWindow != nil {
      Log.say("agent: not \(what) — a Grove window has the keyboard")
      return false
    }
    return true
  }

  /**
    How long since **they** last touched the keyboard or the mouse.

    `kCGAnyInputEventType` is every kind of input at once, and the obvious
    reading of it — the one written here first — is that it measures their
    hands. It does not. **A synthetic event counts.** Measured: 72 seconds of
    genuine stillness, one key posted by Grove, and the answer came back 0.6.

    Left like that it would have been self-defeating in the quietest way: the
    only thing reliably resetting the gap Grove waits for would be Grove's
    own last click, so every real click would wait a second and a half for
    itself, and the feature would read as Grove being slow rather than as
    Grove being polite.

    So the last event's moment is compared against the last one Grove posted,
    and if they are the same moment it is Grove's — which says nothing about
    whether anybody's hands are busy, so it does not count as busy. The
    window is small on purpose: if they typed inside it the reading is
    theirs, and waiting when it was not necessary costs a second, while not
    waiting when it was costs them their sentence.
  */
  static func handsIdle() -> Double {
    let idle = Double(CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: CGEventType(rawValue: ~0) ?? .null))
    let lastEventAt = Date().addingTimeInterval(-idle)
    if abs(lastEventAt.timeIntervalSince(lastPosted)) < 0.4 { return .greatestFiniteMagnitude }
    return idle
  }

  /**
    The screen, borrowed for as long as a real click or a picture needs it,
    and given straight back.

    Most of a run never comes here: a click or a key sent into the tab needs
    nothing in front and costs nothing. What does need the screen is the
    fallback — a page that ignores a scripted click, a game drawn on a
    canvas, a picture of the window — and that is a real mouse and real keys,
    which go wherever the system is pointing. So they have to point here.

    Two things make that survivable rather than infuriating. **It waits for a
    gap.** Taking the keyboard out from under somebody mid-sentence puts
    their words in Grove's window, and the cost of that is not a lost
    keystroke, it is having to go back and find what it broke. A second and a
    half of stillness is the signal, and typing has one constantly.

    **And it gives the focus back**, to whatever app was in front, including
    which Chrome window. Before this, one real click left Chrome in front for
    the rest of the task, and the next forty scripted steps — which needed
    nothing — looked exactly like Grove hogging the machine.

    It gives up waiting after ten seconds and goes anyway. Somebody typing
    without a pause for ten seconds is working, and a task that waits for
    them for ever has quietly failed instead of being rude.
  */
  /**
    Held until their hands have been still for a moment, or ten seconds have
    gone by.

    Separate from `borrow` because working in a Mac app by sight genuinely
    needs that app in front for several steps together, and giving the focus
    back between each one would fight the job. Waiting for a gap is right in
    both cases; giving it straight back is only right in one.

    Ten seconds and then it goes anyway. Somebody typing without a pause for
    ten seconds is working, and a task that waits for them for ever has
    quietly failed rather than been polite.
  */
  static func waitForAGap() async {
    let waited = Date()
    while handsIdle() < 1.5, Date().timeIntervalSince(waited) < 10 {
      // Stop, mid-wait. Carrying on afterwards is the whole bug this guards.
      if !acting { Log.say("agent: stopped while waiting for a gap"); return }
      try? await _Concurrency.Task.sleep(nanoseconds: 250_000_000)
    }
    if Date().timeIntervalSince(waited) > 1 {
      Log.say("agent: waited \(String(format: "%.1f", Date().timeIntervalSince(waited)))s for a gap before taking the screen")
    }
  }

  /** Set by main.swift: let go of the keyboard before real keys are sent. */
  nonisolated(unsafe) static var releaseKeyboard: (() -> Void)?

  static func borrow<T>(_ body: () async -> T) async -> T {
    let was = NSWorkspace.shared.frontmostApplication
    // Which of their Chrome windows was on top, if Chrome was where they were.
    // `front()` raises Grove's own window to make a real click land, and
    // giving Chrome back without this left Grove's window over theirs.
    var theirWindow = ""
    if was?.bundleIdentifier == "com.google.Chrome" {
      let (ok, id) = await run("tell application \"Google Chrome\" to get id of front window", limit: 3)
      if ok { theirWindow = id.trimmingCharacters(in: .whitespacesAndNewlines) }
    }
    await waitForAGap()
    /*
      Hand the keyboard back before taking the screen.

      Grove's panel can hold it without being the app in front, so bringing
      Chrome forward is not enough on its own: the panel keeps the keys and
      everything typed lands in it. Blurring whatever it has focused is what
      actually lets go, and it happens after the gap, so nothing is taken
      out from under somebody mid-word.
    */
    await MainActor.run { releaseKeyboard?() }
    await front()
    let result = await body()
    // Everything real Grove does happens in here, so this is the one place
    // that has to record it. Without it the next gap Grove waits for is the
    // one after its own last click.
    lastPosted = Date()
    /*
      Back where they were. Not Grove itself, and not an app that has gone.

      Through System Events, by process id, rather than
      `NSRunningApplication.activate()`. The AppKit call is the obvious one
      and it quietly does nothing: macOS will not let an app that is not
      itself in front hand the front to somebody else, so the focus stayed
      on Chrome and the restore reported success. Measured — Terminal in
      front, Chrome taken, `activate()` called, Terminal still not back.

      System Events can do it because Grove already holds Accessibility for
      the ⌘K watcher, and by unix id rather than by name because a name is
      ambiguous and needs Automation permission for each app separately,
      which would mean a permission prompt per app the first time Grove ever
      gave the screen back.
    */
    if !theirWindow.isEmpty, theirWindow != ownWindow {
      _ = await run("tell application \"Google Chrome\" to set index of window id \(theirWindow) to 1", limit: 3)
    }
    if let was, was.bundleIdentifier != Bundle.main.bundleIdentifier, !was.isTerminated {
      _ = await run("tell application \"System Events\" to set frontmost of (first application process whose unix id is \(was.processIdentifier)) to true")
      try? await _Concurrency.Task.sleep(nanoseconds: 120_000_000)
    }
    return result
  }

  /** Brings the task's own tab to the front, for key presses, which go to whatever is frontmost. */
  static func front() async {
    guard tab != "active tab of front window" else { return }
    let parts = tab.components(separatedBy: " of window id ")
    guard parts.count == 2, let tabID = parts[0].split(separator: " ").last else { return }
    _ = await run("""
    tell application "Google Chrome"
      set w to window id \(parts[1])
      set index of w to 1
      repeat with i from 1 to (count of tabs of w)
        if (id of tab i of w) as string is "\(tabID)" then set active tab index of w to i
      end repeat
      activate
    end tell
    """)
  }

  /**
    Key presses into the page. First as events sent into the tab itself, which
    needs nothing in front and costs nothing; then, only if the page did not
    change, as real presses through System Events, which go to whatever window
    is frontmost. Relying on the real ones alone, a press that landed somewhere
    else made the model fall back to clicking an on-screen keyboard one letter
    at a time, a paid move per letter.
  */
  // Sent once, to the focused element or the document: it bubbles up to the
  // window on its own, and sending it to both typed every letter twice.
  /**
    Named keys, by what the page and the keyboard each call them. "ArrowDown"
    used to be typed out letter by letter, and on 2048 the N and the R were
    its shortcuts for a new game, so every move restarted it.
  */
  private static let named: [String: (key: String, code: Int, mac: Int)] = [
    "arrowup": ("ArrowUp", 38, 126), "up": ("ArrowUp", 38, 126),
    "arrowdown": ("ArrowDown", 40, 125), "down": ("ArrowDown", 40, 125),
    "arrowleft": ("ArrowLeft", 37, 123), "left": ("ArrowLeft", 37, 123),
    "arrowright": ("ArrowRight", 39, 124), "right": ("ArrowRight", 39, 124),
    "enter": ("Enter", 13, 36), "return": ("Enter", 13, 36), "escape": ("Escape", 27, 53), "esc": ("Escape", 27, 53),
    "tab": ("Tab", 9, 48), "space": (" ", 32, 49), "backspace": ("Backspace", 8, 51), "delete": ("Delete", 46, 117),
    "home": ("Home", 36, 115), "end": ("End", 35, 119), "pageup": ("PageUp", 33, 116), "pagedown": ("PageDown", 34, 121),
  ]

  /** The presses a move asks for: named keys when every word is one ("ArrowLeft ArrowLeft Up"), otherwise the letters. */
  private static func presses(_ text: String) -> [(key: String, code: Int, mac: Int?, char: String?)] {
    let words = text.split(whereSeparator: { $0 == " " || $0 == "," }).map { $0.lowercased() }
    if !words.isEmpty, words.allSatisfy({ named[$0] != nil }) {
      return words.map { let k = named[$0]!; return (k.key, k.code, k.mac, nil) }
    }
    return text.map { ch in
      let s = String(ch)
      return (s, Int(s.uppercased().unicodeScalars.first?.value ?? 0), nil, s)
    }
  }

  static func keys(_ text: String, enter: Bool) async {
    var list = presses(text)
    if enter { list.append(("Enter", 13, 36, nil)) }
    let before = await read()
    let events = list.map { ["key": $0.key, "code": $0.key.count == 1 ? ($0.key == " " ? "Space" : "Key" + $0.key.uppercased()) : $0.key, "keyCode": $0.code] as [String: Any] }
    let keys = (try? String(data: JSONSerialization.data(withJSONObject: events), encoding: .utf8)) ?? "[]"
    _ = await js("""
    (function(){var ks=\(keys);var t=document.activeElement&&document.activeElement!==document.body&&!/INPUT|TEXTAREA/.test(document.activeElement.tagName)?document.activeElement:document;
    ks.forEach(function(k){var o={key:k.key,code:k.code,keyCode:k.keyCode,which:k.keyCode,bubbles:true,cancelable:true,composed:true};
    t.dispatchEvent(new KeyboardEvent('keydown',o));t.dispatchEvent(new KeyboardEvent('keyup',o));});return 'ok';})()
    """)
    try? await _Concurrency.Task.sleep(nanoseconds: 600_000_000)
    let after = await read()
    if after.board != before.board || after.text != before.text { return }
    _ = await js("(function(){if(document.activeElement&&document.activeElement!==document.body)document.activeElement.blur();return 'ok';})()")
    await borrow {
      _ = await run("tell application \"Google Chrome\" to activate")
      try? await _Concurrency.Task.sleep(nanoseconds: 300_000_000)
      await realPresses(list)
    }
  }

  /** Real presses into whatever has focus, in an app or a page. */
  static func pressReal(_ text: String, enter: Bool) async {
    guard mayAct("pressing keys") else { return }
    var list = presses(text)
    if enter { list.append(("Enter", 13, 36, nil)) }
    await realPresses(list)
  }

  private static func realPresses(_ list: [(key: String, code: Int, mac: Int?, char: String?)]) async {
    guard mayAct("pressing keys") else { return }
    for press in list {
      if let mac = press.mac {
        _ = await run("tell application \"System Events\" to key code \(mac)")
      } else if let ch = press.char {
        _ = await run("tell application \"System Events\" to keystroke \(quoted(ch))")
      }
      try? await _Concurrency.Task.sleep(nanoseconds: 120_000_000)
    }
  }

  /** A real scroll in whatever is under the pointer. */
  @MainActor
  static func realScroll() async {
    guard mayAct("scrolling") else { return }
    CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -400, wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap)
    lastPosted = Date()
    try? await _Concurrency.Task.sleep(nanoseconds: 300_000_000)
  }

  /**
    A site they asked to open: the tab they already have on it, or a new one.
    Through Chrome and not the system's default, so the next sentence
    ("now play this") finds it, and never a second tab of the same page.
  */
  static func focusOrOpen(_ address: String) async -> Bool {
    guard let url = URL(string: address), let host = url.host?.replacingOccurrences(of: "www.", with: "") else { return false }
    let bare = url.path.isEmpty || url.path == "/"
    let (ok, _) = await run("""
    tell application "Google Chrome"
      activate
      if (count of windows) is 0 then make new window
      \(bare ? """
      repeat with w in windows
        set i to 0
        repeat with t in tabs of w
          set i to i + 1
          if (URL of t) contains \(quoted(host)) then
            set active tab index of w to i
            set index of w to 1
            return "there"
          end if
        end repeat
      end repeat
      """ : "")
      tell front window to make new tab with properties {URL:\(quoted(address))}
      return "new"
    end tell
    """)
    return ok
  }

  static func url() async -> String {
    await run("tell application \"Google Chrome\" to get URL of \(tab)").1
  }

  static func js(_ code: String, limit: Int = 12) async -> String {
    if tabGone { return "error" }
    let (ok, out) = await run("tell application \"Google Chrome\" to execute \(tab) javascript \(quoted(code))", limit: limit)
    if !ok {
      lastError = out
      if out.contains("get tab id") || out.contains("set tab id") || out.contains("get window id") { tabGone = true }
    }
    return ok ? out : "error"
  }
  /** The last thing Chrome said when it refused. */
  static var lastError = ""

  static func pressReturn() async {
    await borrow { _ = await run("tell application \"System Events\" to key code 36") }
    try? await _Concurrency.Task.sleep(nanoseconds: 1_500_000_000)
  }

  /** Numbers what can be pressed or typed into, and returns it with the page's text. */
  // Into shadow roots too: web components (a game board, half of YouTube) keep
  // their insides there, and a reader that stops at the light DOM sees an
  // empty page where the whole thing is. No // comments inside the script:
  // it is sent as one line, and the first one would swallow the rest.
  // Marked after everything is measured (`marks`): a mark between two
  // measurements makes the page work out its styles again, and on YouTube that
  // was twelve seconds of a hundred and forty recalculations.
  static func read() async -> Page {
    let code = """
    (function(){
      \(chessFn)
      var sel='a[href],button,input,textarea,select,[role=button],[role=link],[role=tab],[role=option],[role=menuitem],[role=checkbox],[role=textbox],[contenteditable=true],[onclick]';
      function words(x){return (x&&(x.innerText||x.textContent)||'').replace(/\\s+/g,' ').trim();}
      function opaque(t){return /^[0-9a-f]{8}-[0-9a-f]{4}-|^[0-9a-f]{16,}$|^\\d{6,}$/i.test(t);}
      function named(e,edit){
        var a=e.getAttribute('aria-label')||e.getAttribute('aria-placeholder');if(a&&!opaque(a))return a;
        var by=e.getAttribute('aria-labelledby');if(by){var t=by.split(/\\s+/).map(function(id){return words(document.getElementById(id));}).join(' ').trim();if(t)return t;}
        if(e.labels&&e.labels.length){var l=words(e.labels[0]);if(l)return l;}
        var wrap=e.closest&&e.closest('label');if(wrap&&words(wrap))return words(wrap);
        if(!edit&&words(e))return words(e);
        if(/^(checkbox|radio)$/.test(e.type||'')||/^(checkbox|radio|switch|option)$/.test(e.getAttribute('role')||'')){
          for(var p=e.parentElement,k=0;p&&k<4;p=p.parentElement,k++){var t2=words(p);if(t2&&t2.length<=120)return t2;}
        }
        var v=e.value&&!opaque(String(e.value))?e.value:'';
        return v||e.placeholder||e.title||(edit?'text box':'');
      }
      function field(e){return /^(INPUT|TEXTAREA|SELECT)$/.test(e.tagName)||e.isContentEditable||e.getAttribute('role')==='textbox';}
      var T=[performance.now()];function tick(){T.push(Math.round(performance.now()-T[0]));}
      var roots=[];(function walk(root){roots.push(root);var kids=root.querySelectorAll('*');for(var i=0;i<kids.length;i++){if(kids[i].shadowRoot)walk(kids[i].shadowRoot);}
        root.querySelectorAll('iframe').forEach(function(f){try{var d=f.contentDocument;if(d&&d.body)walk(d);}catch(x){}});})(document);
      function all(q){var out=[];roots.forEach(function(r){r.querySelectorAll(q).forEach(function(e){out.push(e);});});return out;}
      function deepText(root){var t='';root.childNodes.forEach(function(c){
        if(c.nodeType===3)t+=c.textContent; else if(c.nodeType===1){var st=getComputedStyle(c); if(st.display==='none'||st.visibility==='hidden')return;
        if(c.shadowRoot)t+=' '+deepText(c.shadowRoot)+' '; if(/^(SCRIPT|STYLE|NOSCRIPT)$/.test(c.tagName))return; t+=deepText(c); if(/^(DIV|P|LI|TR|H[1-6]|SECTION|ARTICLE|BR)$/.test(c.tagName))t+='\\n';}});return t;}
      tick();all('[data-grove]').forEach(function(e){e.removeAttribute('data-grove');});tick();
      window.__grove=[];
      var out=[],n=0,h=innerHeight;
      var found=all(sel);
      var pop=null;
      var dl=all('[role=dialog],[role=alertdialog],[aria-modal=true],dialog[open]').filter(function(e){var r=e.getBoundingClientRect(),st=getComputedStyle(e);return r.width>120&&r.height>60&&st.visibility!=='hidden'&&st.display!=='none';});
      if(dl.length)pop=dl[dl.length-1];
      if(!pop){var top=document.elementFromPoint(innerWidth/2,innerHeight/2);for(var e=top;e&&e!==document.body&&e!==document.documentElement;e=e.parentElement){if(getComputedStyle(e).position==='fixed'){var pr=e.getBoundingClientRect();if(pr.width*pr.height>innerWidth*innerHeight*0.1)pop=e;break;}}}
      if(pop&&found.length>20&&found.filter(function(e){return pop.contains(e);}).length>found.length*0.6)pop=null;
      var list=found.filter(field).concat(found.filter(function(e){return !field(e);}));
      if(pop)list=list.filter(function(e){return pop.contains(e);}).concat(list.filter(function(e){return !pop.contains(e);}));
      var away=function(e){var r=e.getBoundingClientRect();return r.bottom<0?-r.bottom:(r.top>h?r.top-h:0);};
      var rank=list.map(function(e,i){return {e:e,i:i,d:away(e)};});
      rank.sort(function(a,b){var pa=pop&&pop.contains(a.e)?0:1,pb=pop&&pop.contains(b.e)?0:1;if(pa!==pb)return pa-pb;var fa=field(a.e)&&a.d===0?0:1,fb=field(b.e)&&b.d===0?0:1;if(fa!==fb)return fa-fb;return a.d-b.d||a.i-b.i;});
      list=rank.map(function(x){return x.e;});
      tick();var pressed=new Set(),marks=[];
      list.forEach(function(e){
        if(n>=140)return;
        var r=e.getBoundingClientRect();
        var box=e;
        if(/^(checkbox|radio)$/.test(e.type||'')&&(r.width<4||r.height<4||parseFloat(getComputedStyle(e).opacity)<0.1)){
          var lab=(e.labels&&e.labels[0])||(e.closest&&e.closest('label'));
          if(lab&&!pressed.has(lab)){box=lab;r=lab.getBoundingClientRect();}
        }
        if(r.width<2||r.height<2)return;
        var st=getComputedStyle(box); if(st.visibility==='hidden'||st.display==='none')return;
        var edit=e.isContentEditable||e.getAttribute('role')==='textbox';
        var label=String(named(e,edit)||'').replace(/\\s+/g,' ').trim();
        if(!label){var img=e.querySelector&&e.querySelector('img[alt]'); if(img)label=img.alt;}
        if(!label&&e.tagName!=='INPUT'&&e.tagName!=='TEXTAREA'&&e.tagName!=='SELECT')return;
        if(pressed.has(box))return;
        pressed.add(box);
        marks.push(box); window.__grove[n]=box;
        var it={n:n,tag:e.tagName.toLowerCase(),label:label.slice(0,70)};
        if(e.type)it.type=e.type; if(edit){it.type='textbox';it.value=(e.innerText||'').trim().slice(0,60);} if(e.autocomplete)it.auto=e.autocomplete;
        if((e.tagName==='INPUT'||e.tagName==='TEXTAREA')&&e.type!=='password')it.value=(e.value||'').slice(0,60);
        if(field(e)&&(r.width<12||r.height<8||parseFloat(st.opacity)<0.1)){it.type='invisible box: takes key presses for the grid or game around it; what it holds is not what the page shows';delete it.value;}
        var state=(/^(checkbox|radio)$/.test(e.type||'')?(e.checked?'checked':'not checked'):'')||(e.getAttribute('aria-expanded')==='true'?'open':(e.getAttribute('aria-expanded')==='false'?'closed':''))||(e.disabled||e.getAttribute('aria-disabled')==='true'?'disabled':'')||e.getAttribute('data-state')||e.getAttribute('aria-pressed')||e.getAttribute('aria-checked')||e.getAttribute('aria-selected')||'';
        if(state&&state!=='false')it.state=state;
        if(pop&&pop.contains(e))it.popup=1;
        if(r.bottom<0)it.where='above';else if(r.top>h)it.where='below';
        out.push(it); n++;
      });
      tick();var board=[];
      all('[data-state],[evaluation],[aria-roledescription],[role=gridcell],[role=img][aria-label]').forEach(function(e){
        if(board.length>=90||e.hasAttribute('data-grove'))return;
        var r=e.getBoundingClientRect(); if(r.width<2||r.height<2)return;
        var l=(e.getAttribute('aria-label')||e.innerText||'').replace(/\\s+/g,' ').trim().slice(0,50);
        var st=e.getAttribute('data-state')||e.getAttribute('evaluation')||'';
        if(l||st)board.push(l+(st&&l.toLowerCase().indexOf(st)<0?' {'+st+'}':''));
      });
      tick();var whole=(document.body?document.body.innerText:'')||'';
      if(whole.length<300&&document.body)whole=deepText(document.body);
      whole=whole.replace(/[ \\t]+/g,' ').replace(/\\n\\s*\\n+/g,'\\n');
      var at=0,top=document.elementFromPoint(innerWidth/2,Math.min(120,innerHeight/3));
      for(var k=0;k<4&&top&&at===0;k++,top=top.parentElement){var probe=(top.innerText||'').replace(/[ \\t]+/g,' ').trim().slice(0,40);if(probe.length>8){var i=whole.indexOf(probe);if(i>0)at=i;}}
      var start=Math.max(0,at-300);
      var text=(start>0?'(…from where the page is scrolled to)\\n':'')+whole.slice(start,start+4000)+(whole.length>start+4000?'\\n(…more below)':'');
      tick();marks.forEach(function(m,i){m.setAttribute('data-grove',i);});tick();
      var big=0;all('canvas,iframe').forEach(function(e){var r=e.getBoundingClientRect();big=Math.max(big,(Math.min(r.right,innerWidth)-Math.max(r.left,0))*(Math.min(r.bottom,innerHeight)-Math.max(r.top,0))/(innerWidth*innerHeight));});
      var frames=[];all('iframe').forEach(function(f){var r=f.getBoundingClientRect();if(r.width*r.height<innerWidth*innerHeight*0.08||!f.src||/^(about|javascript|data):/.test(f.src))return;var same=false;try{same=!!(f.contentDocument&&f.contentDocument.body);}catch(x){}if(!same)frames.push((f.title||f.name||'frame').slice(0,60)+' at '+f.src.slice(0,180)+' ('+Math.round(r.width)+'x'+Math.round(r.height)+')');});
      var popText=pop?(pop.innerText||'').replace(/\\s+/g,' ').trim().slice(0,240):'';
      return JSON.stringify({loading:document.readyState==='loading',url:location.href,title:document.title,items:out,board:board.join('\\n'),text:text,chess:groveChessText(),visual:big>0.25,popup:popText,frames:frames.join('\\n'),took:(tick(),T.slice(1).join('/'))});
    })()
    """
    let began = Date()
    let raw = await js(code)
    let took = Date().timeIntervalSince(began)
    if took > 1.5 { Log.say("agent: reading the page took \(String(format: "%.1f", took))s (js ms roots/unmark/rank/items/board/text/mark/end: \(((try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any])?["took"] as? String) ?? "?"))") }
    guard let data = raw.data(using: .utf8),
          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      var page = Page(url: await url())
      page.error = raw == "error" ? lastError : "unreadable"
      return page
    }
    return Page(url: obj["url"] as? String ?? "", title: obj["title"] as? String ?? "",
                items: obj["items"] as? [[String: Any]] ?? [], text: obj["text"] as? String ?? "",
                board: obj["board"] as? String ?? "", chess: obj["chess"] as? String ?? "", visual: obj["visual"] as? Bool ?? false,
                loading: obj["loading"] as? Bool ?? false, popup: obj["popup"] as? String ?? "", frames: obj["frames"] as? String ?? "")
  }

  /*
    A chess board, read as pieces on squares, and a move made as a drag.

    A board's squares are not elements anyone can press: chess.com draws
    pieces as divs with the square in their class, lichess as elements placed
    by a transform. So the reader names every piece by its square, and a move
    is from and to squares turned into points on the board — first as events
    in the page, then, if the page ignores events it did not get from a
    mouse, as a real drag, which every board takes.
  */
  static let chessFn = """
  function groveChess(){var b=document.querySelector('wc-chess-board,chess-board'),li=false;if(!b){b=document.querySelector('cg-board');li=true;}if(!b)return null;
  var r=b.getBoundingClientRect();if(r.width<50)return null;var s=r.width/8,flip=false,ps=[];
  if(!li){flip=b.classList.contains('flipped');b.querySelectorAll('.piece').forEach(function(p){var c=String(p.getAttribute('class')||''),t=c.match(/\\b([wb])([pnbrqk])\\b/),q=c.match(/square-(\\d)(\\d)/);if(t&&q)ps.push({c:t[1],t:t[2],f:+q[1],r:+q[2]});});}
  else{var w=b.closest('.cg-wrap');flip=!!(w&&w.classList.contains('orientation-black'));b.querySelectorAll('piece').forEach(function(p){var c=String(p.getAttribute('class')||'');if(/ghost|fading|dragging/.test(c))return;var col=/white/.test(c)?'w':(/black/.test(c)?'b':''),k=(c.match(/pawn|knight|bishop|rook|queen|king/)||[''])[0],ty={pawn:'p',knight:'n',bishop:'b',rook:'r',queen:'q',king:'k'}[k],m=(p.style.transform||'').match(/translate\\((-?[\\d.]+)px,\\s*(-?[\\d.]+)px/);if(!col||!ty||!m)return;var x=Math.round(+m[1]/s),y=Math.round(+m[2]/s);ps.push({c:col,t:ty,f:flip?8-x:x+1,r:flip?y+1:8-y});});}
  return {flip:flip,left:r.left,top:r.top,s:s,ps:ps};}
  function groveChessText(){var c=groveChess();if(!c)return '';var order='kqrbnp',side=function(col){return c.ps.filter(function(p){return p.c===col;}).sort(function(a,b){return order.indexOf(a.t)-order.indexOf(b.t);}).map(function(p){return p.t.toUpperCase()+'abcdefgh'[p.f-1]+p.r;}).join(' ');};
  return 'You are '+(c.flip?'black':'white')+' (at the bottom).\\nWhite: '+side('w')+'\\nBlack: '+side('b');}
  """

  /** The pieces where they stand, to tell a move that happened from one that did not. */
  static func chessPosition() async -> String {
    await js("(function(){\(chessFn) var c=groveChess();return c?c.ps.map(function(p){return p.c+p.t+p.f+p.r;}).sort().join(','):'';})()")
  }

  /** Watches the board rather than asking the model: true once it changes. */
  /**
    Held until another AI has finished writing its answer, or the clock runs out.

    The same trade as `awaitBoard`, for the same reason: what is being waited
    for is somebody else's work, and the only thing that can tell you it has
    finished is looking. A model call every two seconds of it would be most
    of a delegation's cost and none of its moves.

    Finished is measured as *stopped growing*, not as any site's own "it is
    writing" marker — every one of those is a different class name on a
    different div and all of them change without notice, whereas text that
    has stopped getting longer has stopped getting longer everywhere. Two
    quiet polls in a row, because these answers arrive in bursts with gaps
    between paragraphs and one quiet second is the middle of a sentence.

    It also waits for the answer to *begin*: the length right after Return is
    pressed is the prompt sitting in the box and nothing else, which is
    already "not growing" and would otherwise be read back as the reply.
  */
  static func awaitWritten(seconds: Double) async -> String {
    func size() async -> Int { Int(await js("String((document.body?document.body.innerText:'').length)")) ?? -1 }
    let until = Date().addingTimeInterval(seconds)
    let before = await size()
    var started = false, last = before, quiet = 0
    while Date() < until {
      try? await _Concurrency.Task.sleep(nanoseconds: 1_200_000_000)
      let now = await size()
      if now < 0 { return "the page could not be read while waiting" }
      if !started {
        // A few characters is a timestamp or a spinner's label, not an answer.
        if now > before + 40 { started = true; last = now; quiet = 0 }
        continue
      }
      if now > last { last = now; quiet = 0; continue }
      quiet += 1
      if quiet >= 2 { return "it finished writing (\(now - before) characters). Read what it said." }
    }
    return started
      ? "it is still writing after \(Int(seconds)) seconds. Wait again rather than pressing anything."
      : "nothing came back after \(Int(seconds)) seconds. Check the words actually went into the message box and were sent."
  }

  static func awaitBoard(seconds: Double) async -> Bool {
    let start = await chessPosition()
    let until = Date().addingTimeInterval(seconds)
    while Date() < until {
      try? await _Concurrency.Task.sleep(nanoseconds: 700_000_000)
      let now = await chessPosition()
      if now != start && !now.isEmpty && now != "error" { return true }
    }
    return false
  }

  static func move(from: String, to: String) async -> String {
    let square = #"^[a-h][1-8]$"#
    guard from.range(of: square, options: .regularExpression) != nil, to.range(of: square, options: .regularExpression) != nil else {
      return "not a move: give squares like from e2 to e4"
    }
    let before = await chessPosition()
    guard !before.isEmpty, before != "error" else { return "there is no chess board on this page" }
    let raw = await js("""
    (function(){\(chessFn) var c=groveChess();if(!c)return '';function pt(q){var f='abcdefgh'.indexOf(q[0])+1,r=+q[1];return [c.left+(c.flip?8-f+0.5:f-0.5)*c.s,c.top+(c.flip?r-0.5:8-r+0.5)*c.s];}
    var a=pt('\(from)'),b=pt('\(to)');return [a[0],a[1],b[0],b[1],window.screenX+(outerWidth-innerWidth),window.screenY+(outerHeight-innerHeight)].join(',');})()
    """)
    let v = raw.split(separator: ",").compactMap { Double($0) }
    guard v.count == 6 else { return "couldn't find those squares on the board" }

    _ = await js("""
    (function(){var ax=\(v[0]),ay=\(v[1]),bx=\(v[2]),by=\(v[3]);function o(x,y,b){return {bubbles:true,cancelable:true,composed:true,clientX:x,clientY:y,button:0,buttons:b,pointerId:1,pointerType:'mouse',isPrimary:true,view:window};}
    var s=document.elementFromPoint(ax,ay);if(!s)return 'nothing there';s.dispatchEvent(new PointerEvent('pointerdown',o(ax,ay,1)));s.dispatchEvent(new MouseEvent('mousedown',o(ax,ay,1)));
    for(var i=1;i<=6;i++){var x=ax+(bx-ax)*i/6,y=ay+(by-ay)*i/6,t=document.elementFromPoint(x,y)||s;t.dispatchEvent(new PointerEvent('pointermove',o(x,y,1)));t.dispatchEvent(new MouseEvent('mousemove',o(x,y,1)));}
    var e=document.elementFromPoint(bx,by)||s;e.dispatchEvent(new PointerEvent('pointerup',o(bx,by,0)));e.dispatchEvent(new MouseEvent('mouseup',o(bx,by,0)));return 'ok';})()
    """)
    try? await _Concurrency.Task.sleep(nanoseconds: 700_000_000)
    var after = await chessPosition()
    if after == before {
      // A board that ignores events it did not get from a mouse. The real
      // drag needs the screen, so it waits for a gap and gives it back like
      // every other real move.
      await borrow {
        try? await _Concurrency.Task.sleep(nanoseconds: 400_000_000)
        await realDrag(from: CGPoint(x: v[4] + v[0], y: v[5] + v[1]), to: CGPoint(x: v[4] + v[2], y: v[5] + v[3]))
      }
      try? await _Concurrency.Task.sleep(nanoseconds: 800_000_000)
      after = await chessPosition()
    }
    if after == before { return "the board did not change: not a legal move, or not your turn" }
    return await awaitBoard(seconds: 20) ? "made, and they have replied" : "made; they have not replied yet"
  }

  /** A real mouse drag, through Accessibility, which Grove already has for ⌘K. */
  @MainActor
  private static func realDrag(from a: CGPoint, to b: CGPoint) async {
    guard mayAct("dragging") else { return }
    let source = CGEventSource(stateID: .hidSystemState)
    func post(_ type: CGEventType, _ p: CGPoint) {
      CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
    }
    post(.mouseMoved, a)
    try? await _Concurrency.Task.sleep(nanoseconds: 60_000_000)
    post(.leftMouseDown, a)
    try? await _Concurrency.Task.sleep(nanoseconds: 90_000_000)
    for i in 1...8 {
      let t = CGFloat(i) / 8
      post(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
      try? await _Concurrency.Task.sleep(nanoseconds: 25_000_000)
    }
    post(.leftMouseUp, b)
  }

  /*
    Sight, for what text cannot carry: a game drawn on a canvas, a player, a
    page inside a frame from another site. The reader sees none of those, and
    a model asked to play from a page that reads as empty guesses. So when a
    page is mostly picture, or the model asks to look, it is sent a picture
    of the Chrome window, and can click a point on it.

    The window, not the screen, and only for those steps: a few hundred
    tokens each, never their other windows. It needs Screen Recording for
    Grove; without it the capture comes back empty and the model is told so.
  */
  struct Shot { let jpeg: Data; let bounds: CGRect }

  @MainActor
  static func shot() async -> Shot? {
    await take(pid: NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome").first?.processIdentifier)
  }

  /**
    The task's own tab, pictured where it is. A window is captured whole even
    under other windows, so this neither brings Chrome forward nor waits for a
    gap in their typing — it shows the task's tab in its window, picks that
    window out by its frame, and takes it. Taking the screen for a picture
    cost up to ten seconds a step while somebody was typing.
  */
  static func taskShot() async -> Shot? {
    let parts = tab.components(separatedBy: " of window id ")
    guard parts.count == 2, let tabID = parts[0].split(separator: " ").last else { return await borrow { await shot() } }
    let (ok, out) = await run("""
    tell application "Google Chrome"
      set w to window id \(parts[1])
      repeat with i from 1 to (count of tabs of w)
        if (id of tab i of w) as string is "\(tabID)" then set active tab index of w to i
      end repeat
      set b to bounds of w
      return ((item 1 of b) as string) & "," & ((item 2 of b) as string) & "," & ((item 3 of b) as string) & "," & ((item 4 of b) as string)
    end tell
    """)
    let v = out.split(separator: ",").compactMap { Double($0) }
    guard ok, v.count == 4 else { return await borrow { await shot() } }
    try? await _Concurrency.Task.sleep(nanoseconds: 200_000_000)
    let frame = CGRect(x: v[0], y: v[1], width: v[2] - v[0], height: v[3] - v[1])
    let chrome = NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome").first?.processIdentifier
    return await take(pid: chrome, at: frame)
  }

  /** The window in front, of whichever app they are in, or of the app named. */
  @MainActor
  static func shot(app: String?) async -> Shot? {
    let running = app.flatMap { name in NSWorkspace.shared.runningApplications.first { $0.localizedName == name } } ?? NSWorkspace.shared.frontmostApplication
    return await take(pid: running?.processIdentifier)
  }

  @MainActor
  private static func take(pid: pid_t?, at frame: CGRect? = nil) async -> Shot? {
    guard let pid,
          let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
          let window = list.first(where: { w in
            guard (w[kCGWindowOwnerPID as String] as? pid_t) == pid, (w[kCGWindowLayer as String] as? Int) == 0 else { return false }
            guard let frame, let raw = w[kCGWindowBounds as String] as? NSDictionary, let b = CGRect(dictionaryRepresentation: raw) else { return frame == nil }
            return abs(b.minX - frame.minX) < 3 && abs(b.minY - frame.minY) < 3 && abs(b.width - frame.width) < 3
          }),
          let number = window[kCGWindowNumber as String] as? Int,
          let raw = window[kCGWindowBounds as String] as? NSDictionary,
          let bounds = CGRect(dictionaryRepresentation: raw) else { return nil }
    let path = NSTemporaryDirectory() + "grove-look.png"
    try? FileManager.default.removeItem(atPath: path)
    let ok: Bool = await withCheckedContinuation { done in
      let p = Process()
      p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
      p.arguments = ["-x", "-o", "-l", "\(number)", path]  // that one window
      p.terminationHandler = { done.resume(returning: $0.terminationStatus == 0) }
      do { try p.run() } catch { done.resume(returning: false) }
    }
    guard ok, let image = NSImage(contentsOfFile: path), image.size.width > 0 else { return nil }
    // About 1100 wide is plenty to read a board or a button, and a quarter of the bytes.
    let scale = min(1, 1100 / image.size.width)
    let size = NSSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    image.draw(in: NSRect(origin: .zero, size: size))
    NSGraphicsContext.restoreGraphicsState()
    guard let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.6]) else { return nil }
    return Shot(jpeg: jpeg, bounds: bounds)
  }

  /** A real click at a point on the screen. */
  @MainActor
  static func realClick(_ p: CGPoint) async {
    guard mayAct("clicking") else { return }
    let source = CGEventSource(stateID: .hidSystemState)
    func post(_ type: CGEventType) {
      CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
    }
    // Grove's own windows let it through: the notch card showing the job, or a
    // GIF in the corner, sat exactly where a click was meant to land, and the
    // press went to Grove instead of the page.
    let own = NSApp.windows.filter { $0.isVisible && !$0.ignoresMouseEvents }
    own.forEach { $0.ignoresMouseEvents = true }
    defer { own.forEach { $0.ignoresMouseEvents = false } }
    post(.mouseMoved)
    try? await _Concurrency.Task.sleep(nanoseconds: 60_000_000)
    post(.leftMouseDown)
    try? await _Concurrency.Task.sleep(nanoseconds: 70_000_000)
    post(.leftMouseUp)
    try? await _Concurrency.Task.sleep(nanoseconds: 80_000_000)
  }

  /** Text set by a script that did not take: the page put it back, or the box is a hidden stand-in for a grid or a game. */
  static func ignored(_ n: Int, _ text: String) async -> Bool {
    let t = (try? String(data: JSONSerialization.data(withJSONObject: [text]), encoding: .utf8)) ?? "[\"\"]"
    return await js("(function(){var e=(window.__grove&&window.__grove[\(n)])||document.querySelector('[data-grove=\"\(n)\"]');if(!e)return 'no';var r=e.getBoundingClientRect(),st=getComputedStyle(e);var v=e.isContentEditable?(e.innerText||''):(e.value||'');var hidden=r.width<12||r.height<8||parseFloat(st.opacity)<0.1||r.right<0||r.bottom<0;return (hidden||v.trim()!==\(t)[0].trim())?'yes':'no';})()") == "yes"
  }

  /** Every place the words appear on the page, with context; the first is scrolled to. */
  static func find(_ words: String) async -> String {
    let q = (try? String(data: JSONSerialization.data(withJSONObject: [words.lowercased()]), encoding: .utf8)) ?? "[\"\"]"
    let out = await js("""
    (function(){var q=\(q)[0];if(!q)return 'nothing to look for';var t=(document.body.innerText||'').replace(/[ \\t]+/g,' ');var low=t.toLowerCase(),hits=[],i=low.indexOf(q);
    while(i>=0&&hits.length<6){hits.push(t.slice(Math.max(0,i-160),i+260).replace(/\\n+/g,' / '));i=low.indexOf(q,i+q.length+200);}
    if(!hits.length)return 'not on this page';try{window.find(q);}catch(x){}return hits.length+' places: '+hits.join('  ||  ');})()
    """)
    return String(out.prefix(1800))
  }

  /** What a box says now: its value, or the words in a rich editor. */
  static func contents(_ n: Int) async -> String {
    await js("(function(){var e=(window.__grove&&window.__grove[\(n)])||document.querySelector('[data-grove=\"\(n)\"]');if(!e)return '';return e.isContentEditable?(e.innerText||''):(e.value!==undefined?String(e.value):(e.innerText||''));})()")
  }

  /** A stand-in box too small or faint to be the thing a person types into. */
  static func hidden(_ n: Int) async -> Bool {
    await js("(function(){var e=(window.__grove&&window.__grove[\(n)])||document.querySelector('[data-grove=\"\(n)\"]');if(!e)return 'no';var r=e.getBoundingClientRect(),st=getComputedStyle(e);return (r.width<12||r.height<8||parseFloat(st.opacity)<0.1)?'yes':'no';})()") == "yes"
  }

  static func squash(_ s: String) -> String {
    s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /** Select all in the focused box, delete, and paste: replacing text the way a person does. Empty text empties it. */
  static func replaceByHand(_ text: String) async {
    _ = await run("tell application \"System Events\" to keystroke \"a\" using command down")
    try? await _Concurrency.Task.sleep(nanoseconds: 120_000_000)
    _ = await run("tell application \"System Events\" to key code 51")
    try? await _Concurrency.Task.sleep(nanoseconds: 120_000_000)
    if !text.isEmpty { await Native.paste(text) }
  }

  /** Real key presses into whatever has focus. */
  static func realType(_ text: String) async {
    guard mayAct("typing") else { return }
    _ = await run("tell application \"System Events\" to keystroke \(quoted(text))")
    try? await _Concurrency.Task.sleep(nanoseconds: 400_000_000)
  }

  /** Where element n's middle is on the screen, for a real click. */
  static func screenPoint(of n: Int) async -> CGPoint? {
    let raw = await js("(function(){var e=(window.__grove&&window.__grove[\(n)])||document.querySelector('[data-grove=\"\(n)\"]');if(!e)return '';e.scrollIntoView({block:'center'});var r=e.getBoundingClientRect();return [window.screenX+(outerWidth-innerWidth)+r.left+r.width/2,window.screenY+(outerHeight-innerHeight)+r.top+r.height/2].join(',');})()")
    let v = raw.split(separator: ",").compactMap { Double($0) }
    return v.count == 2 ? CGPoint(x: v[0], y: v[1]) : nil
  }

  /**
    Starts counting every change to the page, so a click can be judged by
    whether anything at all happened. Comparing the page's size missed an
    attribute flipping (a like button, "false" to "true") and pressed it
    again with the mouse, which undid it.
  */
  static func watch() async {
    _ = await js("(function(){window.__groveMuts=0;window.__groveSnap=groveSnap();if(window.__groveObs)window.__groveObs.disconnect();window.__groveObs=new MutationObserver(function(m){window.__groveMuts+=m.length;});window.__groveObs.observe(document.documentElement,{subtree:true,childList:true,attributes:true,characterData:true});return 'ok';})()".replacingOccurrences(of: "groveSnap()", with: Browser.snapshot))
  }

  /** Every box's ticked state and every field's value, as one string to compare. */
  static let snapshot = "Array.from(document.querySelectorAll('input,select,textarea')).map(function(e){return e.type==='checkbox'||e.type==='radio'?(e.checked?1:0):String(e.value).length;}).join('')"

  /** Whether the page changed since `watch`. A page that went somewhere else has changed. */
  static func changed() async -> Bool {
    // Ticking a box or choosing an option changes a property, which no
    // observer sees: without comparing those too, a tick that worked was taken
    // for one that did not, and clicked again — which unticked it.
    let n = await js("String(typeof window.__groveMuts!=='number'?-1:(window.__groveMuts>0||window.__groveSnap!==\(Browser.snapshot)?1:0))")
    return n != "0"
  }

  /** A link or a field: a press that does its work without changing this page, so never pressed twice. */
  static func isLink(_ n: Int) async -> Bool {
    await js("(function(){var e=(window.__grove&&window.__grove[\(n)])||document.querySelector('[data-grove=\"\(n)\"]');return e&&e.closest('a[href],input,textarea,select')?'yes':'no';})()") == "yes"
  }

  /*
    Pressing something the way a hand does.

    A scripted `click()` is only the last of the events a real press makes, and
    plenty of controls never see it: Amazon's dropdowns, menus, anything built
    to react to the pointer going down. It also lands wherever the element is,
    whether or not something else is on top of it, and on a page still
    scrolling towards it. So a press is: scroll it into view and let it settle,
    find a point on it that is really showing (not under a sticky header or a
    cookie bar), and send that point the whole sequence — over, down, focus,
    up, click — with its coordinates. When nothing on it is showing, it says
    what is on top, so the agent can close that rather than click through it.
  */
  static let pressFn = """
  function groveEl(n){return (window.__grove&&window.__grove[n])||document.querySelector('[data-grove="'+n+'"]');}
  function groveFrame(e){var x=0,y=0,w=e.ownerDocument.defaultView;while(w&&w.frameElement){var f=w.frameElement.getBoundingClientRect();x+=f.left;y+=f.top;w=w.parent;}return [x,y];}
  function groveSpot(e){var d=e.ownerDocument,v=d.defaultView,r=e.getBoundingClientRect(),o=groveFrame(e);
    var at=[[.5,.5],[.3,.5],[.7,.5],[.5,.3],[.5,.7],[.15,.5],[.85,.5],[.2,.2],[.8,.8]];
    for(var i=0;i<at.length;i++){var x=r.left+r.width*at[i][0],y=r.top+r.height*at[i][1];if(x<1||y<1||x>v.innerWidth-1||y>v.innerHeight-1)continue;
      var t=d.elementFromPoint(x,y);if(t&&(t===e||e.contains(t)||(t.contains(e)&&!/^(BODY|HTML)$/.test(t.tagName))))return {x:x,y:y,ox:o[0],oy:o[1],ok:1};}
    var c=d.elementFromPoint(r.left+r.width/2,r.top+r.height/2);
    return {x:r.left+r.width/2,y:r.top+r.height/2,ox:o[0],oy:o[1],ok:0,cover:c?String(c.getAttribute('aria-label')||c.innerText||c.tagName).replace(/\\s+/g,' ').slice(0,60):''};}
  function grovePress(e,s){var d=e.ownerDocument,t=s.ok?(d.elementFromPoint(s.x,s.y)||e):e;if(!(t===e||e.contains(t)||t.contains(e)))t=e;
    function o(b){return {bubbles:true,cancelable:true,composed:true,clientX:s.x,clientY:s.y,button:0,buttons:b,pointerId:1,pointerType:'mouse',isPrimary:true,view:d.defaultView,detail:1};}
    t.dispatchEvent(new PointerEvent('pointerover',o(0)));t.dispatchEvent(new MouseEvent('mouseover',o(0)));t.dispatchEvent(new MouseEvent('mousemove',o(0)));
    t.dispatchEvent(new PointerEvent('pointerdown',o(1)));t.dispatchEvent(new MouseEvent('mousedown',o(1)));
    try{if(e.focus)e.focus({preventScroll:true});}catch(x){}
    t.dispatchEvent(new PointerEvent('pointerup',o(0)));t.dispatchEvent(new MouseEvent('mouseup',o(0)));t.dispatchEvent(new MouseEvent('click',o(0)));}
  function groveLook(){var dl=document.querySelector('[role=dialog],[role=alertdialog],[aria-modal=true],dialog[open]');return location.href+'\\u0001'+document.title+'\\u0001'+(dl?String(dl.innerText||'').replace(/\\s+/g,' ').slice(0,80):'');}
  """

  struct Spot { let x: Double; let y: Double; let ox: Double; let oy: Double; let showing: Bool; let cover: String }

  /** Into view and still: a page scrolling towards it moves the point after it has been measured. */
  private static func settle(_ n: Int) async -> Spot? {
    var last = ""
    for _ in 0..<4 {
      let raw = await js("(function(){\(pressFn) var e=groveEl(\(n));if(!e)return '';e.scrollIntoView({block:'center',inline:'center',behavior:'instant'});var r=e.getBoundingClientRect();return Math.round(r.left)+','+Math.round(r.top);})()")
      if raw.isEmpty || raw == "error" { return nil }
      if raw == last { break }
      last = raw
      try? await _Concurrency.Task.sleep(nanoseconds: 160_000_000)
    }
    let raw = await js("(function(){\(pressFn) var e=groveEl(\(n));return e?JSON.stringify(groveSpot(e)):'';})()")
    guard let o = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any] else { return nil }
    func d(_ k: String) -> Double { (o[k] as? Double) ?? Double((o[k] as? Int) ?? 0) }
    return Spot(x: d("x"), y: d("y"), ox: d("ox"), oy: d("oy"), showing: ((o["ok"] as? Int) ?? 0) == 1, cover: (o["cover"] as? String) ?? "")
  }

  /**
    A press on element n, in the page. What came back, in words for the
    history: where it went, what opened, or that nothing did. `spot` is where
    it pressed, for pressing again with the real mouse.
  */
  static func press(_ n: Int) async -> (said: String, spot: Spot?) {
    guard let spot = await settle(n) else { return ("it is not on the page any more", nil) }
    let before = await js("(function(){\(pressFn) return groveLook();})()")
    _ = await js("(function(){\(pressFn) var e=groveEl(\(n));if(!e)return '';grovePress(e,{x:\(spot.x),y:\(spot.y),ok:\(spot.showing ? 1 : 0)});return 'ok';})()")
    try? await _Concurrency.Task.sleep(nanoseconds: 700_000_000)
    let after = await js("(function(){\(pressFn) return groveLook();})()")
    let b = before.components(separatedBy: "\u{1}"), a = after.components(separatedBy: "\u{1}")
    var said = "pressed"
    if a.count == 3, b.count == 3 {
      if a[0] != b[0] { said = "pressed; the page went to \(a[1].prefix(70))" }
      else if !a[2].isEmpty && a[2] != b[2] { said = "pressed; a dialog opened: \(a[2])" }
    } else if after == "error" { said = "pressed; the page is loading something new" }
    if !spot.showing && !spot.cover.isEmpty { said += " (it was partly hidden under “\(spot.cover)”)" }
    return (said, spot)
  }

  /**
    Where a point on the page is on the screen. Measured from the page area
    Chrome itself reports through Accessibility — the obvious arithmetic, the
    window's corner plus its toolbar, put the mouse in the wrong place as soon
    as the Gemini side panel was open or the page was zoomed — and scaled by
    the zoom, since a page's pixels are not the screen's at 110%.
  */
  static func onScreen(_ spot: Spot) async -> CGPoint? {
    let info = await js("[innerWidth,window.screenX+(outerWidth-innerWidth),window.screenY+(outerHeight-innerHeight),location.href].join('\\u0001')").components(separatedBy: "\u{1}")
    guard info.count == 4, let inner = Double(info[0]) else { return nil }
    let x = spot.x + spot.ox, y = spot.y + spot.oy
    if let area = await MainActor.run(body: { webArea(url: info[3]) }), area.width > 50 {
      let zoom = area.width / CGFloat(inner)
      return CGPoint(x: area.minX + CGFloat(x) * zoom, y: area.minY + CGFloat(y) * zoom)
    }
    guard let left = Double(info[1]), let top = Double(info[2]) else { return nil }
    return CGPoint(x: left + x, y: top + y)
  }

  /** The frame of the page area showing this address, in screen points. */
  @MainActor
  private static func webArea(url: String) -> CGRect? {
    guard let chrome = NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome").first else { return nil }
    let app = AXUIElementCreateApplication(chrome.processIdentifier)
    var windows: CFTypeRef?
    guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windows) == .success, let list = windows as? [AXUIElement] else { return nil }
    var best: CGRect?, bestScore = -1.0
    func attr(_ e: AXUIElement, _ name: String) -> CFTypeRef? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil }
    func frame(_ e: AXUIElement) -> CGRect? {
      var p = CGPoint.zero, s = CGSize.zero
      guard let pv = attr(e, kAXPositionAttribute), let sv = attr(e, kAXSizeAttribute) else { return nil }
      AXValueGetValue(pv as! AXValue, .cgPoint, &p); AXValueGetValue(sv as! AXValue, .cgSize, &s)
      return CGRect(origin: p, size: s)
    }
    func walk(_ e: AXUIElement, _ depth: Int) {
      guard depth < 14 else { return }
      if (attr(e, kAXRoleAttribute) as? String) == "AXWebArea", let f = frame(e) {
        let address = (attr(e, "AXURL") as? URL)?.absoluteString ?? (attr(e, "AXURL") as? String) ?? ""
        let score = (address == url ? 1_000_000.0 : 0) + Double(f.width * f.height)
        if score > bestScore { bestScore = score; best = f }
        return
      }
      guard let kids = attr(e, kAXChildrenAttribute) as? [AXUIElement] else { return }
      for kid in kids.prefix(40) { walk(kid, depth + 1) }
    }
    for window in list.prefix(6) { walk(window, 0) }
    return best
  }

  /** Over it and resting there, for menus that open on hover. */
  static func hover(_ n: Int) async -> String {
    guard let spot = await settle(n) else { return "it is not on the page any more" }
    _ = await js("(function(){\(pressFn) var e=groveEl(\(n));if(!e)return '';var o={bubbles:true,composed:true,clientX:\(spot.x),clientY:\(spot.y),view:window};['pointerover','pointerenter','mouseover','mouseenter','mousemove'].forEach(function(k){e.dispatchEvent(k.indexOf('pointer')===0?new PointerEvent(k,o):new MouseEvent(k,o));});return 'ok';})()")
    if let point = await onScreen(spot) {
      await borrow {
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
        try? await _Concurrency.Task.sleep(nanoseconds: 700_000_000)
      }
    }
    return "hovered"
  }

  static func clickJS(_ n: Int) -> String {
    "(function(){var e=(window.__grove&&window.__grove[\(n)])||document.querySelector('[data-grove=\"\(n)\"]'); if(!e)return 'not found'; e.scrollIntoView({block:'center'}); e.click(); return 'ok';})()"
  }

  static func typeJS(_ n: Int, _ text: String) -> String {
    let t = (try? String(data: JSONSerialization.data(withJSONObject: [text]), encoding: .utf8)) ?? "[\"\"]"
    return """
    (function(){var e=(window.__grove&&window.__grove[\(n)])||document.querySelector('[data-grove="\(n)"]'); if(!e)return 'not found'; var t=\(t)[0];
    e.scrollIntoView({block:'center'}); e.focus();
    if(e.isContentEditable){var g=document.createRange();g.selectNodeContents(e);var s=getSelection();s.removeAllRanges();s.addRange(g);if(t){document.execCommand('insertText',false,t);}else{document.execCommand('delete');}return 'ok, it now reads: '+(e.innerText||'').trim().slice(0,200);}
    var proto=e.tagName==='TEXTAREA'?HTMLTextAreaElement.prototype:HTMLInputElement.prototype;
    Object.getOwnPropertyDescriptor(proto,'value').set.call(e,t);
    e.dispatchEvent(new Event('input',{bubbles:true})); e.dispatchEvent(new Event('change',{bubbles:true})); return 'ok';})()
    """
  }

  /** Focus a box and put the caret at its end, for a real ⌘V to land in. */
  static func focusJS(_ n: Int) -> String {
    """
    (function(){var e=(window.__grove&&window.__grove[\(n)])||document.querySelector('[data-grove="\(n)"]'); if(!e)return 'not found';
    e.scrollIntoView({block:'center'}); e.focus(); if(e.click)e.click();
    if(e.isContentEditable){var g=document.createRange();g.selectNodeContents(e);g.collapse(false);var s=getSelection();s.removeAllRanges();s.addRange(g);}
    return 'ok';})()
    """
  }

  static func selectJS(_ n: Int, _ text: String) -> String {
    let t = (try? String(data: JSONSerialization.data(withJSONObject: [text.lowercased()]), encoding: .utf8)) ?? "[\"\"]"
    return """
    (function(){var e=(window.__grove&&window.__grove[\(n)])||document.querySelector('[data-grove="\(n)"]'); if(!e||!e.options)return 'not a list'; var t=\(t)[0];
    for(var i=0;i<e.options.length;i++){if(e.options[i].text.toLowerCase().indexOf(t)>=0){e.selectedIndex=i;e.dispatchEvent(new Event('change',{bubbles:true}));return 'ok';}}
    return 'no such option';})()
    """
  }
}
