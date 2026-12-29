import Foundation
import OSLog

/// Notices when Google has ended the session and tells the user once.
@MainActor
final class SessionMonitor {
    enum Page { case chat, signIn, other }
    private enum Reason { case disconnected, background }

    struct Actions {
        var check: @MainActor () async -> SignInCheck.Outcome
        /// Whether the window is visible and focused.
        var isUserLooking: @MainActor () -> Bool
        var reload: @MainActor () -> Void
        var showSignedOut: @MainActor () -> Void
        var clearSignedOut: @MainActor () -> Void
        var sleep: @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    }

    static let disconnectDelay = Duration.seconds(30)
    static let disconnectInterval = Duration.seconds(60)
    static let backgroundInterval = Duration.seconds(5 * 60)
    static let signInDelay = Duration.seconds(5)
    /// A page starts with the normal icon before it knows whether it is connected.
    static let connectedDelay = Duration.seconds(5)

    private let logger = Logger(subsystem: AppInfo.logSubsystem, category: "session")
    private let actions: Actions
    private var page = Page.other
    private var icon = UnreadState.unknown
    /// Google Chat was open and the user has not signed out since.
    private var wasOpen = false
    private var hasReloaded = false
    private var hasNotified = false
    private var backgroundTask: Task<Void, Never>?
    private var disconnectTask: Task<Void, Never>?
    private var connectedTask: Task<Void, Never>?
    private var signInTask: Task<Void, Never>?

    init(actions: Actions) {
        self.actions = actions
    }

    func start() {
        backgroundTask = repeating(every: Self.backgroundInterval, after: Self.backgroundInterval) {
            [weak self] in await self?.checkInBackground()
        }
    }

    /// Call this when the main window shows a new page.
    func pageChanged(to newPage: Page) {
        page = newPage
        iconChanged(to: .unknown)
        signInTask?.cancel()
        switch newPage {
        case .chat:
            wasOpen = true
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
            connectedTask = after(Self.connectedDelay) { [weak self] in self?.connected() }
        }
    }

    /// Call this when the user signs out, so that it is not reported as an expiry.
    func userSignedOut() {
        wasOpen = false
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
        guard outcome.result == .signedOut, applies(reason), !hasReloaded else { return }
        hasReloaded = true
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
