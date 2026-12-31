import Foundation

extension Reading {
    private struct Step { var from: Matched; var to: Matched; var note: Int; var length: Double; var perBeat: Double; var beat = 0.0; var error = 0.0 }
    /// The upper of the two middle values, so it's always something they really played.
    private static func typical(_ values: [Double]) -> Double { values.isEmpty ? 0 : values.sorted()[values.count / 2] }

    /// Reads a take against a known tune: accuracy, timing and trouble spots.
    /// - Parameter secondsPerBeat: how fast they last played it, if they have.
    public init(_ take: Take, tune: Tune, secondsPerBeat: Double? = nil) {
        let notes = take.notes.filter { tune.isMelody($0.pitch) }.sorted { $0.start == $1.start ? $0.pitch < $1.pitch : $0.start < $1.start }
        var follower = Follower(items: tune.items, secondsPerBeat: secondsPerBeat ?? tune.secondsPerBeat)
        for note in notes { _ = follower.hear([note.pitch], at: note.start) }
        let matches = follower.story(), melody = tune.melody
        func beatInBar(_ i: Int) -> Double { melody[i].beat - Double(melody[i].bar) * tune.beatsPerBar }
        func place(_ i: Int) -> String {
            let beat = beatInBar(i), bar = melody[i].bar + 1
            return beat == 0 ? "the start of bar \(bar)" : "bar \(bar), \(beat.truncatingRemainder(dividingBy: 1) == 0 ? "" : "after ")beat \(Int(beat) + 1)"
        }
        var found: [Finding] = []

        // From each note to the next, where they played straight on.
        var steps: [Step] = zip(matches, matches.dropFirst()).compactMap { a, b in
            guard let from = a.tuneNote, let to = b.tuneNote, to == from + 1, b.jumpedFrom == nil else { return nil }
            let length = melody[to].beat - melody[from].beat
            return Step(from: a, to: b, note: to, length: length, perBeat: (b.time - a.time) / length)
        }
        let typical = Self.typical(steps.map(\.perBeat)), beat = typical > 0 ? typical : tune.secondsPerBeat
        let speeds = steps.map(\.perBeat)
        for i in steps.indices {
            steps[i].beat = Self.typical(Array(speeds[max(0, i - 5)..<min(speeds.count, i + 6)]))
            steps[i].error = steps[i].to.time - steps[i].from.time - steps[i].length * steps[i].beat
        }

        // Wrong notes.
        let wrong = Dictionary(grouping: matches.filter { $0.tuneNote != nil && !$0.isRight }, by: { $0.tuneNote! })
        for (i, tries) in wrong.sorted(by: { $0.key < $1.key }) {
            let want = Harmony.name(melody[i].pitch, in: tune), got = Harmony.name(notes[tries[0].played].pitch, in: tune), count = tries.count
            found.append(Finding(kind: .wrong, tuneNote: i, bar: melody[i].bar, amount: Double(count), severity: 0.9 + 0.1 * Double(count), confidence: mean(tries.map { notes[$0.played].certainty }),
                                 place: place(i), say: "\(place(i).capitalizedFirst): it’s \(want), and you played \(got).", label: "with the \(want)",
                                 evidence: "\(got) for \(want)" + (count > 1 ? ", \(Wording.times(count))" : ""), correction: .corner(slower: 1)))
        }
        // Places they broke off and went back.
        let returns = matches.filter { match in match.jumpedFrom.map { match.tuneNote! <= $0 } ?? false }
        for (bar, times) in Dictionary(grouping: returns, by: { melody[$0.jumpedFrom!].bar }).sorted(by: { $0.key < $1.key }) {
            let count = times.count
            found.append(Finding(kind: .brokeOff, tuneNote: times[0].jumpedFrom, bar: bar, amount: Double(count), severity: 0.75 + 0.15 * Double(count), confidence: 1, place: "bar \(bar + 1)",
                                 say: count > 1 ? "You broke off in bar \(bar + 1) \(Wording.times(count)). That’s the bar to practice." : "You broke off in bar \(bar + 1) and went back. Let’s look at just that bar.",
                                 label: "bar \(bar + 1), slowly", evidence: "went back \(Wording.times(count))", correction: .corner(slower: 1.5)))
        }
        // Stops.
        let stops = steps.filter { $0.error > 0.45 * $0.beat && $0.error > 0.2 }
        for step in stops {
            let share = step.error / step.beat
            found.append(Finding(kind: .pause, tuneNote: step.note, bar: melody[step.note].bar, amount: share, severity: min(1, 0.5 + share * 0.35), confidence: 1, place: place(step.note),
                                 say: "You stopped just before \(place(step.note).replacingOccurrences(of: "the start of ", with: "")).", label: "going straight on",
                                 evidence: "waited \(Int((step.error * 1000).rounded())) ms longer than your own beat", correction: .corner(slower: 1)))
        }

        // How quick notes sit against the beat.
        let calm = steps.filter { abs($0.error) < 0.45 * $0.beat }, quick = calm.filter { $0.length < 1 }, plain = calm.filter { $0.length == 1 }
        func overall(_ kind: Finding.Kind, _ amount: Double, _ severity: Double, _ say: String, _ label: String, _ evidence: String, bar: Int, place: String = "the running notes") {
            found.append(Finding(kind: kind, bar: bar, amount: amount, severity: min(0.95, severity), confidence: 1, place: place, say: say, label: label, evidence: evidence, correction: .corner(slower: 1)))
        }
        func percent(_ share: Double) -> Int { Int((share * 100).rounded()) }
        if quick.count > 5, plain.count > 5 {
            let ratio = Self.typical(quick.map(\.perBeat)) / Self.typical(plain.map(\.perBeat)), bar = melody[quick[0].note].bar
            if ratio < 0.9 { overall(.runs, 1 - ratio, 0.35 + (1 - ratio) * 3.2, "The running notes run away from you. Keep them inside the beat.", "with the runs held back", "\(percent(1 - ratio))% faster than the notes around them", bar: bar) }
            if ratio > 1.14 { overall(.drag, ratio - 1, min(0.9, 0.3 + (ratio - 1) * 2.5), "You slow down when the notes get quick. Start slower, so they fit.", "at one speed", "\(percent(ratio - 1))% slower than the notes around them", bar: bar) }
            let isOnBeat = { (step: Step) in melody[step.note - 1].beat.truncatingRemainder(dividingBy: 1) == 0 }
            let on = quick.filter(isOnBeat).map(\.perBeat), off = quick.filter { !isOnBeat($0) }.map(\.perBeat)
            if on.count > 3, off.count > 3 {
                let limp = Self.typical(on) / Self.typical(off)
                if limp > 1.22 { overall(.limp, limp - 1, min(0.9, 0.3 + limp - 1), "Your quick notes are limping, long then short. Make each pair equal.", "with even pairs", "the first of each pair is \(percent(limp - 1))% longer", bar: bar) }
            }
        }
        if calm.count > 15 {
            let quarter = calm.count / 4, start = Self.typical(calm.prefix(quarter).map(\.perBeat)), end = Self.typical(calm.suffix(quarter).map(\.perBeat)), change = end / start - 1
            if abs(change) > 0.1 {
                let from = Int((60 / start).rounded()), to = Int((60 / end).rounded())
                overall(change < 0 ? .speeding : .slowing, abs(change), min(0.9, 0.3 + abs(change) * 2.5), "You \(change < 0 ? "sped up" : "slowed down") along the way, from \(from) to \(to).", "at one speed", "\(from) to \(to) beats a minute", bar: 0, place: "the whole tune")
            }
        }
        // Slips they fixed themselves.
        for (match, next) in zip(matches, matches.dropFirst()) where match.tuneNote == nil && next.isRight && notes[match.played].pitch != melody[next.tuneNote!].pitch {
            let i = next.tuneNote!
            found.append(Finding(kind: .slip, tuneNote: i, bar: melody[i].bar, amount: 0.1, severity: 0.2, confidence: 1, place: place(i), say: "", label: "",
                                 evidence: "hit \(Harmony.name(notes[match.played].pitch, in: tune)), then found \(Harmony.name(melody[i].pitch, in: tune))", quiet: "You heard it and fixed it yourself.", correction: .corner(slower: 1)))
        }

        let seen = matches.filter(\.isRight).compactMap(\.tuneNote), first = seen.min(), last = seen.max()
        let accuracy = Accuracy(right: Set(matches.compactMap(\.tuneNote)).filter { wrong[$0] == nil }.count, of: first.map { last! - $0 + 1 } ?? 0, notesInTune: melody.count,
                                steadiness: Int((Self.typical(calm.map { abs($0.error) }) * 1000).rounded()), bpm: Int((60 / beat).rounded()), stops: stops.count, wentBack: returns.count, wrong: wrong.count,
                                fromBar: first.map { melody[$0].bar + 1 } ?? 1, toBar: last.map { melody[$0].bar + 1 } ?? 1, reachedEnd: last == melody.count - 1)
        let loudnesses = notes.map(\.loudness)
        self.init(take: take, events: Struck.group(notes), pulse: Pulse(secondsPerBeat: beat, steps: [], errors: [], confidence: seen.count > 4 ? 1 : 0), loop: nil, rounds: 0,
                  findings: Self.ranked(found), canJudgeTouch: !take.source.cannotHear.contains(.loudness) && (loudnesses.max() ?? 0) - (loudnesses.min() ?? 0) > 3,
                  tune: tune, accuracy: accuracy, matches: matches.map { var match = $0; match.played = notes[$0.played].id; return match })
    }

    /// The bars around a problem in the player's own touch, with that problem gone and the left hand under it.
    func corner(_ finding: Finding, slower: Double) -> [PlayedNote] {
        guard let tune, let pulse, let bar = finding.bar, !tune.melody.isEmpty else { return asPlayed }
        let per = tune.beatsPerBar, beat = pulse.secondsPerBeat
        // Lead in from the bar before when the trouble is at the start of one.
        let leadsIn = finding.tuneNote.map { tune.melody[$0].beat.truncatingRemainder(dividingBy: per) < 1 || finding.kind == .pause } ?? false
        let from = max(0, bar - (leadsIn ? 1 : 0)), to = from + (finding.tuneNote == nil ? 3 : 1), origin = Double(from) * per
        let keepsTiming = [.wrong, .pause, .slip].contains(finding.kind)
        var notes: [PlayedNote] = []
        for (i, note) in tune.melody.enumerated() where (from...to).contains(note.bar) {
            let time = (note.beat - origin) * beat, index = matches.lastIndex { $0.tuneNote == i && $0.isRight }
            let heard = index.map { take.notes[matches[$0].played] }
            var lean = 0.0 // their own small push or pull on this note
            if let index, keepsTiming, index > 0, let before = matches[index - 1].tuneNote, before == i - 1 {
                lean = matches[index].time - matches[index - 1].time - (note.beat - tune.melody[i - 1].beat) * beat
                if abs(lean) > 0.12 * beat { lean = 0 }
            }
            let length = heard.map { min($0.end - $0.start, note.length * beat * 1.05) } ?? note.length * beat * 0.9, start = max(0, time + lean)
            notes.append(PlayedNote(pitch: note.pitch, start: start * slower, end: (start + max(0.12, length)) * slower, loudness: heard?.loudness ?? note.loudness,
                                    changed: finding.tuneNote.map { $0 == i } ?? (note.length < 1), tuneNote: i, heard: heard?.id))
        }
        for note in tune.leftHand where (from...to).contains(note.bar) {
            let start = (note.beat - origin) * beat
            notes.append(PlayedNote(pitch: note.pitch, start: start * slower, end: (start + note.length * 0.95 * beat) * slower, loudness: note.loudness - 4, part: .teacher))
        }
        return notes
    }
}

extension Tune {
    public enum Hands: Sendable { case both, melody, left }
    /// How it goes. Bars count from 1.
    public func demonstration(bars: ClosedRange<Int>? = nil, hands: Hands = .both, slower: Double = 1) -> Demonstration {
        let bars = bars ?? 1...max(1, barCount), origin = Double(bars.lowerBound - 1) * beatsPerBar, beat = secondsPerBeat * slower
        func play(_ note: TuneNote, held: Double, loudness: Int, index: Int? = nil) -> PlayedNote {
            let start = (note.beat - origin) * beat
            return PlayedNote(pitch: note.pitch, start: start, end: start + note.length * held * beat, loudness: loudness, part: .teacher, tuneNote: index)
        }
        var notes: [PlayedNote] = []
        if hands != .left {
            for (i, note) in melody.enumerated() where bars.contains(note.bar + 1) {
                notes.append(play(note, held: 0.93, loudness: note.beat.truncatingRemainder(dividingBy: beatsPerBar) == 0 ? 84 : 76, index: i))
            }
        }
        if hands != .melody { notes += leftHand.filter { bars.contains($0.bar + 1) }.map { play($0, held: 0.95, loudness: $0.loudness) } }
        return Demonstration(title: "How it goes", notes: notes)
    }
}

extension Accuracy {
    /// Such as "14 of 15 notes right, steady to within 23 ms, one stop".
    public var summary: String {
        var parts = [right == of ? "All \(of) notes right" : "\(right) of \(of) notes right", "steady to within \(steadiness) ms"]
        if stops > 0 { parts.append("\(Wording.number(stops)) \(stops > 1 ? "stops" : "stop")") }
        if wentBack > 0 { parts.append("went back \(Wording.times(wentBack))") }
        return parts.joined(separator: ", ")
    }
}
