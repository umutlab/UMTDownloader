import Foundation
import WebKit

/// Cookies live in WebKit's own store. They only touch a file while a job needs them.
@MainActor
enum Cookies {
    static func export(to url: URL) async throws {
        let cookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
        try Data(netscape(cookies).utf8).write(
            to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func clear() async {
        await WKWebsiteDataStore.default().removeData(
            ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
    }

    nonisolated static func netscape(_ cookies: [HTTPCookie]) -> String {
        let lines = cookies.compactMap { cookie -> String? in
            let fields = [
                (cookie.isHTTPOnly ? "#HttpOnly_" : "") + cookie.domain,
                cookie.domain.hasPrefix(".") ? "TRUE" : "FALSE",
                cookie.path,
                cookie.isSecure ? "TRUE" : "FALSE",
                String(Int(cookie.expiresDate?.timeIntervalSince1970 ?? 0)),
                cookie.name,
                cookie.value,
            ]
            // A tab or line break would let one cookie forge another entry.
            return fields.contains { $0.contains(where: { $0 == "\t" || $0.isNewline }) }
                ? nil : fields.joined(separator: "\t")
        }
        return "# Netscape HTTP Cookie File\n" + lines.map { $0 + "\n" }.joined()
    }
}
