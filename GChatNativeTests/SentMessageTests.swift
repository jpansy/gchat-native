import AppKit
import Testing
import WebKit
@testable import GChatNative

@MainActor
@Suite struct SentMessageTests {
    /// Runs steps in the page. `wait` and `until` are functions there. WebKit slows down
    /// the timers of a window that is not on the screen, so the steps need generous times.
    private func run(_ steps: String, page: String = SimulatedChat.chatPage) async throws -> [Int] {
        let window = ChatWindowController(
            notifier: SystemNotifier(), dataStore: .nonPersistent(), defaults: .tests, openExternally: { _ in }
        )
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
            chat.fill();
            await wait(100);
            \(steps)
            """,
            contentWorld: .page
        )
        return try #require(result as? [Int])
    }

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
            await until(() => chat.list('messages').lastElementChild.offsetHeight === 200);
            await until(() => isShown('messages')); return [chat.hidden('messages')];
            """)
        #expect(result == [0])
    }

    @Test func showsTheEndOfATallMessage() async throws {
        let result = try await run("""
            chat.growsTo = 600; chat.send('messages');
            await until(() => chat.list('messages').lastElementChild.offsetHeight === 600);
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
            await wait(2500); return [chat.count, chat.hidden('messages')];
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
          chat.list('messages').lastElementChild.append(box);
          box.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true }));
          box.remove(); chat.add('messages'); }
        """,
    ])
    func leavesOtherMessagesAlone(steps: String) async throws {
        let result = try await run("\(steps) await wait(2500); return [chat.count, chat.hidden('messages')];")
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
            \(input) chat.list('messages').scrollTop = 50; await wait(2500);
            return [before, chat.list('messages').scrollTop];
            """)
        #expect(result == [0, 50])
    }

    @Test func ignoresOlderMessagesLoadedAbove() async throws {
        let result = try await run("""
            chat.type('messages', 'Draft'); document.body.click(); chat.type('messages', '');
            chat.list('messages').scrollTop = 0; chat.add('messages', true); await wait(2500);
            return [chat.list('messages').scrollTop < 100 ? 1 : 0];
            """)
        #expect(result == [1])
    }

    @Test func doesNothingWithoutTheKnownAttribute() async throws {
        let result = try await run("""
            let errors = 0; addEventListener('error', () => errors++);
            chat.send('messages'); await wait(2500); return [chat.count, chat.hidden('messages'), errors];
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
