import Foundation

let rules: Set<String> = ["/Applications/Example.app"]
let path = "/Applications/Example.app/Contents/MacOS/Example"
precondition(Policy.drop(path, outbound: true, rules: rules))
precondition(!Policy.drop(path, outbound: false, rules: rules))
precondition(
  Policy.drop(
    "/Applications/Example.app/Contents/Helpers/Web.app/Contents/MacOS/Web", outbound: true,
    rules: rules))
precondition(
  !Policy.drop("/Applications/Example.app.other/Contents/MacOS/Web", outbound: true, rules: rules))
precondition(!Policy.app("/System/Applications/Finder.app"))
precondition(Policy.domain("  Example.TEST ") == "example.test")
for invalid in [
  "", "*.test", "localhost", "https://foo.com", "a..com", "192.168.0.1", "a.com/path", "x.com:8080",
  "foo.local", "-foo.com", "foo.com\nbar.com",
] { precondition(Policy.domain(invalid) == nil) }
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try Policy.export(["blocked.test"], to: folder)
let data = try Data(contentsOf: folder.appendingPathComponent("rules.json"))
let rows = try JSONSerialization.jsonObject(with: data) as! [[String: Any]]
precondition(rows.count == 1)
print("Policy tests passed")
let destination = Destination(
  app: "/Applications/Example.app", proto: "TCP", host: "2001:db8::1", port: 443)
let saved = try JSONEncoder().encode([destination])
let endpoints = Set(Destination.read(saved))
precondition(
  Destination.matches(path, proto: 6, address: "2001:db8:0:0::1", port: 443, rules: endpoints))
precondition(
  !Destination.matches(path, proto: 17, address: "2001:db8::1", port: 443, rules: endpoints))
precondition(
  !Destination.matches(path, proto: 6, address: "2001:db8::1", port: 80, rules: endpoints))
precondition(
  !Destination.matches(
    "/Applications/Other.app/Contents/MacOS/X", proto: 6, address: "2001:db8::1", port: 443,
    rules: endpoints))
precondition(
  !Destination.matches(path, proto: 6, address: "example.com", port: 443, rules: endpoints))
print("Endpoint policy tests passed")
for address in [
  "127.0.0.1", "::1", "10.2.3.4", "172.25.1.2", "192.168.1.1", "169.254.0.5", "fe80::1", "fd00::1",
  "224.0.0.1", "2001:db8::1", "bad",
] {
  precondition(!ReverseDNS.eligible(address))
}
precondition(ReverseDNS.eligible("1.1.1.1"))
precondition(ReverseDNS.eligible("2606:4700:4700::1111"))
print("DNS scope tests passed")

let original = "127.0.0.1 localhost\n::1 localhost\n192.0.2.1 reserved.test\n"
let hosts = try Hosts(original)
let changed = try hosts.proposed(["example.test"])
let parsed = try Hosts(changed)
precondition(parsed.applied == ["example.test"])
let reverted = try parsed.proposed([])
precondition(reverted == original)
precondition((try? hosts.proposed(["reserved.test"])) == nil)
precondition((try? hosts.proposed(["evil.test;echo"])) == nil)
precondition((try? Hosts(changed + "# someone edited this\n")) == nil)
let sandbox = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: sandbox) }
let fixture = sandbox.appendingPathComponent("hosts")
try original.write(to: fixture, atomically: true, encoding: .utf8)
func applyTest(_ file: Hosts, _ names: [String]) throws -> Bool {
  let script = try file.command(names).replacingOccurrences(
    of: "/private/etc/", with: sandbox.path + "/"
  ).replacingOccurrences(of: "/usr/bin/dscacheutil -flushcache", with: ":")
  precondition(!script.contains("/private/etc/"))
  let task = Process()
  task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
  task.arguments = [
    "-e", "on run argv", "-e", "do shell script (item 1 of argv)", "-e", "end run", script,
  ]
  task.standardError = FileHandle.nullDevice
  try task.run()
  task.waitUntilExit()
  return task.terminationStatus == 0
}
let first = try applyTest(hosts, ["example.test"])
let mismatch = try applyTest(hosts, ["other.test"])
let actual = try String(contentsOf: fixture, encoding: .utf8)
precondition(first && !mismatch && actual == changed)
let undo = try applyTest(parsed, [])
let after = try String(contentsOf: fixture, encoding: .utf8)
precondition(undo && after == original)
print("Hosts apply, conflict and undo passed")
