import Foundation
// Placeholder until the listening brain lands.
public struct Teacher: Sendable {
    public init() {}
    public static func read(_ take: Take, tune: Tune? = nil) -> Reading { Reading(take: take, events: [], pulse: nil, pulseEvents: [], loop: nil, rounds: 0, findings: [], canJudgeTouch: true, tune: tune, accuracy: nil, matches: []) }
    public mutating func hear(_ take: Take) -> Reply { Reply(say: "I heard you.", reading: Self.read(take)) }
    public mutating func hear(_ take: Take, tune: Tune) -> Reply { Reply(say: "I heard the tune.", reading: Self.read(take, tune: tune)) }
    public mutating func answer(meantIt: Bool) -> Reply { Reply(say: "Good.") }
    public mutating func workOn(_ finding: Finding, in reading: Reading) -> Reply { Reply(say: finding.say, reading: reading) }
}
public struct Accompanist: Sendable {
    public struct Cue: Sendable { public var pitch: Int, wait: Double, length: Double, loudness: Int }
    public struct Step: Sendable { public var now: [Cue], soon: [Cue], secondsPerBeat: Double, tuneNote: Int?, isInPlace: Bool }
    public var secondsPerBeat: Double
    public init(tune: Tune, secondsPerBeat: Double) { self.secondsPerBeat = secondsPerBeat }
    public init?(over reading: Reading) { return nil }
    public mutating func hear(_ pitches: [Int], at time: Double) -> Step { Step(now: [], soon: [], secondsPerBeat: secondsPerBeat, tuneNote: nil, isInPlace: false) }
}
public enum Questions {
    public struct Answer: Sendable { public var say: String; public var demonstration: Demonstration? }
    public static func answer(_ question: String, about reading: Reading?, tune: Tune?, bar: Int?) -> Answer? { nil }
}
extension Tune {
    private static func line(_ text: String, _ per: Double) -> [TuneNote] {
        var beat = 0.0; let steps: [Character: Int] = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11]
        return text.split(whereSeparator: { $0 == " " || $0 == "|" }).map { token in
            let p = token.split(separator: ":"), name = Array(p[0]), length = p.count > 1 ? Double(p[1])! : 1
            defer { beat += length }
            return TuneNote(pitch: steps[name[0]]! + (name.count == 3 ? 1 : 0) + 12 * (Int(String(name.last!))! + 1), beat: beat, length: length, bar: Int(beat / per))
        }
    }
    public static let odeToJoy = Tune(id: "ode", name: "Ode to Joy", composer: "Beethoven", beatsPerBar: 4, secondsPerBeat: 0.56, melody: line("E4 E4 F4 G4 | G4 F4 E4 D4 | C4 C4 D4 E4 | E4:1.5 D4:0.5 D4:2 | E4 E4 F4 G4 | G4 F4 E4 D4 | C4 C4 D4 E4 | D4:1.5 C4:0.5 C4:2 | D4 D4 E4 C4 | D4 E4:0.5 F4:0.5 E4 C4 | D4 E4:0.5 F4:0.5 E4 D4 | C4 D4 G3:2 | E4 E4 F4 G4 | G4 F4 E4 D4 | C4 C4 D4 E4 | D4:1.5 C4:0.5 C4:2", 4))
    public static let minuetInG = Tune(id: "minuet", name: "Minuet in G", composer: "Petzold", beatsPerBar: 3, sharps: 1, secondsPerBeat: 0.52, melody: line("D5 G4:0.5 A4:0.5 B4:0.5 C5:0.5 | D5 G4 G4 | E5 C5:0.5 D5:0.5 E5:0.5 F#5:0.5 | G5 G4 G4 | C5 D5:0.5 C5:0.5 B4:0.5 A4:0.5 | B4 C5:0.5 B4:0.5 A4:0.5 G4:0.5 | F#4 G4:0.5 A4:0.5 B4:0.5 G4:0.5 | A4:3", 3))
    public func demonstration() -> Demonstration { Demonstration(title: name, notes: melody.enumerated().map { PlayedNote(pitch: $1.pitch, start: $1.beat * secondsPerBeat, end: ($1.beat + $1.length) * secondsPerBeat, loudness: 76, part: .teacher, tuneNote: $0) }) }
}
