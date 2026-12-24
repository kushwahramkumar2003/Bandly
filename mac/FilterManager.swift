import Foundation
import NetworkExtension
import SystemExtensions

final class FilterManager: NSObject, ObservableObject, OSSystemExtensionRequestDelegate {
  static let shared = FilterManager()
  let identifier = (Bundle.main.bundleIdentifier ?? "local.bandly.monitor") + ".filter"
  #if SIGNED_FILTER
    let available = true
  #else
    let available = false
  #endif
  @Published var status = "Checking configuration…"
  @Published var busy = false
  @Published var configured = false
  @Published var apps = (UserDefaults.standard.stringArray(forKey: "filterApps") ?? []).filter(
    Policy.app)
  @Published var destinations = Destination.read(
    UserDefaults.standard.data(forKey: "endpointRules"))
  var empty: Bool { apps.isEmpty && destinations.isEmpty }
  func editEndpoint(_ rule: Destination) {
    guard !busy, !configured, rule.valid else { return }
    if destinations.contains(rule) {
      destinations.removeAll { $0 == rule }
    } else if destinations.count < 128 {
      destinations.append(rule)
    }
    UserDefaults.standard.set(try? JSONEncoder().encode(destinations), forKey: "endpointRules")
  }
  private let manager = NEFilterManager.shared()
  private var request: OSSystemExtensionRequest?
  func edit(_ path: String) {
    guard !busy, !configured, Policy.app(path) else { return }
    if apps.contains(path) {
      apps.removeAll { $0 == path }
    } else if apps.count < 128 {
      apps.append(path)
    }
    UserDefaults.standard.set(apps, forKey: "filterApps")
  }
  func refresh() {
    guard available, !busy else { return }
    busy = true
    manager.loadFromPreferences { error in
      self.busy = false
      if let error {
        self.status = error.localizedDescription
        return
      }
      self.configured = self.manager.isEnabled
      if self.configured,
        let stored = self.manager.providerConfiguration?.vendorConfiguration?["apps"] as? [String]
      {
        self.apps = stored.filter(Policy.app)
        self.destinations = Destination.read(
          self.manager.providerConfiguration?.vendorConfiguration?["endpoints"] as? Data)
      }
      self.status =
        self.configured ? "Enabled in macOS • enforcement unverified" : "Off • rules are drafts"
    }
  }
  func apply() {
    guard available, !busy else { return }
    busy = true
    if configured {
      save(false)
      return
    }
    guard !empty else {
      busy = false
      return
    }
    let activation = OSSystemExtensionRequest.activationRequest(
      forExtensionWithIdentifier: identifier, queue: .main)
    request = activation
    activation.delegate = self
    status = "Requesting activation…"
    OSSystemExtensionManager.shared.submitRequest(activation)
  }
  private func save(_ enable: Bool) {
    manager.loadFromPreferences { error in
      if let error {
        self.fail(error)
        return
      }
      if let other = self.manager.providerConfiguration?.filterDataProviderBundleIdentifier,
        other != self.identifier
      {
        self.busy = false
        self.status = "Another provider owns this configuration."
        return
      }
      if enable {
        let config = NEFilterProviderConfiguration()
        config.filterSockets = true
        config.filterDataProviderBundleIdentifier = self.identifier
        config.vendorConfiguration = [
          "apps": self.apps, "endpoints": (try? JSONEncoder().encode(self.destinations)) ?? Data(),
        ]
        self.manager.providerConfiguration = config
        self.manager.localizedDescription = "Bandly outbound filter"
      }
      self.manager.isEnabled = enable
      self.manager.saveToPreferences { error in
        if let error {
          self.fail(error)
          return
        }
        self.busy = false
        self.refresh()
      }
    }
  }
  private func fail(_ error: Error) {
    busy = false
    request = nil
    status = error.localizedDescription
  }
  func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
    status = "Review the extension in System Settings."
  }
  func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) { fail(error) }
  func request(
    _ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result
  ) {
    self.request = nil
    if result == .completed {
      save(true)
    } else {
      busy = false
      status = "Restart required. Try again after restarting."
    }
  }
  func request(
    _ request: OSSystemExtensionRequest,
    actionForReplacingExtension existing: OSSystemExtensionProperties,
    withExtension ext: OSSystemExtensionProperties
  ) -> OSSystemExtensionRequest.ReplacementAction {
    ext.bundleVersion.compare(existing.bundleVersion, options: .numeric) == .orderedDescending
      ? .replace : .cancel
  }
}
