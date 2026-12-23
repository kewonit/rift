/// How an alert's Details and its developer's text share the height that the
/// rest of the alert leaves them. Each scrolls when it gets less than it needs.
public struct ConnectionAlertHeights: Sendable, Equatable {
    /// The most height each takes, however much there is.
    public static let maximumDetails = 360.0
    public static let maximumDeveloperText = 104.0
    /// Three lines, and part of a fourth to show that there's more.
    public static let minimumDeveloperText = 56.0
    /// About five rows.
    static let minimumDetails = 100.0
    /// Above this, the developer's text gets more than its minimum.
    static let comfortableDetails = 180.0

    public let details: Double
    public let developerText: Double

    /// - Parameters:
    ///   - room: the height for both. If that's less than both minimums, the
    ///     result is taller, and everything above the buttons has to scroll.
    ///   - details: the height open Details would like, 0 when closed.
    ///   - developerText: the height the developer's text would like.
    public init(room: Double, details: Double, developerText: Double) {
        let text = max(
            min(developerText, Self.minimumDeveloperText),
            min(developerText, room - min(details, Self.comfortableDetails))
        )
        self.developerText = text
        self.details = max(min(details, Self.minimumDetails), min(details, room - text))
    }
}
