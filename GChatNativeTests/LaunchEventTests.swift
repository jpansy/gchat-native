import Carbon
import Foundation
import Testing
@testable import GChatNative

@Suite struct LaunchEventTests {
    private func event(
        _ id: AEEventID = AEEventID(kAEOpenApplication),
        eventClass: AEEventClass = AEEventClass(kCoreEventClass),
        property: NSAppleEventDescriptor? = nil
    ) -> LaunchEvent {
        let event = NSAppleEventDescriptor.appleEvent(
            withEventClass: eventClass,
            eventID: id,
            targetDescriptor: nil,
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        if let property {
            event.setParam(property, forKeyword: AEKeyword(keyAEPropData))
        }
        return LaunchEvent(event)
    }

    private let atLogin = NSAppleEventDescriptor(enumCode: OSType(keyAELaunchedAsLogInItem))

    @Test func recognizesAStartAtLogin() {
        #expect(event(property: atLogin).isLoginStart)
    }

    @Test func acceptsTheCodeAsAType() {
        let type = NSAppleEventDescriptor(typeCode: OSType(keyAELaunchedAsLogInItem))
        #expect(event(property: type).isLoginStart)
    }

    @Test func otherStartsAreNotAtLogin() {
        let service = NSAppleEventDescriptor(enumCode: OSType(keyAELaunchedAsServiceItem))
        #expect(!event().isLoginStart)
        #expect(!event(property: service).isLoginStart)
        #expect(!event(property: NSAppleEventDescriptor(string: "text")).isLoginStart)
    }

    @Test func otherEventsAreNotAStartAtLogin() {
        #expect(!event(AEEventID(kAEReopenApplication), property: atLogin).isLoginStart)
        #expect(!event(AEEventID(kAEOpenDocuments), property: atLogin).isLoginStart)
        #expect(!event(eventClass: AEEventClass(kAEInternetSuite), property: atLogin).isLoginStart)
    }

    @Test func oneEventDuringTheLaunchIsEnough() {
        let login = event(property: atLogin)
        #expect(LaunchEvent.isLoginStart([nil, login]))
        #expect(LaunchEvent.isLoginStart([login, nil]))
        #expect(LaunchEvent.isLoginStart([login, login]))
    }

    @Test func inDoubtItIsNotAStartAtLogin() {
        let login = event(property: atLogin)
        #expect(!LaunchEvent.isLoginStart([]))
        #expect(!LaunchEvent.isLoginStart([nil, nil]))
        #expect(!LaunchEvent.isLoginStart([login, event()]))
        #expect(!LaunchEvent.isLoginStart([event(), login]))
    }

    @Test func describesOnlyCodes() {
        #expect(event().description == "aevt/oapp property none parameters []")
        #expect(event(property: atLogin).description == "aevt/oapp property lgit parameters [prdt]")
        let text = NSAppleEventDescriptor(string: "private")
        #expect(!event(property: text).description.contains("private"))
        #expect(LaunchEvent.text(1) == "0x1")
    }
}
