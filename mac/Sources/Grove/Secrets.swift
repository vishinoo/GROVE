/*
  Where the Mac keeps its two secrets: the vault key and the session.

  They lived in the login Keychain, and that is right for an app signed by a
  developer team and wrong for this one. A self-signed build has no team, so
  macOS pins every Keychain grant to the exact binary — and every rebuild is a
  new binary. "Always Allow" was honoured until the next build, then asked
  again, once per item per read: the vault key was read on every save and
  every load, which is how one launch came to ask a hundred times.

  So they are files: Application Support/Grove/.secrets, the folder 0700 and
  each file 0600, so only this user can read them, and excluded from backups so
  the key never travels to another machine beside the data it protects — the
  property the this-device-only Keychain flag was there for. What this gives up
  is protection from other programs running as the same user, which a
  self-signed app's Keychain items did not reliably have either. Revisit when
  the app is signed with a Developer ID.

  Anything already in the Keychain is read once, written here, and removed
  from the Keychain, so the move costs one last prompt per item and none after.
*/

import Foundation
import Security

enum Secrets {
  private static var dir: URL {
    let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("Grove").appendingPathComponent(".secrets")
    if !FileManager.default.fileExists(atPath: d.path) {
      try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      var url = d
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      try? url.setResourceValues(values)
    }
    return d
  }

  static func read(_ name: String) -> Data? {
    try? Data(contentsOf: dir.appendingPathComponent(name))
  }

  static func write(_ name: String, _ data: Data) {
    let url = dir.appendingPathComponent(name)
    try? data.write(to: url, options: [.atomic, .completeFileProtection])
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
  }

  static func delete(_ name: String) {
    try? FileManager.default.removeItem(at: dir.appendingPathComponent(name))
  }

  /** A generic-password item from the Keychain, moved here and removed there. Nil when there was none. */
  static func migrate(_ name: String, query: [String: Any]) -> Data? {
    var q = query
    q[kSecReturnData as String] = true
    var out: CFTypeRef?
    guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
    write(name, data)
    SecItemDelete(query as CFDictionary)
    Log.say("secrets: moved \(name) out of the Keychain")
    return data
  }
}
