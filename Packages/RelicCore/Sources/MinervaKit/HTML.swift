import Foundation

enum HTML {
    /// Decodes the entities Minerva's pages use (`&amp;`, `&#39;`, `&#129522;`…).
    static func unescape(_ s: some StringProtocol) -> String {
        var out = String(s)
        guard out.contains("&") else { return out }
        for (entity, char) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'")] {
            out = out.replacing(entity, with: char)
        }
        out = out.replacing(/&#(\d+);/) { m in
            Int(m.1).flatMap(UnicodeScalar.init).map { String(Character($0)) } ?? String(m.0)
        }
        return out.replacing("&amp;", with: "&")
    }
}
