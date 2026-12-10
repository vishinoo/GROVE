/*
  AppleScript, off the main thread, and never one-shot.

  Off the main thread, macOS's "allow Grove to control Music?" question is
  never shown: the script fails quietly with -1743 and the playlists never
  arrive. So a script refused that way is run again on main, where the
  question can be asked, and everything else runs on a queue of its own (see
  `run`). The error number is logged either way — -1743 is "not allowed",
  which is the answer to switch on in Automation.

  **And some of these failures mean "ask again", not "no".** A scripting
  connection to an app goes stale — the app was relaunched, or was still
  coming up when we spoke to it — and the answer is -609 "Connection is
  invalid", or -600 "Application isn't running", or a timeout. Every one of
  them works on the next attempt, which is why the symptom was never a
  failure anyone saw: it was being told to pause the music and having to say
  it again, with nothing on screen either time to say why.

  That is the whole of it, measured in a real log — a -609 on Music at
  12:57:35, and fourteen seconds later the person typing "can you initialize
  my music please". One request, one failure, one silence, one second nudge.

  Retried exactly the way every network call here already is, including the
  exclusions: never on -1743, which is a permission and would fail
  identically, and never on a syntax error or a missing object, where the
  second attempt only doubles the wait before the same honest answer.
*/

import Foundation

enum Script {
  /**
    Errors that mean the app was not ready, rather than that it said no.

    -600 the app is not running (or was still launching), -609 the scripting
    connection is stale, -1712 the Apple event timed out, -1708 it did not
    handle the event yet. Deliberately short: anything not on this list is
    treated as a real answer, because retrying a real answer is how a
    one-second failure becomes a two-second one.
  */
  static let worthAnotherGo: Set<Int> = [-600, -609, -1708, -1712]

  /**
    Off the main thread, one at a time, and back on main only to ask.

    Every script used to run on main, for the reason at the top of this file.
    The cost was the whole app: a Chrome call holds its thread for as long as
    Chrome takes to answer, which is up to twelve seconds while a page
    navigates, and on main that is twelve seconds of a notch that cannot
    draw, a ⌘K that cannot open and a microphone button that cannot be
    pressed. A browser job is dozens of these a minute. That was most of
    "it's lagging".

    So scripts run on a serial queue of their own, one at a time exactly as
    they did on main. The permission question is the one thing that needs
    main, and it is only ever needed once: a script refused with -1743 (not
    allowed) is run again on main, where macOS can show the question. After
    that it is granted, and nothing comes back here again.
  */
  private static let queue = DispatchQueue(label: "grove.applescript", qos: .userInitiated)

  /**
    `retry: false` for polls. A poll that times out is asked again by its
    caller a quarter of a second later; retrying it here as well turned a
    two-second readiness check into five (two seconds, a pause, two more),
    twice over, which is where a single click's "reading the page took 9.1s"
    came from.
  */
  static func run(_ source: String, retry: Bool = true, done: @escaping (Bool, String) -> Void) {
    attempt(source, again: retry, onMain: false, done: done)
  }

  private static func attempt(_ source: String, again: Bool, onMain: Bool, done: @escaping (Bool, String) -> Void) {
    (onMain ? DispatchQueue.main : queue).async {
      var error: NSDictionary?
      let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
      guard let error else {
        let out = result?.stringValue ?? ""
        DispatchQueue.main.async { done(true, out) }
        return
      }
      let number = (error[NSAppleScript.errorNumber] as? Int) ?? 0
      let message = "\(error[NSAppleScript.errorMessage] ?? "")"
      if number == -1743, !onMain {
        // Not allowed, or not yet asked: only main can show the question.
        attempt(source, again: again, onMain: true, done: done)
        return
      }
      if again, worthAnotherGo.contains(number) {
        Log.say("script: \(number) \(message.prefix(80)) — not ready, trying once more")
        // Long enough for an app that is launching to finish doing it, short
        // enough that nobody waiting on a pause notices the difference.
        (onMain ? DispatchQueue.main : queue).asyncAfter(deadline: .now() + 0.4) {
          attempt(source, again: false, onMain: onMain, done: done)
        }
        return
      }
      Log.say("script: failed \(number) \(message)")
      DispatchQueue.main.async { done(false, message) }
    }
  }
}
