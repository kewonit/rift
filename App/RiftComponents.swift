import AppKit
import RiftCore
import SwiftUI

/// Allow and Block for the selected rows, in the toolbar of the pages that
/// list connections.
struct RiftDecisionButtons: View {
    /// Nil when nothing that can be decided is selected.
    let decide: ((FilterAction) -> Void)?
    /// Whether the B and A keys work here, which the tooltips then say.
    var hasKeys = false

    var body: some View {
        ControlGroup {
            Button("Block") { decide?(.deny) }
                .help(hasKeys ? "Block the selected rows (B)" : "Block the selected rows")
            Button("Allow") { decide?(.allow) }
                .help(hasKeys ? "Allow the selected rows (A)" : "Allow the selected rows")
        }
        .disabled(decide == nil)
    }
}

/// Number formatting shared by every surface.
enum RiftFormat {
    static func bytes(_ value: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: value), countStyle: .file)
    }

    static func count(_ value: Int) -> String {
        value.formatted(.number)
    }

    /// A lower bound reads "≥ 12 MB"; callers style the prefix separately.
    static func lowerBoundPrefix(_ partial: Bool) -> String { partial ? "≥" : "" }
}

/// A byte total in monospaced digits. A partial total is a lower bound, marked
/// with a quiet "≥" so the number itself stays easy to scan.
struct RiftBytesText: View {
    let bytes: UInt64?
    var partial = false

    var body: some View {
        Group {
            if let bytes {
                let prefix = Text(RiftFormat.lowerBoundPrefix(partial)).foregroundStyle(.tertiary)
                Text("\(prefix)\(RiftFormat.bytes(bytes))")
            } else {
                Text("—").foregroundStyle(.tertiary)
            }
        }
        .monospacedDigit()
        .accessibilityLabel(Self.spoken(bytes, partial: partial))
    }

    /// The total as VoiceOver reads it, with "at least" for the "≥".
    static func spoken(_ bytes: UInt64?, partial: Bool) -> String {
        guard let bytes else { return String(localized: "Unavailable") }
        let total = RiftFormat.bytes(bytes)
        return partial ? String(localized: "At least \(total)") : total
    }
}

/// Two stacked panes with a draggable divider. SwiftUI's `VSplitView` aborts
/// the app here: its panes report a new minimum size on every layout pass until
/// AppKit gives up.
struct RiftVerticalSplit<Top: View, Bottom: View>: View {
    var topHidden = false
    let minTop: CGFloat
    let minBottom: CGFloat
    @ViewBuilder var top: Top
    @ViewBuilder var bottom: Bottom
    @AppStorage("riftSplitMapFraction") private var topFraction = 0.36
    /// The divider's position during a drag, saved once when it ends.
    @State private var dragFraction: Double?

    private static var handleHeight: CGFloat { 9 }

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                if !topHidden {
                    top.frame(height: topHeight(in: proxy.size.height))
                    handle(height: proxy.size.height)
                }
                bottom.frame(maxHeight: .infinity)
            }
        }
    }

    private func topHeight(in height: CGFloat) -> CGFloat {
        let upper = max(minTop, height - minBottom)
        return min(max(height * (dragFraction ?? topFraction), minTop), upper)
    }

    private func handle(height: CGFloat) -> some View {
        Divider()
            .frame(height: Self.handleHeight)
            .padding(.vertical, -(Self.handleHeight / 2))
            .contentShape(Rectangle())
            .pointerStyle(.rowResize)
            .zIndex(1)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        guard height > 0 else { return }
                        dragFraction = topFraction + value.translation.height / height
                    }
                    .onEnded { _ in
                        if height > 0 { topFraction = topHeight(in: height) / height }
                        dragFraction = nil
                    }
            )
            .accessibilityElement()
            .accessibilityLabel("Pane Divider")
            .accessibilityValue("\(Int(topFraction * 100)) percent")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: topFraction = min(topFraction + 0.05, 0.9)
                case .decrement: topFraction = max(topFraction - 0.05, 0.1)
                @unknown default: break
                }
            }
    }
}
