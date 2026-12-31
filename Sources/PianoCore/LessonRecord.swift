import Foundation

/// One lesson as it happened: each take beside what was said about it, in order. The take after a remark shows whether it helped.
public struct LessonRecord: Codable, Identifiable, Sendable {
    public struct Entry: Codable, Sendable {
        public var date: Date
        public var take: Take
        public var tune: String?
        public var said: String?
        public var finding: Finding?
        public var wasFixed: Bool
        public var withheld: [Reply.Withheld]
    }
    public var id = UUID()
    public var started = Date()
    public var entries: [Entry] = []
    public init() {}
    public mutating func add(_ take: Take, tune: Tune?, reply: Reply?, at date: Date = Date()) {
        entries.append(Entry(date: date, take: take, tune: tune?.id, said: reply?.say, finding: reply?.said ?? reply?.hunch, wasFixed: reply?.isFixed ?? false, withheld: reply?.withheld ?? []))
    }
}

extension Workspace {
    public var lessonsURL: URL { root.appendingPathComponent("Lessons", isDirectory: true) }
    /// Rewrites one small file for the lesson. Playing stays on this Mac.
    public func save(_ lesson: LessonRecord) throws {
        guard !lesson.entries.isEmpty else { return }
        try FileManager.default.createDirectory(at: lessonsURL, withIntermediateDirectories: true)
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601; encoder.outputFormatting = [.sortedKeys]
        let day = ISO8601DateFormatter().string(from: lesson.started).prefix(10)
        try encoder.encode(lesson).write(to: lessonsURL.appendingPathComponent("\(day)-\(lesson.id.uuidString.prefix(8)).json"), options: .atomic)
    }
}
