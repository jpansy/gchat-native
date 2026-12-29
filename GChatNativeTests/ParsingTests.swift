import Foundation
import Testing
@testable import GChatNative

@Suite struct ParsingTests {
    @Test func completesTheUserAgentWithSafarisVersion() {
        #expect(SafariUserAgent.applicationName(safariVersion: "26.1") == "Version/26.1 Safari/605.1.15")
    }

    @Test(arguments: [nil, "", "1.0 beta", "1\r\nX: y"])
    func fallsBackWhenSafarisVersionIsUnusable(version: String?) {
        #expect(SafariUserAgent.applicationName(safariVersion: version)
            == "Version/\(SafariUserAgent.fallbackVersion) Safari/605.1.15")
    }

    @Test func onlyChatHostsMayNotify() {
        #expect(GoogleHosts.mayNotify(scheme: "https", host: "chat.google.com"))
        #expect(!GoogleHosts.mayNotify(scheme: "http", host: "chat.google.com"))
        #expect(!GoogleHosts.mayNotify(scheme: "https", host: "accounts.google.com"))
        #expect(!GoogleHosts.mayNotify(scheme: "https", host: "chat.google.com.example.org"))
    }

    @Test func recognizesSignInPages() throws {
        #expect(GoogleHosts.isSignIn(try #require(URL(string: "https://accounts.google.com/x"))))
        #expect(!GoogleHosts.isSignIn(try #require(URL(string: "https://example.org/accounts.google.com"))))
    }

    @Test func recognizesTheProductPage() throws {
        #expect(GoogleHosts.isProductPage(try #require(URL(string: "https://workspace.google.com/products/chat/"))))
        #expect(!GoogleHosts.isProductPage(GoogleHosts.chatURL))
        #expect(!GoogleHosts.isProductPage(GoogleHosts.signInURL))
    }

    @Test func parsesAShowMessage() {
        let message = NotificationMessage(body: [
            "type": "show", "identifier": "a", "title": "Ada", "body": "Hi", "silent": true,
        ])
        #expect(message == .show(ChatNotification(identifier: "a", title: "Ada", body: "Hi", isSilent: true)))
    }

    @Test func rejectsIncompleteMessages() {
        #expect(NotificationMessage(body: "show") == nil)
        #expect(NotificationMessage(body: ["type": "unknown"]) == nil)
        #expect(NotificationMessage(body: ["type": "show", "title": "No identifier"]) == nil)
        #expect(NotificationMessage(body: ["type": "close"]) == nil)
        #expect(NotificationMessage(body: ["type": "used", "api": "anything else"]) == nil)
    }
}
