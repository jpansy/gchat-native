import Foundation
import Testing
@testable import GChatNative

@Suite struct SignInRedirectTests {
    private enum Step {
        case visit(URL), load(URL), reset
    }

    private static let productPage = URL(string: "https://workspace.google.com/products/chat/")!

    /// Returns the decision for each visit.
    private func decisions(for steps: [Step]) -> [Bool] {
        var redirect = SignInRedirect()
        var decisions: [Bool] = []
        for step in steps {
            switch step {
            case .visit(let url): decisions.append(redirect.shouldRedirect(from: url))
            case .load(let url): redirect.didLoad(url)
            case .reset: redirect.reset()
            }
        }
        return decisions
    }

    @Test func redirectsOnlyFromTheProductPage() {
        #expect(decisions(for: [
            .visit(GoogleHosts.chatURL), .visit(GoogleHosts.signInURL), .visit(Self.productPage),
        ]) == [false, false, true])
    }

    @Test func doesNotLoopForAccountsWithoutGoogleChat() {
        #expect(decisions(for: [
            .visit(Self.productPage), .load(GoogleHosts.signInURL),
            .visit(Self.productPage), .load(Self.productPage), .visit(Self.productPage),
        ]) == [true, false, false])
    }

    @Test func redirectsAgainAfterGoogleChatHasLoaded() {
        #expect(decisions(for: [
            .visit(Self.productPage), .load(GoogleHosts.chatURL), .visit(Self.productPage),
        ]) == [true, true])
    }

    @Test func redirectsAgainAfterAReset() {
        #expect(decisions(for: [
            .visit(Self.productPage), .reset, .visit(Self.productPage),
        ]) == [true, true])
    }
}
