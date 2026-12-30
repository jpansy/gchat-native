import AppKit
import Testing
import WebKit
@testable import GChatNative

@MainActor
@Suite(.serialized) struct TitleBarTests {
    private static let light = [248, 250, 253]
    private static let dark = [30, 31, 32]

    /// Red, green and blue from 0 to 255.
    private func color(_ app: SimulatedApp) -> [Int]? {
        guard let color = app.window.window?.backgroundColor.usingColorSpace(.sRGB) else { return nil }
        return [color.redComponent, color.greenComponent, color.blueComponent].map { Int(($0 * 255).rounded()) }
    }

    private func hasSystemColor(_ app: SimulatedApp) -> Bool {
        app.window.window?.backgroundColor == .windowBackgroundColor
    }

    private func useAppearance(_ name: NSAppearance.Name, in app: SimulatedApp) {
        app.window.window?.appearance = NSAppearance(named: name)
    }

    // MARK: - The window

    @Test func theWindowShowsOnlyItsButtons() async throws {
        try await withSimulatedApp { app in
            try await app.startSignedIn()
            let window = try #require(app.window.window)
            #expect(window.titleVisibility == .hidden)
            #expect(window.titlebarSeparatorStyle == .none)
            #expect(window.titlebarAppearsTransparent)
            #expect(window.title == "gchat-native")
            for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                #expect(window.standardWindowButton(type)?.isHidden == false)
            }
        }
    }

    @Test func thePageAndTheHintAreBelowTheButtons() async throws {
        try await withSimulatedApp { app in
            try await app.startSignedIn()
            let window = try #require(app.window.window)
            let content = try #require(window.contentView)
            try await app.expect("The hint appears") {
                content.subviews.contains { $0 is HintBar && !$0.isHidden }
            }
            let hint = try #require(content.subviews.first { $0 is HintBar })
            let button = try #require(window.standardWindowButton(.closeButton))
            @MainActor func frame(_ view: NSView) -> NSRect { view.convert(view.bounds, to: nil) }

            for size in [window.contentMinSize, NSSize(width: 1000, height: 700)] {
                window.setContentSize(size)
                hint.isHidden = false
                content.layoutSubtreeIfNeeded()
                #expect(frame(hint).height > 0)
                #expect(frame(hint).maxY <= window.contentLayoutRect.maxY)
                #expect(frame(hint).maxY <= frame(button).minY)
                #expect(frame(app.webView).maxY <= frame(hint).minY)

                hint.isHidden = true
                content.layoutSubtreeIfNeeded()
                #expect(frame(app.webView).maxY == window.contentLayoutRect.maxY)
                #expect(frame(app.webView).maxY <= frame(button).minY)
            }
        }
    }

    @Test func aDoubleClickOnTheTitleBarZoomsTheWindow() async throws {
        // Only for this run of the tests, whatever the Mac is set to.
        let domain = UserDefaults.argumentDomain
        let before = UserDefaults.standard.volatileDomain(forName: domain)
        var arguments = before
        arguments["AppleActionOnDoubleClick"] = "Maximize"
        UserDefaults.standard.setVolatileDomain(arguments, forName: domain)
        defer { UserDefaults.standard.setVolatileDomain(before, forName: domain) }

        try await withSimulatedApp { app in
            try await app.startSignedIn()
            let window = try #require(app.window.window)
            window.setContentSize(window.contentMinSize)
            let frame = window.frame
            let place = NSPoint(x: frame.width / 2, y: frame.height - 16)
            for click in 1...2 {
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    let event = try #require(NSEvent.mouseEvent(
                        with: type, location: place, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil, eventNumber: 0, clickCount: click, pressure: 1
                    ))
                    NSApp.postEvent(event, atStart: false)
                }
            }
            try await app.expect("The window is larger") {
                window.frame.width > frame.width && window.frame.height > frame.height
            }
        }
    }

    @Test func clicksReachTheTitleBarAndItsButtons() async throws {
        try await withSimulatedApp { app in
            try await app.startSignedIn()
            let window = try #require(app.window.window)
            let close = try #require(window.standardWindowButton(.closeButton))
            let titleBar = try #require(close.superview)
            let root = try #require(titleBar.window?.contentView?.superview)
            for size in [NSSize(width: 1000, height: 700), window.contentMinSize] {
                window.setContentSize(size)
                root.layoutSubtreeIfNeeded()
                for x in [size.width / 2, size.width - 20] {
                    let hit = root.hitTest(NSPoint(x: x, y: root.bounds.height - 16))
                    #expect(hit?.isDescendant(of: titleBar) == true)
                }
                for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                    let button = try #require(window.standardWindowButton(type))
                    let center = NSPoint(x: button.bounds.midX, y: button.bounds.midY)
                    #expect(root.hitTest(button.convert(center, to: root))?.isDescendant(of: button) == true)
                }
            }
        }
    }

    /// Whether the window buttons are drawn for a dark background.
    private func hasLightButtons(_ app: SimulatedApp) -> Bool? {
        app.window.window?.standardWindowButton(.closeButton)
            .map { $0.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
    }

    private func isPageDark(_ app: SimulatedApp) async throws -> Bool? {
        try await app.webView.evaluateJavaScript("matchMedia('(prefers-color-scheme: dark)').matches") as? Bool
    }

    @Test func theButtonsMatchThePageAndNotMacOS() async throws {
        try await withSimulatedApp { app in
            try await app.startSignedIn()
            useAppearance(.darkAqua, in: app)
            try await app.expect("The header is light") { color(app) == Self.light }
            #expect(hasLightButtons(app) == false)
            #expect(try await isPageDark(app) == true)

            useAppearance(.aqua, in: app)
            _ = try await app.chat.call("setTheme('dark')", in: app.webView)
            try await app.expect("The header is dark") { color(app) == Self.dark }
            #expect(hasLightButtons(app) == true)
            #expect(try await isPageDark(app) == false)
        }
    }

    /// Real macOS does this a moment after leaving full screen.
    @Test func theButtonsStayRightWhenMacOSRemovesTheirAppearance() async throws {
        try await withSimulatedApp { app in
            try await app.startSignedIn()
            useAppearance(.darkAqua, in: app)
            try await app.expect("The header is light") { color(app) == Self.light }
            #expect(hasLightButtons(app) == false)
            app.window.window?.standardWindowButton(.closeButton)?.superview?.appearance = nil
            #expect(hasLightButtons(app) == true)
            try await app.expect("The buttons match the page again") { hasLightButtons(app) == false }
        }
    }

    @Test func fullScreenHasANormalTitleBar() async throws {
        try await withSimulatedApp { app in
            try await app.startSignedIn()
            let window = try #require(app.window.window)
            useAppearance(.darkAqua, in: app)
            try await app.expect("The header is light") { color(app) == Self.light }
            // Real full screen would take over the screen of whoever runs the tests.
            let center = NotificationCenter.default
            center.post(name: NSWindow.willEnterFullScreenNotification, object: window)
            #expect(!window.titlebarAppearsTransparent)
            #expect(window.titleVisibility == .hidden)
            #expect(hasLightButtons(app) == true)

            center.post(name: NSWindow.didExitFullScreenNotification, object: window)
            #expect(window.titlebarAppearsTransparent)
            #expect(hasLightButtons(app) == false)

            app.window.windowWillEnterFullScreen(Notification(name: NSWindow.willEnterFullScreenNotification))
            app.window.windowDidFailToEnterFullScreen(window)
            #expect(window.titlebarAppearsTransparent)
        }
    }

    // MARK: - The color

    @Test func theColorIsThatOfTheHeader() async throws {
        try await withSimulatedApp { app in
            try await app.startSignedIn()
            try await app.expect("The header sets the color") { color(app) == Self.light }
        }
    }

    @Test func theColorFollowsTheThemeWithoutAReload() async throws {
        try await withSimulatedApp { app in
            try await app.startSignedIn()
            useAppearance(.aqua, in: app)
            try await app.expect("The header sets the color") { color(app) == Self.light }
            let loads = app.chat.loads

            var start = ContinuousClock.now
            _ = try await app.chat.call("setTheme('dark')", in: app.webView)
            try await app.expect("The dark theme sets the color") { color(app) == Self.dark }
            #expect(ContinuousClock.now - start < .seconds(1))

            _ = try await app.chat.call("setTheme('system')", in: app.webView)
            try await app.expect("The system setting is light") { color(app) == Self.light }
            start = .now
            useAppearance(.darkAqua, in: app)
            try await app.expect("The system setting is dark") { color(app) == Self.dark }
            #expect(ContinuousClock.now - start < .seconds(1))
            #expect(app.chat.loads == loads)
        }
    }

    @Test func theSignInPageSetsTheColor() async throws {
        try await withSimulatedApp { app in
            try await app.startSignedIn()
            try await app.expect("The header sets the color") { color(app) == Self.light }
            app.webView.loadHTMLString(SimulatedChat.signInPage, baseURL: GoogleHosts.signInURL)
            try await app.expect("The sign-in page sets the color") { color(app) == [240, 244, 249] }
        }
    }

    @Test func theErrorPageSetsTheColor() async throws {
        try await withSimulatedApp { app in
            app.chat.isOffline = true
            app.start()
            useAppearance(.aqua, in: app)
            try await app.expect("The error page is white") {
                app.window.isShowingLoadError && !hasSystemColor(app) && color(app) == [255, 255, 255]
            }
            useAppearance(.darkAqua, in: app)
            try await app.expect("The error page is dark") {
                !hasSystemColor(app) && (color(app)?.max() ?? 255) < 80
            }
        }
    }

    @Test func aPageWithoutABackgroundIsWhite() async throws {
        try await withSimulatedApp { app in
            try await app.startSignedIn()
            app.webView.loadHTMLString("<!DOCTYPE html><p>Plain</p>", baseURL: nil)
            try await app.expect("The page is white") { !hasSystemColor(app) && color(app) == [255, 255, 255] }
        }
    }

    @Test func layersOfColorAreMixed() async throws {
        try await withSimulatedApp { app in
            try await app.startSignedIn()
            app.webView.loadHTMLString(
                """
                <!DOCTYPE html><body style="margin: 0; background: white">
                <div style="height: 50px; background: rgb(0 0 0 / 0.6)"></div>
                """,
                baseURL: nil
            )
            try await app.expect("The page looks gray") { color(app) == [102, 102, 102] }
        }
    }

    @Test func theOpacityOfALayerCounts() async throws {
        func page(_ opacity: Double, parent: Double = 1) -> String {
            """
            <!DOCTYPE html><body style="margin: 0; background: white">
            <div style="opacity: \(parent)">
            <div style="position: fixed; inset: 0; background: black; opacity: \(opacity)"></div></div>
            """
        }
        try await withSimulatedApp { app in
            try await app.startSignedIn()
            app.webView.loadHTMLString(page(0.6), baseURL: nil)
            try await app.expect("The layer makes the page gray") { color(app) == [102, 102, 102] }
            app.webView.loadHTMLString(page(0), baseURL: nil)
            try await app.expect("The layer is invisible") { color(app) == [255, 255, 255] }
            app.webView.loadHTMLString(page(0.6), baseURL: nil)
            try await app.expect("The layer makes the page gray") { color(app) == [102, 102, 102] }
            app.webView.loadHTMLString(page(1, parent: 0), baseURL: nil)
            try await app.expect("Its parent is invisible") { color(app) == [255, 255, 255] }
        }
    }

    @Test func goingBackBringsBackTheColor() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func page(_ name: String, _ color: String) throws -> URL {
            let url = folder.appending(path: "\(name).html")
            try "<!DOCTYPE html><title>\(name)</title><body style='background: \(color)'>"
                .write(to: url, atomically: true, encoding: .utf8)
            return url
        }
        let first = try page("first", "rgb(10, 20, 30)")
        let second = try page("second", "rgb(200, 210, 220)")
        try await withSimulatedApp { app in
            try await app.startSignedIn()
            app.webView.loadFileURL(first, allowingReadAccessTo: folder)
            try await app.expect("The first page sets the color") { color(app) == [10, 20, 30] }
            _ = try await app.webView.evaluateJavaScript("window.mark = 'same'; 0")
            app.webView.loadFileURL(second, allowingReadAccessTo: folder)
            try await app.expect("The second page sets the color") { color(app) == [200, 210, 220] }
            app.webView.goBack()
            try await app.expect("The first page is back") { app.title == "first" && !app.webView.isLoading }
            // Otherwise the page was loaded again, and this test would show nothing.
            try #require(try await app.webView.evaluateJavaScript("window.mark") as? String == "same")
            try await app.expect("The first page sets the color again") { color(app) == [10, 20, 30] }
        }
    }

    @Test func theSystemColorIsUsedWithoutAKnownColor() async throws {
        try await withSimulatedApp { app in
            await app.chat.storeSession(in: app.store)
            app.start()
            #expect(hasSystemColor(app))
            try await app.waitForChat()
            try await app.expect("The header sets the color") { color(app) == Self.light }
            // The page leaves its background to WebKit, which decides between light and dark.
            app.webView.loadHTMLString(
                "<!DOCTYPE html><meta name='color-scheme' content='light dark'><p>Plain</p>", baseURL: nil
            )
            try await app.expect("The system sets the color") { hasSystemColor(app) }
            #expect(app.window.window?.titleVisibility == .hidden)
            #expect(app.window.window?.titlebarSeparatorStyle == NSTitlebarSeparatorStyle.none)
        }
    }

    @Test func otherValuesAreNoColor() {
        // WebKit passes on numbers as objects of Foundation.
        @MainActor func color(_ values: Any...) -> NSColor? { PageColorMonitor.color(from: NSArray(array: values)) }
        #expect(color(0, 0, 255) == NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        #expect(color(1, 2) == nil)
        #expect(color(1, 2, 300) == nil)
        #expect(color("1", "2", "3") == nil)
        #expect(PageColorMonitor.color(from: NSNull()) == nil)
        #expect(PageColorMonitor.color(from: "rgb(1, 2, 3)") == nil)
    }
}
