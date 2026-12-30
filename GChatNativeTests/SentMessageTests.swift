import AppKit
import Testing
import WebKit
@testable import GChatNative

/// Runs steps in the page. `wait` and `until` are functions there. WebKit slows down
/// the timers of a window that is not on the screen, so the steps need generous times.
@MainActor
private func run(
    _ steps: String, page: String = SimulatedChat.chatPage, onScreen: Bool = false
) async throws -> [Int] {
    let window = ChatWindowController(
        notifier: SystemNotifier(), dataStore: .nonPersistent(), defaults: .tests, openExternally: { _ in }
    )
    if onScreen {
        // Other windows would cover it and slow down its timers as well.
        window.window?.level = .floating
        window.window?.orderFrontRegardless()
    }
    defer { window.window?.close() }
    window.webView.loadHTMLString(page, baseURL: URL(string: "https://chat.google.com/app/home"))
    for _ in 0..<100 where window.webView.isLoading { try await Task.sleep(for: .milliseconds(50)) }
    let result = try await window.webView.callAsyncJavaScript(
        """
        const wait = (ms) => new Promise((done) => setTimeout(done, ms));
        const until = async (condition) => {
          for (const start = Date.now(); Date.now() - start < 8000 && !condition();) await wait(50);
        };
        const chat = conversation;
        const isShown = (name) => chat.count > 40 && chat.hidden(name) === 0;
        const hasFastTimers = async () => {
          const start = Date.now();
          for (let i = 0; i < 5; i++) await wait(20);
          return Date.now() - start < 400;
        };
        if (onScreen) {
          let isFast = false;
          for (let i = 0; i < 10 && !isFast; i++) isFast = await hasFastTimers();
          if (!isFast) throw new Error("The timers are slow, so this test would prove nothing");
        }
        chat.fill();
        await wait(100);
        \(steps)
        """,
        arguments: ["onScreen": onScreen], contentWorld: .page
    )
    return try #require(result as? [Int])
}

@MainActor
@Suite struct SentMessageTests {
    @Test(arguments: [
        "chat.send('messages');",
        "chat.type('messages', 'Hello'); document.querySelector('button').click();",
    ])
    func showsASentMessage(send: String) async throws {
        let result = try await run("""
            \(send) await until(() => isShown('messages')); return [chat.count, chat.hidden('messages')];
            """)
        #expect(result == [41, 0])
    }

    @Test func followsAMessageThatGrows() async throws {
        let result = try await run("""
            chat.growsTo = 200; chat.scrollsItself = true; chat.send('messages');
            await until(() => chat.area('messages').lastElementChild.offsetHeight === 200);
            await until(() => isShown('messages')); return [chat.hidden('messages')];
            """)
        #expect(result == [0])
    }

    @Test func showsTheEndOfATallMessage() async throws {
        let result = try await run("""
            chat.growsTo = 600; chat.send('messages');
            await until(() => chat.area('messages').lastElementChild.offsetHeight === 600);
            await until(() => isShown('messages')); return [chat.hidden('messages')];
            """)
        #expect(result == [0])
    }

    @Test func keepsTheConversationInPlaceForAReply() async throws {
        let result = try await run("""
            chat.list('messages').scrollTop = 100; chat.send('thread'); await until(() => isShown('thread'));
            return [chat.hidden('thread'), chat.list('messages').scrollTop];
            """)
        #expect(result == [0, 100])
    }

    @Test func doesNotScrollIfTheMessageIsVisible() async throws {
        // The page leaves some of the empty space below the message out of view.
        let result = try await run("""
            chat.list('messages').style.paddingBottom = '40px';
            chat.scrollsItself = true; chat.endsBefore = 20; chat.send('messages');
            await wait(3500); return [chat.count, chat.hidden('messages')];
            """)
        #expect(result == [41, 20])
    }

    /// Each of these leaves the new message hidden.
    @Test(arguments: [
        // Someone else writes, with and without a draft in the input box.
        "chat.add('messages');",
        "chat.type('messages', 'Draft'); chat.add('messages');",
        // A click elsewhere while there is a draft.
        "chat.type('messages', 'Draft'); document.body.click(); chat.add('messages');",
        // A line break.
        "chat.type('messages', 'Draft'); chat.press('messages', { shiftKey: true }); chat.add('messages');",
        // Return completes a word in an input method.
        "chat.type('messages', 'Draft'); chat.press('messages', { isComposing: true }); chat.add('messages');",
        // Return in a search field.
        """
        { const field = document.createElement('input'); field.value = 'x'; document.body.append(field);
          field.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true }));
          field.value = ''; chat.add('messages'); }
        """,
        // Saving an edited message removes the input box inside it.
        """
        { const box = document.createElement('div'); box.contentEditable = 'true'; box.textContent = 'x';
          chat.area('messages').lastElementChild.append(box);
          box.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true }));
          box.remove(); chat.add('messages'); }
        """,
    ])
    func leavesOtherMessagesAlone(steps: String) async throws {
        let result = try await run("\(steps) await wait(3500); return [chat.count, chat.hidden('messages')];")
        #expect(result == [41, 40])
    }

    @Test(arguments: [
        "chat.list('messages').dispatchEvent(new WheelEvent('wheel', { bubbles: true, deltaY: -50 }));",
        "document.body.dispatchEvent(new KeyboardEvent('keydown', { key: 'PageUp', bubbles: true }));",
        """
        chat.list('messages').dispatchEvent(new MouseEvent('mousedown', { bubbles: true, clientX: 198, clientY: 50 }));
        """,
    ])
    func stopsWhenTheUserScrolls(input: String) async throws {
        let result = try await run("""
            chat.send('messages'); await until(() => isShown('messages')); const before = chat.hidden('messages');
            \(input) chat.list('messages').scrollTop = 50; await wait(3500);
            return [before, chat.list('messages').scrollTop];
            """)
        #expect(result == [0, 50])
    }

    @Test func ignoresOlderMessagesLoadedAbove() async throws {
        let result = try await run("""
            chat.type('messages', 'Draft'); document.body.click(); chat.type('messages', '');
            chat.list('messages').scrollTop = 0; chat.add('messages', true); await wait(3500);
            return [chat.list('messages').scrollTop < 100 ? 1 : 0];
            """)
        #expect(result == [1])
    }

    @Test func doesNothingWithoutTheKnownAttribute() async throws {
        let result = try await run("""
            let errors = 0; addEventListener('error', () => errors++);
            chat.send('messages'); await wait(3500); return [chat.count, chat.hidden('messages'), errors];
            """, page: SimulatedChat.chatPage.replacingOccurrences(of: "messageMultiplatItemId", with: "renamed"))
        #expect(result == [41, 40, 0])
    }

    @Test func worksInTheWholeApp() async throws {
        try await withSimulatedApp { app in
            try await app.startSignedIn()
            _ = try await app.webView.evaluateJavaScript("conversation.fill(); conversation.send('messages'); 0")
            var state: [Int]?
            for _ in 0..<100 where state != [41, 0] {
                try await Task.sleep(for: .milliseconds(50))
                state = try await app.webView.evaluateJavaScript(
                    "[conversation.count, conversation.hidden('messages')]"
                ) as? [Int]
            }
            #expect(state == [41, 0])
        }
    }
}

/// The list must not jump. These tests need a window on the screen, because they depend on
/// what happens at which time. One at a time, so that they do not cover each other.
@MainActor
@Suite(.serialized) struct SentMessageJumpTests {
    /// What the real page did, in December 2026.
    private static let realPage = "chat.scrollsItself = true; chat.replacesAfter = 400;"

    /// Without this, the other tests would prove nothing.
    @Test(arguments: [36, 56, 76])
    func theListSlidesBackWithoutTheApp(height: Int) async throws {
        // Nobody has sent this message, so the app does nothing.
        let result = try await run("""
            \(Self.realPage) chat.height = \(height); const way = chat.track('messages');
            chat.add('messages'); await wait(1500); return [way.back, chat.hidden('messages')];
            """, onScreen: true)
        #expect(result == [height, height])
    }

    @Test(arguments: [36, 56, 76], [0, 100])
    func theListStaysWhenThePageReplacesTheMessage(height: Int, missingFor: Int) async throws {
        let result = try await run("""
            \(Self.realPage) chat.height = \(height); chat.missingFor = \(missingFor);
            const way = chat.track('messages'); chat.send('messages');
            await until(() => chat.count > 40); await wait(3000);
            return [way.back, way.down, chat.hidden('messages')];
            """, onScreen: true)
        #expect(result == [0, 1, 0])
    }

    /// On a busy Mac there can be no frame between the message and its replacement. A promise
    /// always comes before the next frame.
    @Test(arguments: [36, 56, 76])
    func theListStaysWithoutAFrameInBetween(height: Int) async throws {
        let result = try await run("""
            chat.scrollsItself = true; chat.height = \(height);
            chat.afterAdd = async (name) => {
              await null;
              chat.replace(chat.area(name).lastElementChild);
            };
            chat.send('messages'); await until(() => chat.count > 40); await wait(1000);
            const early = chat.hidden('messages'); await wait(2500);
            return [early, chat.hidden('messages')];
            """, onScreen: true)
        #expect(result == [0, 0])
    }

    @Test func theListStaysIfThePageTakesLongToReplaceTheMessage() async throws {
        let result = try await run("""
            chat.scrollsItself = true; chat.replacesAfter = 6000; const way = chat.track('messages');
            chat.send('messages'); await until(() => chat.count > 40); await wait(7000);
            return [way.back, way.down, chat.hidden('messages')];
            """, onScreen: true)
        #expect(result == [0, 1, 0])
    }

    @Test(arguments: [100, 600, 1500])
    func theListStaysForTwoMessages(delay: Int) async throws {
        let result = try await run("""
            \(Self.realPage) const way = chat.track('messages');
            chat.send('messages'); await wait(\(delay)); chat.send('messages');
            await until(() => chat.count > 41); await wait(3000);
            return [way.back, way.down, chat.hidden('messages')];
            """, onScreen: true)
        #expect(result[0] == 0)
        #expect(result[2] == 0)
        // Two moves shortly after each other can count as one.
        #expect((1...2).contains(result[1]))
    }

    @Test func scrollsOnceIfThePageDoesNot() async throws {
        let result = try await run("""
            const way = chat.track('messages'); chat.replacesAfter = 400;
            chat.send('messages'); await until(() => chat.count > 40); await wait(4500);
            return [way.back, way.down, chat.hidden('messages')];
            """, onScreen: true)
        #expect(result == [0, 1, 0])
    }

    @Test func theUserCanScrollWhileTheHeightIsHeld() async throws {
        let result = try await run("""
            \(Self.realPage) chat.send('messages'); await until(() => chat.count > 40);
            chat.list('messages').dispatchEvent(new WheelEvent('wheel', { bubbles: true, deltaY: 0 }));
            chat.list('messages').scrollTop = 50; await wait(4000);
            return [chat.list('messages').scrollTop];
            """, onScreen: true)
        #expect(result == [50])
    }

    /// A click on a quoted message, for example.
    @Test func staysWhereThePageLeadsTheUser() async throws {
        let result = try await run("""
            \(Self.realPage) chat.send('messages'); await until(() => chat.count > 40); await wait(1000);
            chat.list('messages').scrollTop = 50; await wait(3000);
            return [chat.list('messages').scrollTop];
            """, onScreen: true)
        #expect(result == [50])
    }

    /// The height is held from sending until shortly after the page has replaced the message,
    /// for at most ten seconds, or until the window changes its size.
    @Test(arguments: [
        ("chat.replacesAfter = 400;", "", 2000),
        ("", "dispatchEvent(new Event('resize'));", 200),
        ("", "", 10000),
    ])
    func leavesThePageAsItWas(page: String, step: String, wait: Int) async throws {
        let result = try await run("""
            const isHeld = () => chat.area('messages').hasAttribute('style') ? 1 : 0;
            const before = isHeld(); chat.scrollsItself = true; \(page) chat.send('messages');
            const start = Date.now(); const during = isHeld(); await until(() => chat.count > 40); \(step)
            await wait(\(wait) - (Date.now() - start)); return [before, during, isHeld()];
            """, onScreen: true)
        #expect(result == [0, 1, 0])
    }

    /// A click with a draft can do anything else, such as deleting messages or opening another
    /// conversation in the same list.
    @Test(arguments: [
        "for (let i = 0; i < 3; i++) chat.area('messages').lastElementChild.remove();",
        """
        chat.box('messages').textContent = ''; chat.area('messages').replaceChildren();
        for (let i = 0; i < 3; i++) chat.add('messages');
        """,
    ])
    func doesNotHoldTheHeightIfNothingIsSent(step: String) async throws {
        let result = try await run("""
            chat.type('messages', 'Draft'); document.body.click(); \(step) await wait(300);
            const area = chat.area('messages');
            return [area.hasAttribute('style') ? 1 : 0, area.offsetHeight - area.children.length * 40];
            """, onScreen: true)
        #expect(result == [0, 0])
    }

    /// The page unloads the oldest messages when it adds a new one.
    @Test func theListStaysIfThePageUnloadsOldMessages() async throws {
        let result = try await run("""
            \(Self.realPage) const area = chat.area('messages');
            chat.afterAdd = (name) => {
              for (let i = 0; i < 2; i++) area.firstElementChild.remove();
              chat.list(name).scrollTop = 1e6;
            };
            chat.send('messages'); await until(() => chat.count > 40); await wait(200);
            const isHeld = area.style.minHeight !== '', way = chat.track('messages');
            await wait(2500);
            return [isHeld ? 1 : 0, area.children.length, way.down, chat.hidden('messages')];
            """, onScreen: true)
        #expect(result == [1, 19, 0, 0])
    }

    /// The page uses the list for something shorter that still has some of the messages,
    /// and puts a new input box in the place of the old one.
    @Test(arguments: [
        "chat.area('messages').lastElementChild.click();",
        "chat.list('messages').click();",
        "document.body.click();",
        "chat.press('messages');",
    ])
    func doesNotHoldTheHeightOfAListThatGetsShorter(step: String) async throws {
        let result = try await run("""
            const area = chat.area('messages'), box = chat.box('messages');
            const open = () => {
              box.replaceWith(box.cloneNode(false));
              area.replaceChildren(...[...area.children].slice(-3)); chat.add('messages');
            };
            for (const type of ['click', 'keydown']) addEventListener(type, open);
            chat.type('messages', 'Draft'); \(step) await wait(1000);
            return [area.children.length, area.offsetHeight, area.style.minHeight === '' ? 1 : 0];
            """, onScreen: true)
        #expect(result[0] < 6)
        #expect(Array(result.dropFirst()) == [result[0] * 40, 1])
    }

    /// A click in the list opens something, for example a thread. The draft stays.
    @Test(arguments: ["chat.area('messages').lastElementChild.click();", "chat.list('messages').click();"])
    func aClickInTheListSendsNothing(step: String) async throws {
        let result = try await run("""
            chat.type('messages', 'Draft'); chat.type('thread', 'Draft'); \(step)
            const isHeld = ['messages', 'thread'].some((name) => chat.area(name).style.minHeight !== '');
            for (const name of ['messages', 'thread']) { chat.type(name, ''); chat.add(name); }
            await wait(3500); return [isHeld ? 1 : 0, chat.hidden('messages'), chat.hidden('thread')];
            """, onScreen: true)
        #expect(result == [0, 40, 40])
    }

    /// The input box can hold a character without a width although it looks empty.
    @Test func anInputBoxWithoutVisibleTextIsEmpty() async throws {
        let result = try await run("""
            chat.type('messages', '\\u200B'); document.body.click();
            const isHeld = chat.area('messages').style.minHeight !== '';
            chat.add('messages'); await wait(3500); return [isHeld ? 1 : 0, chat.hidden('messages')];
            """, onScreen: true)
        #expect(result == [0, 40])
    }

    @Test func keepsAStyleThatThePageSetsMeanwhile() async throws {
        let result = try await run("""
            \(Self.realPage) const style = chat.area('messages').style; chat.send('messages');
            await until(() => chat.count > 40); style.minHeight = '10px'; await wait(2000);
            return [parseInt(style.minHeight)];
            """, onScreen: true)
        #expect(result == [10])
    }

    // MARK: - The page moves the list in other ways

    @Test(arguments: [20, 100])
    func doesNotWorkAgainstThePage(before: Int) async throws {
        let result = try await run("""
            chat.afterAdd = (name) => chat.pull(name, \(before), 10000);
            chat.send('messages'); await until(() => chat.count > 40); await wait(5500);
            return [chat.moved, chat.hidden('messages')];
            """, onScreen: true)
        #expect(result[0] <= 1)
        #expect(result[1] == before)
    }

    @Test func showsTheMessageOnceThePageStopsMovingTheList() async throws {
        let result = try await run("""
            chat.afterAdd = (name) => chat.pull(name, 20, 1000);
            chat.send('messages'); await until(() => chat.count > 40); await wait(3500);
            return [chat.moved, chat.hidden('messages')];
            """, onScreen: true)
        #expect(result == [0, 0])
    }

    @Test func waitsUntilThePageHasFinishedScrolling() async throws {
        let result = try await run("""
            chat.height = 200; chat.afterAdd = (name) => chat.glide(name, 60, 600);
            chat.send('messages'); await until(() => isShown('messages')); await wait(500);
            return [chat.moved, chat.hidden('messages')];
            """, onScreen: true)
        #expect(result == [0, 0])
    }

    @Test func waitsForAListThatIsBuiltAgain() async throws {
        let result = try await run("""
            chat.afterAdd = (name) => chat.rebuild(name, 3);
            chat.send('messages'); await until(() => chat.count > 40); await wait(3500);
            return [chat.moved, chat.hidden('messages')];
            """, onScreen: true)
        #expect(result == [0, 0])
    }

    /// Every click with a draft starts to wait for a message.
    @Test func scrollsOnceForSeveralClicks() async throws {
        let result = try await run("""
            chat.afterAdd = (name) => chat.pull(name, 20, 10000); chat.type('messages', 'Hello');
            for (let i = 0; i < 5; i++) document.body.click();
            chat.press('messages'); await until(() => chat.count > 40); await wait(5500);
            return [chat.moved];
            """, onScreen: true)
        #expect(result[0] <= 1)
    }

    /// The second message gets its own time, also if the first one is still being followed.
    @Test(arguments: [100, 1500])
    func followsASecondMessageThatGrows(delay: Int) async throws {
        let result = try await run("""
            chat.send('messages'); await wait(\(delay)); await until(() => chat.count > 40);
            chat.growsTo = 200; chat.send('messages');
            await until(() => chat.count > 41); await wait(3500);
            return [chat.area('messages').lastElementChild.offsetHeight, chat.hidden('messages')];
            """, onScreen: true)
        #expect(result == [200, 0])
    }

    @Test func leavesTheListAloneAfterwards() async throws {
        let result = try await run("""
            chat.send('messages'); await until(() => isShown('messages')); await wait(3500);
            chat.list('messages').scrollTop -= 30; await wait(1000); return [chat.hidden('messages')];
            """, onScreen: true)
        #expect(result == [30])
    }
}
