import Foundation

/// Addresses that carry a sign-in: a name and a password before the server, a
/// token among the parameters.
nonisolated enum SignedAddress {
    /// These have no parameters: a question mark is part of a file's name.
    private static let files: Set = ["smb", "nfs", "sftp", "ftp", "ftps", "file"]
    private static let names: Set = ["pass", "pwd", "key", "auth", "sign", "sig", "sid", "session", "jwt", "hmac", "ticket", "hdnea", "hdnts"]
    private static let parts = ["token", "passw", "secret", "signature", "apikey", "accesskey", "authkey", "credential", "authorization", "sessionid"]

    /// Whether one lies anywhere in the text, also inside another address.
    static func isIn(_ text: String) -> Bool {
        for m in text.matches(of: /([A-Za-z][A-Za-z0-9+.\-]*):\/\//) {
            let kind = m.1.lowercased(), rest = text[m.range.upperBound...]
            let place = rest.prefix { !"/?#".contains($0) }
            if let at = place.lastIndex(of: "@") {
                // For a share the name alone is none.
                if !files.contains(kind) || place[..<at].contains(":") { return true }
            } else if !place.hasPrefix("["), let colon = place.firstIndex(of: ":"), !place[colon...].dropFirst().allSatisfy(\.isNumber) {
                // No port: a password with a slash in it.
                return true
            }
            if !files.contains(kind), rest.contains(where: { "?#".contains($0) }), rest.matches(of: parameter).contains(where: { isSecret($0.2) && !$0.3.isEmpty }) { return true }
        }
        guard text.range(of: "%3a%2f%2f", options: .caseInsensitive) != nil, let plain = text.removingPercentEncoding, plain != text else { return false }
        return isIn(plain)
    }

    /// The text with the sign-ins taken out; empty when one can't be.
    static func without(_ text: String) -> String {
        var s = text.replacing(/(:\/\/)([^\/?#]*@)/) { $0.1 }
        // What follows a parameter keeps its mark.
        s = s.replacing(parameter) { isSecret($0.2) ? ($0.1 == "?" || $0.1 == "#" ? String($0.1) : "") : String($0.0) }
        s = s.replacing(/([?#])[&;]+/) { $0.1 }.replacing(/[?#]+$/, with: "")
        return isIn(s) ? "" : s
    }

    private static var parameter: Regex<(Substring, Substring, Substring, Substring)> { /([?&#;])([^=&?#;\/]+)=([^&#;]*)/ }

    private static func isSecret(_ name: Substring) -> Bool {
        let n = String((String(name).removingPercentEncoding ?? String(name)).lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
        return names.contains(n) || parts.contains { n.contains($0) }
    }
}
