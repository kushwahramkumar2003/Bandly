import SwiftUI

struct Traffic: Decodable {
  var down = 0.0, up = 0.0
  var total: Double { down + up }
  static func + (a: Self, b: Self) -> Self { Self(down: a.down + b.down, up: a.up + b.up) }
  func rate(_ duration: Double) -> Self { Self(down: down / duration, up: up / duration) }
}
struct Bucket: Decodable {
  let age: Int, hour: Int, app: String, bytes: Traffic
}
struct Frame: Decodable {
  let newPeers: [EndpointRow.Key]
  let focus: String, details: [EndpointRow]?, connected: [String]
  let seq: Int, online: Bool, saved: Bool, seconds: Double, reset: Bool
  let live: [String: Traffic], history: [Bucket]?
  var rates: [String: Traffic] { live.mapValues { $0.rate(seconds) } }
}
func amount(_ value: Double, rate: Bool = false, compact: Bool = false) -> String {
  var n = value
  var i = 0
  while n >= 999.5 && i < 4 {
    n /= 1000
    i += 1
  }
  let number = String(format: i > 0 && n < 10 ? "%.1f" : "%.0f", n)
  return number + (compact ? "" : " ") + ["B", "KB", "MB", "GB", "TB"][i] + (rate ? "/s" : "")
}

final class Store: ObservableObject {
  @Published var frame: Frame?
  var samples = [[String: Traffic]]()
  func accept(_ f: Frame) {
    if f.reset { samples.removeAll() }
    samples.append(f.rates)
    if samples.count > 60 { samples.removeFirst() }
    frame = f
  }
}
