import SwiftUI

private typealias HoverState<T> = SwiftUI.State<T>

extension View {
  func bandlyPanel() -> some View {
    self.font(.body).controlSize(.small)
      .padding(.horizontal, 12).padding(.vertical, 10)
      .frame(width: 334, height: 416)
  }
}

struct MenuAction: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    HoverLabel(configuration: configuration)
  }
  private struct HoverLabel: View {
    let configuration: ButtonStyleConfiguration
    @HoverState private var inside = false
    var body: some View {
      configuration.label
        .contentShape(Rectangle())
        .background(
          Color.primary.opacity(configuration.isPressed ? 0.15 : inside ? 0.085 : 0),
          in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
        .onHover { inside = $0 }
    }
  }
}

struct EmptyPanel: View {
  let symbol: String, text: String
  var body: some View {
    VStack(spacing: 5) {
      Image(systemName: symbol).font(.title3)
      Text(text).font(.callout).multilineTextAlignment(.center)
    }.foregroundStyle(.secondary).padding(.horizontal, 8)
  }
}
