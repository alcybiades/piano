import Foundation

/// Plays along. Notes that fall with one of the player's wait for them; notes in between use the speed they just played.
public struct Accompanist: Sendable {
    public struct Cue: Equatable, Sendable {
        public var pitch: Int
        public var loudness: Int
        /// Seconds from the note just heard.
        public var wait: Double
        /// In beats, so it can stretch if they slow down. Times `secondsPerBeat` for seconds.
        public var length: Double
    }
    public struct Response: Equatable, Sendable {
        /// Index into the tune's melody, when they're in place in one.
        public var tuneNote: Int?
        /// False for a wrong or extra note. The accompaniment then carries on as it was.
        public var isInPlace: Bool
        /// 1 for the next note. Anything else means they skipped or went back, so stop what's sounding.
        public var moved: Int
        public var secondsPerBeat: Double
        public var now: [Cue]
        /// Cancel these if the player gets to their next note first.
        public var soon: [Cue]
    }
    private struct Part: Sendable { var pitch: Int; var beat: Double; var length: Double; var loudness: Int }
    private var follower: Follower
    private let part: [Part]
    private let startingBeat: Double
    /// Chords in one round, when playing over the player's own.
    public let loop: Int?

    /// The left hand of a known tune. Pass the speed they last played it at, if they have.
    public init(tune: Tune, secondsPerBeat: Double? = nil) {
        startingBeat = secondsPerBeat ?? tune.secondsPerBeat; loop = nil
        follower = Follower(items: tune.items, secondsPerBeat: startingBeat)
        part = tune.leftHand.map { Part(pitch: $0.pitch, beat: $0.beat, length: $0.length, loudness: $0.loudness) }
    }

    /// A melody over the player's own chords. It starts with one note a chord and gets busier each time round.
    public init?(over reading: Reading, rounds: Int = 12) {
        guard reading.canPlayOver, let pulse = reading.pulse else { return nil }
        let loop = reading.loop ?? reading.events.count
        var items: [Follower.Item] = [], part: [Part] = [], beat = 0.0, previous: Int?
        for round in 0..<rounds {
            for i in 0..<loop {
                let pitches = reading.events[i].pitches, top = pitches.max()!
                let length = pulse.steps.indices.contains(i) ? pulse.steps[i] : pulse.steps.first ?? 1
                items.append(.init(pitches: pitches, beat: beat, startsBar: i == 0))
                let classes = Set(pitches.map(Harmony.pitchClass))
                let pool: [Int] = (60..<96).filter { $0 > top + 2 && $0 < top + 20 && classes.contains($0 % 12) }
                if !pool.isEmpty {
                    let aim = previous ?? top + 9
                    let nearest = pool.indices.reduce(0) { abs(pool[$1] - aim) < abs(pool[$0] - aim) ? $1 : $0 }
                    let turn = nearest * 2 < pool.count ? 1 : -1
                    let figure: [(at: Double, step: Int, length: Double)]
                    switch round {
                    case 0: figure = i == 0 ? [(0.5, 0, 0.5)] : [(0, 0, 1)]
                    case 1: figure = [(0, 0, 0.5), (0.5, turn, 0.5)]
                    case 2: figure = [(0, 0, 0.5), (0.5, turn, 0.25), (0.75, 2 * turn, 0.25)]
                    default: figure = [(0, 0, 0.25), (0.25, turn, 0.25), (0.5, 2 * turn, 0.25), (0.75, turn, 0.25)]
                    }
                    for note in figure {
                        let pitch = pool[max(0, min(pool.count - 1, nearest + note.step))]
                        part.append(Part(pitch: pitch, beat: beat + note.at * length, length: note.length * length * 0.95, loudness: 58 + (note.at == 0 ? 6 : 0) + min(3, round) * 2))
                        previous = pitch
                    }
                }
                beat += length
            }
        }
        self.loop = loop; self.part = part; startingBeat = pulse.secondsPerBeat
        follower = Follower(items: items, secondsPerBeat: startingBeat)
    }

    public var secondsPerBeat: Double { follower.secondsPerBeat }

    /// Notes struck together go in one call: gather about 30 ms of them when following chords.
    public mutating func hear(_ pitches: [Int], at time: Double) -> Response {
        let heard = follower.hear(pitches, at: time), speed = follower.secondsPerBeat
        guard heard.isHit else { return Response(tuneNote: nil, isInPlace: false, moved: 1, secondsPerBeat: speed, now: [], soon: []) }
        let items = follower.items, beat = items[heard.item].beat, next = heard.item + 1 < items.count ? items[heard.item + 1].beat : .infinity
        let due = part.filter { $0.beat >= beat - 0.01 && $0.beat < next - 0.01 }
        func cue(_ note: Part, length: Double? = nil) -> Cue { Cue(pitch: note.pitch, loudness: note.loudness, wait: max(0, note.beat - beat) * speed, length: length ?? note.length) }
        // Skipped over something? Bring the harmony along.
        let sounding = heard.moved == 1 || due.contains { abs($0.beat - beat) < 0.02 } ? [] : part.filter { $0.beat < beat && $0.beat + $0.length > beat + 0.01 }
        return Response(tuneNote: loop == nil ? heard.item : nil, isInPlace: true, moved: heard.moved, secondsPerBeat: speed,
                        now: sounding.map { cue($0, length: $0.beat + $0.length - beat) } + due.filter { $0.beat - beat < 0.02 }.map { cue($0) },
                        soon: due.filter { $0.beat - beat >= 0.02 }.map { cue($0) })
    }

    /// What to say after playing over their chords.
    public func afterwards(_ take: Take) -> Reply {
        let reading = Reading(take), from = Int((60 / startingBeat).rounded()), to = Int((60 / secondsPerBeat).rounded())
        let rounds = Int((Double(reading.events.count) / Double(loop ?? max(1, reading.events.count))).rounded())
        guard rounds > 0 else { return Reply(say: "I lost you there. Start from the first chord and I’ll find you.", reading: reading) }
        return Reply(say: "\(Wording.times(rounds).capitalizedFirst) round. " + (abs(to - from) > 4 ? "You \(to > from ? "sped up" : "slowed down") from \(from) to \(to) beats a minute, and I came with you." : "You held the beat all the way, so I could play freely."), reading: reading)
    }
}
