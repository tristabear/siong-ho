import Foundation

/// A saved project. Replaces the web app's Supabase `projects` table: it
/// lives on this device only (no login), in its own folder with the audio
/// next to it so captions stay playable.
public struct Project: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    /// The list label; renaming changes only this.
    public var name: String
    /// The original video's file name, used for exports.
    public var fileName: String
    public var createdAt: Date
    public var updatedAt: Date
    public var maxCharsPerLine: Int
    public var doc: CaptionDoc
    public var transcript: Transcript?

    public init(id: UUID = UUID(), name: String, fileName: String, maxCharsPerLine: Int,
                doc: CaptionDoc, transcript: Transcript?, now: Date = Date()) {
        self.id = id
        self.name = name
        self.fileName = fileName
        self.createdAt = now
        self.updatedAt = now
        self.maxCharsPerLine = maxCharsPerLine
        self.doc = doc
        self.transcript = transcript
    }

    /// A short preview of what the video says, for the project list.
    public var preview: String { CaptionEditing.deriveTitle(doc) }
}

public final class ProjectStore: @unchecked Sendable {
    public let root: URL
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    public init(root: URL) {
        self.root = root
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    public static func applicationSupport() -> ProjectStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return ProjectStore(root: base.appendingPathComponent("Projects", isDirectory: true))
    }

    public func folder(for id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    public func audioURL(for id: UUID) -> URL? {
        let url = folder(for: id).appendingPathComponent("audio.m4a")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// A scratch folder for a run in progress; becomes the project's
    /// folder once it finishes.
    public func makeWorkFolder() throws -> URL {
        let url = root.appendingPathComponent("work-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Saves a finished run as a new project, moving its work folder (and
    /// the audio in it) into place.
    public func create(_ project: Project, workFolder: URL) throws {
        try FileManager.default.moveItem(at: workFolder, to: folder(for: project.id))
        try save(project)
    }

    public func save(_ project: Project) throws {
        let dir = folder(for: project.id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try encoder.encode(project).write(to: dir.appendingPathComponent("project.json"), options: .atomic)
    }

    public func load(_ id: UUID) throws -> Project {
        try decoder.decode(Project.self, from: Data(contentsOf: folder(for: id).appendingPathComponent("project.json")))
    }

    /// Newest first. Unreadable folders and leftover work folders are skipped.
    public func list() -> [Project] {
        let items = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return items.compactMap { url in
            guard let id = UUID(uuidString: url.lastPathComponent) else { return nil }
            return try? load(id)
        }.sorted { $0.updatedAt > $1.updatedAt }
    }

    public func delete(_ id: UUID) throws {
        try FileManager.default.removeItem(at: folder(for: id))
    }

    /// Work folders from runs that never finished (the app was closed).
    public func removeLeftoverWorkFolders() {
        let items = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        for url in items where url.lastPathComponent.hasPrefix("work-") {
            try? FileManager.default.removeItem(at: url)
        }
    }
}

/// The user's glossary, on this device. Replaces Supabase's
/// `glossary_entries`.
public final class GlossaryStore: @unchecked Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public static func applicationSupport() -> GlossaryStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return GlossaryStore(url: base.appendingPathComponent("glossary.json"))
    }

    public func load() -> [GlossaryEntry] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([GlossaryEntry].self, from: data)) ?? []
    }

    public func save(_ entries: [GlossaryEntry]) throws {
        try JSONEncoder().encode(entries).write(to: url, options: .atomic)
    }

    public enum AddError: LocalizedError, Equatable {
        case emptyRight, duplicate
        public var errorDescription: String? {
            switch self {
            case .emptyRight: return "請輸入正確字詞。"
            case .duplicate: return "這個字詞已經存在。"
            }
        }
    }

    /// Adds an entry the way the web app's API did: an empty misspelling
    /// means "hint only" (stored as right -> right), and each misspelling
    /// can appear once.
    public func add(wrong: String, right: String, to entries: [GlossaryEntry]) throws -> [GlossaryEntry] {
        let r = right.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !r.isEmpty else { throw AddError.emptyRight }
        let w = wrong.trimmingCharacters(in: .whitespacesAndNewlines)
        let source = w.isEmpty ? r : w
        if entries.contains(where: { $0.wrong == source }) { throw AddError.duplicate }
        return (entries + [GlossaryEntry(wrong: source, right: r)]).sorted { codePointLess($0.wrong, $1.wrong) }
    }
}
