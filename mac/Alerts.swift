import SwiftUI
import UserNotifications

struct ActivityEvent: Identifiable {
  let id = UUID(), date = Date()
  let app: String, reason: String, detail: String, symbol: String
}
struct ActivityDetector {
  var seen = Set<String>()
  var streak = [String: Int]()
  var recent = [String: Date]()
  var online: Bool?
  mutating func check(
    _ frame: Frame, apps: Set<String>, rules: Set<Destination>, limit: Double, discover: Bool,
    now: Date = Date()
  ) -> [ActivityEvent] {
    var events = [ActivityEvent]()
    recent = recent.filter { now.timeIntervalSince($0.value) < 300 }
    func emit(_ app: String, _ reason: String, _ detail: String, _ symbol: String) {
      let key = app + "|" + reason
      guard recent[key] == nil else { return }
      recent[key] = now
      events.append(ActivityEvent(app: app, reason: reason, detail: detail, symbol: symbol))
    }
    if online == true && !frame.online {
      emit(
        "", "Monitoring interrupted", "Waiting for the network sampler to reconnect.",
        "exclamationmark.triangle.fill")
    }
    online = frame.online
    if frame.reset {
      streak.removeAll()
      seen.formUnion(frame.connected)
      return events
    }
    if !frame.online { return events }
    for app in frame.connected {
      if seen.insert(app).inserted && discover {
        emit(
          app, "First connection this session", "A new app or process appeared on the network.",
          "network")
      }
    }
    if seen.count > 8192 { seen = Set(frame.connected) }
    let uploading = frame.rates.filter { $0.value.up >= limit }
    streak = streak.filter { uploading[$0.key] != nil }
    for (app, value) in uploading {
      streak[app, default: 0] += 1
      if streak[app] == 3 {
        emit(
          app, "Sustained upload",
          amount(value.up, rate: true) + " • above your threshold for three samples.",
          "arrow.up.circle.fill")
      }
    }
    for peer in frame.newPeers where rules.contains(peer.rule) || apps.contains(peer.app) {
      emit(
        peer.app, "Rule match observed",
        peer.proto + " " + peer.rule.label + " • traffic was observed, blocking is unconfirmed.",
        "exclamationmark.shield.fill")
    }
    return events
  }
}
final class Alerts: ObservableObject {
  static let shared = Alerts()
  private var detector = ActivityDetector()
  @Published var items = [ActivityEvent]()
  @Published var unread = 0
  @Published var discover = UserDefaults.standard.object(forKey: "discoverApps") as? Bool ?? true {
    didSet { UserDefaults.standard.set(discover, forKey: "discoverApps") }
  }
  @Published var limit = UserDefaults.standard.object(forKey: "uploadLimit") as? Int ?? 5 {
    didSet { UserDefaults.standard.set(limit, forKey: "uploadLimit") }
  }
  @Published var notify = UserDefaults.standard.bool(forKey: "alertNotifications") {
    didSet { UserDefaults.standard.set(notify, forKey: "alertNotifications") }
  }
  @Published var permissionError = false
  private var lastBanner = Date.distantPast
  func permission(_ enable: Bool) {
    if !enable {
      notify = false
      return
    }
    UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { allowed, _ in
      DispatchQueue.main.async {
        self.notify = allowed
        self.permissionError = !allowed
      }
    }
  }
  func ingest(_ frame: Frame) {
    let manager = FilterManager.shared
    let events = detector.check(
      frame, apps: Set(manager.apps), rules: Set(manager.destinations),
      limit: Double(limit) * 1_000_000, discover: discover)
    guard let first = events.first else { return }
    items = Array((events + items).prefix(100))
    unread = min(items.count, unread + events.count)
    if notify && Date().timeIntervalSince(lastBanner) > 30 {
      lastBanner = Date()
      let content = UNMutableNotificationContent()
      content.title = "Bandly • " + first.reason
      content.body = "Open the Bandly bell to review network activity."
      UNUserNotificationCenter.current().add(
        UNNotificationRequest(identifier: first.id.uuidString, content: content, trigger: nil))
    }
  }
}
struct AlertPanel: View {
  @ObservedObject var alerts = Alerts.shared
  let back: () -> Void
  let inspect: (String) -> Void
  var body: some View {
    VStack(alignment: .leading, spacing: 7) {
      HStack {
        Button(action: back) { Image(systemName: "chevron.left") }.buttonStyle(.borderless)
        Label("Activity alerts", systemImage: "bell.fill").font(.headline)
        Spacer()
        Button("Clear") {
          alerts.items = []
          alerts.unread = 0
        }.disabled(alerts.items.isEmpty)
      }
      VStack(alignment: .leading, spacing: 6) {
        Toggle(isOn: $alerts.discover) {
          Text("First connection per app").frame(maxWidth: .infinity, alignment: .leading)
        }
        Toggle(isOn: Binding(get: { alerts.notify }, set: alerts.permission)) {
          Text("macOS banners").frame(maxWidth: .infinity, alignment: .leading)
        }
        if alerts.permissionError {
          Text("Allow Bandly in System Settings → Notifications.").foregroundStyle(.orange)
        }
        HStack {
          Text("Sustained upload")
          Spacer()
          Picker("Threshold", selection: $alerts.limit) {
            ForEach([1, 5, 10, 25, 50, 100], id: \.self) { Text("\($0) MB/s").tag($0) }
          }.labelsHidden().frame(width: 92)
        }
      }.toggleStyle(.switch).controlSize(.small).padding(5).background(
        .quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
      Text(
        "Rule matches and interruptions are logged for review."
      ).font(.caption).foregroundStyle(.secondary)
      Divider()
      ScrollView {
        LazyVStack(spacing: 4) {
          ForEach(alerts.items) { event in
            Button {
              inspect(event.app)
            } label: {
              HStack(alignment: .top, spacing: 6) {
                Image(systemName: event.symbol).foregroundStyle(.orange).frame(width: 20)
                VStack(alignment: .leading, spacing: 4) {
                  HStack {
                    Text(event.app.isEmpty ? "Bandly" : title(event.app)).font(.headline).lineLimit(
                      1)
                    Spacer()
                    Text(event.date, style: .time).font(.caption).foregroundStyle(.secondary)
                  }
                  Text(event.reason).fontWeight(.medium)
                  Text(event.detail).foregroundStyle(.secondary).font(.caption).fixedSize(
                    horizontal: false, vertical: true)
                }
              }.padding(8).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(event.app.isEmpty)
          }
        }
      }.overlay {
        if alerts.items.isEmpty {
          EmptyPanel(symbol: "bell", text: "No alerts yet")
        }
      }
      Text("Last 100 alerts · cleared on quit").foregroundStyle(.secondary).font(.caption)
    }.bandlyPanel().onAppear { alerts.unread = 0 }.onDisappear {
      alerts.unread = 0
    }
  }
}
