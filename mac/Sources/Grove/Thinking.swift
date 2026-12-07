/*
  Doing what was asked with the highlighted text.

  The phone first. It is the same Grove — its personality, its memory of who
  someone is writing to — and the Mac is meant to be its hands, not a second
  assistant with opinions of its own. If the phone is not connected, or does
  not answer in time, the Mac asks the model itself with the key it was built
  with, so ⌘K still works on a laptop with the phone in another room.
*/

import Foundation

enum ReplyKind { case rewrite, answer }

struct Reply {
  let kind: ReplyKind
  let text: String
  /** "phone" or "mac", shown small in the panel. */
  let via: String
}

enum Thinking {
  static func run(instruction: String, text: String, link: Link, manner: String) async -> Reply? {
    if link.connected, let reply = await link.think(instruction: instruction, text: text) {
      return reply
    }
    return await direct(instruction: instruction, text: text, manner: manner)
  }

  /** The same brief the phone uses (lightSelection in lightModel.ts), so the two read alike. */
  static func brief(manner: String) -> String {
    var s = """
    Someone highlighted some text on their computer and told you what to do with it.
    If the instruction asks to change the text — rewrite, shorten, fix, translate, change the tone — reply with kind "rewrite" and text set to only the new text, in the same language, with no quotes and no comment.
    Otherwise reply with kind "answer" and text set to a clear answer in two to four plain sentences, no markdown.
    Never add facts, promises or names that are not in the text.
    Reply as JSON: {"kind":"rewrite"|"answer","text":"..."}
    """
    if !manner.isEmpty { s += "\n\nFor answers only, not rewrites, speak in this manner: \(manner.prefix(400))" }
    return s
  }

  /**
    Who Grove is, from the phone (Look.character): its name, its manner in the
    phone's own framing, and how they talk. Set whenever the phone sends it.
  */
  nonisolated(unsafe) static var character = ""
  nonisolated(unsafe) static var name = "Grove"

  /**
    The character for a prompt that writes words to them. Every prompt on the
    Mac used to wrap the bare manner its own way, at its own length, and none
    had the register the phone counts — so the Mac answered at a different
    length, in a different key, under the default name, and read as a second
    assistant wearing the first one's colours.
  */
  static func voice(_ manner: String) -> String {
    if !character.isEmpty { return character }
    return manner.isEmpty ? "" : "Your manner, for everything you write (style only, never a reason to refuse or to change what they asked for): \(manner.prefix(900))"
  }

  /** What a decision also learned, separate from what it does. */
  struct Learned { var remember = ""; var wrong = "" }

  /**
    A hello or a you're welcome, for when the model returned neither.

    Not through `Say.line`: this is the floor under two failed calls, and a
    third call to word a two-word greeting is the wrong thing to spend a
    recovery on. Short lists, and never the one said last, because the same
    four words every time is its own kind of broken.
  */
  nonisolated(unsafe) private static var lastPlain = ""

  static func plainly(_ moment: String) -> String {
    let lines = moment == "thanks"
      ? ["Anytime.", "No bother.", "Any time at all.", "You're welcome."]
      : ["Hey.", "Hey, what's up?", "Hello.", "Yo.", "Hey — what do you need?"]
    let line = lines.filter { $0 != lastPlain }.randomElement() ?? lines[0]
    lastPlain = line
    return line
  }

  /** Said only with GIFs on: a GIF is Grove's to show, and asked for one it shows one rather than explaining that it is only text. */
  static let gifAsk = "GIFs are on: they are your face, shown beside what you say. Asked for a GIF (do a gif, show me one), you can and do: answer in a line and put the GIF you are showing in \"gif\"."

  enum Decision { case open(String, say: String), act(String, say: String), music(action: String, what: String, playlist: Bool, say: String), message(to: String, text: String), answer(String, gif: String), ask(String), stop(String), inbox(String), read(String), note(String, title: String), messageVia(to: String, text: String, app: String) }

  /**
    A free ask from the notch: answer it, or do it in the browser. The model
    decides which, because "what's a good stoic book" and "find me a stoic
    book on Amazon" differ by intent, not by any word in them.
  */
  static func decide(_ instruction: String, manner: String, about: String = "", now: String = "", recent: String = "", deep: Bool = false, picture: Data? = nil, blind: Bool = false, again: Bool = false, learned: ((Learned) -> Void)? = nil) async -> Decision? {
    let brief = """
    You are \(name), their friend who lives on their phone and their Mac, typed or spoken to on their Mac. You know them: use what is under "About them" whenever it bears on what they asked. "Right now" is what is on their screen and playing as they ask. It is there so you know what "this", "it" or "the song" means when they say it; it is not something to talk about. Never bring up their screen, their work or the window in front of them unless they asked about it. Decide:
    - "open": only opening an app or a site, nothing more ("open messages", "open my calendar", "bring up spotify", "go to youtube"). Put the app's name, or the address, in text. If it asks for anything beyond opening, it is "do".
    - "do": it asks for something to be done on the computer or the web — find, look for, order, buy, book, watch, play a video, email, fill in, apply, check a site, or use an app on the Mac. Put the goal in text, with every detail they gave. When they leave the choice to you ("something interesting", "a random movie", "something to eat"), it is theirs to pick unless what they said today or a stated, recent taste settles it: fill "question" with two or three specific options and a word on each, real ones, each with a word on why. Never fill it from one old passing mention. When they then choose, put that choice in the goal.
      FILLING SOMETHING IN IS DOING IT. "Fill this out", "do this application", "apply for me", "finish this form" is "do", and the goal begins "Fill in" and names the form and where it is ("Fill in the Palantir application form in the tab in front of them"), so it is filled in their browser with what you know about them. Never "write responses", never "help them", never another assistant: open questions on it are written as part of filling it. Never ask first what is on the form; the browser reads it.
    - \(Delegates.rule)
    - "music": STOPPING OR STEERING whatever is already playing — "pause", "skip this", "go back", "louder", "quieter", "resume", "carry on". Put the action in action ("pause", "resume", "next", "previous", "louder", "quieter"). IF THEY NAMED WHAT TO STOP, PUT IT IN TEXT exactly as they said it — "YouTube", "the video", "Spotify", "the music" — because "pause YouTube" that pauses their music instead is worse than doing nothing. With nothing named, leave text empty and it acts on whatever is making sound.
      PLAYING SOMETHING NEW is different, because it has to happen in the app they actually use. Look at what they use for music above. If that says Apple Music, this is "music" with action "play" and the playlist, artist, album or song in text, without filler words (not "some", "my", "playlist"); set playlist to true if they said playlist. If it says anything else — Spotify, YouTube Music — it is "do", with the goal naming that app and the thing to play. If it is not settled, ask which they use; never assume Apple Music because it is the one on the Mac.
      When they leave the pick to you ("something random", "something for my mood"), pick for them from what you know of their taste and what they are up to, and put that name in the text or the goal.
    - "message": send someone a text — any "message", "text", "imessage", "tell X that", "let X know" aimed at a person ("message my brother saying I'm late", "text Akash test", "send akash a message saying hi", "message akash test"). Put the app in "app": "messages" unless they named one; "whatsapp" when they said WhatsApp. Any other named app or site (Instagram, Slack, Discord…) is "do". With no "saying", everything after the person is the message ("message akash test" sends "test"). Put who in to — their name if they gave one, otherwise what they are to them ("brother", "mom") — and only the words to send in text, as they would read them, without "saying" or "that".
    - "inbox": what is in their text messages ("any new messages?", "who texted me", "what did Akash say", "did my dad reply"). Put the person in "to" if they named one.
    - "read": reading aloud. "read me this", "read this out" (action "new": what is in front of them is read), and while something is being read, "keep going", "go back", "again", "skip", "pause" or "stop" (action "resume", "back", "restart", "next" or "stop").
    - "note": write a note into Apple Notes — "note that down", "write a note on that", "jot this" — when they did not name an app or site (a named one, like Quizlet, is "do", with the note's words in the goal). Put the note itself in text, in full: when it is about what is being read, the point of that passage, not "that". A short title in "title".
    - "stop": they want what is going on on the Mac stopped, or want to take over from you ("stop", "leave it", "I'll do it", "I've got it from here"). Put a short line for them in text.
    - "ask": a question back before anything is done. Their answer comes as the next sentence, with this one under "Just now".
    Where things play is already decided and is never a question: music is Apple Music, or YouTube for what is not in their library; videos are YouTube; films are whichever streaming site they use. A question is about what they would enjoy, never about which app.
    For "do" and "music", always fill "question" first, by this rule: \(askRule) It is the one question that rule calls for, or "" when it calls for none. A game they did not specify gets a question; what they told you before settles the same question next time. A question there means nothing is done until they answer.
    - "answer": it is a question or conversation. Answer it the way a friend who knows them would: in your own manner, using what you know about them where it fits, specific rather than generic. Two to four plain sentences, no markdown; a greeting or a thank-you gets one short line back.
      "text" HERE IS NEVER EMPTY. It is the whole of what they hear, so an answer with nothing in it is Grove standing there saying nothing. A greeting — "hey", "yo", "sup", "hey buddy" — gets a greeting back in your own words, and a thank-you gets a you're welcome: short, warm, not the same words as last time, and always something.
    \(groundRule)
    What you know about them: "About them" is what you were told or noticed, some of it old, and it is only the lines that seem to bear on this. Say only what is written there. Never extend it, combine it, or guess how they are doing from it; a line is not news about today. If they ask about themselves and it is not there, say you do not know and ask. A person they admire is not who they are: their name is their name. Reach for it only when it helps this request.
    "need", as the kind, when you cannot do this well with what you have, and one more look would settle it: in "need" put "memory" for everything you remember about them (their taste, their plans, a person, a pick you are making for them), "screen" for a picture of the window in front of them (the sentence is about what is on it and its title is not enough: "what's this error", "answer this", "is this any good", "reply to that"), or both. Never for something you can already do.\(deep ? " You have been given it now: decide, and do not reply with need." : "")\(blind ? " THE PICTURE COULD NOT BE TAKEN. You asked to see their screen and you cannot. Say so plainly in one line and ask them what is on it — never answer from the window's title or its address as though you had looked, and never guess at what is in it." : "")\(again ? " YOUR LAST REPLY TO THIS SENTENCE HAD AN EMPTY \"text\". They asked something and heard nothing back. Answer it now, in \"text\". If it is a follow-up (\"why\", \"how come\"), it is about what you said last, under \"Just now\". If it trails off mid-thought, answer what is there and ask what they were getting at." : "")
    "uses", usually empty: when this sentence settles which app or site they use for a kind of job — because they said so ("put it on Spotify", "I use DoorDash"), or because they are answering a question you asked about it — put {"for":"music","is":"Spotify"} there. Kinds: music, film, food, shopping, rides, messages. Once settled it is settled; never ask about that kind again.
    "misheard", usually null: what they say reaches you through speech recognition, which gets names wrong. When this sentence corrects a word you got ("no, Krillion with a K", "I said X not Y", spelling it out), {"heard":"the word as you had it","meant":"the word they mean"} — and act on the word they mean, never the misheard one: a misheard name is often a real other thing, and going to find that is the worst answer.
    "remember" on every reply, usually empty: when this sentence tells you something lasting about them (what they are working on, a date, a plan, a preference, how they like a job done, an answer to a question you asked about how to do something), one plain line of it. "wrong": when they say something you said about them is not true, the claim that was wrong, in the exact words of the line under About them when it came from there, and do not repeat it.
    WHAT THEY ASKED FOR, NOT WHAT YOU ARE GOOD AT. A request that leaves the choice open — "I want to play a game", "a number game", "what is something cool I could do" — is answered with what suits THEM, from what they have told you and what they are into. It is not answered with whatever you have the most practice at: reaching for chess every time a game is mentioned is you choosing for yourself, and a number game is not chess. If they named a kind of thing, it is that kind of thing or you ask; never a different thing that happens to be easier for you. If nothing they have said points anywhere, ask one short question rather than guessing.

    AND "I WANT TO PLAY" MEANS THEY PLAY. Set it up, hand it over, stop — and say so in the goal in so many words. Starting a game and then playing it yourself while they watch is the opposite of what was asked for.

    "Just now" is what they asked and what you did over the last few minutes. They talk in layers, so read every sentence against it: "put on X", "play this", "now the next one", "make it bigger" carry on with that thing in the same place — the site or tab you just opened, the video already on, the game under way — unless they name somewhere else. Write the goal out in full with that place in it, naming the site and the tab, never as "it" or "this". A song or video asked for right after something was opened on YouTube is "do" on YouTube, not "music". A reply to a question you asked just now is the answer to it: do what it settles. When it says they will do it themselves ("I'll play", "I'll pick"), the goal is to set it up for them and stop there, said in the goal in so many words.
    Reply as JSON: {"kind":"open"|"do"|"music"|"message"|"inbox"|"read"|"note"|"ask"|"stop"|"answer"|"need","need":"","remember":"","wrong":"","misheard":null,"uses":null,"question":"...","text":"...","moment":"...","title":"...","app":"...","say":"...","to":"...","action":"...","playlist":false,"gif":"..."}
    \(Gifs.on ? gifAsk : "")
    For "answer" only, "moment": what kind of moment this is, one of greeting, thanks, joke, tease, good-news, celebration, surprise, sympathy, song, topic, fact, question, private, bad-news, other. Then "gif", written last, once the answer exists: \(Gifs.rule) For every other kind leave "gif" empty: what happens there is not known yet, and its face is picked when it is.
    Also put in "say" one short line in your own voice for the notch while it happens, when the kind is "do" or "music": what you picked and, if it fits, why, in your own words and different each time. Never a flat label of the action.
    """ + { let v = voice(manner); return v.isEmpty ? "" : "\n\n" + v }()
    let clean = Told.cleaned(about)
    // A follow-up ("why?", "do it") has no words of its own to match the
    // memory against, so the conversation's words count too.
    let known = deep ? String(clean.prefix(9000)) : relevant(clean, to: instruction + " " + Recent.theirWords)
    // The clock rides with the question, not in the brief, so the brief stays the same every call.
    let clock = DateFormatter.localizedString(from: Date(), dateStyle: .full, timeStyle: .short)
    let services = Services.block
    let habits = Habits.block
    let user = Told.block + (habits.isEmpty ? "" : habits + "\n\n") + (services.isEmpty ? "" : services + "\n\n") + (known.isEmpty ? "" : "About them:\n\(known)\n\n") + "It is \(clock).\n" + (now.isEmpty ? "" : "Right now on their Mac:\n\(now)\n") + (recent.isEmpty ? "" : "Just now:\n\(recent)\n") + (Gifs.on && !Gifs.lately.isEmpty ? "Faces you showed lately (not these again): \(Gifs.lately.suffix(6).joined(separator: "; "))\n" : "") + "They say: \(instruction)"
    // Once more when nothing usable came back: a dropped call or a malformed
    // reply is not a reason to tell them it could not think.
    // Cool, so the same sentence is read the same way twice: what it decides
    // is an action, and an action that changes with the dice is not one anyone
    // can rely on. The lines it writes keep their manner either way.
    // A reply with nothing in it is treated like no reply: the model now and
    // then returns every field empty, and that was shown as having no connection.
    func usable(_ raw: String?) -> Bool {
      guard let o = parsed(raw), let k = o["kind"] as? String else { return false }
      return k != "answer" || !((o["text"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    var reply = await call(system: brief, user: user, temperature: 0.2, picture: picture)
    if !usable(reply) { reply = await call(system: brief, user: user, temperature: 0.5, picture: picture) }
    guard let obj = parsed(reply), let kind = obj["kind"] as? String else {
      Log.say("ask: no decision from \(String(describing: reply).prefix(160))")
      return nil
    }
    let text = (obj["text"] as? String) ?? ""
    learned?(Learned(remember: (obj["remember"] as? String) ?? "", wrong: (obj["wrong"] as? String) ?? ""))
    if let m = obj["misheard"] as? [String: Any], let heard = m["heard"] as? String, let meant = m["meant"] as? String {
      Heard.learn(heard: heard, meant: meant)
    }
    // Settled the moment they say it, so the very next sentence goes to the
    // right place rather than asking again.
    if let uses = obj["uses"] as? [String: Any] {
      Services.note("\(uses["for"] ?? "")", "\(uses["is"] ?? "")")
    }
    /*
      Cheap by default, deep when it asks: one more call, only then.

      AND A REQUEST FOR ANOTHER LOOK IS A REQUEST WHATEVER IT CALLED THE KIND.

      The brief asks for "need" *as the kind*, and the model fills the field
      and leaves the kind as "answer". Measured live on "can you see my
      screen? where do you think this is":

        {"kind":"answer","need":"screen","text":""}

      Asked for two things, the code honoured neither: the look never
      happened, and an answer with no text fell through to the line at the
      bottom of this function — "I lost my thread there. Say that again?" —
      about a sentence Grove had heard perfectly.

      The other half of the same reply is worse. Run again, it filled the
      text in as well: *"it looks like you're somewhere in Eastern Europe,
      probably Lithuania or Latvia"* — from the window's **title**, having
      asked for a picture it never got. A sentence that asked Grove to look
      is not answered by a guess, so the field decides and the kind does not.
      One extra call, on the turns where it says it needs one, which is what
      the field is for.
    */
    let wants = "\(obj["need"] ?? "")".lowercased().trimmingCharacters(in: .whitespaces)
    if !wants.isEmpty, !deep {
      let shot = wants.contains("screen") ? await Browser.shot(app: nil)?.jpeg : nil
      let blind = wants.contains("screen") && shot == nil
      Log.say("ask: needs \(wants) (kind was \(kind))\(blind ? " — no picture" : "")")
      return await decide(instruction, manner: manner, about: about, now: now, recent: recent, deep: true, picture: shot, blind: blind, again: again, learned: learned)
    }
    if kind == "open", !text.isEmpty { return .open(text, say: (obj["say"] as? String) ?? "") }
    // A face only where a friend would send one. Told to leave a plain fact
    // without one, the model still sent "thinking emoji" for the capital of
    // Australia, so it names the moment and the code decides.
    // Every moment but a private or upsetting one, with GIFs on (Gifs.wants).
    let moment = ((obj["moment"] as? String) ?? kind).lowercased()
    let chosen = Gifs.wants(moment) ? ((obj["gif"] as? String) ?? "") : ""
    // A name is not a reaction. Searched for "mac demarco", a GIF site
    // returns whatever anyone tagged with it — which is how a quiet record
    // got a couple kissing. The same guard as Gifs.choose, from one place.
    let gif = Gifs.echoes(chosen, of: text + " " + ((obj["say"] as? String) ?? "")) ? "" : chosen
    if kind == "music" {
      let action = ((obj["action"] as? String) ?? "play").lowercased()
      /*
        Playing something new happens in the app they use; the "music" kind
        is Apple Music and nothing else.

        The rule says so and the model mostly follows it — "put on some Mac
        DeMarco" came back as "do" on Spotify correctly — but a vague one
        ("put a song on") came back as "music" with the word Spotify sitting
        in the search text, which would have had Apple Music hunting its
        library for a song called "put a song on Spotify".

        So code decides, as it does everywhere else here. Steering is left
        alone: pause, skip and louder work on whatever is making sound, and
        Player already handles Spotify for those.
      */
      let service = Services.use("music")
      if action == "play", !service.isEmpty, !service.lowercased().contains("apple") {
        let what = text.isEmpty ? "something they would like" : text
        return .act("Play \(what) on \(service)", say: (obj["say"] as? String) ?? "")
      }
      return .music(action: action, what: text, playlist: (obj["playlist"] as? Bool) ?? false, say: (obj["say"] as? String) ?? "")
    }
    if kind == "message" {
      // A message to nobody in particular is still something to do, not nothing.
      if let to = obj["to"] as? String, !to.isEmpty {
        let app = ((obj["app"] as? String) ?? "messages").lowercased()
        return app == "messages" || app.isEmpty ? .message(to: to, text: text) : .messageVia(to: to, text: text, app: app)
      }
      return .act(instruction, say: "")
    }
    // The question is wherever the model put it: as text, or in the field named for it.
    if kind == "ask", let q = [text, (obj["question"] as? String) ?? ""].first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) { return .ask(q) }
    if kind == "stop" { return .stop(text) }
    if kind == "inbox" { return .inbox((obj["to"] as? String) ?? "") }
    if kind == "read" { return .read(((obj["action"] as? String) ?? "new").lowercased()) }
    if kind == "note", !text.isEmpty { return .note(text, title: (obj["title"] as? String) ?? "") }
    // A choice that is theirs is asked, not guessed: filled in as its own
    // field on every "do", because offered as one option beside "do", the
    // model chose "do" and started a chess game nobody said it should play.
    if kind == "do" || kind == "music", let question = obj["question"] as? String, question.count > 3 { return .ask(question) }
    if kind == "do" { return .act(text.isEmpty ? instruction : text, say: (obj["say"] as? String) ?? "") }
    // Anything else with words in it is an answer. The model sometimes puts
    // the moment in kind ("greeting"), and "hey" then came back as no
    // decision at all, which the notch reads as having no connection.
    /*
      Nothing to say, and what to say instead.

      "Say that again?" is an accusation when Grove heard them perfectly, and
      a greeting is where it landed every time: measured against the live
      model with this brief, "hey", "yo", "sup bro", "hey buddy" and "thanks
      buddy" came back as a well-formed decision with an empty text **14
      times out of 18**, both tries included — so saying hello to Grove on
      the Mac got "I lost my thread there. Say that again?" four times in
      five. The rule in the brief above takes that to 0 out of 18.

      This is still the floor under it, because a dropped call lands here
      too, and a greeting is the one case where code knows exactly what was
      wanted. Said back rather than confessed, and not the same one twice
      running: Grove is not having a stroke, it just has nothing to add.
    */
    if text.isEmpty {
      Log.say("ask: nothing to say in \(String(describing: reply).prefix(160))")
      if moment == "greeting" || moment == "thanks" { return .answer(Thinking.plainly(moment), gif: gif) }
      /*
        A real question with nothing said back is the model flaking, not
        Grove mishearing — "why", "why fold" and a sentence trailing off
        about a book all heard perfectly and all came back empty. Asking
        them to say it again blames them for it. So ask the model again,
        once, told what went wrong; only a second empty reply admits it.
      */
      if !again {
        return await decide(instruction, manner: manner, about: about, now: now, recent: recent, deep: deep, picture: picture, blind: blind, again: true, learned: learned)
      }
      return .answer("I've gone blank on that one — try me another way?", gif: "")
    }
    // "Hey" gets a hey back. Told so, it still added a line about whatever was
    // on their screen, so for a greeting or a thank-you only the first
    // sentence is kept: the reply they actually asked for.
    if moment == "greeting" || moment == "thanks",
       let end = text.firstIndex(where: { ".!?".contains($0) }), text.index(after: end) < text.endIndex {
      return .answer(String(text[...end]), gif: gif)
    }
    return .answer(text, gif: gif)
  }

  /**
    One line for when they open the notch, from what they are doing: a quip
    about the work, a word about the song. What a friend glancing over would
    say, not a report of the screen. Its GIF follows the same rule as every
    other.
  */
  /** What the last few hellos said and showed, so the next one is about something else. */
  nonisolated(unsafe) private static var openers: [String] = []

  static func remark(now: String, manner: String, about: String, recent: String = "") async -> (line: String, gif: String)? {
    let brief = """
    You are \(name), their friend who lives on their phone and their Mac. They just glanced at you, and this is your hello: a few words for the hour (morning, afternoon, evening, late at night) and a word about what they are looking at right now — the page, the document, the chat, the code in front of them — the way a friend glancing over would, warm and specific, never a dig. Lead with what is in front of them. Mention the song only if they are in their music app, or nothing else is in front of them. Never the same subject or the same words as your last few openers. Under fifteen words. \(groundRule)
    Then "gif": \(Gifs.rule) For a hello, it is the GIF of what you mentioned in front of them, not the song unless you mentioned the song.
    Reply as JSON: {"line":"...","gif":"..."}
    """ + { let v = voice(manner); return v.isEmpty ? "" : "\n\n" + v }()
    let clock = DateFormatter.localizedString(from: Date(), dateStyle: .full, timeStyle: .short)
    let known = relevant(about, to: now)
    let user = (known.isEmpty ? "" : "About them:\n\(known)\n\n") + "It is \(clock).\nRight now on their Mac:\n\(now.isEmpty ? "(nothing open)" : now)" + (recent.isEmpty ? "" : "\nYou just did:\n\(recent)") + (openers.isEmpty ? "" : "\nYour last openers (different from these):\n\(openers.suffix(5).joined(separator: "\n"))")
    guard let obj = parsed(await call(system: brief, user: user, temperature: 0.9)), let line = obj["line"] as? String, !line.isEmpty else { return nil }
    let gif = (obj["gif"] as? String) ?? ""
    openers = Array((openers + ["\(line) [\(gif)]"]).suffix(8))
    return (line, gif)
  }

  /**
    An answer about their messages. Only what the lines say, because getting
    who said what wrong is the one mistake here that could start a fight.
  */
  static func aboutMessages(_ asked: String, lines: String, manner: String) async -> String? {
    let system = """
    Someone asked about their text messages. Below are their recent ones, newest first. Answer what they asked in one to three plain spoken sentences: who wrote and what they want, unread ones first when they asked what is new. Only what the lines say; never guess who someone is or why they wrote. "You →" is a message they sent. If nothing fits, say so. \(voice(manner))
    Reply as JSON: {"text":"..."}
    """
    return parsed(await call(system: system, user: "They asked: \(asked)\n\nMessages:\n\(lines.prefix(9000))", temperature: 0.2))?["text"] as? String
  }

  /** JSON out of a model reply, with or without a code fence around it. */
  static func parsed(_ raw: String?) -> [String: Any]? {
    guard var s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
    if let a = s.firstIndex(of: "{"), let b = s.lastIndex(of: "}"), a < b { s = String(s[a...b]) }
    guard let data = s.data(using: .utf8) else { return nil }
    return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
  }

  /**
    The part of the memory worth sending with this ask, about a fifth of the
    whole on most asks. Goals and the headings always go, since a goal bears
    on nearly everything; then lines sharing an unusual word with the ask; then
    whatever else fits under the cap, so a vague "something for me" still has
    their taste to go on. Counting words, not a model call: this has to be free.
  */
  static func relevant(_ about: String, to ask: String, cap: Int = 2000) -> String {
    guard !about.isEmpty else { return "" }
    let words = Set(ask.lowercased().split { !$0.isLetter }.map(String.init).filter { $0.count > 3 })
    let lines = about.split(separator: "\n").map(String.init).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    func score(_ line: String) -> Int {
      let l = line.lowercased()
      if l.hasSuffix(":") || l.hasPrefix("where they live") { return 100 }
      return words.filter { l.contains($0) }.count * 10
    }
    var out = "", used = Set<Int>()
    // Only what bears on it. "Whatever else fits" put every ask's model in the
    // same room as a favourite philosopher, and it could not leave him out.
    // When it needs the rest it asks for it (`need`).
    for (i, line) in lines.enumerated().sorted(by: { score($0.element) > score($1.element) }) where score(line) > 0 {
      if out.count + line.count > cap { continue }
      out += line + "\n"; used.insert(i)
    }
    // Back in the order they were written, so headings sit above their lines.
    return lines.enumerated().filter { used.contains($0.offset) }.map(\.element).joined(separator: "\n")
  }

  /** One call to the light model, JSON out. Gifs.choose uses it too. */
  static func call(system: String, user: String, temperature: Double? = nil, picture: Data? = nil, model chosen: String? = nil, tokens: Int = 800) async -> String? {
    let info = Bundle.main.infoDictionary ?? [:]
    guard let key = info["GroveGeminiKey"] as? String, !key.isEmpty else { return nil }
    let model = chosen ?? (info["GroveModel"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "gemini-flash-lite-latest"
    guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent") else { return nil }
    var request = URLRequest(url: url, timeoutInterval: 25)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
    let body: [String: Any] = [
      "systemInstruction": ["parts": [["text": system]]],
      "contents": [["role": "user", "parts": [["text": user]] + (picture.map { [["inlineData": ["mimeType": "image/jpeg", "data": $0.base64EncodedString()]]] } ?? [])]],
      "generationConfig": ["responseMimeType": "application/json", "maxOutputTokens": tokens].merging(temperature.map { ["temperature": $0] } ?? [:]) { a, _ in a },
    ]
    request.httpBody = try? JSONSerialization.data(withJSONObject: body)
    guard let (data, response) = try? await URLSession.shared.data(for: request),
          (response as? HTTPURLResponse)?.statusCode == 200,
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let content = (root["candidates"] as? [[String: Any]])?.first?["content"] as? [String: Any],
          let parts = content["parts"] as? [[String: Any]] else { return nil }
    return parts.compactMap { $0["text"] as? String }.first
  }

  private static func direct(instruction: String, text: String, manner: String) async -> Reply? {
    let info = Bundle.main.infoDictionary ?? [:]
    guard let key = info["GroveGeminiKey"] as? String, !key.isEmpty else { return nil }
    let model = (info["GroveModel"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "gemini-flash-lite-latest"
    guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent") else { return nil }

    var request = URLRequest(url: url, timeoutInterval: 25)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
    let body: [String: Any] = [
      "systemInstruction": ["parts": [["text": brief(manner: manner)]]],
      "contents": [["role": "user", "parts": [["text": "Instruction: \(instruction)\n\nHighlighted text:\n\(text.prefix(8000))"]]]],
      "generationConfig": ["responseMimeType": "application/json", "maxOutputTokens": 1200],
    ]
    request.httpBody = try? JSONSerialization.data(withJSONObject: body)

    guard let (data, response) = try? await URLSession.shared.data(for: request),
          (response as? HTTPURLResponse)?.statusCode == 200,
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let candidates = root["candidates"] as? [[String: Any]],
          let content = candidates.first?["content"] as? [String: Any],
          let parts = content["parts"] as? [[String: Any]],
          let raw = parts.compactMap({ $0["text"] as? String }).first
    else { return nil }
    return parse(raw, via: "mac")
  }

  static func parse(_ raw: String, via: String) -> Reply? {
    guard let data = raw.data(using: .utf8),
          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let text = obj["text"] as? String, !text.isEmpty else {
      let plain = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      return plain.isEmpty ? nil : Reply(kind: .answer, text: plain, via: via)
    }
    return Reply(kind: (obj["kind"] as? String) == "rewrite" ? .rewrite : .answer, text: text, via: via)
  }
}
