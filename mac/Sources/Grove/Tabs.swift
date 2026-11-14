/*
  "Close your tabs."

  Grove opens a tab to do a job and, when the tab *is* the job — a video, a
  recipe, a doc — leaves it open, which is right. Nine jobs later there are
  nine of them, several still playing, and not one of them is a tab he
  opened. `Browser.mine` is the list and `Browser.keepTabs` is the cap, and
  between them the pile cannot build up again; this is the other half, for
  the moment somebody looks at the mess that is already there and says so.

  WHY IT IS DECIDED HERE AND NOT BY THE MODEL

  Sent to the model, "close the tabs you opened" becomes a browser job: open
  a tab, read the page, hunt for an X to click. Measured against the live
  model with the real declarations, that is exactly what came back —
  `mac_use` with the goal "Close the tabs you opened in the browser" — which
  is a tab-closing job that starts by opening a tab. Grove already knows
  which tabs are its own, by id, so this is a line of code and not a
  decision: the same trade as `cancelling`, where handing "stop" to a model
  cost a "one second" before the "stopped".

  WHAT IT MUST NEVER CATCH

  **Their tabs are theirs.** "Close my tabs" is a different request, and the
  answer to it is not Grove quietly shutting tabs it did not open. It says
  "my" and so it is refused here, which leaves it to go where it went
  before. The whole risk in this file is in that direction: a missed phrase
  costs what it cost yesterday, and a false catch closes something somebody
  was reading.

  A question is never a command, for the same reason as in closing.ts: "can
  you close tabs?" is asking what Grove can do.
*/

import Foundation

enum Tabs {
  /**
    Whether this sentence asks Grove to close the tabs *it* opened.

    Four tests, each earning its place against a sentence that has to keep
    working:

      - **It must be about tabs.** "Clear my calendar" and "close the video"
        are not this.
      - **It must not say "my".** See above; this is the one that matters.
      - **Opening is not closing.** "Open a new tab" contains neither verb of
        this one, but "close this and open a new tab" contains both, and the
        half that mentions a new tab is the half that is not a request to
        tidy up.
      - **The verb has to be about the tabs**, not somewhere else in the
        sentence: "close the cookie banner and find me a tab for the song"
        has both words and asks for neither.
  */
  static func asksToClose(_ said: String) -> Bool {
    let text = said
      .lowercased()
      .replacingOccurrences(of: "[’']", with: "'", options: .regularExpression)
      .replacingOccurrences(of: "[^a-z0-9' ]", with: " ", options: .regularExpression)
      .replacingOccurrences(of: " +", with: " ", options: .regularExpression)
      .trimmingCharacters(in: .whitespaces)
    if text.isEmpty || said.contains("?") { return false }

    func has(_ pattern: String) -> Bool {
      text.range(of: pattern, options: .regularExpression) != nil
    }

    guard has(#"\btabs?\b"#) else { return false }
    // Theirs, not Grove's. Never this one.
    if has(#"\bmy( own)? tabs?\b"#) { return false }
    // A tab being asked for is not a tab being got rid of.
    if has(#"\b(new|another|a) tab\b"#) { return false }
    // The verb, and close enough to the tabs to be about them. Twenty-four
    // characters is "all of those extra" and not half a sentence.
    return has(#"\b(close|closing|shut|clear|clean|tidy|kill|dump|get rid of)\b[a-z0-9' ]{0,24}\btabs?\b"#)
  }
}
