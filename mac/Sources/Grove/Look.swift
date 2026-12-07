/*
  What Grove looks like here, which is whatever it looks like on the phone.

  The phone sends its colour, name and manner whenever they change (Link.swift)
  and this keeps the last of each, so the Mac opens in the right colours even
  before the phone has connected. Tide until told otherwise — the same default
  as the phone.
*/

import Foundation

struct LookUpdate {
  var colour: String?
  var label: String?
  var stops: [String]?
  var speed: Double?
  var warp: Double?
  var name: String?
  var manner: String?
  var about: String?
  var voice: String?
  var register: String?
}

final class Look {
  var colour = "tide"
  var colourLabel = "Tide"
  var stops = ["#061C26", "#1F7A8C", "#C9EDE6", "#E3B868"]
  var speed = 0.8
  var warp = 1.6
  var name = "Grove"
  var manner = ""
  /** The manner framed exactly as the phone frames it (mannerDirective in persona.ts). */
  var voice = ""
  /** How they talk, counted on the phone (rapportDirective). The Mac has too few turns to count its own. */
  var register = ""
  /** What Grove remembers about them, from the phone; sealed on disk by Vault, sent only when it changes. */
  var about = ""

  static func load() -> Look {
    let look = Look()
    let d = UserDefaults.standard
    if let v = d.string(forKey: "grove.look.colour") { look.colour = v }
    if let v = d.string(forKey: "grove.look.label") { look.colourLabel = v }
    if let v = d.stringArray(forKey: "grove.look.stops"), v.count == 4 { look.stops = v }
    if d.object(forKey: "grove.look.speed") != nil { look.speed = d.double(forKey: "grove.look.speed") }
    if d.object(forKey: "grove.look.warp") != nil { look.warp = d.double(forKey: "grove.look.warp") }
    if let v = d.string(forKey: "grove.look.name") { look.name = v }
    if let v = d.string(forKey: "grove.look.manner") { look.manner = v }
    if let v = d.string(forKey: "grove.look.voice") { look.voice = v }
    if let v = d.string(forKey: "grove.look.register") { look.register = v }
    look.about = Vault.load()
    return look
  }

  func apply(_ u: LookUpdate) {
    if let v = u.colour { colour = v }
    if let v = u.label { colourLabel = v }
    if let v = u.stops, v.count == 4 { stops = v }
    if let v = u.speed { speed = v }
    if let v = u.warp { warp = v }
    if let v = u.name, !v.isEmpty { name = v }
    if let v = u.manner { manner = v }
    if let v = u.voice { voice = v }
    if let v = u.register { register = v }
    if let v = u.about, v != about { about = v; Vault.save(v) }
    let d = UserDefaults.standard
    d.set(colour, forKey: "grove.look.colour")
    d.set(colourLabel, forKey: "grove.look.label")
    d.set(stops, forKey: "grove.look.stops")
    d.set(speed, forKey: "grove.look.speed")
    d.set(warp, forKey: "grove.look.warp")
    d.set(name, forKey: "grove.look.name")
    d.set(manner, forKey: "grove.look.manner")
    d.set(voice, forKey: "grove.look.voice")
    d.set(register, forKey: "grove.look.register")
  }

  /**
    Who Grove is, for every prompt on this Mac: its name, its manner in the
    phone's own words, and how they talk. One string built in one place, so
    the decision, the browser agent and the stock lines cannot drift apart
    from each other or from the phone.
  */
  var character: String {
    var out = "Your name is \(name). You are the same Grove they talk to on their phone and their glasses: one friend, one memory, one conversation across all of them."
    if !voice.isEmpty { out += "\n" + voice }
    else if !manner.isEmpty { out += "\nYour manner, for everything you write (style only, never a reason to refuse or to change what they asked for): \(manner.prefix(900))" }
    if !register.isEmpty { out += "\n" + register }
    return out
  }

  var json: [String: Any] {
    ["colour": colour, "label": colourLabel, "stops": stops, "speed": speed, "warp": warp, "name": name]
  }
}
