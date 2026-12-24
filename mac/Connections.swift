import SwiftUI

private typealias ConnectionState<T> = SwiftUI.State<T>

struct EndpointRow: Decodable, Identifiable {
  struct Key: Decodable, Hashable {
    let app: String, pid: Int, process: String, host: String, port: UInt16, proto: String
    var rule: Destination { Destination(app: app, proto: proto, host: host, port: port) }
  }
  struct Stats: Decodable {
    let interfaces: [String], states: [String], first: Double, rtt: Double?, quic: Bool
    let delta: Traffic, total: Traffic, active: Int, seen: Int, last: Double, peak: Double
  }
  let key: Key, stats: Stats
  var id: Key { key }
}
private struct EndpointCell: View {
  let row: EndpointRow, seconds: Double, live: Bool
  @ObservedObject var manager = FilterManager.shared
  @ConnectionState private var expanded = false
  let hostname: String?
  let resolve: Bool
  private func copy(_ value: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(value, forType: .string)
  }
  private var shortAddress: String {
    let host = row.key.host
    guard host.contains(":") else { return host }
    let parts = host.split(separator: ":")
    guard parts.count > 5 else { return host }
    return parts.prefix(3).joined(separator: ":") + "…" + parts.suffix(2).joined(separator: ":")
  }
  private func line(_ label: String, _ value: String) -> some View {
    HStack(alignment: .firstTextBaseline) {
      Text(label).foregroundStyle(.secondary)
      Spacer(minLength: 8)
      Text(value).multilineTextAlignment(.trailing).textSelection(.enabled).fixedSize(
        horizontal: false, vertical: true)
    }.font(.caption.monospacedDigit())
  }
  var body: some View {
    let rule = row.key.rule
    let stats = row.stats
    let saved = manager.destinations.contains(rule)
    let speed = stats.delta.rate(seconds)
    let transport = stats.quic ? "QUIC" : rule.proto
    let network = stats.interfaces.map(LinkName.display).joined(separator: ", ")
    let rtt = stats.rtt.map { String(format: "%.0f ms", $0) }
    let display = hostname ?? (resolve ? title(rule.app) + " · " + shortAddress : rule.host)
    return VStack(alignment: .leading, spacing: 7) {
      HStack(spacing: 8) {
        Button {
          expanded.toggle()
        } label: {
          VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
              Circle().fill(stats.active > 0 ? Color.green : Color.secondary).frame(
                width: 6, height: 6)
              Text(display).font(.callout.weight(.semibold)).lineLimit(2).truncationMode(.middle)
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
              Spacer(minLength: 1)
              Text(transport + " " + String(rule.port)).font(.caption2.weight(.medium)).fixedSize()
                .foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
              Text("↓ " + amount(live ? speed.down : stats.total.down, rate: live)).foregroundStyle(
                .blue)
              Text("↑ " + amount(live ? speed.up : stats.total.up, rate: live)).foregroundStyle(
                .orange)
              Spacer(minLength: 0)
              Text(amount(stats.total.total) + " used").fontWeight(.medium)
            }.font(.caption.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.85)
            HStack(spacing: 6) {
              if !network.isEmpty {
                Image(systemName: network.contains("Wi-Fi") ? "wifi" : "network")
                Text(network).lineLimit(1)
              }
              if let rtt { Text("·  " + rtt) }
              Spacer(minLength: 0)
              Text(stats.active > 0 ? "\(stats.active) open" : "Closed")
              Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption2)
            }.font(.caption).foregroundStyle(.secondary)
          }.contentShape(Rectangle())
        }.buttonStyle(.plain).help((hostname.map { $0 + " · " } ?? "") + rule.label)
        Menu {
          if let hostname { Button("Copy hostname") { copy(hostname) } }
          Button("Copy IP address") { copy(rule.host) }
          Button("Copy address and port") { copy(rule.label) }
          Divider()
          Button(
            saved
              ? "Remove endpoint rule" : manager.available ? "Add block rule" : "Draft block rule"
          ) {
            manager.editEndpoint(rule)
          }.disabled(
            !rule.valid || manager.busy || manager.configured
              || (!saved && manager.destinations.count >= 128))
          if !rule.valid {
            Text("Rules require an app in /Applications")
          } else if manager.configured {
            Text("Turn off filter before editing")
          } else {
            Text("All helpers of " + title(rule.app) + " · " + rule.proto + " " + rule.label)
          }
        } label: {
          Image(systemName: saved ? "shield.lefthalf.filled" : "ellipsis.circle").foregroundStyle(
            saved ? Color.orange : Color.secondary)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help(
          "Copy or manage this endpoint")
      }
      if expanded {
        Divider()
        line("Reverse DNS", resolve ? hostname ?? "No name available" : "Off")
        line(rule.host.contains(":") ? "IPv6" : "IPv4", rule.label)
        if !stats.interfaces.isEmpty { line("Interface", stats.interfaces.joined(separator: ", ")) }
        if !stats.states.isEmpty { line("Last state", stats.states.joined(separator: ", ")) }
        line("Downloaded", amount(stats.total.down))
        line("Uploaded", amount(stats.total.up))
        line("Peak combined", amount(stats.peak, rate: true))
        line("Sockets observed", String(stats.seen))
        line(
          "First seen",
          Date(timeIntervalSince1970: stats.first).formatted(date: .abbreviated, time: .standard))
        line(
          "Last seen",
          Date(timeIntervalSince1970: stats.last).formatted(date: .abbreviated, time: .standard))
      }
    }.padding(7).background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
      .onChange(of: stats.last, initial: true) {
        if resolve { Hostnames.shared.request(rule.host) }
      }
      .onChange(of: resolve) { if resolve { Hostnames.shared.request(rule.host) } }
  }
}
struct Connections: View {
  let app: String, frame: Frame?
  let close: () -> Void, chart: () -> Void, filter: () -> Void
  @ObservedObject private var names = Hostnames.shared
  @ConnectionState private var byUsage = false
  @ConnectionState private var search = ""
  @ConnectionState private var live = true
  @ConnectionState private var folded = Set<Int>()
  @ConnectionState private var onlyOpen = false
  private func value(_ row: EndpointRow) -> Traffic {
    live ? row.stats.delta.rate(frame?.seconds ?? 1) : row.stats.total
  }
  var body: some View {
    let details = frame?.focus == app ? frame?.details : nil
    let rows = (details ?? []).filter { row in
      (!onlyOpen || row.stats.active > 0)
        && (search.isEmpty
          || "\(names.name(row.key.host) ?? "") \(row.stats.interfaces.map(LinkName.display).joined(separator:" ")) \(row.stats.quic ? "QUIC" : "") \(row.key.process) \(row.key.pid) \(row.key.rule.label) \(row.key.proto)"
            .localizedCaseInsensitiveContains(search))
    }
    let groups = Dictionary(grouping: rows, by: { $0.key.pid })
    let aggregate = rows.map(value).reduce(Traffic(), +)
    return VStack(alignment: .leading, spacing: 7) {
      HStack {
        Button(action: close) { Image(systemName: "chevron.left") }.buttonStyle(.borderless).help(
          "All applications")
        AppIcon(path: app)
        Text(title(app)).font(.headline).lineLimit(1)
        Spacer()
        Button(action: chart) {
          Label("Chart", systemImage: "chart.xyaxis.line").labelStyle(.iconOnly).help("Usage chart")
        }
        Menu {
          Toggle("Resolve hostnames", isOn: $names.enabled)
          Text("Uses your Mac’s DNS resolver for visible peers.")
          Divider()
          Toggle("Sort by data used", isOn: $byUsage)
        } label: {
          Image(systemName: "slider.horizontal.3")
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help(
          "Connection display settings")
        Button(action: filter) { Image(systemName: "shield.lefthalf.filled") }.help(
          "Manage filters")
      }
      HStack {
        Picker("Connections", selection: $live) {
          Text("Live").tag(true)
          Text("Session").tag(false)
        }.pickerStyle(.segmented).labelsHidden()
        Spacer()
        Text(amount(rows.reduce(0) { $0 + $1.stats.total.total }) + " used").font(
          .callout.weight(.semibold)
        ).monospacedDigit()
      }
      HStack {
        Text(
          String(groups.count) + (groups.count == 1 ? " process" : " processes") + " · "
            + String(rows.count) + (rows.count == 1 ? " peer" : " peers")
        ).foregroundStyle(.secondary)
        Spacer()
        Text("↓ " + amount(aggregate.down, rate: live)).foregroundStyle(.blue)
        Text("↑ " + amount(aggregate.up, rate: live)).foregroundStyle(.orange)
      }.font(.callout.monospacedDigit())
      HStack {
        TextField("Host, app, IP or port", text: $search).textFieldStyle(.roundedBorder)
        Toggle("Open only", isOn: $onlyOpen).toggleStyle(.switch).controlSize(.small)
      }
      ScrollView {
        LazyVStack(spacing: 4) {
          ForEach(groups.keys.sorted(), id: \.self) { pid in
            if let peers = groups[pid], let first = peers.first {
              let sum = peers.map(value).reduce(Traffic(), +)
              Button {
                if !folded.insert(pid).inserted { folded.remove(pid) }
              } label: {
                HStack(spacing: 5) {
                  Image(systemName: folded.contains(pid) ? "chevron.right" : "chevron.down").frame(
                    width: 12)
                  Text(first.key.process).fontWeight(.medium).lineLimit(1)
                  Text("#" + String(pid)).foregroundStyle(.secondary)
                  Spacer()
                  Text("↓ " + amount(sum.down, rate: live) + "  ↑ " + amount(sum.up, rate: live))
                    .monospacedDigit()
                }.font(.caption).padding(.vertical, 4).contentShape(Rectangle())
              }.buttonStyle(.plain)
              if !folded.contains(pid) {
                ForEach(
                  peers.sorted {
                    if byUsage && $0.stats.total.total != $1.stats.total.total {
                      return $0.stats.total.total > $1.stats.total.total
                    }
                    return $0.key.rule.label + $0.key.proto < $1.key.rule.label + $1.key.proto
                  }
                ) { row in
                  EndpointCell(
                    row: row, seconds: frame?.seconds ?? 1, live: live,
                    hostname: names.name(row.key.host), resolve: names.enabled
                  ).padding(
                    .leading, 6)
                }
              }
            }
          }
        }
      }.overlay {
        if details == nil {
          ProgressView().controlSize(.small)
        } else if rows.isEmpty {
          EmptyPanel(symbol: "network", text: "No matching connections")
        }
      }
      Divider()
      Text(
        FilterManager.shared.available
          ? "Rules apply to new connections from this app and its helpers."
          : "Session only · IP rules are drafts in this build."
      ).font(.caption).foregroundStyle(.secondary)
    }.bandlyPanel().onAppear {
      bandly_focus(app)
      FilterManager.shared.refresh()
    }.onDisappear { bandly_focus("") }
  }
}
