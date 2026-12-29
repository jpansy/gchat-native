import Foundation
import Testing
@testable import GChatNative

@Suite struct LinkPolicyTests {
    private let chat = "https://chat.google.com/room/AAA"
    private let signIn = "https://accounts.google.com/v3/signin"

    private func decide(
        _ target: String, from page: String?, newWindow: Bool = false
    ) throws -> LinkPolicy.Decision {
        LinkPolicy.decision(
            for: try #require(URL(string: target)), from: page.flatMap { URL(string: $0) },
            isNewWindow: newWindow
        )
    }

    private func app(_ url: String) throws -> LinkPolicy.Decision {
        .app(try #require(URL(string: url)))
    }

    @Test(arguments: [
        "https://example.com/", "http://example.com/", "https://docs.google.com/document/d/1",
        "https://drive.google.com/file/d/1", "https://calendar.google.com/", "https://meet.google.com/abc",
        "https://chat.google.com.example.com/room/AAA", "http://chat.google.com/room/AAA",
        "https://chat.google.com/api/get_attachment_url?url_type=DOWNLOAD_URL",
        "https://chat.google.com/u/0/api/get_attachment_url?url_type=FIFE_URL",
        "https://mail.google.com/mail/u/0/#inbox", "mailto:ada@example.com",
    ], [true, false])
    func opensOutsideTheApp(target: String, newWindow: Bool) throws {
        #expect(try decide(target, from: chat, newWindow: newWindow) == .external)
    }

    @Test(arguments: [
        "https://chat.google.com/room/BBB/CCC", "https://chat.google.com/dm/BBB",
        "https://chat.google.com/u/0/app/chat/BBB", "https://mail.google.com/chat/u/0/",
        "https://accounts.google.com/ServiceLogin",
    ], [true, false])
    func staysInTheApp(target: String, newWindow: Bool) throws {
        #expect(try decide(target, from: chat, newWindow: newWindow) == app(target))
    }

    @Test func opensGmailConversationsInGoogleChat() throws {
        #expect(try decide("https://mail.google.com/mail/u/0/#chat/dm/BBB", from: chat)
            == app("https://chat.google.com/dm/BBB"))
        #expect(try decide("https://mail.google.com/mail/u/0/#chat/space/BBB", from: chat)
            == app("https://chat.google.com/room/BBB"))
    }

    @Test(arguments: [
        "things:///add?title=x", "file:///etc/hosts", "javascript:alert(1)", "data:text/html,x",
        "tel:123", "x-apple.systempreferences:", "MAILTOX:a",
    ])
    func ignoresOtherLinkTypes(target: String) throws {
        #expect(try decide(target, from: chat) == .ignore)
        #expect(try decide(target, from: signIn, newWindow: true) == .ignore)
    }

    @Test func keepsAnOrganizationSignInInTheApp() throws {
        let organization = "https://login.example.com/saml"
        for newWindow in [true, false] {
            #expect(try decide(organization, from: signIn, newWindow: newWindow) == app(organization))
            #expect(try decide(signIn, from: organization, newWindow: newWindow) == app(signIn))
        }
        // A server redirect: the web view already reports the target.
        #expect(try decide(organization, from: organization) == app(organization))
    }

    @Test func opensGooglesHelpInTheBrowserDuringSignIn() throws {
        #expect(try decide("https://support.google.com/accounts", from: signIn, newWindow: true) == .external)
        #expect(try decide(chat, from: signIn, newWindow: true) == app(chat))
    }
}
