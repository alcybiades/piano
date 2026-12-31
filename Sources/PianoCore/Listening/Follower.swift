import Foundation

/// Follows a player through music that is known: a printed tune, or their own chords going round.
/// Works note by note as they play, and survives wrong notes, extra notes, stops, skips and starting again.
struct Follower: Sendable {
    struct Item: Sendable { var pitches: [Int]; var beat: Double; var startsBar: Bool }
    struct Heard: Sendable {
        /// Best guess at where they are.
        var item: Int
        /// They played what's written there.
        var isHit: Bool
        var isExtra: Bool
        /// 1 for the next note. Anything else means they skipped or went back.
        var moved: Int
    }
    let items: [Item]
    private(set) var secondsPerBeat: Double
    /// Lowest cost of having just played each item, and of having just played an extra note while at it.
    private var onItem: [Double] = []
    private var extraAt: [Double] = []
    private struct Step: Sendable { var cameFrom: [Int32]; var wasExtra: [Bool] }
    private var history: [Step] = []
    private var played: [(pitches: [Int], time: Double)] = []
    private var place: (item: Int, time: Double)?

    init(items: [Item], secondsPerBeat: Double) { self.items = items; self.secondsPerBeat = secondsPerBeat }

    private func mismatch(_ pitches: [Int], _ item: Int) -> Double {
        let wanted = items[item].pitches
        if wanted.count == 1 {
            let want = wanted[0]
            if pitches.contains(want) { return 0 }
            if pitches.contains(where: { Harmony.pitchClass($0) == Harmony.pitchClass(want) }) { return 0.25 }
            return pitches.contains { abs($0 - want) <= 2 } ? 0.95 : 1.2
        }
        let a = Set(pitches.map(Harmony.pitchClass)), b = Set(wanted.map(Harmony.pitchClass))
        return 1.2 * (1 - Double(a.intersection(b).count) / Double(max(a.count, b.count)))
    }

    /// The cheapest state: an item, and whether the last note was extra.
    private var cheapest: (item: Int, isExtra: Bool) {
        var item = 0, isExtra = false
        for i in items.indices {
            if onItem[i] < (isExtra ? extraAt[item] : onItem[item]) - 1e-9 { item = i; isExtra = false }
            if extraAt[i] < (isExtra ? extraAt[item] : onItem[item]) - 1e-9 { item = i; isExtra = true }
        }
        return (item, isExtra)
    }

    mutating func hear(_ pitches: [Int], at time: Double) -> Heard {
        guard !items.isEmpty, !pitches.isEmpty else { return Heard(item: 0, isHit: false, isExtra: true, moved: 1) }
        let n = items.count
        var nextOn = Array(repeating: 0.0, count: n), nextExtra = nextOn
        if let last = played.last {
            let gap = time - last.time, paused = gap > 1.7 * secondsPerBeat
            let cost = (0..<n).map { min(onItem[$0], extraAt[$0]) }
            var step = Step(cameFrom: Array(repeating: -1, count: n), wasExtra: (0..<n).map { onItem[$0] > extraAt[$0] })
            // Cheapest place to have jumped back from, for each item: itself or anything later.
            var later = Array(repeating: n - 1, count: n)
            for i in stride(from: n - 2, through: 0, by: -1) { later[i] = cost[i] <= cost[later[i + 1]] ? i : later[i + 1] }
            var earlier = 0 // cheapest place more than three notes before
            for i in 0..<n {
                // Going back is likelier after a pause, and people restart at the beginning of a bar.
                let jump = (items[i].startsBar ? 1.5 : 2.2) + (paused ? -0.5 : 0.5)
                var best = Double.infinity, from = -1
                func consider(_ q: Int, _ extraCost: Double) { let c = cost[q] + extraCost; if c < best { best = c; from = q } }
                if i > 3 { if cost[i - 4] < cost[earlier] { earlier = i - 4 }; consider(earlier, jump + 0.8) }
                if i > 2 { consider(i - 3, 1.8) }
                if i > 1 { consider(i - 2, 0.9) }
                if i > 0 { consider(i - 1, 0) }
                consider(later[i], jump)
                nextOn[i] = best + mismatch(pitches, i); step.cameFrom[i] = Int32(from)
                nextExtra[i] = cost[i] + (gap < 0.12 ? 0.6 : 0.9)
            }
            history.append(step)
        } else {
            for i in 0..<n {
                nextOn[i] = mismatch(pitches, i) + (i == 0 ? 0 : items[i].startsBar ? 0.8 : 2)
                nextExtra[i] = i == 0 ? 1 : 9
            }
            history.append(Step(cameFrom: [], wasExtra: []))
        }
        onItem = nextOn; extraAt = nextExtra
        played.append((pitches, time))
        let (item, isExtra) = cheapest, isHit = !isExtra && mismatch(pitches, item) < 0.5, before = place
        if isHit {
            if let before, item > before.item, item - before.item < 4 {
                let beat = (time - before.time) / (items[item].beat - items[before.item].beat)
                if beat > secondsPerBeat * 0.6, beat < secondsPerBeat * 1.6 { secondsPerBeat += 0.5 * (beat - secondsPerBeat) }
            }
            place = (item, time)
        }
        return Heard(item: item, isHit: isHit, isExtra: isExtra, moved: isHit ? before.map { item - $0.item } ?? 1 : 1)
    }

    /// The whole story once they've stopped: which printed note each played note was. Better than the live guesses, because it knows what came next.
    func story() -> [Matched] {
        guard !played.isEmpty else { return [] }
        var (item, isExtra) = cheapest, matches: [Matched] = []
        for i in played.indices.reversed() {
            matches.append(Matched(played: i, time: played[i].time, tuneNote: isExtra ? nil : item, isRight: !isExtra && mismatch(played[i].pitches, item) < 0.5))
            guard i > 0 else { break }
            let from = isExtra ? item : Int(history[i].cameFrom[item])
            isExtra = history[i].wasExtra[from]; item = from
        }
        matches.reverse()
        var previous: Int?
        for i in matches.indices {
            guard let note = matches[i].tuneNote else { continue }
            if let previous, note <= previous || note > previous + 3 { matches[i].jumpedFrom = previous }
            previous = note
        }
        return matches
    }
}

extension Tune {
    var items: [Follower.Item] {
        melody.map { Follower.Item(pitches: [$0.pitch], beat: $0.beat, startsBar: $0.beat.truncatingRemainder(dividingBy: beatsPerBar) == 0) }
    }
    /// Lower keys than these are the player's own left hand.
    public func isMelody(_ pitch: Int) -> Bool { pitch >= min(55, melody.map(\.pitch).min() ?? 55) }
}
