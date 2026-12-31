import Foundation

/// Questions the teacher can answer from the notes alone, at once, and mostly by playing.
public enum Questions {
    public struct Answer: Codable, Equatable, Sendable {
        public var say: String
        public var demonstration: Demonstration?
    }

    private struct Question {
        let text: String
        init(_ text: String) {
            self.text = text.lowercased().replacingOccurrences(of: "[’']", with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        func has(_ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
        /// The bar they named, from 1.
        var bar: Int? {
            guard let match = text.range(of: #"\b(bar|measure)s?\s+\w+"#, options: .regularExpression), let word = text[match].split(whereSeparator: \.isWhitespace).last else { return nil }
            let words = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen"]
            return Int(word) ?? words.firstIndex(of: String(word)).map { $0 + 1 }
        }
    }

    /// Nil when it takes a language model.
    /// - Parameter bar: the bar they were in when they asked, from 0.
    public static func answer(_ question: String, about reading: Reading?, tune: Tune? = nil, bar: Int? = nil) -> Answer? {
        let q = Question(question)
        if let tune, let answer = aboutTune(q, reading, tune, bar) { return answer }
        guard let reading, !reading.events.isEmpty else { return nil }
        return aboutPlaying(q, reading, tune)
    }

    private static func aboutTune(_ q: Question, _ reading: Reading?, _ tune: Tune, _ current: Int?) -> Answer? {
        let last = (tune.melody.map(\.bar).max() ?? 0) + 1
        let here = q.has(#"\b(this|here|that (bar|bit|part))\b"#) ? current.map { $0 + 1 } : nil
        let bar = q.bar.flatMap { (1...last).contains($0) ? $0 : nil } ?? here
        if let reading, let accuracy = reading.accuracy, q.has("accura|how (did|was|well|good)|any mistakes|wrong notes|did i get|score") {
            let wrong = reading.findings.filter { $0.kind == .wrong }.prefix(2).map(\.place)
            return Answer(say: "\(accuracy.summary.capitalizedFirst)." + (wrong.isEmpty ? "" : " Look at \(wrong.joined(separator: " and "))."))
        }
        func play(_ title: String, _ bars: ClosedRange<Int>, _ hands: Tune.Hands, _ slower: Double) -> Demonstration {
            var demonstration = tune.demonstration(bars: bars, hands: hands, slower: slower)
            demonstration.title = title
            return demonstration
        }
        let isSlow = q.has("slow")
        if q.has(#"left hand|\bbass\b"#) {
            return Answer(say: bar.map { "The left hand in bar \($0)." } ?? "Just the left hand.", demonstration: play("The left hand", bar.map { $0...$0 } ?? 1...min(last, 8), .left, isSlow ? 1.5 : 1))
        }
        if let bar, q.has(#"what.*(note|key)s?\b"#), !q.has("what key") {
            return Answer(say: "Bar \(bar): \(tune.melody.filter { $0.bar == bar - 1 }.map { Harmony.name($0.pitch, in: tune) }.joined(separator: ", ")).")
        }
        if !isAboutThem(q), bar != nil || q.has(#"how (does|should|do)|go(es)?\b|play|show|hear|sound"#), !q.has("why|what (chord|note|key)|difference") {
            let from = bar ?? 1, to = min(last, bar.map { $0 + (here == bar ? 1 : 0) } ?? 8)
            return Answer(say: bar.map { "Bar \($0) goes like this\(isSlow ? ", slowly" : "")." } ?? "It goes like this.", demonstration: play(bar.map { "Play bar \($0)" } ?? "How it goes", from...to, .both, isSlow ? 1.6 : 1))
        }
        return nil
    }

    /// "Play me back", as opposed to "play it for me".
    private static func isAboutThem(_ q: Question) -> Bool {
        q.has(#"\b(i|me|my|mine)\b"#) && q.has("hear|play|again") && !q.has("for me|show me")
    }

    private static func aboutPlaying(_ q: Question, _ reading: Reading, _ tune: Tune?) -> Answer? {
        let events = reading.events, notes = reading.asPlayed, key = Harmony.key(of: events.flatMap(\.notes)), tonic = Harmony.name(key.tonic)
        func name(_ pitch: Int) -> String { tune.map { Harmony.name(pitch, in: $0) } ?? Harmony.name(pitch) }
        func altered(_ change: (PlayedNote) -> Int) -> [PlayedNote] {
            notes.map { var note = $0; let by = change($0); note.pitch += by; note.changed = by != 0; return note }
        }
        func degree(_ note: PlayedNote) -> Int { (Harmony.pitchClass(note.pitch) - key.tonic + 12) % 12 }

        if q.has("what key") { return Answer(say: "It sounds like \(tonic) \(key.isMajor ? "major" : "minor").") }
        if key.isMajor, q.has(#"\bminor\b|sadder|darker"#), !q.has("why") {
            return Answer(say: "Yours, in \(tonic) minor.", demonstration: Demonstration(title: "In minor", notes: altered { [4, 9, 11].contains(degree($0)) ? -1 : 0 }))
        }
        if !key.isMajor, q.has(#"\bmajor\b|happier|brighter"#), !q.has("why") {
            return Answer(say: "Yours, in \(tonic) major.", demonstration: Demonstration(title: "In major", notes: altered { [3, 8, 10].contains(degree($0)) ? 1 : 0 }))
        }
        if tune == nil, events.filter({ $0.chord != nil }).count > 1, q.has(#"(come|go|play|do).*\bnext\b|continue|carry on|finish it|how.*end"#) {
            return Answer(say: "Try \(Harmony.name(key.tonic + 7)) seven, then home to \(tonic)\(key.isMajor ? "" : " minor").", demonstration: Demonstration(title: "Yours, with an ending", notes: ending(for: reading, in: key)))
        }
        if q.has("(only|just).*(left|bass|bottom)") { return Answer(say: "Only your bass.", demonstration: Demonstration(title: "Only the bass", notes: events.map { PlayedNote($0.notes[0]) })) }
        if q.has("(only|just).*(top|tune|melody|right)") { return Answer(say: "Only your top notes.", demonstration: Demonstration(title: "Only the top", notes: events.map { PlayedNote($0.top) })) }
        if q.has("key|step|tone|higher|lower|transpose"), q.has(#"\b(higher|up|lower|down)\b"#) {
            let isUp = q.has(#"\b(higher|up)\b"#), way = "a step \(isUp ? "higher" : "lower")"
            return Answer(say: "Yours, \(way).", demonstration: Demonstration(title: way.capitalizedFirst, notes: altered { _ in isUp ? 2 : -2 }))
        }
        if let last = events.last, q.has("(that|this|last) chord|what was that|what did i just") {
            var names: [String] = []
            for pitch in last.pitches where !names.contains(name(pitch)) { names.append(name(pitch)) }
            let notes = last.notes.map { note -> PlayedNote in var note = PlayedNote(note); note.start = 0; note.end = 1.6; return note }
            return Answer(say: last.chord.map { "\($0): \(names.joined(separator: ", "))." } ?? "\(names.joined(separator: " and ")).", demonstration: Demonstration(title: "That one", notes: notes))
        }
        if tune == nil, q.has("(which|what|name).*(chord|that|play)") {
            let chords = events.compactMap(\.chord)
            guard let last = chords.last else { return Answer(say: "Single notes: \(events.prefix(12).map { Harmony.name($0.top.pitch) }.joined(separator: ", ")).") }
            return Answer(say: chords.count > 1 ? "\(chords.dropLast().joined(separator: ", ")), then \(last)." : "\(last).")
        }
        if q.has("slow") { return Answer(say: "Yours, slower.", demonstration: Demonstration(title: "Slower", notes: notes.slowed(by: 1.6))) }
        if isAboutThem(q) || (tune == nil && q.has("(play|hear) (that|it)|again")) { return Answer(say: "This is you.", demonstration: Demonstration(title: "You, as played", notes: notes)) }
        guard tune == nil else { return nil }

        if let pulse = reading.pulse, q.has("steady|even|tempo|fast|bpm|rush|drag") {
            let timing: [Finding.Kind] = [.late, .early, .pause, .jump, .speeding, .slowing, .stretch, .uneven]
            let worst = reading.findings.first { timing.contains($0.kind) && $0.severity >= 0.4 }
            let verdict: String
            switch worst?.kind {
            case nil: verdict = "Even all the way."
            case .speeding: verdict = "You sped up as you went."
            case .slowing: verdict = "You slowed down as you went."
            case .uneven: verdict = "The beat wanders a little."
            default: verdict = "Even, except for \(worst!.place)."
            }
            return Answer(say: "About \(pulse.bpm) beats a minute. \(verdict)")
        }
        return nil
    }

    /// The dominant seventh, then home, near where their hands were.
    private static func ending(for reading: Reading, in key: Harmony.Key) -> [PlayedNote] {
        let beat = reading.pulse?.secondsPerBeat ?? 0.7, last = reading.events[reading.events.count - 1], top = last.top.pitch
        var notes = reading.asPlayed.map { note -> PlayedNote in
            var note = note
            if note.start >= last.time - 0.1 { note.end = max(note.start + 0.08, last.time + beat * 0.95) }
            return note
        }
        func near(_ pitchClass: Int) -> Int {
            var pitch = 60 + pitchClass % 12
            while pitch > top + 3 { pitch -= 12 }
            while pitch < top - 8 { pitch += 12 }
            return pitch
        }
        let root = 48 + key.tonic - (key.tonic > 7 ? 12 : 0)
        for (i, chord) in [[7, 11, 14, 17], [0, key.isMajor ? 4 : 3, 7]].enumerated() {
            let start = last.time + beat * Double(i + 1), end = start + beat * (i == 0 ? 0.95 : 2.2)
            notes.append(PlayedNote(pitch: root - (i == 0 ? 5 : 0), start: start, end: end, loudness: 62, changed: true, part: .teacher))
            notes += chord.map { PlayedNote(pitch: near(key.tonic + $0), start: start, end: end, loudness: 66, changed: true, part: .teacher) }
        }
        return notes
    }

    /// What the listening code knows, as JSON for a language model, so it's handed facts and not asked to judge.
    public static func facts(about reading: Reading?, tune: Tune? = nil, bar: Int? = nil) -> String {
        struct Event: Encodable { var time: Double; var notes: [Int]; var chord: String?; var loudness: [Int]? }
        struct Noticed: Encodable { var what: String; var place: String; var evidence: String }
        struct Melody: Encodable { var bar: Int; var beat: Double; var pitch: Int; var length: Double }
        struct Piece: Encodable { var name: String; var composer: String; var beatsPerBar: Double; var barTheyAreIn: Int?; var melody: [Melody] }
        struct Facts: Encodable { var lastPlayed: [Event]; var bpm: Int?; var accuracy: String?; var noticed: [Noticed]; var tune: Piece? }
        func rounded(_ x: Double) -> Double { (x * 100).rounded() / 100 }
        let facts = Facts(
            lastPlayed: (reading?.events.suffix(40) ?? []).map { Event(time: rounded($0.time), notes: $0.pitches, chord: $0.chord, loudness: reading!.canJudgeTouch ? $0.notes.map(\.loudness) : nil) },
            bpm: reading?.pulse.flatMap { $0.confidence > 0.25 ? $0.bpm : nil }, accuracy: reading?.accuracy?.summary,
            noticed: (reading?.findings ?? []).map { Noticed(what: $0.kind.rawValue, place: $0.place, evidence: $0.evidence) },
            tune: tune.map { tune in
                Piece(name: tune.name, composer: tune.composer, beatsPerBar: tune.beatsPerBar, barTheyAreIn: bar.map { $0 + 1 },
                      melody: tune.melody.filter { note in bar.map { abs(note.bar - $0) < 3 } ?? true }.map { Melody(bar: $0.bar + 1, beat: $0.beat - Double($0.bar) * tune.beatsPerBar + 1, pitch: $0.pitch, length: $0.length) })
            })
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(facts)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }
}
