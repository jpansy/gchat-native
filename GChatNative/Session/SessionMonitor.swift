import Foundation
import OSLog

/// Notices when Google has ended the session and tells the user once.
@MainActor
final class SessionMonitor {
    enum Page { case chat, signIn, other }
    private enum Reason { case disconnected, background }

    struct Actions {
        var check: @MainActor () async -> SignInCheck.Outcome
        /// Whether Google Chat shows an alert that can mean the end of the session.
        var hasAlert: @MainActor () async -> Bool
        /// Whether the window is visible and focused.
        var isUserLooking: @MainActor () -> Bool
        var reload: @MainActor () -> Void
        var showSignedOut: @MainActor () -> Void
        var clearSignedOut: @MainActor () -> Void
        /// Keeps for the next run whether Google Chat was open and the user has not signed out.
        var rememberOpen: @MainActor (Bool) -> Void = { _ in }
        var sleep: @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    }

    static let disconnectDelay = Duration.seconds(30)
    static let disconnectInterval = Duration.seconds(60)
    static let backgroundInterval = Duration.seconds(5 * 60)
    static let signInDelay = Duration.seconds(5)
    static let alertInterval = Duration.seconds(10)
    /// After the sign-in page, the normal icon means that the user signed in.
    static let connectedDelay = Duration.seconds(5)
    /// Otherwise the page can show its normal icon for a while without a session.
    static let unconfirmedConnectedDelay = Duration.seconds(120)

    private let logger = Logger(subsystem: AppInfo.logSubsystem, category: "session")
    private let actions: Actions
    private var page = Page.other
    private var icon = UnreadState.unknown
    /// Google Chat was open and the user has not signed out since.
    private var wasOpen: Bool
    private var hasReloaded = false
    private var hasNotified = false
    /// The sign-in page was open since the last expiry.
    private var cameFromSignIn = false
    /// The last look at the page found no alert, or the page is new.
    private var hadNoAlert = true
    /// The alert appeared while the user was not looking, so no click caused it.
    private var alertCameByItself = false
    private var alertTask: Task<Void, Never>?
    private var backgroundTask: Task<Void, Never>?
    private var disconnectTask: Task<Void, Never>?
    private var connectedTask: Task<Void, Never>?
    private var signInTask: Task<Void, Never>?

    /// - Parameter wasOpen: Whether to treat a sign-in page at the start as the end of a
    ///   session. A user who opens the app sees that page, so this is for starts at login.
    init(wasOpen: Bool = false, actions: Actions) {
        self.wasOpen = wasOpen
        self.actions = actions
    }

    func start() {
        backgroundTask = repeating(every: Self.backgroundInterval, after: Self.backgroundInterval) {
            [weak self] in await self?.checkInBackground()
        }
        alertTask = repeating(every: Self.alertInterval, after: Self.alertInterval) {
            [weak self] in await self?.lookForAlert()
        }
    }

    /// Call this when the main window shows a new page.
    func pageChanged(to newPage: Page) {
        if newPage == .signIn { cameFromSignIn = true }
        page = newPage
        hadNoAlert = true
        alertCameByItself = false
        iconChanged(to: .unknown)
        signInTask?.cancel()
        switch newPage {
        case .chat:
            wasOpen = true
            actions.rememberOpen(true)
        case .signIn where wasOpen:
            signInTask = after(Self.signInDelay) { [weak self] in self?.signInPageStayed() }
        case .signIn, .other:
            break
        }
    }

    func iconChanged(to newIcon: UnreadState) {
        guard newIcon != icon else { return }
        let wasConnected = icon.isConnected
        icon = newIcon
        if newIcon != .disconnected { disconnectTask?.cancel() }
        if !newIcon.isConnected { connectedTask?.cancel() }
        guard page == .chat else { return }

        if newIcon == .disconnected {
            disconnectTask = repeating(every: Self.disconnectInterval, after: Self.disconnectDelay) {
                [weak self] in await self?.check(because: .disconnected)
            }
        } else if newIcon.isConnected, !wasConnected {
            waitUntilConnected()
        }
    }

    private func waitUntilConnected() {
        let delay = cameFromSignIn ? Self.connectedDelay : Self.unconfirmedConnectedDelay
        connectedTask?.cancel()
        connectedTask = after(delay) { [weak self] in self?.connected() }
    }

    /// Call this when the user signs out, so that it is not reported as an expiry.
    func userSignedOut() {
        wasOpen = false
        actions.rememberOpen(false)
        connected()
    }

    private func checkInBackground() async {
        guard applies(.background), icon != .disconnected else { return }
        await check(because: .background)
    }

    private func applies(_ reason: Reason) -> Bool {
        guard page == .chat else { return false }
        return switch reason {
        case .disconnected: icon == .disconnected
        case .background: !actions.isUserLooking()
        }
    }

    private func check(because reason: Reason) async {
        guard applies(reason) else { return }
        let outcome = await actions.check()
        logger.notice("""
            Sign-in check: \(String(describing: outcome.result), privacy: .public) \
            (\(outcome.detail, privacy: .public))
            """)
        guard outcome.result == .signedOut, applies(reason) else { return }
        expired()
    }

    /// Google can end a session and still deliver the page, so that only the alert shows it.
    /// An alert counts when it is there twice and no click of the user can be its cause.
    private func lookForAlert() async {
        guard page == .chat else { return }
        let hasAlert = await actions.hasAlert()
        guard page == .chat else { return }
        guard hasAlert else {
            // Google Chat closes its alert when the session is valid again.
            if !hadNoAlert, icon.isConnected { waitUntilConnected() }
            hadNoAlert = true
            alertCameByItself = false
            return
        }
        connectedTask?.cancel()
        let isNew = hadNoAlert
        hadNoAlert = false
        if isNew {
            alertCameByItself = !actions.isUserLooking()
        } else if icon == .disconnected || (alertCameByItself && !actions.isUserLooking()) {
            if !hasReloaded { logger.notice("Google Chat shows its sign-out alert") }
            expired()
        }
    }

    private func expired() {
        guard !hasReloaded else { return }
        hasReloaded = true
        cameFromSignIn = false
        logger.notice("Session expired; reloading")
        notifyOnce()
        actions.reload()
    }

    private func signInPageStayed() {
        guard page == .signIn else { return }
        wasOpen = false
        guard !actions.isUserLooking() else { return }
        logger.notice("Google Chat went to the sign-in page")
        notifyOnce()
    }

    private func notifyOnce() {
        guard !hasNotified else { return }
        hasNotified = true
        actions.showSignedOut()
    }

    private func connected() {
        hasReloaded = false
        guard hasNotified else { return }
        hasNotified = false
        actions.clearSignedOut()
    }

    private func after(_ delay: Duration, _ action: @escaping @MainActor () -> Void) -> Task<Void, Never> {
        Task { [sleep = actions.sleep] in
            guard (try? await sleep(delay)) != nil, !Task.isCancelled else { return }
            action()
        }
    }

    private func repeating(
        every interval: Duration, after delay: Duration, _ action: @escaping @MainActor () async -> Void
    ) -> Task<Void, Never> {
        Task { [sleep = actions.sleep] in
            var next = delay
            while (try? await sleep(next)) != nil, !Task.isCancelled {
                await action()
                next = interval
            }
        }
    }
}
