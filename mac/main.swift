import AppKit
import SwiftUI

final class Delegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
  let item = NSStatusBar.system.statusItem(withLength: 60)
  let pop = NSPopover()
  let store = Store()
  var timer: Timer?
  func applicationDidFinishLaunching(_ notification: Notification) {
    guard let button = item.button else { return }
    button.target = self
    button.action = #selector(toggle)
    button.title = "Bandly"

    pop.delegate = self
    pop.behavior = .transient
    pop.contentViewController = NSHostingController(rootView: Dashboard(store: store))
    bandly_start()
    let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.refresh() }
    timer.tolerance = 0.08
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
  }
  func refresh() {
    guard let ptr = bandly_frame() else { return }
    defer { bandly_free(ptr) }
    guard
      let frame = try? JSONDecoder().decode(Frame.self, from: Data(bytes: ptr, count: strlen(ptr)))
    else { return }
    store.accept(frame)
    Alerts.shared.ingest(frame)
    let t = frame.rates.values.reduce(Traffic(), +)
    let text =
      frame.online
      ? "↓ " + amount(t.down, rate: true, compact: true) + "\n↑ "
        + amount(t.up, rate: true, compact: true) : "Bandly !"
    let unread = Alerts.shared.unread > 0
    let icon = NSImage(size: NSSize(width: 60, height: 22), flipped: true) { _ in
      if unread {
        NSColor.black.setFill()
        NSBezierPath(ovalIn: NSRect(x: 55, y: 1, width: 4, height: 4)).fill()
      }
      let lines = text.components(separatedBy: "\n")
      let font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium)
      let widest =
        lines.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
      let origin = max(0, floor(((unread ? 54 : 60) - widest) / 2))
      for (index, line) in lines.enumerated() {
        let attributes: [NSAttributedString.Key: Any] = [
          .font: font, .foregroundColor: NSColor.black,
        ]
        let size = (line as NSString).size(withAttributes: attributes)
        let y = lines.count == 1 ? 11 : CGFloat(index) * 10 + 5.5
        (line as NSString).draw(
          at: NSPoint(x: origin, y: y - size.height / 2), withAttributes: attributes)
      }
      return true
    }
    icon.isTemplate = true
    item.button?.title = ""
    item.button?.image = icon
    item.button?.setAccessibilityLabel("Bandly " + text)
    item.button?.toolTip =
      "Bandly · "
      + (frame.online ? text.replacingOccurrences(of: "\n", with: "   ") : "Reconnecting")
  }
  func popoverWillShow(_ notification: Notification) { bandly_visible(true) }
  func popoverDidClose(_ notification: Notification) { bandly_visible(false) }
  @objc func toggle() {
    guard let b = item.button else { return }
    if pop.isShown {
      pop.performClose(nil)
    } else {
      NSApp.activate(ignoringOtherApps: true)
      // AppKit positions the window before SwiftUI performs its first layout.
      if let view = pop.contentViewController?.view { pop.contentSize = view.fittingSize }
      pop.show(relativeTo: b.bounds.offsetBy(dx: 0, dy: 12), of: b, preferredEdge: .maxY)
      pop.contentViewController?.view.window?.makeKey()
    }
  }
  func applicationWillTerminate(_ notification: Notification) {
    timer?.invalidate()
    bandly_stop()
  }
}
let app = NSApplication.shared
let delegate = Delegate()
app.delegate = delegate
app.run()
