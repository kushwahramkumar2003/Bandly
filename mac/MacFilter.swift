import SwiftUI

final class MacRules: ObservableObject {
  static let shared = MacRules()
  @Published var current: Hosts?
  @Published var pending = [String]()
  @Published var message = ""
  @Published var busy = false
  func reload() {
    guard !busy else { return }
    do {
      let next = try Hosts(String(contentsOf: Hosts.file, encoding: .utf8))
      if current?.original != next.original { pending = next.applied }
      current = next
    } catch {
      current = nil
      message = error.localizedDescription
    }
  }
  func add(_ input: String) -> Bool {
    guard let current else { return false }
    guard let name = Policy.domain(input), Hosts.valid(name) else {
      message = HostError.invalid.localizedDescription
      return false
    }
    guard !pending.contains(name) else {
      message = "Already listed."
      return false
    }
    do {
      let names = (pending + [name]).sorted()
      _ = try current.proposed(names)
      pending = names
      message = ""
      return true
    } catch {
      message = error.localizedDescription
      return false
    }
  }
  func apply() {
    guard let current, !busy else { return }
    let names = pending
    busy = true
    message = "Waiting for administrator approval…"
    DispatchQueue.global(qos: .userInitiated).async {
      let result = Result { try current.apply(names) }
      DispatchQueue.main.async {
        self.busy = false
        switch result {
        case .success: self.message = "Verified the updated hosts file. Reconnect affected apps."
        case .failure(let error): self.message = error.localizedDescription
        }
        self.reload()
      }
    }
  }
}
private typealias HostState<T> = SwiftUI.State<T>
struct MacFilter: View {
  @ObservedObject var rules = MacRules.shared
  @HostState private var input = ""
  @HostState private var confirm = false
  func add() { if rules.add(input) { input = "" } }
  var body: some View {
    let applied = rules.current?.applied ?? []
    let dirty = rules.pending != applied
    VStack(alignment: .leading, spacing: 7) {
      Label("Block exact hostnames on this Mac", systemImage: "desktopcomputer").font(.headline)
      Text(
        "Uses /etc/hosts for all users. Add subdomains separately. Direct IPs, custom DNS and existing sessions may bypass these rules."
      ).foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
      HStack {
        TextField("www.example.org", text: $input).onSubmit(add)
        Button("Add", action: add).disabled(input.isEmpty || rules.current == nil)
      }
      ScrollView {
        LazyVStack(spacing: 4) {
          ForEach(Array(Set(applied + rules.pending)).sorted(), id: \.self) { name in
            let kept = rules.pending.contains(name)
            HStack {
              Image(systemName: kept ? "minus.circle.fill" : "arrow.uturn.backward.circle")
                .foregroundStyle(kept ? Color.red : Color.secondary)
              Text(name).lineLimit(1).truncationMode(.middle)
              Spacer()
              Text(!kept ? "Removing" : applied.contains(name) ? "In hosts" : "Pending").font(
                .caption
              ).foregroundStyle(.secondary)
              Button(kept ? "Remove" : "Undo") {
                if kept { rules.pending.removeAll { $0 == name } } else { _ = rules.add(name) }
              }
            }.padding(5).background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
          }
        }
      }.overlay {
        if rules.pending.isEmpty && applied.isEmpty {
          EmptyPanel(symbol: "shield", text: "No Mac rules")
        }
      }
      if !rules.message.isEmpty {
        Text(rules.message).font(.callout).fixedSize(horizontal: false, vertical: true)
      }
      Divider()
      HStack {
        Button("Reload") {
          rules.message = ""
          rules.reload()
        }
        Button("Remove all") { rules.pending = [] }.disabled(rules.pending.isEmpty)
        Spacer()
        Button("Apply…") { confirm = true }.buttonStyle(.borderedProminent).disabled(
          !dirty || rules.current == nil)
      }.confirmationDialog("Change /etc/hosts for all users?", isPresented: $confirm) {
        Button("Apply changes") { rules.apply() }
      } message: {
        Text(
          "This replaces only Bandly’s entries. The changes persist after you quit. Use Remove all and Apply to undo."
        )
      }
    }.disabled(rules.busy).onAppear { rules.reload() }
  }
}
