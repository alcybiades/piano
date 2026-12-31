import Foundation

/// Notes struck together. A pianist's fingers never land at the same instant, so this is the unit that has a time.
public struct Struck: Codable, Equatable, Sendable {
    public var time: Double
    /// Seconds between the first finger landing and the last.
    public var spread: Double
    /// Lowest first.
    public var notes: [HeardNote]
    /// Such as "A minor seven", when the notes make a chord the teacher can name.
    public var chord: String?
    public var top: HeardNote { notes[notes.count - 1] }
}

/// The beat the player was probably aiming for.
public struct Pulse: Codable, Equatable, Sendable {
    public var secondsPerBeat: Double
    /// Beats from each struck event to the next.
    public var steps: [Double]
    /// Seconds by which each step came out too long (positive) or too short.
    public var errors: [Double]
    public var confidence: Double
    public var bpm: Int { Int((60 / secondsPerBeat).rounded()) }
}

/// Something true about a take. Most findings are never said out loud.
public struct Finding: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case late, early, pause, jump, stretch, speeding, slowing, uneven, buried, ragged, wrong, slip
        /// Only against a known tune: broke off and went back, rushed or dragged quick notes, uneven pairs.
        case brokeOff, runs, drag, limp
    }
    /// Unique within its reading.
    public internal(set) var id = 0
    public var kind: Kind
    /// Index into `Reading.events`. In chords that go round, the position within the round.
    public var event: Int?
    /// Index into `Tune.melody`, and its bar counted from 0.
    public var tuneNote: Int?
    public var bar: Int?
    /// How big it is, as a share of a beat for timing. Comparable only within one kind.
    public var amount: Double
    /// Below 0.4 it isn't worth a word.
    public var severity: Double
    public var confidence: Double
    /// Such as "the third chord" or "bar 3, beat 2".
    public var place: String
    /// The sentence the teacher would say. Empty for things never worth saying.
    public var say: String
    /// What changes in the corrected version, such as "with the third chord on time".
    public var label: String
    /// The measurement behind it, such as "120 ms late against 91 beats a minute".
    public var evidence: String
    /// Why the teacher will always keep this to itself, if it will.
    public var quiet: String?
    /// Seconds late (positive) or early, for timing findings.
    var error: Double?
    /// It came back every time round, so there's no need to hear it again before speaking.
    var isHabit = false
    var correction = Correction.none
}

/// How to undo one finding and leave everything else as it was played.
enum Correction: Codable, Equatable, Sendable {
    struct Move: Codable, Equatable, Sendable { var event: Int; var by: Double; var andAfter: Bool }
    case none
    case move([Move])
    case retime(events: [Int], to: [Double])
    case liftTop
    case together(event: Int)
    case repitch(event: Int, to: Int)
    /// The bars around the problem, rebuilt from the tune in the player's own touch.
    case corner(slower: Double)
}

/// Accuracy against a known tune.
public struct Accuracy: Codable, Equatable, Sendable {
    public var right: Int
    /// Notes between the first and last place reached, so stopping early isn't counted as mistakes.
    public var of: Int
    public var notesInTune: Int
    /// Milliseconds a typical note is away from the player's own beat.
    public var steadiness: Int
    public var bpm: Int
    public var stops: Int
    public var wentBack: Int
    public var wrong: Int
    /// Bars counted from 1.
    public var fromBar: Int
    public var toBar: Int
    public var reachedEnd: Bool
}

/// Which printed note a played note turned out to be.
public struct Matched: Codable, Equatable, Sendable {
    /// Index of the played note.
    public var played: Int
    public var time: Double
    /// Index into `Tune.melody`, or nil for an extra note.
    public var tuneNote: Int?
    public var isRight: Bool
    /// The note they were on before leaving their place, if they went back or skipped ahead.
    public var jumpedFrom: Int?
}

/// Everything understood about one take.
public struct Reading: Codable, Equatable, Sendable {
    public var take: Take
    public var events: [Struck]
    public var pulse: Pulse?
    /// Indices into `events` that `pulse` is about.
    public var pulseEvents: [Int]
    /// Events in one round, if the phrase goes round and round.
    public var loop: Int?
    public var rounds: Int
    /// Most worth saying first.
    public var findings: [Finding]
    public var canJudgeTouch: Bool
    /// With a known tune only.
    public var tune: Tune?
    public var accuracy: Accuracy?
    public var matches: [Matched]
}

/// A note for the teacher to play, in seconds.
public struct PlayedNote: Codable, Equatable, Sendable {
    public enum Part: String, Codable, Sendable { case player, teacher }
    public var pitch: Int
    public var start: Double
    public var end: Double
    public var loudness: Int
    /// This is what differs from what the player did.
    public var changed: Bool
    public var part: Part
    /// Index into `Tune.melody`.
    public var tuneNote: Int?
    /// `HeardNote.id` of the note this came from, if the player made it.
    public var heard: Int?
    public init(pitch: Int, start: Double, end: Double, loudness: Int, changed: Bool = false, part: Part = .player, tuneNote: Int? = nil, heard: Int? = nil) {
        self.pitch = pitch; self.start = start; self.end = end; self.loudness = loudness
        self.changed = changed; self.part = part; self.tuneNote = tuneNote; self.heard = heard
    }
    public init(_ note: HeardNote) { self.init(pitch: note.pitch, start: note.start, end: note.end, loudness: note.loudness, heard: note.id) }
}

/// Something to hear, with a title ready for its button.
public struct Demonstration: Codable, Equatable, Sendable {
    public var title: String
    public var notes: [PlayedNote]
    public init(title: String, notes: [PlayedNote]) { self.title = title; self.notes = notes }
    /// For the existing playback engine, at one beat a second.
    public func score() -> Score {
        let first = notes.map(\.start).min() ?? 0
        return Score(title: title, bpm: 60, notes: notes.map {
            Note(pitch: $0.pitch, start: $0.start - first, duration: max(0.03, $0.end - $0.start), velocity: min(127, max(1, $0.loudness)), hand: $0.pitch < 60 ? "left" : "right")
        }, source: "Lesson")
    }
}

/// What the teacher does after a take: one sentence, and usually something to hear.
public struct Reply: Codable, Equatable, Sendable {
    public struct Withheld: Codable, Equatable, Sendable {
        public var finding: Finding
        public var why: String
    }
    public var say: String
    /// The one thing it spoke about.
    public var said: Finding?
    /// Something it isn't sure of, so it asked to hear the phrase again.
    public var hunch: Finding?
    /// It's asking whether that was on purpose. Offer "I meant it" and "It got away from me".
    public var asksIfMeant = false
    /// The thing they were working on is fixed.
    public var isFixed = false
    /// After a fix, the next thing worth working on, if they want one.
    public var next: Finding?
    public var demonstration: Demonstration?
    /// The whole take with only that thing changed, at the speed it was played. For drawing beside what they did.
    public var corrected: [PlayedNote]?
    /// Everything it noticed and kept to itself. For us, not for students.
    public var withheld: [Withheld] = []
    public var reading: Reading?
}
