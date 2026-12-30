import Foundation

public enum Classifier {
    /// Six hex digits count as a color only with a leading # or if they mix letters and numbers,
    /// so one-time codes and words such as "decade" stay text.
    public static func hexColor(_ raw: String) -> String? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasHash = text.hasPrefix("#")
        let digits = hasHash ? String(text.dropFirst()) : text
        guard digits.count == 6, digits.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        guard hasHash || (digits.contains(where: \.isLetter) && digits.contains(where: \.isNumber)) else { return nil }
        return "#" + digits.uppercased()
    }

    public static func link(_ raw: String) -> URL? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count < 4096, !text.contains(where: \.isWhitespace),
              let url = URL(string: text), let scheme = url.scheme?.lowercased() else { return nil }
        if scheme == "http" || scheme == "https" { return url.host()?.isEmpty == false ? url : nil }
        return scheme == "mailto" && text.contains("@") ? url : nil
    }

    public static func kind(ofText text: String) -> ClipKind {
        if hexColor(text) != nil { return .color }
        return link(text) != nil ? .link : .text
    }

    /// Fetching a copied link must not use up a sign-in or reset link, or probe a private host.
    public static func isSafeToFetch(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.user() == nil,
              let host = url.host()?.lowercased(), host.contains("."), !host.contains(":"),
              !host.hasSuffix(".local"), !host.hasSuffix(".internal"), !host.hasSuffix(".test"),
              !host.allSatisfy({ $0.isNumber || $0 == "." }) else { return false }
        let tail = (url.path() + "?" + (url.query() ?? "")).lowercased()
        let risky = ["token", "reset", "verify", "confirm", "unsubscribe", "invite", "magic", "signature", "auth", "login", "code="]
        if risky.contains(where: tail.contains) { return false }
        let pieces = tail.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        return !pieces.contains { $0.count >= 24 && $0.contains(where: \.isNumber) }
    }
}
