import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Draws what a lesson has to show: the printed tune with the player's progress, or their playing as ink on a staff.
public enum LessonPage {
    /// The most time shown across one staff.
    static let window = 11.0

    /// How tall the page wants to be. Zero means it is happy with whatever it gets.
    public static func height(for lesson: LessonSession, width: Double) -> Double {
        if let tune = lesson.tune {
            let rows = (tune.engraving.bars + Engraving.barsPerRow(width: width) - 1) / Engraving.barsPerRow(width: width)
            return Double(rows) * tune.engraving.rowHeight()
        }
        let rows = staves(for: lesson)
        return rows > 1 ? Double(rows) * 190 : 0
    }
    private static func staves(for lesson: LessonSession) -> Int {
        guard !lesson.isListening, let end = lesson.take?.notes.map(\.end).max() else { return 1 }
        return min(4, max(1, Int(((end - 2) / window).rounded(.up))))
    }

    /// The page, and the vertical range worth keeping on screen.
    public static func draw(_ lesson: LessonSession, size: CGSize, now: Double) -> (page: InkPage, focus: ClosedRange<Double>?) {
        if let tune = lesson.tune { return printed(tune, lesson, width: size.width, now: now) }
        var page = InkPage(size: size)
        let rows = staves(for: lesson), height = size.height / Double(rows)
        for row in 0..<rows { staff(&page, lesson, row: row, of: rows, top: Double(row) * height, height: height, now: now) }
        return (page, nil)
    }

    // MARK: A printed tune

    private static func printed(_ tune: Tune, _ lesson: LessonSession, width: Double, now: Double) -> (InkPage, ClosedRange<Double>?) {
        let sounding = Set((lesson.performance?.notes ?? []).filter { note in
            guard let start = lesson.performance?.start else { return false }
            return note.tuneNote != nil && now - start >= note.start && now - start < note.end + 0.06
        }.compactMap(\.tuneNote))
        let demonstrating = lesson.performance?.what == .tune && lesson.reply?.said == nil
        var played = Set<Int>(), wrong: [(slot: Int, pitch: Int)] = []
        if lesson.isListening { played = lesson.heardTuneNotes }
        else if !demonstrating, let reading = lesson.reading, lesson.take != nil {
            for match in reading.matches {
                if match.isRight, let note = match.tuneNote { played.insert(note) }
                else if let slot = match.tuneNote, reading.take.notes.indices.contains(match.played) { wrong.append((slot, reading.take.notes[match.played].pitch)) }
            }
        }
        var look = Engraving.Look(note: { sounding.contains($0) ? .pencil : played.contains($0) ? .ink : .soft })
        look.wrong = wrong; look.next = lesson.nextTuneNote
        var target: Int?
        if !lesson.isListening, let said = lesson.reply?.said ?? lesson.reply?.hunch, said.severity >= 0.4 {
            target = said.tuneNote ?? said.bar.flatMap { bar in tune.melody.firstIndex { $0.bar == bar } }
            switch said.kind {
            case .wrong: if let note = said.tuneNote { look.pencil = [.ring(note: note)] }
            case .pause: if let note = said.tuneNote { look.pencil = [.pause(before: note)] }
            case .brokeOff: if let bar = said.bar { look.pencil = [.bracket(bar: bar)] }
            case .runs, .drag, .limp: look.pencil = [.wave(notes: Set(tune.melody.indices.filter { tune.melody[$0].length < 1 && played.contains($0) }))]
            default: break
            }
        }
        let engraving = tune.engraving, drawn = engraving.page(width: width, look: look)
        let focus = sounding.min() ?? (lesson.isListening ? lesson.tuneNote ?? 0 : target)
        let row = focus.flatMap { drawn.row[$0] }
        return (drawn.page, row.map { Double($0) * engraving.rowHeight()...Double($0 + 1) * engraving.rowHeight() })
    }

    // MARK: Free playing. Distance is time and weight is touch.

    private static let bass = [43, 47, 50, 53, 57], treble = [64, 67, 71, 74, 77]

    private static func staff(_ page: inout InkPage, _ lesson: LessonSession, row: Int, of rows: Int, top: Double, height: Double, now: Double) {
        let live = lesson.isListening
        let heard = live ? lesson.soFar(at: now) : lesson.take
        let mine = heard?.notes.map(PlayedNote.init) ?? []
        let theirs: [PlayedNote] = live ? lesson.duet.filter { $0.start <= now }.map { note in
            var n = note; let start = heard?.startedAt ?? now; n.start -= start; n.end = min(n.end, now) - start; return n
        } : lesson.duet
        let playing = lesson.performance, clock = playing.map { now - $0.start } ?? 0
        // Something played as an answer has no take behind it, so it is drawn by itself.
        let alone = playing.map { $0.what == .other || $0.what == .tune } ?? false
        let corrected = alone ? [] : lesson.reply?.corrected ?? []

        let pitches = (alone ? playing!.notes : mine + corrected + theirs).map(\.pitch)
        let low = StaffPosition.exact(min(41, pitches.min() ?? 60)), high = StaffPosition.exact(max(79, pitches.max() ?? 60))
        let foot = 46.0, head = 10.0, step = min(13, (height - foot - head) / (high - low))
        let above = (height - foot - head - step * (high - low)) / 2
        func y(_ pitch: Int) -> Double { top + head + above + (high - StaffPosition.exact(pitch)) * step }
        for pitch in bass + treble { page.stroke(.segment(0, y(pitch), page.size.width, y(pitch)), .line) }
        page.symbol("\u{1D11E}", CGRect(x: 2, y: y(77) - step * 2.9, width: step * 5.3, height: step * 14.2), .soft)
        page.symbol("\u{1D122}", CGRect(x: 2, y: y(57) - step * 0.1, width: step * 5.4, height: step * 6.3), .soft)
        let left = max(44, step * 7.5), right = page.size.width - 14
        guard !pitches.isEmpty else { return }

        let everything = alone ? playing!.notes : mine + corrected + theirs
        let end = everything.map(\.end).max() ?? 1
        let elapsed = live ? now - (heard?.startedAt ?? now) : 0
        let span = live ? max(5, min(window, elapsed + 0.6)) : max(1.5, end / Double(rows))
        let from = live ? max(0, elapsed + 0.6 - window) : Double(row) * span
        func x(_ time: Double) -> Double { left + (time - from) / span * (right - left) }
        func weight(_ loudness: Int) -> Double { step * (0.75 + 1.75 * pow(Double(loudness) / 127, 1.4)) }
        func ink(_ note: PlayedNote, _ color: InkColor, _ opacity: Double = 1, outline: Bool = false) {
            guard note.end > from, note.start < from + span, x(note.start) >= left - 2 else { return }
            let size = weight(note.loudness), path = InkPath.brush(x: x(note.start), y: y(note.pitch), width: x(note.end) - x(note.start) - 2, height: size)
            // Notes outside the staves get a short line through them, as printed music does.
            if [60, 61].contains(note.pitch) || note.pitch >= 81 || note.pitch <= 40 { page.stroke(.segment(x(note.start) - 5, y(note.pitch), x(note.start) + size + 5, y(note.pitch)), .line) }
            if outline { page.stroke(path, color, width: 1.6, opacity: opacity) } else { page.fill(path, color, opacity: opacity) }
        }

        if alone { for note in playing!.notes { ink(note, .pencil, note.start <= clock ? 1 : 0.28) } }
        else if playing?.what == .corrected {
            for note in mine { ink(note, .ink, 0.14) }
            for note in corrected { ink(note, .pencil, note.start <= clock ? 1 : 0.28) }
        } else {
            let following = playing?.what == .asPlayed
            for note in mine { ink(note, .ink, following && note.start > clock ? 0.28 : 1) }
            for note in theirs { ink(note, .pencil, following && note.start > clock ? 0.28 : 1) }
            let everywhere: Set<Finding.Kind> = [.buried, .uneven, .speeding, .slowing]
            if !live, let said = lesson.reply?.said, !everywhere.contains(said.kind) { for note in corrected where note.changed { ink(note, .pencil, outline: true) } }
        }
        guard !live, !alone, let reading = lesson.reading, lesson.take != nil else { return }
        beats(&page, lesson, reading, corrected: corrected, base: top + height - foot + 16, x: x, inside: left - 6...right, firstRow: row == 0)
    }

    /// Dots for the beat it heard, and chord names under what was played.
    private static func beats(_ page: inout InkPage, _ lesson: LessonSession, _ reading: Reading, corrected: [PlayedNote], base: Double, x: (Double) -> Double, inside: ClosedRange<Double>, firstRow: Bool) {
        if let pulse = reading.pulse, pulse.confidence > 0.25, reading.pulseEvents.count == pulse.steps.count + 1 {
            for time in beatTimes(reading, pulse, corrected) where inside.contains(x(time)) { page.fill(.ellipse(x: x(time) + 3, y: base, rx: 3, ry: 3), .pencil) }
        }
        var edge = -Double.infinity
        for event in reading.events {
            guard let chord = event.chord else { continue }
            let label = shortChord(event, chord), at = x(event.time), width = Double(label.count) * 9
            if at > edge, inside.contains(at), at + width < inside.upperBound + 14 { page.text(label, x: at, y: base + 24, size: 14, .soft); edge = at + width + 8 }
        }
        if firstRow, let pulse = reading.pulse, pulse.confidence > 0.25, !reading.events.contains(where: { $0.chord != nil }) {
            page.text("The dots are the beat I heard, about \(pulse.bpm) a minute", x: inside.lowerBound + 6, y: base + 24, size: 14, .soft)
        }
    }
    /// The beat as they meant it: steps of the pulse, placed where they fit the whole take best.
    static func beatTimes(_ reading: Reading, _ pulse: Pulse, _ corrected: [PlayedNote]) -> [Double] {
        let times = reading.pulseEvents.map { reading.events[$0].time }
        var ideal = [0.0]; for step in pulse.steps { ideal.append(ideal[ideal.count - 1] + step * pulse.secondsPerBeat) }
        let offsets = zip(times, ideal).map { $0 - $1 }.sorted()
        return ideal.map { $0 + offsets[offsets.count / 2] }
    }
    /// Such as "Am7" or "G/B", for under the staff.
    static func shortChord(_ event: Struck, _ name: String) -> String {
        var text = name
        for (long, short) in [(" major seven", "maj7"), (" minor seven", "m7"), (" minor", "m"), (" seven", "7"), (" diminished", "dim"), (" suspended", "sus4"), (" add nine", "add9"), (" augmented", "aug"), (" over ", "/")] {
            text = text.replacingOccurrences(of: long, with: short)
        }
        return text
    }
}

extension Tune {
    public var engraving: Engraving {
        Engraving(notes: melody.map { EngravedNote(pitch: $0.pitch, beat: $0.beat, length: $0.length, bar: $0.bar) }, beatsPerBar: Int(beatsPerBar), sharps: max(0, sharps))
    }
}
