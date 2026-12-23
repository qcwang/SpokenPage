import AppKit
import SwiftUI

/// Skin shared by the history panel, the player, and the manuscript tabs.
enum Ink {
    static let text = Color(red: 0.095, green: 0.10, blue: 0.105)
    static let secondary = Color(red: 0.285, green: 0.32, blue: 0.345)
    static let teal = Color(red: 0.025, green: 0.425, blue: 0.395)
    static let selected = Color(red: 0.85, green: 0.94, blue: 0.94)
    static let hairline = Color(red: 0.27, green: 0.47, blue: 0.57).opacity(0.16)
    static let paper = Color(red: 0.975, green: 0.989, blue: 0.998)
    static let chrome = LinearGradient(
        colors: [Color(red: 0.915, green: 0.951, blue: 0.971),
                 Color(red: 0.855, green: 0.938, blue: 0.958)],
        startPoint: .topLeading, endPoint: .bottomTrailing)
    static let workspace = LinearGradient(
        colors: [Color(red: 0.90, green: 0.95, blue: 0.975), .white,
                 Color(red: 0.91, green: 0.96, blue: 0.985)],
        startPoint: .topTrailing, endPoint: .bottomLeading)
    static let button = LinearGradient(
        colors: [Color(red: 0.11, green: 0.51, blue: 0.49), teal],
        startPoint: .top, endPoint: .bottom)
    static let player = LinearGradient(
        colors: [Color(red: 0.935, green: 0.967, blue: 0.978),
                 Color(red: 0.89, green: 0.95, blue: 0.966)],
        startPoint: .leading, endPoint: .trailing)

    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0, seconds < Double(Int.max) else { return "--:--" }
        let time = Int(seconds)
        if time >= 3600 { return String(format: "%d:%02d:%02d", time / 3600, time / 60 % 60, time % 60) }
        return String(format: "%02d:%02d", time / 60, time % 60)
    }

    private static func resource(_ name: String) -> NSImage? {
        Bundle.main.url(forResource: name, withExtension: "png").flatMap(NSImage.init(contentsOf:))
    }
    static let appIcon = resource("AppIcon")
    static let foldedPage = resource("Paper")
}

struct PaperMark: View {
    var side: CGFloat = 150
    var body: some View {
        Group {
            if let page = Ink.foldedPage {
                Image(nsImage: page).resizable().scaledToFit()
            } else {
                Image(systemName: "waveform").resizable().scaledToFit()
                    .foregroundStyle(Ink.button).padding(side * 0.22)
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}

struct PaperButton: ButtonStyle {
    var prominent = false
    var radius: CGFloat = 9
    var height: CGFloat = 36
    var horizontal: CGFloat = 15
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: prominent ? .semibold : .medium))
            .lineLimit(1)
            .foregroundStyle(prominent ? .white : Ink.text)
            .padding(.horizontal, horizontal)
            .frame(height: height)
            .background {
                RoundedRectangle(cornerRadius: radius)
                    .fill(prominent ? AnyShapeStyle(Ink.button) : AnyShapeStyle(Color.white.opacity(0.46)))
                    .overlay {
                        RoundedRectangle(cornerRadius: radius)
                            .strokeBorder(prominent ? Ink.teal.opacity(0.35) : Ink.hairline)
                    }
            }
            .contentShape(RoundedRectangle(cornerRadius: radius))
            .opacity(enabled ? (configuration.isPressed ? 0.68 : 1) : 0.46)
    }
}

struct ToolGlyph: View {
    let icon: String
    let label: String
    var size: CGFloat = 18
    let action: () -> Void
    @UIState private var hovered = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size, weight: .regular))
                .foregroundStyle(Ink.text)
                .frame(width: 34, height: 34)
                .background(hovered && enabled ? .black.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.45)
        .onHover { hovered = $0 }
        .accessibilityLabel(label)
        .help(label)
    }
}

// The frameless title area's empty space remains draggable without intercepting controls.
struct TitleDragRegion: NSViewRepresentable {
    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

// Refer to the property wrapper explicitly. Command Line Tools ship without
// the newer SwiftUIMacros plug-in that also declares an attribute named State.
typealias UIState<Value> = SwiftUI.State<Value>
