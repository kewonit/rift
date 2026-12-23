import Foundation
import RiftCore

/// Shortens a server name without hiding who runs it. The registered domain is
/// at the end of a name, so names lose labels from the front.
public enum ServerName {
    /// `name`, or its last labels after an ellipsis when it's longer than
    /// `maximumLength`. The registered domain is always kept whole, even when
    /// it's longer than the limit. Addresses are never shortened.
    public static func shortened(
        _ name: String,
        maximumLength: Int,
        suffixes: PublicSuffixList = .shared
    ) -> String {
        guard name.count > maximumLength, !isAddress(name), let domain = try? DomainName(name) else { return name }
        let labels = domain.ascii.split(separator: ".")
        let kept = suffixes.registrableDomain(of: domain)?.ascii.split(separator: ".").count ?? labels.count
        guard kept < labels.count else { return name }
        for count in stride(from: labels.count - 1, to: kept, by: -1) {
            let candidate = "…" + labels.suffix(count).joined(separator: ".")
            if candidate.count <= maximumLength { return candidate }
        }
        return "…" + labels.suffix(kept).joined(separator: ".")
    }

    private static func isAddress(_ name: String) -> Bool {
        name.contains(":") || name.allSatisfy { $0.isNumber || $0 == "." }
    }
}
