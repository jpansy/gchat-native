import Foundation

/// Asks Google in the background whether the user is still signed in. The end of
/// a session changes neither the cookies nor always the page.
enum SignInCheck {
    enum Result: Equatable {
        case signedIn, signedOut
        /// No connection or an unexpected answer. Never treated as signed out.
        case unclear
    }

    struct Outcome: Equatable {
        var result: Result
        /// The host of the final page or an error code. Never a full address,
        /// because sign-in addresses can contain account details.
        var detail: String
    }

    static let timeout: TimeInterval = 15

    static func outcome(finalURL: URL?, status: Int) -> Outcome {
        let host = finalURL?.host()?.lowercased() ?? "unknown"
        guard (200..<300).contains(status), let finalURL else {
            return Outcome(result: .unclear, detail: "\(host), status \(status)")
        }
        if GoogleHosts.isSignIn(finalURL) || GoogleHosts.isProductPage(finalURL) {
            return Outcome(result: .signedOut, detail: host)
        }
        return Outcome(result: GoogleHosts.isChat(finalURL) ? .signedIn : .unclear, detail: host)
    }

    /// Follows the redirects of Google Chat with a copy of the app's cookies.
    static func run(cookies: [HTTPCookie], userAgent: String) async -> Outcome {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        configuration.httpAdditionalHeaders = ["User-Agent": userAgent]
        cookies.forEach { configuration.httpCookieStorage?.setCookie($0) }
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        do {
            // Only the address matters, so the content is not downloaded.
            let (_, response) = try await session.bytes(from: GoogleHosts.chatURL)
            return outcome(
                finalURL: response.url, status: (response as? HTTPURLResponse)?.statusCode ?? 0
            )
        } catch {
            let error = error as NSError
            return Outcome(result: .unclear, detail: "\(error.domain) \(error.code)")
        }
    }
}
