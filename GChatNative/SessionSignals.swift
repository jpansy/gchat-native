import OSLog
import WebKit

/// Logs whether Google's sign-in cookies exist, to find out how the end of a
/// session can be detected. Never logs their values.
@MainActor
final class SessionSignals: NSObject {
    private nonisolated static let names: Set<String> = ["SID", "SAPISID", "__Secure-1PSID", "__Secure-3PSID"]

    private let logger = Logger(subsystem: AppInfo.logSubsystem, category: "session")
    private let store: WKHTTPCookieStore
    private var last: Set<String>?

    init(store: WKHTTPCookieStore) {
        self.store = store
        super.init()
        store.add(self)
    }

    nonisolated static func signInCookies(in cookies: [HTTPCookie]) -> Set<String> {
        Set(cookies.filter { $0.domain == ".google.com" && !$0.value.isEmpty }.map(\.name))
            .intersection(names)
    }

    func pageChanged(to url: URL?) {
        let page = GoogleHosts.isChat(url) ? "Google Chat" : GoogleHosts.isSignIn(url) ? "sign-in" : "other"
        logger.notice("Page: \(page, privacy: .public)")
        Task { await check() }
    }

    private func check() async {
        let present = Self.signInCookies(in: await store.allCookies())
        guard present != last else { return }
        last = present
        logger.notice("Sign-in cookies: \(present.count) of \(Self.names.count)")
    }
}

extension SessionSignals: WKHTTPCookieStoreObserver {
    func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
        Task { await check() }
    }
}
