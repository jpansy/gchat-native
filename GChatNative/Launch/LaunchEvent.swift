import Carbon
import Foundation

/// The Apple event that macOS sends to an app when it opens it.
struct LaunchEvent: Equatable {
    let eventClass: FourCharCode
    let eventID: FourCharCode
    /// Says why the app was opened. A normal start has none.
    let property: FourCharCode?
    /// The names of all parameters, to see in the log how starts differ.
    let parameters: [FourCharCode]

    /// Whether macOS opened the app because the user logged in.
    var isLoginStart: Bool {
        eventClass == FourCharCode(kCoreEventClass)
            && eventID == FourCharCode(kAEOpenApplication)
            && property == FourCharCode(keyAELaunchedAsLogInItem)
    }

    /// The event can be missing at one point of the launch. If it is missing at
    /// all of them, or if they disagree, this is not a start at login.
    static func isLoginStart(_ events: [LaunchEvent?]) -> Bool {
        let present = events.compactMap { $0 }
        return !present.isEmpty && present.allSatisfy(\.isLoginStart)
    }
}

extension LaunchEvent {
    init(_ event: NSAppleEventDescriptor) {
        eventClass = event.eventClass
        eventID = event.eventID
        let value = event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))
        property = value.map { $0.enumCodeValue != 0 ? $0.enumCodeValue : $0.typeCodeValue }
        parameters = event.numberOfItems > 0
            ? (1...event.numberOfItems).map { event.keywordForDescriptor(at: $0) }
            : []
    }

    /// The event that is being handled right now.
    @MainActor static var current: LaunchEvent? {
        NSAppleEventManager.shared().currentAppleEvent.map(LaunchEvent.init)
    }
}

extension LaunchEvent: CustomStringConvertible {
    /// Contains only codes, never the content of a parameter.
    var description: String {
        let names = parameters.map(Self.text).joined(separator: ",")
        return "\(Self.text(eventClass))/\(Self.text(eventID)) "
            + "property \(property.map(Self.text) ?? "none") parameters [\(names)]"
    }

    static func text(_ code: FourCharCode) -> String {
        let bytes = withUnsafeBytes(of: code.bigEndian, Array.init)
        guard bytes.allSatisfy({ (0x20...0x7E).contains($0) }) else {
            return "0x" + String(code, radix: 16)
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}
