import CryptoKit
import Foundation

enum HostError: LocalizedError {
  case conflict, invalid, failed
  var errorDescription: String? {
    switch self {
    case .conflict:
      return "Hosts file changed or has conflicting entries. No changes applied. Reload and review."
    case .invalid: return "Enter an exact public hostname such as example.org."
    case .failed: return "Could not verify the hosts file. Reload to check its current state."
    }
  }
}
struct Hosts {
  static let file = URL(fileURLWithPath: "/private/etc/hosts")
  static let start = "# BEGIN Bandly managed hosts v1\n"
  static let end = "# END Bandly managed hosts v1\n"
  let original: String
  let base: String
  let applied: [String]
  static func valid(_ name: String) -> Bool {
    Policy.domain(name) == name && !name.hasSuffix(".arpa") && !name.hasSuffix(".internal")
  }
  static func block(_ names: [String]) -> String {
    guard !names.isEmpty else { return "" }
    return start + names.sorted().map { "0.0.0.0 " + $0 + "\n:: " + $0 + "\n" }.joined() + end
  }
  init(_ text: String) throws {
    guard text.utf8.count < 48000, !text.contains("\0"), text.hasSuffix("\n") else {
      throw HostError.conflict
    }
    original = text
    if let range = text.range(of: Self.start) {
      base = String(text[..<range.lowerBound])
      let tail = String(text[range.lowerBound...])
      let names = tail.split(separator: "\n").filter { $0.hasPrefix("0.0.0.0 ") }.map {
        String($0.dropFirst(8))
      }
      guard names.allSatisfy(Self.valid), tail == Self.block(names), base.hasSuffix("\n") else {
        throw HostError.conflict
      }
      applied = names
    } else {
      base = text
      applied = []
    }
    guard !base.contains("Bandly managed hosts") else { throw HostError.conflict }
  }
  func proposed(_ names: [String]) throws -> String {
    guard names.count <= 128, names.allSatisfy(Self.valid), Set(names).count == names.count else {
      throw HostError.invalid
    }
    let existing = Set(
      base.split(separator: "\n").flatMap { line in
        line.prefix(while: { $0 != "#" }).split(whereSeparator: { $0.isWhitespace }).dropFirst().map
        { $0.lowercased() }
      })
    guard existing.isDisjoint(with: names) else { throw HostError.conflict }
    let result = base + Self.block(names)
    guard result.utf8.count < 48000 else { throw HostError.conflict }
    return result
  }
  // No editable scripts, app binaries or user-controlled file paths run as root.
  // Only the digest and encoded managed records enter the shell. Refuse stale edits before rename.
  func command(_ names: [String]) throws -> String {
    _ = try proposed(names)
    let data = Data(Self.block(names).utf8).base64EncodedString()
    let previous = Data(SHA256.hash(data: Data(original.utf8))).base64EncodedString()
    return """
      set -eu
      umask 077
      file=/private/etc/hosts
      [ -f "$file" ] && [ ! -L "$file" ] || exit 70
      tmp=$(/usr/bin/mktemp /private/etc/.bandly.XXXXXXXX)
      trap '/bin/rm -f "$tmp"' EXIT
      /bin/cp -p "$file" "$tmp"
      /usr/bin/head -c \(base.utf8.count) "$file" > "$tmp"
      if [ -n '\(data)' ]; then /usr/bin/printf '%s' '\(data)' | /usr/bin/base64 -D >> "$tmp"; fi
      [ "$(/usr/bin/openssl dgst -sha256 -binary < "$file" | /usr/bin/base64)" = '\(previous)' ] || exit 71
      /bin/mv -f "$tmp" "$file"
      /usr/bin/dscacheutil -flushcache || true
      """
  }
  func apply(_ names: [String]) throws {
    let command = try command(names)
    let expected = try proposed(names)
    let auth = Process()
    auth.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    auth.arguments = [
      "-e", "on run argv", "-e", "do shell script (item 1 of argv) with administrator privileges",
      "-e", "end run", command,
    ]
    auth.standardOutput = FileHandle.nullDevice
    auth.standardError = FileHandle.nullDevice
    try auth.run()
    auth.waitUntilExit()
    guard auth.terminationStatus == 0,
      try String(contentsOf: Self.file, encoding: .utf8) == expected
    else { throw HostError.failed }
  }
}
