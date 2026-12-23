import AppKit
import RiftControl
import RiftCore
import SwiftUI

/// What a connection's app is, from Rift's own notes or from the policy its
/// developer ships with the app, and a way to look it up on the web.
struct ConnectionExplanationView: View {
    let identity: ProcessIdentity?
    let fallbackName: String
    let host: String?
    /// What the app's developer says, or nil when the app ships no policy.
    var developer: DeveloperExplanation?
    var showsConsequences = false

    var body: some View {
        let note = ProcessNotes.shared.note(for: identity)
        let search = ConnectionWebSearch.url(identity: identity, fallbackName: fallbackName, host: host)
        if note != nil || search != nil || developer != nil {
            VStack(alignment: .leading, spacing: 3) {
                if let note {
                    Text("About this service").font(.caption).foregroundStyle(.secondary)
                    Text(note).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
                if let developer {
                    DeveloperExplanationText(explanation: developer, showsConsequences: showsConsequences)
                }
                if let search {
                    Button("Search the Web") { NSWorkspace.shared.open(search) }
                        .buttonStyle(.link)
                        .help("Searches for this app and server in your browser")
                }
            }
        }
    }
}

/// The developer's own words, marked as theirs.
struct DeveloperExplanationText: View {
    let explanation: DeveloperExplanation
    var showsConsequences = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("From the app’s developer").font(.caption).foregroundStyle(.secondary)
                .help("From the Internet Access Policy the developer ships inside the app. Rift reads it from disk and checks the app’s signature covers it.")
            if explanation.describesConnection {
                ForEach(explanation.connections, id: \.self) { connection in
                    Text(DisplaySanitizer.plainText(connection.purpose))
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                    ForEach(connection.services, id: \.self) { service in
                        Text(DisplaySanitizer.plainText("\(service.name): \(service.purpose)"))
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if showsConsequences, !explanation.denyConsequences.isEmpty {
                    Text("If you block it").font(.caption).foregroundStyle(.secondary).padding(.top, 2)
                    ForEach(explanation.denyConsequences, id: \.self) { consequence in
                        Text(DisplaySanitizer.plainText(consequence))
                            .font(.callout).fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else {
                Text("The developer’s policy doesn’t mention this connection.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}
