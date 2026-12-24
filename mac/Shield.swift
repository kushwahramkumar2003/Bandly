import SwiftUI

private typealias LocalState<T> = SwiftUI.State<T>

struct Shield: View {
  @Binding var presented: Bool
  let candidates: [String]
  @ObservedObject var manager = FilterManager.shared
  @LocalState private var tab = 0
  @LocalState private var input = ""
  @LocalState private var domains = UserDefaults.standard.stringArray(forKey: "domains") ?? []
  @LocalState private var message = ""
  @LocalState private var confirm = false
  private var directory: URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("Bandly/Browser Filter")
  }
  private func update(_ next: [String]) {
    do {
      try Policy.export(next, to: directory)
      domains = next
      UserDefaults.standard.set(next, forKey: "domains")
      input = ""
      message = "Files updated. Load or reload the extension to apply."
    } catch { message = error.localizedDescription }
  }
  private func add() {
    guard let domain = Policy.domain(input) else {
      message = "Enter a domain like example.org without a URL or wildcard."
      return
    }
    guard !domains.contains(domain) else {
      message = "Domain already listed."
      return
    }
    guard domains.count < 256 else {
      message = "Limit of 256 domains reached."
      return
    }
    update((domains + [domain]).sorted())
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Button {
          presented = false
        } label: {
          Image(systemName: "chevron.left")
        }.buttonStyle(.borderless).help("Back to activity")
        Label("Network filter", systemImage: "shield.lefthalf.filled").font(.headline)
        Spacer()
        Text(
          tab == 0
            ? "Exact hosts" : tab == 1 ? "Browser only" : manager.configured ? "Configured" : "Off"
        ).foregroundStyle(
          .secondary)
      }
      Picker("Filter", selection: $tab) {
        Text("This Mac").tag(0)
        Text("Browser").tag(1)
        Text("Outbound apps").tag(2)
      }.pickerStyle(.segmented).labelsHidden()
      if tab == 0 {
        MacFilter()
      } else if tab == 1 {
        Text("Block a domain and its subdomains in Chrome or Brave.")
          .foregroundStyle(.secondary)
        HStack {
          TextField("example.org", text: $input).textFieldStyle(.roundedBorder).onSubmit(add)
          Button("Add rule", action: add).disabled(input.isEmpty)
        }
        if !message.isEmpty { Text(message).font(.callout).foregroundStyle(.secondary) }
        ScrollView {
          LazyVStack(spacing: 4) {
            ForEach(domains, id: \.self) { domain in
              HStack {
                Image(systemName: "minus.circle.fill").foregroundStyle(.red)
                Text(domain).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button {
                  update(domains.filter { $0 != domain })
                } label: {
                  Image(systemName: "trash")
                }.buttonStyle(.borderless).help("Remove rule")
              }.padding(5).background(
                .quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            }
          }
        }.overlay {
          if domains.isEmpty {
            EmptyPanel(symbol: "globe", text: "No domain rules")
          }
        }
        Divider()
        VStack(alignment: .leading, spacing: 8) {
          Label("Apply in your browser", systemImage: "puzzlepiece.extension").font(.headline)
          Text(
            "In Manage Extensions, enable Developer mode. Load unpacked → Browser Filter. Reload after each edit."
          ).fixedSize(horizontal: false, vertical: true)
          Text("Bandly can’t verify browser activation.").foregroundStyle(.secondary)
          Button("Show filter folder") {
            update(domains)
            if FileManager.default.fileExists(atPath: directory.path) {
              NSWorkspace.shared.activateFileViewerSelecting([directory])
            }
          }.disabled(domains.isEmpty && !FileManager.default.fileExists(atPath: directory.path))
        }.font(.callout)
      } else {
        Label(
          manager.available ? manager.status : "Drafts only • Apple signing required",
          systemImage: "lock.shield"
        ).foregroundStyle(.orange)
        Text(
          "Rules cover new outbound connections for all users and persist after quitting."
        ).font(.callout).foregroundStyle(.secondary)
        ScrollView {
          LazyVStack(spacing: 4) {
            ForEach(manager.destinations, id: \.self) { rule in
              HStack {
                VStack(alignment: .leading) {
                  Text(title(rule.app) + " · " + rule.proto).font(.caption).foregroundStyle(
                    .secondary)
                  Text(rule.label).font(.callout.monospaced()).textSelection(.enabled)
                }
                Spacer()
                Button("Remove") { manager.editEndpoint(rule) }.disabled(
                  manager.configured || manager.busy)
              }.padding(6).background(
                Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }
            Text("Whole applications").font(.headline).frame(
              maxWidth: .infinity, alignment: .leading)
            ForEach(Array(Set(candidates.filter(Policy.app) + manager.apps)).sorted(), id: \.self) {
              path in
              HStack {
                AppIcon(path: path)
                Text(title(path)).lineLimit(1)
                Spacer()
                Button(manager.apps.contains(path) ? "Remove" : "Add block") { manager.edit(path) }
                  .disabled(manager.configured || manager.busy)
              }.padding(6).background(
                manager.apps.contains(path) ? Color.red.opacity(0.1) : Color.clear,
                in: RoundedRectangle(cornerRadius: 8)
              ).help(path)
            }
          }
        }
        Divider()
        Text(
          manager.available
            ? "Turn off filtering before editing rules."
            : "Drafts require a signed extension and macOS approval to take effect."
        ).font(.callout).foregroundStyle(.secondary)
        HStack {
          Text("\(manager.apps.count) apps · \(manager.destinations.count) endpoints")
          Spacer()
          Button(manager.configured ? "Turn off" : "Enable filter…") { confirm = true }
            .disabled(
              !manager.available || manager.busy || (!manager.configured && manager.empty)
            )
            .confirmationDialog("Change system-wide filtering?", isPresented: $confirm) {
              Button(
                manager.configured ? "Disable Bandly filter" : "Apply to all users",
                role: .destructive
              ) { manager.apply() }
            }
        }
      }
    }.bandlyPanel().onAppear { manager.refresh() }
  }
}
