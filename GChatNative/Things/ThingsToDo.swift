import Foundation

/// Selected text and what the page says about its message.
struct ChatSelection: Equatable {
    var text: String
    /// "space/<id>" or "dm/<id>"
    var groupID: String?
    var threadID: String?
    var messageID: String?
    var spaceName: String?
    var sender: String?
}

/// A to-do for the Things app, made from selected text.
struct ThingsToDo: Equatable {
    static let maximumTitleLength = 70
    /// The longest notes that Things accepts.
    static let maximumNotesLength = 10_000

    let title: String
    let notes: String

    /// - Parameter page: The address of the window, used if the message is unknown.
    init(selection: ChatSelection, page: URL?) {
        title = Self.title(for: selection)
        let link = Self.link(for: selection) ?? (page ?? GoogleHosts.chatURL).absoluteString
        notes = Self.notes(text: selection.text, link: link)
    }

    /// Opens Quick Entry, where the user checks and saves the to-do.
    var url: URL {
        URL(string: "things:///add?title=\(Self.encode(title))&notes=\(Self.encode(notes))"
            + "&show-quick-entry=true")!
    }

    private static func title(for selection: ChatSelection) -> String {
        let isDirectMessage = selection.groupID?.hasPrefix("dm/") == true
        let source = [isDirectMessage ? nil : selection.spaceName, selection.sender]
            .compactMap { $0.map(collapsed) }.filter { !$0.isEmpty }.joined(separator: " / ")
        let parts = [source, collapsed(selection.text)].filter { !$0.isEmpty }
        let title = "Chat: " + parts.joined(separator: " - ")

        // A Character is what people see as one, so an emoji counts once.
        guard title.count > maximumTitleLength else { return title }
        return title.prefix(maximumTitleLength).trimmingCharacters(in: .whitespaces) + "..."
    }

    /// The address that Google Chat uses for "Copy link".
    private static func link(for selection: ChatSelection) -> String? {
        guard let group = selection.groupID?.split(separator: "/", maxSplits: 1), group.count == 2,
              let thread = selection.threadID, !thread.isEmpty
        else { return nil }
        let kind: String
        switch group[0] {
        case "space": kind = "room"
        case "dm": kind = "dm"
        default: return nil
        }
        let ids = [String(group[1]), thread, selection.messageID ?? ""].filter { !$0.isEmpty }
        return GoogleHosts.chatURL.absoluteString + ([kind] + ids.map(encode)).joined(separator: "/")
    }

    private static func notes(text: String, link: String) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return link }
        let separator = "\n\n"
        let available = maximumNotesLength - link.utf16.count - separator.utf16.count
        return shortened(text, to: max(available, 1)) + separator + link
    }

    /// Counts UTF-16 units, the strictest way to count characters.
    static func shortened(_ text: String, to limit: Int) -> String {
        guard text.utf16.count > limit else { return text }
        var end = text.startIndex
        var length = 0
        while end < text.endIndex {
            let size = text[end].utf16.count
            guard length + size < limit else { break }
            length += size
            end = text.index(after: end)
        }
        return text[..<end] + "…"
    }

    private static func collapsed(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Encodes everything that has a meaning in an address.
    private static func encode(_ text: String) -> String {
        let allowed = CharacterSet(
            charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()"
        )
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }
}
