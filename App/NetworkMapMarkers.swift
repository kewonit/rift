import AppKit
import MapKit

/// A country Rift's connections go to: a circle that grows a little with the
/// number of connections. Red means every connection was blocked, and a red ring
/// means some were.
final class DestinationMarkerView: MKAnnotationView {
    static let reuseIdentifier = "destination"
    /// Bigger than the circle, so it's easy to click.
    private static let hitSize: CGFloat = 26

    private var connections = 0
    private var allBlocked = false
    private var someBlocked = false
    private var emphasis = MapEmphasis.normal
    private var style = NetworkMapStyle.standard

    override init(annotation: (any MKAnnotation)?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: Self.hitSize, height: Self.hitSize)
        canShowCallout = false
        collisionMode = .circle
        // Anything less lets MapKit hide a country that's close to another.
        displayPriority = .required
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { nil }

    func configure(_ destination: MapDestination, emphasis: MapEmphasis, style: NetworkMapStyle) {
        let activity = destination.activity
        self.style = style
        self.emphasis = emphasis
        connections = activity.connections
        allBlocked = activity.allBlocked
        someBlocked = activity.blocked > 0 && !activity.allBlocked
        alphaValue = emphasis == .dimmed ? 0.5 : 1
        zPriority = emphasis == .strong ? .max : .defaultUnselected
        let description = "\(destination.name): \(destination.summary)"
        toolTip = description
        setAccessibilityLabel(description)
        needsDisplay = true
    }

    /// VoiceOver presses a marker the way a click does: it shows only that
    /// country's connections.
    override func accessibilityPerformPress() -> Bool {
        var view = superview
        while let current = view, !(current is MKMapView) { view = current.superview }
        guard let mapView = view as? MKMapView, let annotation else { return false }
        mapView.selectAnnotation(annotation, animated: false)
        return true
    }

    private var diameter: CGFloat {
        let size: CGFloat = switch connections {
        case ...1: 9
        case 2...9: 11
        default: 13
        }
        return emphasis == .strong ? size + 3 : size
    }

    override func draw(_ dirtyRect: NSRect) {
        let inset = (bounds.width - diameter) / 2
        let circle = bounds.insetBy(dx: inset, dy: inset)
        let shape: (CGRect) -> NSBezierPath = { [allBlocked] rect in
            // A square tells blocked apart when color can't.
            allBlocked && NSWorkspace.shared.accessibilityDisplayShouldDifferentiateWithoutColor
                ? NSBezierPath(rect: rect) : NSBezierPath(ovalIn: rect)
        }
        NetworkMapPalette.halo(style: style, appearance: effectiveAppearance).setFill()
        shape(circle.insetBy(dx: -1.5, dy: -1.5)).fill()
        let blocked = NetworkMapPalette.mark(blocked: true, style: style, appearance: effectiveAppearance)
        let allowed = NetworkMapPalette.mark(blocked: false, style: style, appearance: effectiveAppearance)
        (allBlocked || someBlocked ? blocked : allowed).setFill()
        shape(circle).fill()
        if someBlocked {
            allowed.setFill()
            NSBezierPath(ovalIn: circle.insetBy(dx: 2.5, dy: 2.5)).fill()
        }
    }
}

/// Where the user placed this Mac: its name, below the point where the routes
/// meet, so it doesn't cover the map's own name for the place.
final class OriginMarkerView: MKAnnotationView {
    static let reuseIdentifier = "origin"
    private static let text = String(localized: "This Mac")
    private static let font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
    private static let haloWidth: CGFloat = 3
    var style = NetworkMapStyle.standard {
        didSet { needsDisplay = true }
    }

    override init(annotation: (any MKAnnotation)?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        let size = Self.text.size(withAttributes: [.font: Self.font])
        frame = CGRect(
            x: 0, y: 0,
            width: ceil(size.width) + Self.haloWidth * 2, height: ceil(size.height) + Self.haloWidth * 2
        )
        centerOffset = CGPoint(x: 0, y: frame.height / 2 + 2)
        canShowCallout = false
        isEnabled = false
        displayPriority = .required
        setAccessibilityLabel(Self.text)
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let halo = NetworkMapPalette.halo(style: style, appearance: effectiveAppearance)
        let ink = NetworkMapPalette.mark(blocked: false, style: style, appearance: effectiveAppearance)
        let line = CTLineCreateWithAttributedString(NSAttributedString(
            string: Self.text,
            attributes: [.font: Self.font, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true]
        ))
        context.setLineJoin(.round)
        context.setLineWidth(Self.haloWidth * 2)
        context.setStrokeColor(halo.withAlphaComponent(1).cgColor)
        context.setFillColor(ink.cgColor)
        for mode in [CGTextDrawingMode.stroke, .fill] {
            context.setTextDrawingMode(mode)
            context.textPosition = CGPoint(x: Self.haloWidth, y: Self.haloWidth - Self.font.descender)
            CTLineDraw(line, context)
        }
    }
}
