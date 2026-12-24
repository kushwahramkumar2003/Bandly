import Foundation
import NetworkExtension

final class FilterDataProvider: NEFilterDataProvider {
  private var endpoints = Set<Destination>()
  private var rules = Set<String>()
  override func startFilter(completionHandler: @escaping (Error?) -> Void) {
    let paths = filterConfiguration.vendorConfiguration?["apps"] as? [String] ?? []
    endpoints = Set(
      Destination.read(filterConfiguration.vendorConfiguration?["endpoints"] as? Data))
    rules = Set(paths.prefix(128).filter(Policy.app))
    completionHandler(nil)
  }
  override func handleNewFlow(_ flow: NEFilterFlow) -> NEFilterNewFlowVerdict {
    guard !rules.isEmpty || !endpoints.isEmpty, flow.direction == .outbound,
      let token = flow.sourceAppAuditToken
    else {
      return .allow()
    }
    var buffer = [CChar](repeating: 0, count: 4096)
    let count = token.withUnsafeBytes { bandly_path($0.baseAddress, $0.count, &buffer, 4096) }
    guard count > 0, count < buffer.count else { return .allow() }
    let executable = String(cString: buffer)
    if Policy.drop(executable, outbound: true, rules: rules) { return .drop() }
    guard !endpoints.isEmpty, let socket = flow as? NEFilterSocketFlow else { return .allow() }
    let address: String
    let port: UInt16
    if #available(macOS 15, *) {
      guard case .hostPort(let host, let p)? = socket.remoteFlowEndpoint else { return .allow() }
      switch host {
      case .ipv4(let ip): address = ip.debugDescription
      case .ipv6(let ip): address = ip.debugDescription
      default: return .allow()
      }
      port = p.rawValue
    } else {
      guard let host = socket.remoteEndpoint as? NWHostEndpoint, let p = UInt16(host.port) else {
        return .allow()
      }
      address = host.hostname
      port = p
    }
    return Destination.matches(
      executable, proto: socket.socketProtocol, address: address, port: port, rules: endpoints)
      ? .drop() : .allow()
  }
}
NEProvider.startSystemExtensionMode()
dispatchMain()
