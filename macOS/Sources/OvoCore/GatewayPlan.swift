import Foundation

/// Decides which names the running HTTPS listener must cover.
public enum GatewayPlan {
    /// Paused sites stay in the certificate so pausing never touches the listener
    /// and the browser can still show OVO's paused page over HTTPS.
    public static func certificateDomains(rules: [GatewayRule], isCertificateTrusted: Bool) -> Set<String> {
        guard isCertificateTrusted else { return [] }
        return Set(rules.filter { $0.scheme == .https }.map(\.domain))
    }

    /// Removing names is harmless: the current certificate still covers the rest.
    public static func needsNewCertificate(active: Set<String>, required: Set<String>) -> Bool {
        !required.isSubset(of: active)
    }
}
