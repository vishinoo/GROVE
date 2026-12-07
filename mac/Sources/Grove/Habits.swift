/*
  How they work on this Mac, counted rather than told.

  Grove knew facts about them and nothing about their day at the keyboard: it
  did not know they live in VS Code with ChatGPT and Claude open beside it,
  so it treated pulling Chrome to the front as free. It is not free to
  somebody in the middle of a file. What apps they spend their time in, and
  which sites, is the cheapest thing on the Mac to learn — one look at what
  is in front, once a minute — and it is what turns "do X" into "do X the way
  they work": in the app they already use, and without taking the screen
  from the one they are in.

  Counts only, never what was in a window: the app, and for a browser the
  site's name from the end of the window title. Sealed in the vault like the
  memory, and readable to them the same way.
*/

import AppKit

enum Habits {
  private struct Book: Codable {
    var apps: [String: Int] = [:]
    var sites: [String: Int] = [:]
    /** Minutes seen at the Mac, by hour of the day. */
    var hours: [Int] = Array(repeating: 0, count: 24)
  }

  nonisolated(unsafe) private static var book: Book = {
    guard let data = Vault.load("habits").data(using: .utf8), let b = try? JSONDecoder().decode(Book.self, from: data) else { return Book() }
    return b
  }()
  nonisolated(unsafe) private static var unsaved = 0
  nonisolated(unsafe) private static var timer: Timer?

  /** Once a minute, what is in front. Nothing while the screen is locked or the Mac is idle. */
  @MainActor static func start() {
    guard timer == nil else { return }
    timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
      MainActor.assumeIsolated { sample() }
    }
  }

  @MainActor private static func sample() {
    let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    guard idle < 120, let front = NSWorkspace.shared.frontmostApplication,
          front.bundleIdentifier != Bundle.main.bundleIdentifier, let app = front.localizedName else { return }
    book.apps[app, default: 0] += 1
    book.hours[Calendar.current.component(.hour, from: Date())] += 1
    if ["Google Chrome", "Safari", "Arc", "Firefox"].contains(app) {
      // "Feed | LinkedIn" or "ChatGPT — Google Chrome": the site is usually the last part of the title.
      let title = Context.windowTitle(pid: front.processIdentifier)
      let parts = title.components(separatedBy: CharacterSet(charactersIn: "|-–—·")).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && $0 != app }
      if let site = parts.last, site.count <= 30 { book.sites[site, default: 0] += 1 }
    }
    unsaved += 1
    if unsaved >= 10 { save() }
  }

  private static func save() {
    unsaved = 0
    if let data = try? JSONEncoder().encode(book), let text = String(data: data, encoding: .utf8) { Vault.save(text, as: "habits") }
  }

  /** A few lines for a prompt. Empty until there is a week or so of evidence. */
  static var block: String {
    let total = book.apps.values.reduce(0, +)
    guard total >= 120 else { return "" }
    func top(_ counts: [String: Int], _ n: Int) -> [(String, Int)] { counts.sorted { $0.value > $1.value }.prefix(n).map { ($0.key, $0.value) } }
    let apps = top(book.apps, 6).map { "\($0.0) \(Int(Double($0.1) / Double(total) * 100))%" }.joined(separator: ", ")
    let siteTotal = max(1, book.sites.values.reduce(0, +))
    let sites = top(book.sites, 8).filter { Double($0.1) / Double(siteTotal) > 0.03 }.map(\.0).joined(separator: ", ")
    let busiest = book.hours.enumerated().sorted { $0.element > $1.element }.prefix(4).map(\.offset).sorted()
    let hours = busiest.map { String(format: "%02d:00", $0) }.joined(separator: ", ")
    return """
    How they work on this Mac (counted from what is in front of them over \(total / 60) hours, not told): their time goes to \(apps).\(sites.isEmpty ? "" : " In the browser, mostly \(sites).") Busiest around \(hours).
    The app in front is the one they are working in. Do things in the apps and sites they already use, and never pull another app in front of their work unless the job needs their eyes.
    """
  }
}
