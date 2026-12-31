import Foundation

/// One note the player made, in seconds. Nothing here is specific to MIDI: a microphone model can produce the same thing.
/// (`Note` is the written counterpart, in beats.)
public struct HeardNote: Codable, Equatable, Identifiable, Sendable {
    /// Position in its take, counted from 0. A corrected note points back to this.
    public var id: Int
    public var pitch: Int
    public var start: Double
    public var end: Double
    /// MIDI's scale, 1...127. A source that can't hear loudness sends `HeardNote.unknownLoudness` and says so in `NoteSource.cannotHear`.
    public var loudness: Int
    /// How sure the source is that this note happened, 0...1. MIDI is always 1.
    public var certainty: Double
    public static let unknownLoudness = 64
    public init(id: Int = 0, pitch: Int, start: Double, end: Double, loudness: Int = HeardNote.unknownLoudness, certainty: Double = 1) {
        self.id = id; self.pitch = pitch; self.start = start; self.end = end; self.loudness = loudness; self.certainty = certainty
    }
}

/// Where notes come from, and what it can't hear. The teacher never comments on something its source can't hear.
public struct NoteSource: Codable, Equatable, Sendable {
    public enum Sense: String, Codable, Sendable, CaseIterable { case loudness, release, pedal }
    public var name: String
    public var cannotHear: Set<Sense>
    public init(name: String, cannotHear: Set<Sense> = []) { self.name = name; self.cannotHear = cannotHear }
    public static let midi = NoteSource(name: "MIDI keyboard")
}

/// What a live source reports, as it happens.
/// `time` is in seconds on a clock that never jumps, taken from the event's own timestamp and not from when the handler ran.
public enum NoteEvent: Equatable, Sendable {
    public enum Pedal: String, Codable, Sendable { case sustain, sostenuto, soft }
    /// `key` pairs a note with its release. For MIDI, `channel * 128 + pitch`.
    case noteOn(key: Int, pitch: Int, loudness: Int, certainty: Double = 1, time: Double)
    case noteOff(key: Int, time: Double)
    case pedal(Pedal, down: Bool, time: Double)
    /// The source went away (cable pulled, microphone lost), so anything still held ends here.
    case lost(time: Double)
    public var time: Double {
        switch self {
        case .noteOn(_, _, _, _, let time), .noteOff(_, let time), .pedal(_, _, let time), .lost(let time): return time
        }
    }
}

/// A live source of notes. `onEvent` may be called on any thread, in time order.
public protocol NoteInput: AnyObject {
    var source: NoteSource { get }
    var onEvent: (@Sendable (NoteEvent) -> Void)? { get set }
}

/// Everything played between two silences. Note times count from the first note.
public struct Take: Codable, Equatable, Sendable {
    public struct PedalPress: Codable, Equatable, Sendable {
        public var pedal: NoteEvent.Pedal
        public var start: Double
        public var end: Double
        public init(pedal: NoteEvent.Pedal, start: Double, end: Double) { self.pedal = pedal; self.start = start; self.end = end }
    }
    public var notes: [HeardNote]
    public var pedals: [PedalPress]
    public var source: NoteSource
    /// When the first note sounded, on the source's clock.
    public var startedAt: Double
    public init(notes: [HeardNote], pedals: [PedalPress] = [], source: NoteSource = .midi, startedAt: Double = 0) {
        self.notes = notes.enumerated().map { var note = $0.element; note.id = $0.offset; return note }
        self.pedals = pedals; self.source = source; self.startedAt = startedAt
    }
}

/// Turns live events into takes, and knows how long this player's "I've finished" silence is.
public struct TakeRecorder: Sendable {
    private struct Open: Sendable { var note: HeardNote; var isHeld: Bool }
    public let source: NoteSource
    private var notes: [Open] = []
    private var held: [Int: Int] = [:]
    private var pedals: [Take.PedalPress] = []
    private var pedalsDown: [NoteEvent.Pedal: Double] = [:]
    private var lastEvent = 0.0

    public init(source: NoteSource) { self.source = source }
    public var isEmpty: Bool { notes.isEmpty }
    public var isHolding: Bool { !held.isEmpty }

    public mutating func hear(_ event: NoteEvent) {
        lastEvent = max(lastEvent, event.time)
        switch event {
        case let .noteOn(key, pitch, loudness, certainty, time):
            release(key, at: time)
            held[key] = notes.count
            notes.append(Open(note: HeardNote(id: notes.count, pitch: pitch, start: time, end: time, loudness: loudness, certainty: certainty), isHeld: true))
        case let .noteOff(key, time): release(key, at: time)
        case let .pedal(pedal, down, time):
            if down { if pedalsDown[pedal] == nil { pedalsDown[pedal] = time } }
            else if let start = pedalsDown.removeValue(forKey: pedal) { pedals.append(.init(pedal: pedal, start: start, end: time)) }
        case let .lost(time):
            for key in Array(held.keys) { release(key, at: time) }
            for (pedal, start) in pedalsDown { pedals.append(.init(pedal: pedal, start: start, end: time)) }
            pedalsDown = [:]
        }
    }

    /// When the take is over if nothing more is played. Nil while a key is down or before anything is played.
    /// Without a tune it waits about two of the player's own beats. With one it waits longer, because hunting for a note isn't the end.
    public func endsAt(following tune: Bool = false, reachedEnd: Bool = false) -> Double? {
        guard !notes.isEmpty, held.isEmpty else { return nil }
        let quietSince = notes.map(\.note.end).max() ?? lastEvent
        if tune { return quietSince + (reachedEnd ? 1.3 : 3) }
        let starts = notes.map(\.note.start)
        let gaps = zip(starts.dropFirst(), starts).map { $0 - $1 }.filter { $0 > 0.1 }.sorted()
        let beat = gaps.isEmpty ? 0.6 : gaps[gaps.count / 2]
        return quietSince + min(2.6, max(1.1, beat * 2))
    }

    /// The take so far, for questions asked while playing. Held notes are treated as ending at `time`.
    public func soFar(at time: Double) -> Take {
        guard let first = notes.first?.note.start else { return Take(notes: [], source: source, startedAt: time) }
        let heard = notes.map { open -> HeardNote in
            var note = open.note
            if open.isHeld { note.end = max(time, note.start + 0.03) }
            note.start -= first; note.end -= first
            return note
        }
        let presses = pedals + pedalsDown.map { .init(pedal: $0.key, start: $0.value, end: max(time, $0.value)) }
        let during = presses.filter { $0.end >= first }.map { Take.PedalPress(pedal: $0.pedal, start: $0.start - first, end: $0.end - first) }
        return Take(notes: heard, pedals: during.sorted { $0.start < $1.start }, source: source, startedAt: first)
    }

    /// Ends the take and starts listening for the next. A pedal that is still down carries over.
    public mutating func finish(at time: Double) -> Take {
        let take = soFar(at: time)
        notes = []; held = [:]; pedals = []
        return take
    }

    private mutating func release(_ key: Int, at time: Double) {
        guard let i = held.removeValue(forKey: key) else { return }
        notes[i].note.end = max(time, notes[i].note.start + 0.03); notes[i].isHeld = false
    }
}
