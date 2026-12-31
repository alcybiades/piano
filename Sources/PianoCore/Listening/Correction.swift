import Foundation

extension Reading {
    /// The take as it was played, for hearing back.
    public var asPlayed: [PlayedNote] { events.flatMap(\.notes).map(PlayedNote.init) }

    /// The player's own notes with only this one thing changed. Against a known tune, just the bars around it.
    public func corrected(_ finding: Finding) -> [PlayedNote] {
        switch finding.correction {
        case .none: return asPlayed
        case .move(let moves): return Self.moved(asPlayed, moves)
        case .retime(let target): return retimed(to: target)
        case .liftTop:
            return events.flatMap { event in
                event.notes.enumerated().map { i, note in
                    var played = PlayedNote(note)
                    if event.notes.count > 2, i == event.notes.count - 1 { played.loudness = min(112, note.loudness + 26); played.changed = true }
                    else { played.loudness = max(20, note.loudness - 12) }
                    return played
                }
            }
        case .together(let target):
            return events.enumerated().flatMap { i, event in
                event.notes.map { note in
                    var played = PlayedNote(note)
                    if i == target { played.start = event.time; played.changed = true }
                    return played
                }
            }
        case .corner(let slower): return corner(finding, slower: slower)
        }
    }

    /// Moves events one after another. Each move changes one event, or it and everything after it, and nothing else.
    static func moved(_ notes: [PlayedNote], _ moves: [Correction.Move]) -> [PlayedNote] {
        moves.reduce(notes) { notes, move in
            let events = Cluster.group(notes)
            guard events.indices.contains(move.event) else { return notes }
            let from = events[move.event].time, to = from + move.by
            return events.enumerated().flatMap { i, event in
                event.notes.map { note in
                    var note = note
                    if i == move.event || (move.andAfter && i > move.event) {
                        note.start += move.by
                        if move.andAfter { note.end += move.by }
                        note.end = max(note.end, note.start + 0.08)
                        if i == move.event { note.changed = true }
                    } else if event.time < from, abs(note.end - from) < 0.3 {
                        // A note that led into the moved one still does.
                        note.end = max(note.start + 0.08, to - max(0.01, from - note.end))
                    }
                    return note
                }
            }
        }
    }

    private func retimed(to target: [Double]) -> [PlayedNote] {
        let source = events.map(\.time)
        guard source.count >= 2, target.count == source.count else { return asPlayed }
        func map(_ time: Double) -> Double {
            var i = 0
            while i < source.count - 2, time > source[i + 1] { i += 1 }
            return target[i] + (time - source[i]) * (target[i + 1] - target[i]) / (source[i + 1] - source[i])
        }
        return asPlayed.map { note in
            var note = note
            let length = note.end - note.start
            note.start = map(note.start); note.end = note.start + length; note.changed = true
            return note
        }
    }

    /// A small stretch around one event.
    func around(_ event: Int, in notes: [PlayedNote]) -> [PlayedNote] {
        let from = events[max(0, event - 2)].time - 0.06, to = event + 2 < events.count ? events[event + 2].time - 0.06 : .infinity
        let part = notes.filter { $0.start >= from && $0.start < to }, first = part.map(\.start).min() ?? 0
        return part.map { var note = $0; note.start -= first; note.end -= first; return note }
    }
}

extension Array where Element == PlayedNote {
    func slowed(by factor: Double) -> [PlayedNote] {
        map { var note = $0; note.start *= factor; note.end *= factor; return note }
    }
}
