import Foundation

@main struct Test {
  static func main() throws {
    var detector = ActivityDetector()
    let app = "/Applications/Example.app"
    let peer = EndpointRow.Key(
      app: app, pid: 1, process: "Example", host: "192.0.2.1", port: 443, proto: "TCP")
    func check(
      _ apps: [String], _ up: Double, reset: Bool = false, online: Bool = true, match: Bool = false
    ) -> [ActivityEvent] {
      let frame = Frame(
        newPeers: match ? [peer] : [], focus: "", details: nil, connected: apps, seq: 1,
        online: online, saved: true, seconds: 1, reset: reset,
        live: [app: Traffic(down: 1, up: up)], history: nil)
      return detector.check(frame, apps: [], rules: [peer.rule], limit: 100, discover: true)
    }
    precondition(check(["old"], 0, reset: true).isEmpty)
    precondition(check(["old", app], 150).count == 1)
    precondition(check([app], 150).isEmpty)
    precondition(check([app], 100).first?.reason == "Sustained upload")
    precondition(check([app], 100).isEmpty)
    precondition(check([app], 0, match: true).first?.reason == "Rule match observed")
    precondition(check([app], 0, match: true).isEmpty)
    precondition(check([], 0, reset: true, online: false).count == 1)
    precondition(check([], 0, reset: true, online: false).isEmpty)
    let live = try Hosts(String(contentsOf: Hosts.file, encoding: .utf8))
    print("Current hosts format compatible, managed entries", live.applied.count)
    print("Activity tests passed")
  }
}
