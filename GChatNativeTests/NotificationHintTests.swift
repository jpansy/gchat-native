import Foundation
import Testing
@testable import GChatNative

@Suite struct NotificationHintTests {
    private let policy: NotificationHintPolicy

    init() throws {
        policy = NotificationHintPolicy(
            defaults: try #require(UserDefaults(suiteName: "test-\(UUID().uuidString)"))
        )
    }

    @Test func explainsAMissingPermission() {
        #expect(policy.hint(permission: .denied, isGoogleChatLoaded: false) == .systemPermission)
        #expect(policy.hint(permission: .denied, isGoogleChatLoaded: true) == .systemPermission)
    }

    @Test func waitsWhileMacOSIsAsking() {
        #expect(policy.hint(permission: .default, isGoogleChatLoaded: true) == nil)
    }

    @Test func repeatsThePermissionHintOnlyAfterANewLoss() {
        policy.dismiss(.systemPermission)
        policy.permissionChanged(to: .denied)
        #expect(policy.hint(permission: .denied, isGoogleChatLoaded: true) == nil)
        policy.permissionChanged(to: .granted)
        #expect(policy.hint(permission: .denied, isGoogleChatLoaded: true) == .systemPermission)
    }

    @Test func explainsGoogleChatsSettingOnce() {
        #expect(policy.hint(permission: .granted, isGoogleChatLoaded: false) == nil)
        #expect(policy.hint(permission: .granted, isGoogleChatLoaded: true) == .googleChatSetting)
        policy.dismiss(.googleChatSetting)
        policy.permissionChanged(to: .granted)
        #expect(policy.hint(permission: .granted, isGoogleChatLoaded: true) == nil)
    }
}
