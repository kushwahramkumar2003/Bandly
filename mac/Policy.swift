import Foundation
import Network

enum Policy {
  static func app(_ path: String) -> Bool {
    let pieces = path.split(separator: "/", omittingEmptySubsequences: false)
    return pieces.count == 3 && pieces[0].isEmpty && pieces[1] == "Applications"
      && pieces[2].count > 4 && path.hasSuffix(".app") && path != "/Applications/Bandly.app"
      && !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
  }
  static func drop(_ executable: String, outbound: Bool, rules: Set<String>) -> Bool {
    guard outbound, !rules.isEmpty, let end = executable.range(of: ".app/Contents/") else {
      return false
    }
    let bundle = String(executable[..<end.lowerBound]) + ".app"
    return app(bundle) && rules.contains(bundle)
  }
  static func domain(_ raw: String) -> String? {
    let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard text.utf8.count <= 253, text.utf8.allSatisfy({ $0 < 128 }) else { return nil }
    let name = text.lowercased()
    let labels = name.split(separator: ".", omittingEmptySubsequences: false)
    guard labels.count >= 2, let suffix = labels.last, suffix.count >= 2,
      suffix.contains(where: { $0.isLetter }), suffix != "localhost", suffix != "local",
      labels.allSatisfy({ label in
        (1...63).contains(label.count) && label.first != "-" && label.last != "-"
          && label.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" })
      })
    else { return nil }
    return name
  }
  static func export(_ domains: [String], to folder: URL) throws {
    guard domains.count <= 256, domains.allSatisfy({ domain($0) == $0 }) else {
      throw CocoaError(.fileWriteInvalidFileName)
    }
    let manifest: [String: Any] = [
      "manifest_version": 3, "name": "Bandly • Domain Filter", "version": "1.0",
      "permissions": ["declarativeNetRequest"],
      "declarative_net_request": [
        "rule_resources": [["id": "bandly", "enabled": true, "path": "rules.json"]]
      ],
    ]
    // A missing resourceTypes list excludes top-level documents by default.
    let rules: [[String: Any]] = domains.enumerated().map { i, domain in
      [
        "id": i + 1, "action": ["type": "block"],
        "condition": [
          "requestDomains": [domain],
          "resourceTypes": [
            "main_frame", "sub_frame", "stylesheet", "script", "image", "font", "object",
            "xmlhttprequest", "ping", "csp_report", "media", "websocket", "webtransport", "other",
          ],
        ],
      ]
    }
    try FileManager.default.createDirectory(
      at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    for (file, value) in [("rules.json", rules as Any), ("manifest.json", manifest as Any)] {
      try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys])
        .write(to: folder.appendingPathComponent(file), options: .atomic)
    }
  }
}

struct Destination: Codable, Hashable {
  let app: String, proto: String, host: String, port: UInt16
  var label: String { (host.contains(":") ? "[\(host)]" : host) + ":\(port)" }
  var valid: Bool {
    Policy.app(app) && port > 0 && ["TCP", "UDP"].contains(proto) && !host.contains("%")
      && (IPv4Address(host) != nil || IPv6Address(host) != nil)
  }
  static func read(_ data: Data?) -> [Destination] {
    guard let data, let rules = try? JSONDecoder().decode([Destination].self, from: data) else {
      return []
    }
    return rules.prefix(128).filter(\.valid)
  }
  static func matches(
    _ executable: String, proto: Int32, address: String, port: UInt16, rules: Set<Destination>
  ) -> Bool {
    guard let end = executable.range(of: ".app/Contents/"),
      proto == IPPROTO_TCP || proto == IPPROTO_UDP
    else { return false }
    let app = String(executable[..<end.lowerBound]) + ".app"
    let canonical = IPv4Address(address)?.debugDescription ?? IPv6Address(address)?.debugDescription
    guard let host = canonical else { return false }
    return rules.contains(
      Destination(app: app, proto: proto == IPPROTO_TCP ? "TCP" : "UDP", host: host, port: port))
  }
}
