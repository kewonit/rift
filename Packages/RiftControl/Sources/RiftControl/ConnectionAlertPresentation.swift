import Foundation
import RiftCore
import RiftIPC

/// The wording of a connection alert.
public enum ConnectionAlertPresentation {
    /// `server` is nil when the filter couldn't tell where the connection goes.
    /// An incoming alert carries only this Mac's side of the connection, so it
    /// never says who is connecting.
    public static func question(
        application: String,
        server: String?,
        direction: TrafficDirection
    ) -> String {
        if direction == .incoming {
            return String(localized: "Allow incoming connections to \(application)?", bundle: .module)
        }
        guard let server else {
            return String(localized: "Allow \(application) to connect to an unknown server?", bundle: .module)
        }
        return String(localized: "Allow \(application) to connect to \(server)?", bundle: .module)
    }

    /// The app's name for the question: the one its verified bundle gives, or
    /// what its signature says. Code without either is known by its file name.
    /// An app picks its own name, so a long one is cut before it can push the
    /// server out of sight.
    public static func applicationName(
        for prompt: PromptRequest,
        resolved: String?,
        maximumLength: Int = 40
    ) -> String {
        let signed: String? = switch prompt.application {
        case .unsigned(let path, _): fileName(path)
        case .adHoc, nil: (prompt.processes?.app ?? prompt.processes?.process)?.executablePath.flatMap(fileName)
        case let identity?: MonitorQuery.identityLabel(identity)
        }
        let name = resolved ?? signed ?? String(localized: "an unknown app", bundle: .module)
        // The sanitizer wraps the name in a pair of invisible marks.
        let text = DisplaySanitizer.plainText(name)
        let characters = text.dropFirst().dropLast()
        guard characters.count > maximumLength else { return text }
        return DisplaySanitizer.plainText(characters.prefix(maximumLength - 1) + "…")
    }

    private static func fileName(_ path: String) -> String? {
        path.split(separator: "/").last.map(String.init)
    }

    /// The server as the question names it, without a port.
    public static func server(for prompt: PromptRequest) -> String? {
        guard prompt.direction == .outgoing, let endpoint = prompt.endpoint else { return nil }
        return endpoint.hostname?.ascii ?? endpoint.address.description
    }

    /// The longest form of a server name that `fits`, dropping labels from the
    /// front. The registered domain stays, even when it doesn't fit.
    public static func fittedServer(
        _ name: String,
        suffixes: PublicSuffixList = .shared,
        fits: (String) -> Bool
    ) -> String {
        var shown = name
        while !fits(shown) {
            let shorter = ServerName.shortened(name, maximumLength: shown.count - 1, suffixes: suffixes)
            guard shorter.count < shown.count else { break }
            shown = shorter
        }
        return shown
    }

    /// `name` with invisible marks that stop a line from breaking inside it.
    public static func unbroken(_ name: String) -> String {
        let wordJoiner = "\u{2060}"
        return name.replacingOccurrences(of: "-", with: "-" + wordJoiner)
            .replacingOccurrences(of: "…", with: "…" + wordJoiner)
    }

    /// Who signed the app, or nil when a warning is about the signature of the
    /// app or its helper.
    public static func signerSentence(for prompt: PromptRequest, signerName: String?) -> String? {
        guard !ConnectionAlertWarnings.warnings(for: prompt).contains(where: \.isAboutSignature) else { return nil }
        switch prompt.application {
        case .applePlatform: return String(localized: "Signed by Apple.", bundle: .module)
        case .appStore: return String(localized: "From the Mac App Store.", bundle: .module)
        case .developerID:
            guard let signerName else {
                return String(localized: "Signed by an identified developer.", bundle: .module)
            }
            // “Inc.” brings its own period.
            let name = DisplaySanitizer.plainText(signerName.hasSuffix(".") ? String(signerName.dropLast()) : signerName)
            return String(localized: "Signed by \(name).", bundle: .module)
        case .otherSigner, .adHoc, .unsigned, nil: return nil
        }
    }

    /// Everything the developer says blocking breaks, marked as their words.
    public static func developerSays(_ consequences: [String]) -> String? {
        guard !consequences.isEmpty else { return nil }
        let quotes = consequences.map { "“\(developerText($0))”" }.joined(separator: "\n")
        return String(localized: "The developer says: \(quotes)", bundle: .module,
                      comment: "What the app's developer says blocking breaks, in quotation marks")
    }

    /// The developer's text in full, without characters that could disguise it.
    public static func developerText(_ text: String) -> String {
        DisplaySanitizer.plainText(text, maximumScalars: InternetAccessPolicy.maximumTextScalars)
    }

    public static func moreWaitingLabel(_ count: Int) -> String? {
        count > 0 ? String(localized: "\(count) more waiting", bundle: .module) : nil
    }

    /// One line in the menu of waiting connections.
    public static func waitingTitle(application: String, server: String?, direction: TrafficDirection) -> String {
        if direction == .incoming {
            return String(localized: "Incoming connections to \(application)", bundle: .module)
        }
        guard let server else { return String(localized: "\(application) to an unknown server", bundle: .module) }
        return String(localized: "\(application) to \(server)", bundle: .module,
                      comment: "An app and the server it's connecting to")
    }

    /// Whether a lasting answer can be chosen. A system process needs its
    /// confirmation first, so a visible choice is never quietly downgraded.
    /// A locked configuration takes no new rules, so an alert can still be
    /// answered, but only for this connection.
    public static func allowsLastingChoice(
        canCreateRule: Bool,
        needsSystemConfirmation: Bool,
        systemConfirmed: Bool,
        configurationLocked: Bool = false
    ) -> Bool {
        !configurationLocked && canCreateRule && (!needsSystemConfirmation || systemConfirmed)
    }

    /// Why Remember can't be changed. An app Rift can't identify has a warning
    /// that says so.
    public static func lastingChoiceHint(
        hasIdentity: Bool,
        hasEndpoint: Bool,
        configurationLocked: Bool = false
    ) -> String? {
        if configurationLocked { return String(localized: "Rift can’t remember your answer while it’s locked.", bundle: .module) }
        if hasIdentity, !hasEndpoint { return String(localized: "Rift can’t tell which server this is, so it can’t remember your answer.", bundle: .module) }
        return nil
    }
}
