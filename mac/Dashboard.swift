import Charts
import SwiftUI

private typealias ViewState<Value> = SwiftUI.State<Value>

enum Period: String, CaseIterable {
  case live = "Live"
  case today = "Today"
  case yesterday = "Yesterday"
  case week = "7 days"
  case month = "30 days"
  var count: Int {
    switch self {
    case .live: return 60
    case .week: return 7
    case .month: return 30
    default: return 24
    }
  }
  func index(_ b: Bucket) -> Int? {
    switch self {
    case .live: return nil
    case .today: return b.age == 0 ? b.hour : nil
    case .yesterday: return b.age == 1 ? b.hour : nil
    default: return (0..<count).contains(b.age) ? count - 1 - b.age : nil
    }
  }
  func label(_ i: Int) -> String {
    if self == .live { return i == 59 ? "Now" : "−\(59-i)s" }
    if count == 24 { return String(format: "%02d:00", i) }
    let date = Calendar.current.date(byAdding: .day, value: i + 1 - count, to: Date()) ?? Date()
    return date.formatted(.dateTime.month(.abbreviated).day())
  }
}
func title(_ path: String) -> String {
  path.hasSuffix(".app")
    ? URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent : path
}
struct AppIcon: View {
  let path: String
  var body: some View {
    if path.hasPrefix("/") {
      Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(
        width: 22, height: 22)
    } else {
      Image(systemName: "gearshape.fill").font(.system(size: 12)).foregroundStyle(.secondary).frame(
        width: 20, height: 20
      ).background(.quaternary, in: Circle()).frame(width: 22, height: 22)
    }
  }
}
private struct Summary {
  var rows = [String: Traffic]()
  var points: [Traffic]
  var total = Traffic()
  init(_ store: Store, _ period: Period, _ selected: String?) {
    points = Array(repeating: Traffic(), count: period.count)
    if period == .live {
      for app in store.frame?.connected ?? [] { rows[app] = Traffic() }
      for (index, sample) in store.samples.enumerated() {
        for (app, b) in sample {
          rows[app] = store.samples.last?[app] ?? Traffic()
          if selected == nil || selected == app {
            points[60 - store.samples.count + index] = points[60 - store.samples.count + index] + b
          }
        }
      }
      total = points.last ?? Traffic()
    } else {
      for b in store.frame?.history ?? [] {
        guard let i = period.index(b) else { continue }
        rows[b.app] = (rows[b.app] ?? Traffic()) + b.bytes
        if selected == nil || selected == b.app {
          points[i] = points[i] + b.bytes
          total = total + b.bytes
        }
      }
    }
  }
}
private struct Plot: View {
  let points: [Traffic], period: Period
  @ViewState var hover: Int?
  var body: some View {
    let peak = max(1, points.map { period == .live ? max($0.down, $0.up) : $0.total }.max() ?? 1)
    let i = hover.flatMap { points.indices.contains($0) ? $0 : nil }
    VStack(spacing: 2) {
      HStack {
        if let i {
          Text(period.label(i))
          Spacer()
          Text("↓ " + amount(points[i].down, rate: period == .live)).foregroundStyle(.blue)
          Text("↑ " + amount(points[i].up, rate: period == .live)).foregroundStyle(.orange)
        } else {
          Text(period.label(0))
          Spacer()
          Text(
            "Peak "
              + amount(
                peak == 1 && points.allSatisfy { $0.total == 0 } ? 0 : peak, rate: period == .live))
          Spacer()
          Text(period.label(points.count - 1))
        }
      }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
      Chart {
        ForEach(points.indices, id: \.self) { j in
          if period == .live {
            LineMark(
              x: .value("Time", j), y: .value("Download", points[j].down),
              series: .value("Direction", "Down")
            )
            .foregroundStyle(.blue).lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round))
            .interpolationMethod(.monotone)
            LineMark(
              x: .value("Time", j), y: .value("Upload", points[j].up),
              series: .value("Direction", "Up")
            )
            .foregroundStyle(.orange).lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round))
            .interpolationMethod(.monotone)
          } else {
            BarMark(x: .value("Time", j), y: .value("Download", points[j].down)).foregroundStyle(
              .blue)
            BarMark(x: .value("Time", j), y: .value("Upload", points[j].up)).foregroundStyle(
              .orange)
          }
        }
        if let i { RuleMark(x: .value("Time", i)).foregroundStyle(.secondary) }
      }
      .chartYScale(domain: 0...peak).chartXAxis(.hidden).chartYAxis(.hidden)

      .chartXSelection(value: $hover).frame(height: 43)
    }
  }
}
struct Dashboard: View {
  @ObservedObject var store: Store
  @ObservedObject private var alerts = Alerts.shared
  @ViewState private var showAlerts = false
  @ViewState private var connections = false
  @ViewState private var shield = false
  @ViewState private var period = Period.live
  @ViewState private var selected: String?
  @ViewState private var search = ""
  @ViewState private var sort = 0
  private func metric(_ label: String, _ value: Double, _ down: Bool) -> some View {
    HStack(spacing: 5) {
      Image(systemName: down ? "arrow.down.circle.fill" : "arrow.up.circle.fill")
        .foregroundStyle(down ? Color.blue : .orange).font(.system(size: 14))
      Text(amount(value, rate: period == .live)).font(.system(size: 16, weight: .medium))
        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.85)
    }.frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityElement(children: .ignore).accessibilityLabel(label).accessibilityValue(
        amount(value, rate: period == .live)
      ).help(label)
  }
  private func score(_ t: Traffic) -> Double { sort == 1 ? t.down : sort == 2 ? t.up : t.total }
  var body: some View {
    if showAlerts {
      AlertPanel(
        back: { showAlerts = false },
        inspect: { app in
          selected = app
          connections = true
          showAlerts = false
        })
    } else if shield {
      Shield(
        presented: $shield,
        candidates: Array(
          Set((store.frame?.history ?? []).map(\.app) + store.samples.flatMap { $0.keys })))
    } else if connections, let selected {
      Connections(
        app: selected, frame: store.frame,
        close: {
          connections = false
          self.selected = nil
        }, chart: { connections = false }, filter: { shield = true })
    } else {
      activity
    }
  }
  private var activity: some View {
    let data = Summary(store, period, selected)
    let aggregate = data.rows.values.reduce(Traffic(), +)
    let denominator = max(1, score(aggregate))
    let keys = data.rows.keys.filter {
      search.isEmpty || title($0).localizedCaseInsensitiveContains(search)
    }.sorted {
      let a = score(data.rows[$0]!)
      let b = score(data.rows[$1]!)
      return a == b ? $0 < $1 : a > b
    }
    return VStack(spacing: 6) {
      HStack(spacing: 6) {
        if let selected {
          Button {
            self.selected = nil
          } label: {
            Image(systemName: "chevron.left")
          }.buttonStyle(.borderless).help("All applications")
          AppIcon(path: selected)
          Text(title(selected)).font(.headline).lineLimit(1)
          Button {
            connections = true
          } label: {
            Image(systemName: "network")
          }.help("Show connections")
        } else {
          Image(nsImage: NSApplication.shared.applicationIconImage).resizable().frame(
            width: 21, height: 21)
          Text("Bandly").font(.headline)
        }
        Circle().fill(store.frame?.online == true ? Color.green : .orange).frame(
          width: 6, height: 6
        )
        .help(store.frame?.online == true ? "Monitoring" : "Connecting")
        if selected == nil {
          Text(store.frame?.online == true ? "Monitoring" : "Connecting").font(.caption)
            .foregroundStyle(.secondary)
        }
        Spacer(minLength: 0)
        Button {
          showAlerts = true
        } label: {
          Image(systemName: alerts.unread > 0 ? "bell.badge.fill" : "bell")
            .foregroundStyle(alerts.unread > 0 ? Color.orange : Color.primary).frame(
              width: 25, height: 24)
        }.buttonStyle(MenuAction()).help("Activity alerts · " + String(alerts.unread) + " unread")
        Button {
          shield = true
        } label: {
          Label("Filter", systemImage: "shield.lefthalf.filled").labelStyle(.titleAndIcon)
            .fixedSize().padding(.horizontal, 4).frame(height: 24)
        }.buttonStyle(MenuAction()).help("Manage network filters")
      }.frame(height: 24)
      Picker("Range", selection: $period) {
        ForEach(Period.allCases, id: \.self) { Text($0.rawValue).tag($0) }
      }.labelsHidden().pickerStyle(.segmented)
      HStack {
        metric("Download", data.total.down, true)
        Divider().frame(height: 14)
        metric("Upload", data.total.up, false)
      }
      Plot(points: data.points, period: period).id(period)
      Divider()
      HStack(spacing: 4) {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary).font(.caption)
        TextField("Find app", text: $search).textFieldStyle(.plain).font(.callout.weight(.regular))
        if !search.isEmpty {
          Button {
            search = ""
          } label: {
            Image(systemName: "xmark.circle.fill")
          }.buttonStyle(.plain)
        }
        Menu {
          Picker("Sort by", selection: $sort) {
            Text("Total").tag(0)
            Text("Download").tag(1)
            Text("Upload").tag(2)
          }
        } label: {
          Image(systemName: "arrow.up.arrow.down").frame(width: 18, height: 18)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help(
          "Sort by total, download or upload")
        Button {
          sort = sort == 1 ? 0 : 1
        } label: {
          Text("↓ Download").frame(width: 74, alignment: .trailing)
        }.foregroundStyle(sort == 1 ? Color.accentColor : Color.secondary)
        Button {
          sort = sort == 2 ? 0 : 2
        } label: {
          Text("↑ Upload").frame(width: 74, alignment: .trailing)
        }.foregroundStyle(sort == 2 ? Color.accentColor : Color.secondary)
      }.font(.caption.weight(.medium)).buttonStyle(.plain).padding(.horizontal, 3).frame(height: 20)
      ScrollView {
        LazyVStack(spacing: 0) {
          ForEach(keys, id: \.self) { key in
            if let row = data.rows[key] {
              Button {
                selected = key
                connections = true
              } label: {
                HStack(spacing: 4) {
                  AppIcon(path: key)
                  VStack(alignment: .leading, spacing: 2) {
                    Text(title(key)).font(.body).lineLimit(1).truncationMode(.middle)
                    GeometryReader { proxy in
                      let fraction = score(row) / denominator
                      let blue = sort == 2 ? 0 : row.down / denominator
                      HStack(spacing: 0) {
                        Color.blue.frame(width: proxy.size.width * blue)
                        Color.orange.frame(width: proxy.size.width * max(0, fraction - blue))
                      }.frame(maxWidth: .infinity, alignment: .leading).background(
                        Color.secondary.opacity(0.10)
                      ).clipShape(Capsule())
                    }.frame(height: 2)
                  }.frame(maxWidth: .infinity, alignment: .leading)
                  Text(amount(row.down, rate: period == .live)).frame(
                    width: 74, alignment: .trailing)
                  Text(amount(row.up, rate: period == .live)).frame(width: 74, alignment: .trailing)
                }.font(.system(size: 11.5).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.88)
                  .padding(.horizontal, 3).frame(height: 32).contentShape(Rectangle())
                  .background(
                    selected == key ? Color.accentColor.opacity(0.16) : .clear,
                    in: RoundedRectangle(cornerRadius: 8))
              }.buttonStyle(MenuAction()).help(key + " • Show connections")
            }
          }
        }
      }.overlay {
        if keys.isEmpty {
          Text(search.isEmpty ? "No traffic recorded in this period" : "No matching applications")
            .foregroundStyle(.secondary)
        }
      }
      Divider()
      HStack {
        if store.frame?.saved == false {
          Text("History unavailable").foregroundStyle(.orange)
        } else {
          Text(period == .live ? "Last 60 seconds" : "Combined  " + amount(data.total.total))
            .foregroundStyle(.secondary)
        }
        Spacer()
        Button("Quit Bandly") { NSApp.terminate(nil) }.buttonStyle(.plain).keyboardShortcut("q")
      }.font(.callout)
    }.bandlyPanel()
  }
}
