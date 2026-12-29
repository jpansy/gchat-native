import ServiceManagement
import Testing
@testable import GChatNative

@Suite struct LoginItemTests {
    @Test func turningOnNeedsTheEnabledState() {
        #expect(LoginItem.result(turnsOn: true, status: .enabled) == .done)
        #expect(LoginItem.result(turnsOn: true, status: .requiresApproval) == .needsApproval)
        #expect(LoginItem.result(turnsOn: true, status: .notRegistered) == .failed)
        #expect(LoginItem.result(turnsOn: true, status: .notFound) == .failed)
    }

    @Test func turningOffFailsOnlyWhileStillEnabled() {
        #expect(LoginItem.result(turnsOn: false, status: .enabled) == .failed)
        #expect(LoginItem.result(turnsOn: false, status: .notRegistered) == .done)
        #expect(LoginItem.result(turnsOn: false, status: .notFound) == .done)
        #expect(LoginItem.result(turnsOn: false, status: .requiresApproval) == .done)
    }
}
