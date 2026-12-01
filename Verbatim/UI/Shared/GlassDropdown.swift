import SwiftUI

/// A glass panel that drops from a button: each choice with a coloured icon, a name and a line saying what it
/// does. Used instead of plain menus where the choices need a word of explanation.
///
/// Shown by `.dropdown(…)` on a view that covers the area it can open over, with the button's frame in that
/// view's coordinates. A click anywhere else, or Esc, closes it.
struct DropPanel<Content: View>: View {
    var width: CGFloat = 300
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 2) { content }
            .padding(6)
            .frame(width: width)
            .glassEffect(.regular, in: .rect(cornerRadius: 18))
            .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
    }
}

/// One choice in a `DropPanel`.
struct DropRow: View {
    let symbol: String
    let tint: Color
    let title: String
    var detail: String? = nil
    var destructive = false
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    @Environment(\.closeDropdown) private var close
    @State private var hover = false

    var body: some View {
        Button {
            close()
            action()
        } label: {
            HStack(spacing: 11) {
                Image(systemName: symbol)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(tint.gradient, in: .rect(cornerRadius: 8))
                    .saturation(enabled ? 1 : 0)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 13, weight: .medium))
                        .foregroundStyle(destructive ? Color(nsColor: .systemRed) : .primary)
                    if let detail {
                        Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(hover && enabled ? Color.primary.opacity(0.08) : .clear, in: .rect(cornerRadius: 12))
            .opacity(enabled ? 1 : 0.45)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// A small label over a group of choices, or a note under them.
struct DropNote: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10).padding(.vertical, 4)
    }
}

struct DropDivider: View {
    var body: some View {
        Rectangle().fill(.separator).frame(height: 1).padding(.horizontal, 10).padding(.vertical, 4)
    }
}

private struct CloseDropdownKey: EnvironmentKey {
    static let defaultValue: @MainActor @Sendable () -> Void = {}
}

extension EnvironmentValues {
    /// Closes the dropdown a row is in.
    var closeDropdown: @MainActor @Sendable () -> Void {
        get { self[CloseDropdownKey.self] }
        set { self[CloseDropdownKey.self] = newValue }
    }
}

extension View {
    /// Shows `panel` under `anchor` (a frame in this view's coordinates), lined up with its leading or
    /// trailing edge.
    func dropdown<Panel: View>(isPresented: Binding<Bool>, anchor: CGRect, edge: HorizontalEdge = .trailing,
                               @ViewBuilder panel: @escaping () -> Panel) -> some View {
        overlay {
            GeometryReader { geo in
                if isPresented.wrappedValue {
                    let close: @MainActor @Sendable () -> Void = { withAnimation(.snappy(duration: 0.18)) { isPresented.wrappedValue = false } }
                    ZStack(alignment: edge == .trailing ? .topTrailing : .topLeading) {
                        // Anywhere else closes it, like a menu.
                        Color.black.opacity(0.001)
                            .contentShape(.rect)
                            .onTapGesture(perform: close)
                        panel()
                            .environment(\.closeDropdown, close)
                            .padding(.top, max(anchor.maxY + 6, 6))  // a toolbar button sits above the view
                            .padding(edge == .trailing ? .trailing : .leading,
                                     max(edge == .trailing ? geo.size.width - anchor.maxX : anchor.minX, 6))
                            .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: edge == .trailing ? .topTrailing : .topLeading)))
                        Button("", action: close).keyboardShortcut(.cancelAction).hidden()
                    }
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                }
            }
        }
    }
}
