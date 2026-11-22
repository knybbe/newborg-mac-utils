import Foundation

public enum StoreError: Error, Equatable, Sendable {
    case corrupt(String)
}

/// Atomic Codable file store. Every save writes a temp file and renames it over the live file,
/// after copying the previous live file to `<name>.bak` as the last known good version.
/// A corrupt live file is never overwritten silently: `load()` throws and the caller decides.
public final class JSONFileStore<T: Codable> {
    public let url: URL
    public var backupURL: URL { url.appendingPathExtension("bak") }
    private let validate: (T) throws -> Void
    private let decode: (Data) throws -> T

    public init(url: URL, decode: ((Data) throws -> T)? = nil, validate: @escaping (T) throws -> Void = { _ in }) {
        self.url = url
        self.validate = validate
        self.decode = decode ?? { try JSONDecoder().decode(T.self, from: $0) }
    }

    public static func supportDirectory(fileManager: FileManager = .default) -> URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Newborg Mac Utils", isDirectory: true)
    }

    /// nil when no file exists yet.
    public func load() throws -> T? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try read(url)
    }

    public func loadLastKnownGood() throws -> T? {
        guard FileManager.default.fileExists(atPath: backupURL.path) else { return nil }
        return try read(backupURL)
    }

    private func read(_ u: URL) throws -> T {
        do {
            let value = try decode(Data(contentsOf: u))
            try validate(value)
            return value
        } catch {
            throw StoreError.corrupt((error as? LocalizedError)?.errorDescription ?? "\(error)")
        }
    }

    public func save(_ value: T, encoder: JSONEncoder? = nil) throws {
        try validate(value)
        let enc = encoder ?? {
            let e = JSONEncoder()
            e.outputFormatting = [.prettyPrinted, .sortedKeys]
            return e
        }()
        let data = try enc.encode(value)
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Only a live file that still parses becomes the last known good backup.
        if fm.fileExists(atPath: url.path), (try? read(url)) != nil {
            try? fm.removeItem(at: backupURL)
            try fm.copyItem(at: url, to: backupURL)
        }
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        try data.write(to: tmp, options: .atomic)
        if fm.fileExists(atPath: url.path) {
            _ = try fm.replaceItemAt(url, withItemAt: tmp)
        } else {
            try fm.moveItem(at: tmp, to: url)
        }
    }
}
