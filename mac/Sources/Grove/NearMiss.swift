/*
  A mode they asked for by a name they have not got.

  "Start cold mode on the Mac" — one letter from `code`, which is a mode that
  exists. The matcher in Modes.swift wants the name in full, so this matched
  nothing, and the sentence went on to the browser agent as ordinary web work:
  it opened a tab, pressed about, failed, and the failure read as Grove having
  lost the thread of the whole request. It had not lost the thread. It had
  misheard one word, and the only thing in the building that could have said so
  is the list of mode names.

  Its own file because it has to be RUN to be believed. The risk here is
  entirely the false catch — "put the browser in dark mode" and "turn on reader
  mode" are real jobs for the browser and must keep reaching it — and whether a
  rule of this shape fires on a sentence nobody thought of is not a thing
  anybody can tell by reading it. Modes.swift cannot be compiled on its own, so
  a matcher living in it cannot be tested; this one is pure, takes the names as
  an argument, and `npm run verify` runs it over both halves of the list.
*/

import Foundation

enum NearMiss {
  /** Verbs that ask for a mode to start or stop. Without one, nothing is being asked for. */
  private static let asking =
    #"\b(start|begin|enter|launch|activate|switch to|turn on|put on|put me in|go into|get into|fire up|"#
    + #"end|stop|close|exit|leave|quit|turn off|finish|get out of)\b"#

  /**
    The word they said in front of "mode", and the name they probably meant,
    when the two are within a letter or two of each other.

    Nil is the common answer and the safe one: an unrecognised mode name goes on
    to the browser exactly as it did before this existed.
  */
  static func mode(in said: String, names: [String]) -> (said: String, meant: String)? {
    let t = said.lowercased()
    // It has to be asking for one. "The video is in full screen mode" asks for nothing.
    guard t.range(of: asking, options: .regularExpression) != nil else { return nil }
    guard let re = try? NSRegularExpression(pattern: #"\b([a-z]+)\s+mode\b"#) else { return nil }
    let known = names
      .map { $0.lowercased().replacingOccurrences(of: #"\s+mode$"#, with: "", options: .regularExpression) }
      .filter { !$0.isEmpty }
    for m in re.matches(in: t, range: NSRange(t.startIndex..., in: t)) {
      guard let r = Range(m.range(at: 1), in: t) else { continue }
      let word = String(t[r])
      // A name they actually have is not a near miss — it is a hit, and
      // Modes.swift has already dealt with it.
      if known.contains(word) { return nil }
      /*
        Two letters of slack, and one for a word too short to afford it.

        The first version of this scaled the slack to a third of the word's
        length, which reads as careful and fails on the one case the whole file
        exists for: "cold" to "code" is **two** edits, not one — the l becomes a
        d and the d becomes an e — and a four-letter word was allowed exactly
        one. So the matcher refused the sentence that prompted it while every
        source check above it passed. Found by running the table, not by reading
        the rule.

        Two is safe here because the measure is against their own short list and
        not against a dictionary: of the mode words a browser job really does
        use, "dark" is four edits from `code`, "work" and "game" three, "focus"
        and "light" four, and "reader", "screen" and "incognito" further still.
        Words that do land inside two — "cone", "core", "node" — are not things
        anybody asks a browser for, and offering `code` back is the right answer
        if they ever do.
      */
      let slack = word.count >= 4 ? 2 : 1
      let near = known
        .map { (name: $0, d: edits(word, $0)) }
        .filter { $0.d > 0 && $0.d <= slack }
        .min { $0.d < $1.d }
      if let near, let full = names.first(where: {
        $0.lowercased().replacingOccurrences(of: #"\s+mode$"#, with: "", options: .regularExpression) == near.name
      }) {
        return (word, full)
      }
    }
    return nil
  }

  /** How many single-letter changes turn one word into the other. */
  static func edits(_ a: String, _ b: String) -> Int {
    let x = Array(a), y = Array(b)
    if x.isEmpty || y.isEmpty { return max(x.count, y.count) }
    var row = Array(0...y.count)
    for i in 1...x.count {
      var previous = row[0]
      row[0] = i
      for j in 1...y.count {
        let keep = row[j]
        row[j] = Swift.min(row[j] + 1, row[j - 1] + 1, previous + (x[i - 1] == y[j - 1] ? 0 : 1))
        previous = keep
      }
    }
    return row[y.count]
  }
}
