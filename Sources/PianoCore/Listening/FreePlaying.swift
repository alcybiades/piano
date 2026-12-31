import Foundation

extension Pulse {
    /// What beat was this player probably aiming for? Tries simple beats and keeps the plainest one that fits.
    /// - Parameters:
    ///   - rhythm: beats between events, when the same phrase was heard before.
    ///   - prior: seconds per beat the last time they played it.
    static func find(in times: [Double], rhythm: [Double]? = nil, prior: Double? = nil) -> Pulse? {
        let gaps = zip(times.dropFirst(), times).map { $0 - $1 }
        guard gaps.count >= 2 else { return nil }
        func fit(_ steps: [Double]) -> (pulse: Pulse, misfit: Double) {
            let beat = median(zip(gaps, steps).map { $0 / $1 })
            let errors = zip(gaps, steps).map { $0 - $1 * beat }
            let misfit = mean(errors.map { min(abs($0) / beat, 0.5) })
            let confidence = max(0, 1 - misfit * 3) * min(1, Double(gaps.count) / 3)
            return (Pulse(secondsPerBeat: beat, steps: steps, errors: errors, confidence: confidence), misfit)
        }
        if let rhythm, rhythm.count == gaps.count { return fit(rhythm).pulse }
        var best: Pulse?, lowest = Double.infinity
        for gap in gaps {
            for division in [1.0, 2, 3] {
                let beat = gap / division
                guard (0.24...1.8).contains(beat) else { continue }
                let steps = gaps.map { max(1, ($0 / beat).rounded()) }
                let (pulse, misfit) = fit(steps)
                // A very late note looks like a different rhythm, so plain rhythms are strongly preferred.
                var cost = misfit + 0.12 * (mean(steps) - 1)
                if gaps.contains(where: { $0 / beat < 0.6 }) { cost += 0.15 }
                if let prior, abs(pulse.secondsPerBeat / prior - 1) < 0.15 { cost -= 0.1 }
                if cost < lowest { lowest = cost; best = pulse }
            }
        }
        return best
    }
}

extension Reading {
    /// Is this one phrase going round? Four chords played three times is twelve events and one idea.
    static func loopLength(_ events: [Struck]) -> Int? {
        let shapes = events.map { Set($0.pitches.map(Harmony.pitchClass)) }
        for length in 2...8 where shapes.count >= 2 * length {
            let repeats = (length..<shapes.count).filter { shapes[$0] == shapes[$0 - length] }.count
            if Double(repeats) / Double(shapes.count - length) >= 0.8, Set(shapes.prefix(length)).count > 1 { return length }
        }
        return nil
    }

    /// Reads a take with no score to go by. `before` is the same phrase heard earlier, which settles what its rhythm is.
    public init(_ take: Take, before: Reading? = nil) {
        let events = Struck.group(take.notes)
        let sizes = events.map(\.notes.count), chordal = sizes.filter { $0 > 2 }.count * 2 > events.count
        let loudnesses = take.notes.map(\.loudness)
        let loop = Self.loopLength(events)
        self.init(take: take, events: events, pulse: Pulse.find(in: events.map(\.time), rhythm: before?.pulse?.steps, prior: before?.pulse?.secondsPerBeat),
                  loop: loop, rounds: loop.map { events.count / $0 } ?? 0, findings: [],
                  // A keyboard that sends one loudness for everything can't be judged on touch either.
                  canJudgeTouch: !take.source.cannotHear.contains(.loudness) && (loudnesses.max() ?? 0) - (loudnesses.min() ?? 0) > 3,
                  tune: nil, accuracy: nil, matches: [])
        let unit = chordal ? "chord" : "note"
        var found = timing(unit: unit)
        found += touch(unit: unit)
        findings = Self.ranked(found)
    }

    static func ranked(_ findings: [Finding]) -> [Finding] {
        findings.enumerated().sorted {
            let a = $0.element.severity * $0.element.confidence, b = $1.element.severity * $1.element.confidence
            return a == b ? $0.offset < $1.offset : a > b
        }.enumerated().map { rank, item in var finding = item.element; finding.id = rank; return finding }
    }

    private func place(_ i: Int, _ unit: String) -> String {
        if i == events.count - 1, i > 1 { return "the last \(unit)" }
        if let ordinal = Wording.ordinal(i) { return "the \(ordinal) \(unit)" }
        let share = Double(i) / Double(events.count)
        return "one \(unit) " + (share < 0.4 ? "near the start" : share > 0.7 ? "near the end" : "in the middle")
    }

    private static func sentence(_ kind: Finding.Kind, _ place: String) -> String {
        switch kind {
        case .late: return "\(place.capitalizedFirst) came in late."
        case .early: return "\(place.capitalizedFirst) came in early."
        case .pause: return "You stopped just before \(place)."
        case .jump: return "You jumped into \(place)."
        default: return "You waited before \(place). Did you mean to?"
        }
    }

    // MARK: Timing

    private func timing(unit: String) -> [Finding] {
        guard let pulse else { return [] }
        let beat = pulse.secondsPerBeat, errors = pulse.errors, count = errors.count
        // In chords that go round, a habit is what they do at the same place every time. Only the rest is unevenness.
        let stray = errors.indices.map { i -> Double in
            guard let loop else { return errors[i] }
            let same = errors.indices.filter { $0 % loop == i % loop }.map { errors[$0] }
            return same.count > 1 ? errors[i] - mean(same) : errors[i]
        }
        var found: [Finding] = []
        if pulse.confidence > 0.25 {
            let drift = self.drift(pulse)
            if let drift { found.append(drift) }
            let worst = errors.indices.reduce(0) { abs(errors[$1]) > abs(errors[$0]) ? $1 : $0 }
            // A slip must stand out from this player's own unevenness, not from a machine's.
            let own = mean(stray.indices.filter { abs($0 - worst) > 1 }.map { abs(stray[$0]) })
            let threshold = max(0.055, 0.12 * beat, 3.4 * own)
            for (i, error) in errors.enumerated() where drift == nil {
                let size = abs(error), isLast = i == count - 1, next = isLast ? 0 : errors[i + 1]
                func opposes(_ other: Double) -> Bool { (other > 0) != (error > 0) || other == 0 }
                if size < min(threshold * 0.5, 0.05 * beat) { continue }
                if i > 0, abs(errors[i - 1]) > size * 0.6, opposes(errors[i - 1]) { continue } // the echo of the event before
                let isolated = abs(next) > size * 0.5 && opposes(next)
                let kind: Finding.Kind = isLast ? (error > 0 ? .stretch : .early) : error > 0 ? (isolated ? .late : .pause) : (isolated ? .early : .jump)
                let event = i + 1, place = self.place(event, unit)
                let label: String
                switch kind {
                case .pause: label = "going straight on"
                case .jump: label = "without the jump"
                case .stretch: label = "without the wait"
                default: label = "with \(place) on time"
                }
                found.append(Finding(kind: kind, event: event, amount: size / beat, severity: size < threshold ? 0.15 : min(1.2, 0.3 + size / beat * 2),
                                     confidence: pulse.confidence * events[event].certainty, place: place, say: Self.sentence(kind, place), label: label,
                                     evidence: "\(Int((size * 1000).rounded())) ms \(error > 0 ? "late" : "early") against \(pulse.bpm) beats a minute", error: error,
                                     correction: .move([.init(event: event, by: -error, andAfter: !isolated && !isLast)])))
            }
        }
        if count >= 5, !found.contains(where: { $0.severity >= 0.4 }) {
            let wander = mean(stray.map(abs)) / beat
            if wander > 0.09, wander < 0.22 {
                found.append(Finding(kind: .uneven, amount: wander, severity: min(0.9, wander * 6), confidence: 1, place: "the whole take",
                                     say: "The beat wanders a little, all the way through.", label: "on one steady beat",
                                     evidence: "off by \(Int((wander * beat * 1000).rounded())) ms on average, at about \(pulse.bpm) beats a minute",
                                     correction: .retime(to: Self.grid(from: events[0].time, pulse.steps, beat))))
            }
        }
        return loop.map { habits(found, loop: $0, unit: unit, beat: beat, stray: stray) } ?? found
    }

    private static func grid(from start: Double, _ steps: [Double], _ beat: Double) -> [Double] {
        steps.reduce(into: [start]) { $0.append($0[$0.count - 1] + $1 * beat) }
    }

    /// Steady speeding up or slowing down, as opposed to one thing going wrong.
    private func drift(_ pulse: Pulse) -> Finding? {
        let beat = pulse.secondsPerBeat, n = pulse.errors.count
        guard n >= 5 else { return nil }
        let x = (0..<n).map(Double.init), y = zip(pulse.steps, pulse.errors).map { log($0 * beat + $1) - log($0 * beat) }
        let mx = mean(x), my = mean(y)
        let sxx = mean(x.map { ($0 - mx) * ($0 - mx) }), syy = mean(y.map { ($0 - my) * ($0 - my) }), sxy = mean(zip(x, y).map { ($0 - mx) * ($1 - my) })
        guard sxx > 0, syy > 0 else { return nil }
        let slope = sxy / sxx, change = exp(slope * Double(n - 1)) - 1
        guard sxy * sxy / (sxx * syy) > 0.6, abs(change) > 0.1 else { return nil }
        let from = (60 / (beat * exp(my - slope * mx))).rounded(), to = (60 / (beat * exp(my + slope * (Double(n - 1) - mx)))).rounded()
        let faster = change < 0
        return Finding(kind: faster ? .speeding : .slowing, amount: abs(change), severity: abs(change) * 4, confidence: pulse.confidence, place: "the whole take",
                       say: "You \(faster ? "sped up" : "slowed down") as you went, from \(Int(from)) to \(Int(to)).", label: "at one speed",
                       evidence: "\(Int(from)) to \(Int(to)) beats a minute", correction: .retime(to: Self.grid(from: events[0].time, pulse.steps, 60 / from)))
    }

    /// In chords that go round, the same slip in the same place each time is one thing to say, not three.
    private func habits(_ found: [Finding], loop: Int, unit: String, beat: Double, stray: [Double]) -> [Finding] {
        var found = found, dropped = Set<Int>(), order: [String] = [], groups: [String: [Int]] = [:]
        for (i, finding) in found.enumerated() {
            guard let event = finding.event, finding.error != nil else { continue }
            let key = "\(event % loop) \(finding.kind == .stretch ? Finding.Kind.late : finding.kind)"
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(i)
        }
        for indices in order.compactMap({ groups[$0] }) {
            let first = found[indices[0]], position = first.event! % loop, place = self.place(ofRound: position, unit)
            if indices.count > 1, Double(indices.count) >= Double(rounds) * 0.6 {
                dropped.formUnion(indices.dropFirst())
                let amount = mean(indices.map { found[$0].amount })
                let small = amount < 0.1 || amount * beat < 2.6 * mean(stray.map(abs))
                let moves = indices.map { Correction.Move(event: found[$0].event!, by: -found[$0].error!, andAfter: found[$0].kind == .pause || found[$0].kind == .jump) }
                var habit = first
                habit.habit = position; habit.amount = amount; habit.severity = small ? 0.2 : min(1.2, 0.6 + amount * 2)
                habit.place = place; habit.label = "with \(place) on time"
                switch first.kind {
                case .late: habit.say = "Each time round, \(place) comes in late."
                case .early: habit.say = "Each time round, \(place) comes in early."
                case .jump: habit.say = "Each time round, \(place) jumps in early."
                default: habit.say = "Each time round, you stop before \(place)."
                }
                habit.evidence = "\(Int((mean(indices.map { abs(found[$0].error!) }) * 1000).rounded())) ms, in \(indices.count) of \(rounds) rounds"
                habit.correction = .move(moves)
                found[indices[0]] = habit
            } else if first.kind != .stretch {
                for i in indices {
                    if rounds > 2, found[i].amount < 0.35 {
                        found[i].severity = min(found[i].severity, 0.3); found[i].quiet = "It happened once, and not on the other rounds."
                    }
                    let when = Wording.ordinal(found[i].event! / loop).map { "the \($0) time round" } ?? "one time round"
                    found[i].place = place
                    found[i].say = Self.sentence(found[i].kind, place).dropLast() + ", \(when)."
                }
            }
        }
        return found.enumerated().filter { !dropped.contains($0.offset) }.map(\.element)
    }
    private func place(ofRound position: Int, _ unit: String) -> String { "the \(Wording.ordinal(position) ?? "last") \(unit)" }

    // MARK: Touch

    private func touch(unit: String) -> [Finding] {
        let full = events.filter { $0.notes.count > 2 }
        var found: [Finding] = []
        if canJudgeTouch, full.count > 2 {
            let lead = mean(full.map { Double($0.top.loudness) - mean($0.notes.dropLast().map { Double($0.loudness) }) })
            if lead < -3 {
                found.append(Finding(kind: .buried, amount: -lead / 20, severity: min(1, 0.35 - lead / 25), confidence: 0.9 * mean(full.map(\.certainty)), place: "the top notes",
                                     say: "The tune is on top, and I can barely hear it.", label: "with the top singing",
                                     evidence: "top notes \(Int((-lead).rounded())) softer than the rest (of 127)", correction: .liftTop))
            }
        }
        if full.count > 1, median(full.map(\.spread)) < 0.03 {
            for (i, event) in events.enumerated() where event.notes.count > 2 && event.spread > 0.045 {
                let place = self.place(i, unit)
                found.append(Finding(kind: .ragged, event: i, amount: event.spread * 5, severity: min(0.7, event.spread * 6), confidence: 0.8 * event.certainty, place: place,
                                     say: "The fingers in \(place) landed one after another.", label: "with \(place) together",
                                     evidence: "spread over \(Int((event.spread * 1000).rounded())) ms; about 30 is normal", correction: .together(event: i)))
            }
        }
        return found
    }

    // MARK: Between takes

    /// The same phrase again, allowing for a slip or two.
    func isSamePhrase(as other: Reading) -> Bool {
        let mine = events.map(\.pitches), theirs = other.events.map(\.pitches)
        guard !mine.isEmpty else { return false }
        let shared = mine.indices.filter { i in (i - 1...i + 1).contains { theirs.indices.contains($0) && theirs[$0] == mine[i] } }.count
        return Double(shared) / Double(max(mine.count, theirs.count)) >= 0.6
    }

    /// Chords short and steady enough to play a melody over.
    public var canPlayOver: Bool {
        let length = loop ?? events.count
        return tune == nil && (2...8).contains(length) && events.prefix(length).allSatisfy { $0.notes.count > 2 } && (pulse?.confidence ?? 0) > 0.3
    }
}
