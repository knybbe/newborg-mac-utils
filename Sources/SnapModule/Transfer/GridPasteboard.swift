import AppKit

/// Where Copy Grid / Paste Grid read and write their text. Injectable so tests never touch the
/// user's clipboard.
@MainActor
public protocol GridPasteboard: AnyObject {
    func readText() -> String?
    @discardableResult func writeText(_ text: String) -> Bool
}

/// An `NSPasteboard` (the general one by default), plain UTF-8 text (`public.utf8-plain-text`).
@MainActor
public final class SystemGridPasteboard: GridPasteboard {
    public let pasteboard: NSPasteboard

    public init(_ pasteboard: NSPasteboard? = nil) {
        self.pasteboard = pasteboard ?? NSPasteboard.general
    }

    public func readText() -> String? { pasteboard.string(forType: .string) }

    @discardableResult
    public func writeText(_ text: String) -> Bool {
        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string)
    }
}

/// In-memory clipboard for unit tests and previews.
@MainActor
public final class InMemoryGridPasteboard: GridPasteboard {
    public var text: String?
    public private(set) var writes = 0

    public init(text: String? = nil) { self.text = text }

    public func readText() -> String? { text }

    @discardableResult
    public func writeText(_ text: String) -> Bool {
        self.text = text
        writes += 1
        return true
    }
}
