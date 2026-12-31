import Foundation

/// Two public-domain tunes. The melodies are as written; the left hands are simple ones made for this app.
extension Tune {
    public static let builtIn = [odeToJoy, minuetInG]

    public static let odeToJoy: Tune = {
        let first = "E4 E4 F4 G4 | G4 F4 E4 D4 | C4 C4 D4 E4 | E4:1.5 D4:.5 D4:2", second = "E4 E4 F4 G4 | G4 F4 E4 D4 | C4 C4 D4 E4 | D4:1.5 C4:.5 C4:2"
        let middle = "D4 D4 E4 C4 | D4 E4:.5 F4:.5 E4 C4 | D4 E4:.5 F4:.5 E4 D4 | C4 D4 G3:2"
        let firstLeft = "C3 G3 | B2 G3 | A2 E3 | G2 B2,D3", secondLeft = "C3 G3 | B2 G3 | A2 E3 | G2,F3 C3,E3"
        return Tune(id: "ode", name: "Ode to Joy", composer: "Beethoven", beatsPerBar: 4, secondsPerBeat: 0.56,
                    melody: line([first, second, middle, second], per: 4),
                    leftHand: chords([firstLeft, secondLeft, "G2 E3 | G2 C3 | G2 C3 | A2 G2,B2", secondLeft], per: 4, at: [0, 2]))
    }()

    public static let minuetInG: Tune = {
        let phrase = "D5 G4:.5 A4:.5 B4:.5 C5:.5 | D5 G4 G4 | E5 C5:.5 D5:.5 E5:.5 F#5:.5 | G5 G4 G4 | C5 D5:.5 C5:.5 B4:.5 A4:.5 | B4 C5:.5 B4:.5 A4:.5 G4:.5"
        let left = "G3 B3,D4 D4 | B2 G3 D3 | C3 G3 E3 | B2 G3 D3 | A2 E3 C3 | G2 D3 B2"
        return Tune(id: "minuet", name: "Minuet in G", composer: "Petzold", beatsPerBar: 3, sharps: 1, secondsPerBeat: 0.52,
                    melody: line([phrase, "F#4 G4:.5 A4:.5 B4:.5 G4:.5 | A4:3", phrase, "A4 B4:.5 A4:.5 G4:.5 F#4:.5 | G4:3"], per: 3),
                    leftHand: chords([left, "D3 A3 F#3 | D3 F#3 A3", left, "D3 F#3 C3 | G2 D3 B2"], per: 3, at: [0, 1, 2]))
    }()

    private static func pitch(_ name: Substring) -> Int {
        let steps: [Character: Int] = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11]
        return steps[name.first!]! + (name.contains("#") ? 1 : 0) + 12 * (name.last!.wholeNumberValue! + 1)
    }
    /// "E4 D4:.5" is E for one beat, then D for half a beat.
    private static func line(_ phrases: [String], per: Double) -> [TuneNote] {
        var beat = 0.0
        return phrases.joined(separator: " ").split { " |".contains($0) }.map { token in
            let parts = token.split(separator: ":"), length = parts.count > 1 ? Double("0" + parts[1])! : 1
            defer { beat += length }
            return TuneNote(pitch: pitch(parts[0]), beat: beat, length: length, bar: Int(beat / per))
        }
    }
    /// One group of comma-separated notes at each of `slots`, in every bar.
    private static func chords(_ phrases: [String], per: Double, at slots: [Double]) -> [TuneNote] {
        phrases.joined(separator: "|").split(separator: "|").enumerated().flatMap { bar, text in
            text.split(separator: " ").enumerated().flatMap { i, chord in
                chord.split(separator: ",").map {
                    TuneNote(pitch: pitch($0), beat: Double(bar) * per + slots[i], length: (i + 1 < slots.count ? slots[i + 1] : per) - slots[i], bar: bar, loudness: i == 0 ? 50 : 40)
                }
            }
        }
    }
}
