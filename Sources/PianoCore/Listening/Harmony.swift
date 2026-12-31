import Foundation

func median(_ values: [Double]) -> Double {
    guard !values.isEmpty else { return 0 }
    let sorted = values.sorted(), middle = sorted.count / 2
    return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
}
func mean(_ values: [Double]) -> Double { values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count) }

protocol Onset { var pitch: Int { get }; var start: Double { get } }
extension HeardNote: Onset {}
extension PlayedNote: Onset {}

/// Notes that land within a hand's normal spread of each other.
struct Cluster<N: Onset> {
    var time: Double
    var spread: Double
    var notes: [N]
    static func group(_ notes: [N]) -> [Cluster<N>] {
        var groups: [[N]] = []
        for note in notes.sorted(by: { $0.start == $1.start ? $0.pitch < $1.pitch : $0.start < $1.start }) {
            if let group = groups.last, note.start - group[group.count - 1].start <= 0.055, note.start - group[0].start <= 0.16 {
                groups[groups.count - 1].append(note)
            } else { groups.append([note]) }
        }
        return groups.map { group in
            Cluster(time: median(group.map(\.start)), spread: group[group.count - 1].start - group[0].start,
                    notes: group.sorted { $0.pitch == $1.pitch ? $0.start < $1.start : $0.pitch < $1.pitch })
        }
    }
}

extension Struck {
    static func group(_ notes: [HeardNote]) -> [Struck] {
        Cluster.group(notes).map { Struck(time: $0.time, spread: $0.spread, notes: $0.notes, chord: Harmony.chordName($0.notes.map(\.pitch))) }
    }
    var pitches: [Int] { notes.map(\.pitch) }
    var certainty: Double { mean(notes.map(\.certainty)) }
}

/// Names for notes, chords and keys.
enum Harmony {
    private static let flats = ["C", "D♭", "D", "E♭", "E", "F", "G♭", "G", "A♭", "A", "B♭", "B"]
    private static let sharps = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
    /// The usual accidentals in keys near C.
    private static let mixed = ["C", "C♯", "D", "E♭", "E", "F", "F♯", "G", "G♯", "A", "B♭", "B"]
    static func pitchClass(_ pitch: Int) -> Int { ((pitch % 12) + 12) % 12 }
    static func name(_ pitch: Int) -> String { flats[pitchClass(pitch)] }
    /// Spelled for a key signature.
    static func name(_ pitch: Int, in tune: Tune) -> String {
        (tune.sharps < 0 ? flats : tune.sharps > 2 ? sharps : mixed)[pitchClass(pitch)]
    }

    private static let shapes: [(String, [Int])] = [
        ("", [0, 4, 7]), (" minor", [0, 3, 7]), (" seven", [0, 4, 7, 10]), (" major seven", [0, 4, 7, 11]), (" minor seven", [0, 3, 7, 10]),
        (" diminished", [0, 3, 6]), (" suspended", [0, 5, 7]), (" add nine", [0, 2, 4, 7]), (" augmented", [0, 4, 8])
    ]
    static func chordName(_ pitches: [Int]) -> String? {
        var classes: [Int] = []
        for pitch in pitches where !classes.contains(pitchClass(pitch)) { classes.append(pitchClass(pitch)) }
        guard classes.count >= 3, let lowest = pitches.min() else { return nil }
        let bass = pitchClass(lowest)
        for root in [bass] + classes.filter({ $0 != bass }) {
            for (name, shape) in shapes where shape.count == classes.count && shape.allSatisfy({ classes.contains((root + $0) % 12) }) {
                return flats[root] + name + (root == bass ? "" : " over " + flats[bass])
            }
        }
        return nil
    }

    struct Key { var tonic: Int; var isMajor: Bool }
    /// The key these notes most likely belong to, weighing each by how long it was held.
    static func key(of notes: [HeardNote]) -> Key {
        var held = Array(repeating: 0.0, count: 12)
        for note in notes { held[pitchClass(note.pitch)] += note.end - note.start }
        let opening = notes.filter { $0.start < 0.1 }.map(\.pitch).min().map(pitchClass)
        var best = Key(tonic: 0, isMajor: true), bestScore = -Double.infinity
        for tonic in 0..<12 {
            for (isMajor, scale) in [(true, [0, 2, 4, 5, 7, 9, 11]), (false, [0, 2, 3, 5, 7, 8, 10])] {
                var score = 0.0
                for (pitchClass, length) in held.enumerated() {
                    let degree = (pitchClass - tonic + 12) % 12
                    score += length * (scale.contains(degree) ? (degree == 0 ? 1.5 : degree == 7 ? 1.2 : 1) : -1.4)
                }
                if tonic == opening { score *= 1.06 }
                if score > bestScore { bestScore = score; best = Key(tonic: tonic, isMajor: isMajor) }
            }
        }
        return best
    }
}

/// Numbers and places as a person would say them.
enum Wording {
    private static let ordinals = ["first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth", "eleventh", "twelfth"]
    private static let numbers = ["no", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine"]
    static func ordinal(_ index: Int) -> String? { ordinals.indices.contains(index) ? ordinals[index] : nil }
    static func number(_ n: Int) -> String { numbers.indices.contains(n) ? numbers[n] : String(n) }
    static func times(_ n: Int) -> String { n == 1 ? "once" : n == 2 ? "twice" : number(n) + " times" }
}
extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
