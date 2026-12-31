import Foundation

/// Invented students, so the lesson can be heard, and tested, without a piano. Their notes arrive one key at a time like anyone's.
public struct MadeUpStudent: Identifiable, Sendable {
    public var id: String
    public var name: String
    public var note: String
    public var takes: [[HeardNote]]
    public init(id: String, name: String, note: String, takes: [[HeardNote]]) { self.id = id; self.name = name; self.note = note; self.takes = takes }

    /// Four-note chords, one to a beat. `off` is how far each lands from its beat, in seconds.
    static func chords(_ chords: [[Int]], beat: Double, off: [Double], top: Int = 82, low: Int = 60) -> [HeardNote] {
        var chance = Chance(seed: UInt64(chords.count * 7 + top))
        func start(_ i: Int) -> Double { Double(i) * beat + (i < off.count ? off[i] : 0) }
        return chords.indices.flatMap { i -> [HeardNote] in
            let end = i + 1 < chords.count ? start(i + 1) : start(i) + beat * 1.7
            return chords[i].enumerated().map { j, pitch in
                HeardNote(pitch: pitch, start: start(i) + 0.01 + chance.next() * 0.014, end: end - 0.03 + chance.next() * 0.02,
                          loudness: (j == chords[i].count - 1 ? top : low) + Int(chance.next() * 6))
            }
        }
    }
    private static let pop = [[48, 60, 64, 67], [47, 59, 62, 67], [45, 57, 60, 64], [41, 57, 60, 65]]
    private static let hymn = [[41, 60, 65, 69], [43, 59, 62, 67], [45, 60, 64, 69], [43, 59, 62, 71], [48, 60, 64, 72]]
    private static func rounds(_ count: Int, _ off: [Double]) -> [HeardNote] {
        chords(Array(repeating: pop, count: count).flatMap { $0 }, beat: 0.66, off: Array(repeating: off, count: count).flatMap { $0 })
    }
    public static let all: [MadeUpStudent] = [
        .init(id: "late", name: "Four chords, one of them late", note: "No score. It works out what was meant.",
              takes: [chords(pop, beat: 0.66, off: [0, 0, 0.18, 0]), chords(pop, beat: 0.66, off: [0, 0, 0.105, 0]), chords(pop, beat: 0.66, off: [0, 0.01, 0.012, 0])]),
        .init(id: "round", name: "Chords going round, then together", note: "It hears the pattern, then offers to join in.",
              takes: [rounds(2, [0, 0, 0.12, 0]), rounds(2, [0, 0.005, 0, 0.01])]),
        .init(id: "wait", name: "A long wait before the ending", note: "Mistake or expression? It asks.",
              takes: [chords(hymn, beat: 0.72, off: [0, 0.01, 0, 0, 0.24]), chords(hymn, beat: 0.72, off: [0, 0, 0.01, 0, 0.38])]),
        .init(id: "buried", name: "Chords that bury the tune", note: "Every note right, and still not music.",
              takes: [chords(hymn, beat: 0.74, off: [0, 0.01, 0, 0.01, 0], top: 50, low: 72), chords(hymn, beat: 0.74, off: [0, 0, 0.01, 0, 0.01], top: 88, low: 56)]),
    ]

    /// Someone playing a tune from the page, with chosen troubles. Keys are places in the melody; pauses are in beats.
    public static func play(_ tune: Tune, upTo last: Int? = nil, pauses: [Int: Double] = [:], wrong: [Int: Int] = [:], unevenness: Double = 0.012, seed: UInt64 = 3) -> [HeardNote] {
        var chance = Chance(seed: seed), time = 0.0
        return tune.melody.prefix((last ?? tune.melody.count - 1) + 1).enumerated().map { i, note in
            time += (pauses[i] ?? 0) * tune.secondsPerBeat
            let start = max(0, time + (chance.next() + chance.next() - 1) * 2 * unevenness), length = note.length * tune.secondsPerBeat
            time += length
            return HeardNote(pitch: wrong[i] ?? note.pitch, start: start, end: start + length * 0.88, loudness: 68 + Int(chance.next() * 10))
        }
    }
    /// The same playing as key presses and releases, starting at `time`.
    public static func events(for notes: [HeardNote], from time: Double) -> [NoteEvent] {
        var events: [NoteEvent] = []
        for note in notes {
            events.append(.noteOn(key: 5000 + note.pitch, pitch: note.pitch, loudness: note.loudness, time: time + note.start))
            events.append(.noteOff(key: 5000 + note.pitch, time: time + note.end))
        }
        // A key that is struck again must be let go first.
        return events.enumerated().sorted { a, b in
            if a.element.time != b.element.time { return a.element.time < b.element.time }
            if case .noteOff = a.element, case .noteOn = b.element { return true }
            if case .noteOn = a.element, case .noteOff = b.element { return false }
            return a.offset < b.offset
        }.map(\.element)
    }
}

/// Repeatable chance, 0..<1.
struct Chance {
    private var state: UInt64
    init(seed: UInt64) { state = seed &* 0x9E3779B97F4A7C15 | 1 }
    mutating func next() -> Double {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return Double(state >> 11) / Double(1 << 53)
    }
}
