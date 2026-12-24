import Combine
import Foundation
import Network
import SystemConfiguration

enum LinkName {
  static let names: [String: String] = {
    var result = [String: String]()
    for item in SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? [] {
      if let id = SCNetworkInterfaceGetBSDName(item) as String?,
        let name = SCNetworkInterfaceGetLocalizedDisplayName(item) as String?
      {
        result[id] = name
      }
    }
    return result
  }()
  static func display(_ id: String) -> String {
    names[id] ?? (id.hasPrefix("utun") ? "Tunnel" : id)
  }
}

// Resolve only public unicast destinations. Never use PTR names as rule identities.
enum ReverseDNS {
  static func eligible(_ address: String) -> Bool {
    if let ip = IPv4Address(address) {
      let a = ip.rawValue[0]
      let b = ip.rawValue[1]
      let c = ip.rawValue[2]
      if (a == 192 && b == 0 && (c == 0 || c == 2))
        || (a == 198 && (b == 18 || b == 19 || (b == 51 && c == 100)))
        || (a == 203 && b == 0 && c == 113)
      {
        return false
      }
      return a != 0 && a != 10 && a != 127 && a < 224 && !(a == 169 && b == 254)
        && !(a == 192 && b == 168) && !(a == 172 && (16...31).contains(b))
        && !(a == 100 && (64...127).contains(b))
    }
    guard let ip = IPv6Address(address) else { return false }
    return ip.rawValue[0] & 0xe0 == 0x20 && !ip.rawValue.starts(with: [0x20, 0x01, 0x0d, 0xb8])
  }
  static func resolve(_ address: String) -> String? {
    guard eligible(address) else { return nil }
    var hints = addrinfo()
    hints.ai_flags = AI_NUMERICHOST
    var info: UnsafeMutablePointer<addrinfo>?
    guard getaddrinfo(address, nil, &hints, &info) == 0, let info else { return nil }
    defer { freeaddrinfo(info) }
    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
    guard
      getnameinfo(
        info.pointee.ai_addr, info.pointee.ai_addrlen, &host, socklen_t(host.count), nil, 0,
        NI_NAMEREQD) == 0
    else { return nil }
    var name = String(cString: host)
    if name.last == "." { name.removeLast() }
    return Policy.domain(name)
  }
}
final class Hostnames: ObservableObject {
  static let shared = Hostnames()
  @Published var enabled = UserDefaults.standard.object(forKey: "resolveNames") as? Bool ?? true {
    didSet {
      UserDefaults.standard.set(enabled, forKey: "resolveNames")
      if !enabled {
        queue.cancelAllOperations()
        pending.removeAll()
        cache.removeAll()
        generation += 1
      }
    }
  }
  private let queue: OperationQueue = {
    let q = OperationQueue()
    q.maxConcurrentOperationCount = 2
    q.qualityOfService = .utility
    return q
  }()
  private var generation = 0
  private var pending = Set<String>()
  private struct Entry { let name: String?, expiry: Date }
  private var cache = [String: Entry]()
  func name(_ address: String) -> String? {
    guard enabled, let entry = cache[address], entry.expiry > Date() else { return nil }
    return entry.name
  }
  func request(_ address: String) {
    guard enabled, pending.count < 16, !pending.contains(address),
      (cache[address]?.expiry ?? .distantPast) <= Date()
    else { return }
    pending.insert(address)
    let current = generation
    queue.addOperation {
      let result = ReverseDNS.resolve(address)
      DispatchQueue.main.async {
        guard self.generation == current else { return }
        self.pending.remove(address)
        if self.cache.count >= 1024,
          let oldest = self.cache.min(by: { $0.value.expiry < $1.value.expiry })?.key
        {
          self.cache[oldest] = nil
        }
        self.cache[address] = Entry(
          name: result, expiry: Date().addingTimeInterval(result == nil ? 300 : 900))
        if result != nil { self.objectWillChange.send() }
      }
    }
  }
}
