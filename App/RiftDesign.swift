import AppKit
import RiftControl
import SwiftUI

/// Rift's design tokens. Views use these instead of literal sizes and colors so
/// every surface shares one type scale, spacing rhythm and color meaning.
enum RiftDesign {
    enum Spacing {
        static let xxs: CGFloat = 2
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
    }
}

/// A titled group of rows in an inspector.
struct RiftInspectorSection<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: Content

    init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            content
        }
    }
}

/// `LabeledContent` as an inspector row.
struct RiftInspectorRowStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: RiftDesign.Spacing.s) {
            configuration.label.foregroundStyle(.secondary)
            Spacer(minLength: RiftDesign.Spacing.s)
            configuration.content.multilineTextAlignment(.trailing)
        }
        .font(.callout)
    }
}

extension ProtectionStatus {
    var color: Color {
        switch tone {
        case .good: Color(nsColor: .systemGreen)
        case .neutral: Color(nsColor: .systemBlue)
        case .attention: Color(nsColor: .systemOrange)
        case .preview: .secondary
        }
    }

    /// The menu bar uses the outline symbol, and larger surfaces the filled one.
    var filledSymbolName: String {
        tone == .preview ? symbolName : "\(symbolName).fill"
    }
}

/// Sizes a table column for words whose length depends on the app's language.
enum RiftColumnWidth {
    static func fitting(_ words: [String], font: NSFont = .systemFont(ofSize: NSFont.systemFontSize)) -> CGFloat {
        words.map { ($0 as NSString).size(withAttributes: [.font: font]).width.rounded(.up) }.max() ?? 0
    }
}
