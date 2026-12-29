import Foundation

/// A to-do for the Things app, made from selected text.
struct ThingsToDo: Equatable {
    /// The longest texts that Things accepts.
    static let maximumTitleLength = 4_000
    static let maximumNotesLength = 10_000

    let title: String
    let notes: String

    /// Returns nil if there is no text.
    init?(selection: String, page: URL?) {
        let lines = selection.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard let first = lines.firstIndex(where: { !$0.isEmpty }) else { return nil }

        title = Self.shortened(lines[first], to: Self.maximumTitleLength)
        let link = Self.link(to: page).absoluteString
        let rest = lines[(first + 1)...].joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let separator = "\n\n"
        let available = Self.maximumNotesLength - link.utf16.count - separator.utf16.count
        notes = rest.isEmpty ? link : Self.shortened(rest, to: available) + separator + link
    }

    /// Opens Quick Entry, where the user checks and saves the to-do.
    var url: URL {
        // Encodes everything else, including "&", "+" and "#".
        let allowed = CharacterSet(
            charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
        )
        func encode(_ text: String) -> String {
            text.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        }
        return URL(
            string: "things:///add?title=\(encode(title))&notes=\(encode(notes))&show-quick-entry=true"
        )!
    }

    /// The address of the open conversation, or of Google Chat if there is none.
    static func link(to page: URL?) -> URL {
        guard let page, GoogleHosts.isChat(page), page.pathComponents.count > 1,
              var components = URLComponents(url: page, resolvingAgainstBaseURL: false)
        else { return GoogleHosts.chatURL }
        components.query = nil
        components.fragment = nil
        guard let url = components.url, url.absoluteString.utf16.count <= 1_000 else {
            return GoogleHosts.chatURL
        }
        return url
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
}
