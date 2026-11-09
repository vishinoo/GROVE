/*
  The bookkeeping a letter grid asks for, done in code.

  Grove played a Wordle with A marked **correct in the third square** and then
  guessed SLOTH, CLOAK, ALOUD and GLOAT — not one of which has an A there —
  before finishing on FOALB, which is not a word. Every rule it needed was in
  its brief, written out plainly, and it still could not hold five rows of
  coloured tiles in its head while also choosing a word.

  That is the wrong job for a model and the right one for ten lines of code.
  A board is a set of constraints: this letter is here, that one is somewhere,
  these are not in it at all. Deriving them is arithmetic; satisfying them
  while picking a word people actually say is judgement. **So the code does
  the arithmetic and hands over the answer**, and then checks the guess that
  comes back against it — the same split as everywhere else here, where the
  model proposes and code decides.

  It is deliberately not a solver. Grove does not need the best guess, it
  needs a legal one: a guess that contradicts what is already on the screen is
  the thing that reads as not paying attention, and no amount of cleverness
  after that is noticed.
*/

import Foundation

enum Wordle {
  struct Known {
    /// Letters fixed to a position, by index.
    var fixed: [Int: Character] = [:]
    /// In the word, position unknown (and the positions already ruled out for each).
    var present: [Character: Set<Int>] = [:]
    /// Not in the word at all.
    var absent: Set<Character> = []
    var rows = 0
  }

  /**
    What the tiles say, from the board the reader already collected.

    The reader lists every tile in document order as `A {correct}`, which for
    this kind of grid is row by row, so five at a time is a row. Anything that
    is not five-letter rows of those three states is not this kind of board
    and gets nothing — a chess board and a spreadsheet both have `data-state`
    on them, and guessing would be worse than silence.
  */
  static func read(_ board: String) -> Known? {
    var tiles: [(Character, String)] = []
    for line in board.split(separator: "\n") {
      let text = line.trimmingCharacters(in: .whitespaces)
      guard let open = text.firstIndex(of: "{"), text.hasSuffix("}") else { continue }
      let letter = text[text.startIndex..<open].trimmingCharacters(in: .whitespaces).uppercased()
      let state = String(text[text.index(after: open)..<text.index(before: text.endIndex)]).lowercased()
      guard letter.count == 1, let c = letter.first, c.isLetter,
            ["correct", "present", "absent"].contains(state) else { continue }
      tiles.append((c, state))
    }
    guard tiles.count >= 5, tiles.count % 5 == 0 else { return nil }

    var known = Known()
    known.rows = tiles.count / 5
    for (i, tile) in tiles.enumerated() {
      let at = i % 5
      switch tile.1 {
      case "correct": known.fixed[at] = tile.0
      case "present": known.present[tile.0, default: []].insert(at)
      default: known.absent.insert(tile.0)
      }
    }
    /*
      A letter can be absent in one square and correct in another — "the
      second L is not in it" — and the absent set would then rule out a
      letter the board says is there. What is known for certain wins.
    */
    for c in known.fixed.values { known.absent.remove(c) }
    for c in known.present.keys { known.absent.remove(c) }
    return known
  }

  /** The constraints in words, for the brief. Empty when the board is not one of these. */
  static func brief(_ board: String) -> String {
    guard let k = read(board), !k.fixed.isEmpty || !k.present.isEmpty || !k.absent.isEmpty else { return "" }
    var lines: [String] = ["What the board already tells you (worked out from the tiles, trust this over your own reading of them):"]
    let pattern = (0..<5).map { k.fixed[$0].map(String.init) ?? "_" }.joined(separator: " ")
    lines.append("- The word so far: \(pattern)")
    if !k.present.isEmpty {
      let each = k.present.keys.sorted().map { c -> String in
        let no = (k.present[c] ?? []).sorted().map { String($0 + 1) }.joined(separator: ", ")
        return "\(c) (in the word, but NOT in position \(no))"
      }
      lines.append("- Must be used somewhere: " + each.joined(separator: "; "))
    }
    if !k.absent.isEmpty {
      lines.append("- Not in the word at all, never use again: " + k.absent.sorted().map(String.init).joined(separator: " "))
    }
    lines.append("- Your next guess must be a real English word that satisfies every line above. You have \(max(0, 6 - k.rows)) guesses left.")
    return lines.joined(separator: "\n")
  }

  /**
    Why this guess cannot be right, or nil if it is allowed.

    Checked before it is typed, because a guess that contradicts the screen
    costs one of six turns and is the single most visible way to look like
    you are not paying attention.
  */
  static func wrong(_ guess: String, by board: String) -> String? {
    let word = guess.trimmingCharacters(in: .whitespaces).uppercased()
    guard let k = read(board) else { return nil }
    guard word.count == 5, word.allSatisfy({ $0.isLetter }) else {
      return "\"\(guess)\" is not five letters."
    }
    let letters = Array(word)
    for (at, c) in k.fixed where letters[at] != c {
      return "square \(at + 1) is already known to be \(c), and \"\(word)\" has \(letters[at]) there."
    }
    for (c, no) in k.present {
      guard letters.contains(c) else { return "\(c) is in the word and \"\(word)\" does not use it." }
      if let bad = no.first(where: { letters[$0] == c }) {
        return "\(c) is already known not to be in square \(bad + 1), and \"\(word)\" puts it there."
      }
    }
    if let dead = letters.first(where: { k.absent.contains($0) }) {
      return "\(dead) is not in the word at all, and \"\(word)\" uses it."
    }
    return nil
  }
}
