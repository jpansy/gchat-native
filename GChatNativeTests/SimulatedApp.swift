import AppKit
import Testing
import UserNotifications
import WebKit
@testable import GChatNative

/// Keeps what the app passes to macOS.
@MainActor
final class RecordedNotifications: NotificationCenterAccess {
    var status = UNAuthorizationStatus.authorized
    private(set) var all: [UNNotificationRequest] = []
    private(set) var delivered: [String] = []

    func setDelegate(_ delegate: any UNUserNotificationCenterDelegate) {}
    func authorizationStatus() async -> UNAuthorizationStatus { status }
    func requestAuthorization() async throws {}

    func add(_ request: sending UNNotificationRequest) async throws {
        delivered.removeAll { $0 == request.identifier }
        delivered.append(request.identifier)
        all.append(request)
    }

    func removeDelivered(identifier: String) { delivered.removeAll { $0 == identifier } }
    func removeAllDelivered() { delivered.removeAll() }
}

/// The app from its start to the edges, with simulated Google Chat behind them.
@MainActor
final class SimulatedApp {
    let chat = SimulatedChat()
    let notifications = RecordedNotifications()
    let clock = SessionMonitorTests.TestClock()
    let store = WKWebsiteDataStore.nonPersistent()
    private let suite = "GChatNativeTests.\(UUID().uuidString)"
    let defaults: UserDefaults
    let notifier: SystemNotifier
    var isUserLooking = false
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    private(set) var dockLabel: String?
    private(set) var opened: [URL] = []
    private(set) var updateStarts = 0
    private(set) var delegate: AppDelegate!

    var window: ChatWindowController { delegate.chatWindow! }
    var webView: WKWebView { window.webView }
    var isWindowVisible: Bool { window.window?.isVisible == true }

    init() {
        defaults = UserDefaults(suiteName: suite)!
        notifier = SystemNotifier(center: notifications)
    }

    /// Starts the app. A second call is the next run with the same data.
    func start(atLogin: Bool = false) {
        quit()
        delegate = AppDelegate(
            notifier: notifier,
            defaults: defaults,
            makeChatWindow: { [unowned self] notifier, startedAtLogin, onDockDotChange in
                var edges = chat.edges
                edges.sleep = { [clock] in try await clock.sleep($0) }
                edges.isUserLooking = { [unowned self] in isUserLooking && $0.isVisible }
                edges.now = { [unowned self] in now }
                return ChatWindowController(
                    notifier: notifier, startedAtLogin: startedAtLogin, dataStore: store, defaults: defaults,
                    openExternally: { [unowned self] in opened.append($0) }, onDockDotChange: onDockDotChange,
                    isThingsInstalled: { true }, edges: edges
                )
            },
            setDockLabel: { [unowned self] in dockLabel = $0 },
            startUpdates: { [unowned self] _ in updateStarts += 1 }
        )
        let login = LaunchEvent(
            eventClass: FourCharCode(kCoreEventClass), eventID: FourCharCode(kAEOpenApplication),
            property: atLogin ? FourCharCode(keyAELaunchedAsLogInItem) : nil, parameters: []
        )
        delegate.start(for: [nil, login])
    }

    /// Starts signed in and waits until Google Chat is open and connected.
    func startSignedIn(atLogin: Bool = false) async throws {
        await chat.storeSession(in: store)
        start(atLogin: atLogin)
        try await waitForChat()
    }

    func waitForChat() async throws {
        try await expect("Google Chat is open") { title == "Chat" && !webView.isLoading }
    }

    var title: String? { webView.title }

    func quit() {
        delegate?.chatWindow?.window?.close()
        delegate = nil
    }

    func cleanUp() {
        quit()
        defaults.removePersistentDomain(forName: suite)
    }

    func close() { window.window?.performClose(nil) }
    func clickDockIcon() { _ = delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: isWindowVisible) }

    /// Moves the simulated time. The page needs real time to answer in between.
    func pass(seconds: Int) async throws {
        for _ in 0..<(seconds / 5) {
            await clock.advance(5)
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    func expect(
        _ what: Comment, sourceLocation: SourceLocation = #_sourceLocation, _ condition: () -> Bool
    ) async throws {
        // Long, because the first page can take a while on a busy Mac.
        for _ in 0..<800 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        try #require(condition(), what, sourceLocation: sourceLocation)
    }

    static let signedOutText = "You’ve been signed out. Sign in to receive messages again."
    var signedOutNotices: Int { notifications.all.filter { $0.content.body == Self.signedOutText }.count }
    var messages: [UNNotificationContent] {
        notifications.all.map(\.content).filter { $0.body != Self.signedOutText }
    }
}

/// Runs a check with a new app and cleans up after it.
@MainActor
func withSimulatedApp(_ check: (SimulatedApp) async throws -> Void) async throws {
    let app = SimulatedApp()
    defer { app.cleanUp() }
    try await check(app)
}
