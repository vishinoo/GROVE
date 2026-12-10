/*
  What Grove remembers about them, kept on this Mac between launches.

  The phone keeps its memory encrypted at rest (vault.ts), and a plain copy
  here would undo that, so this is the same arrangement: AES-GCM, with the
  key in this Mac's Keychain as this-device-only, so it never rides an
  iCloud sync or a backup onto another machine. One small file in
  Application Support/Grove; nothing else on the Mac is touched. If the key
  or the file is lost, the next sync from the phone writes it again.
*/

import CryptoKit
import Foundation
import Security

enum Vault {
  private static let account = "grove.memory.key"
  /** One sealed file per kind of thing kept: "memory" (from the phone), "lessons" (Lessons.swift). */
  private static func file(_ name: String) -> URL {
    let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Grove")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir.appendingPathComponent("\(name).sealed")
  }

  /** Read once per launch: it was read on every save and load, and each read could ask (Secrets.swift). */
  private static var cached: SymmetricKey?
  private static func key() -> SymmetricKey? {
    if let k = cached { return k }
    let data = Secrets.read("vault.key")
      ?? Secrets.migrate("vault.key", query: [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: account])
    if let data, data.count == 32 { cached = SymmetricKey(data: data); return cached }
    let fresh = SymmetricKey(size: .bits256)
    Secrets.write("vault.key", fresh.withUnsafeBytes { Data($0) })
    cached = fresh
    return fresh
  }

  static func save(_ text: String, as name: String = "memory") {
    guard let key = key(), let sealed = try? AES.GCM.seal(Data(text.utf8), using: key).combined else {
      Log.say("vault: could not seal; memory kept in memory only")
      return
    }
    try? sealed.write(to: file(name), options: [.atomic, .completeFileProtection])
  }

  static func load(_ name: String = "memory") -> String {
    guard let data = try? Data(contentsOf: file(name)), let key = key(),
          let box = try? AES.GCM.SealedBox(combined: data),
          let plain = try? AES.GCM.open(box, using: key) else { return "" }
    return String(decoding: plain, as: UTF8.self)
  }
}
