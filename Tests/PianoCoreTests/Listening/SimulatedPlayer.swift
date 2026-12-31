import Foundation
@testable import PianoCore

/// A made-up player with chosen troubles. Seeded, so every run hears the same playing.
struct SimulatedPlayer {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func random() -> Double { // SplitMix64
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
    }
    mutating func random(_ range: ClosedRange<Double>) -> Double { range.lowerBound + random() * (range.upperBound - range.lowerBound) }
    mutating func random(_ range: ClosedRange<Int>) -> Int { range.lowerBound + Int(random() * Double(range.count)) }
    /// Seconds off the beat, normally distributed.
    mutating func slack(_ deviation: Double) -> Double { deviation * (-2 * log(random() + 1e-12)).squareRoot() * cos(2 * .pi * random()) }

    static let pop = [[48, 60, 64, 67], [47, 59, 62, 67], [45, 57, 60, 64], [41, 57, 60, 65]]
    static let amen = [[41, 60, 65, 69], [43, 59, 62, 67], [45, 60, 64, 69], [43, 59, 62, 71], [48, 60, 64, 72]]
    static let sixNotes = [[60], [62], [64], [65], [67], [64]]

    /// Plays one event a beat. `off` moves single events, in seconds.
    mutating func play(_ events: [[Int]], beat: Double = 0.66, uneven: Double = 0, off: [Int: Double] = [:], drift: Double = 0, top: Int = 82, rest: Int = 60) -> Take {
        var time = 0.0
        let times = events.indices.map { i -> Double in
            defer { time += beat * pow(1 + drift, Double(i) / Double(events.count)) }
            return time + (off[i] ?? 0) + slack(uneven)
        }
        var notes: [HeardNote] = []
        for (i, pitches) in events.enumerated() {
            let end = (i + 1 < times.count ? times[i + 1] : times[i] + beat * 1.7) - 0.02
            for (j, pitch) in pitches.enumerated() {
                let start = times[i] + random(0...0.014)
                notes.append(HeardNote(pitch: pitch, start: start, end: max(start + 0.05, end), loudness: (j == pitches.count - 1 ? top : rest) + random(0...5)))
            }
        }
        let first = notes.map(\.start).min() ?? 0
        return Take(notes: notes.map { var note = $0; note.start -= first; note.end -= first; return note })
    }

    struct Troubles {
        var uneven = 0.012, beat: Double?
        /// Melody note to beats waited before it, wrong pitch played, or note gone back to.
        var pause: [Int: Double] = [:], wrong: [Int: Int] = [:], back: [Int: Int] = [:]
        /// Hits the note above, then fixes it.
        var slip: Int?
        /// How long quick notes last, against what's written.
        var quickNotes = 1.0
        var range: ClosedRange<Int>?
    }
    /// Also returns which melody note each played note was meant to be. Nil for a slip.
    mutating func play(_ tune: Tune, _ troubles: Troubles = Troubles()) -> (take: Take, meant: [Int?]) {
        let range = troubles.range ?? 0...tune.melody.count - 1, beat = troubles.beat ?? tune.secondsPerBeat
        var notes: [HeardNote] = [], meant: [Int?] = [], time = 0.0, done = Set<Int>(), i = range.lowerBound
        func strike(_ pitch: Int, _ length: Double, _ slack: Double) {
            let start = max((notes.last?.start ?? -1) + 0.03, time + slack)
            if let last = notes.indices.last { notes[last].end = min(notes[last].end, start - 0.012) }
            notes.append(HeardNote(pitch: pitch, start: start, end: start + length, loudness: 70 + pitch % 8))
        }
        while i <= range.upperBound {
            let note = tune.melody[i], length = note.length * beat * (note.length < 1 ? troubles.quickNotes : 1), isFirstTime = done.insert(i).inserted
            if isFirstTime { time += (troubles.pause[i] ?? 0) * beat }
            if isFirstTime, troubles.slip == i { strike(note.pitch + 2, 0.1, slack(troubles.uneven)); meant.append(nil); time += 0.2 }
            strike(troubles.wrong[i] ?? note.pitch, length * 0.88, slack(troubles.uneven)); meant.append(i)
            time += length
            if isFirstTime, let to = troubles.back[i] { time += 0.9; i = to } else { i += 1 }
        }
        let first = notes[0].start
        return (Take(notes: notes.map { var note = $0; note.start -= first; note.end -= first; return note }), meant)
    }
}
