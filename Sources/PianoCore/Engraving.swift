import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

public struct EngravedNote: Equatable, Sendable {
    public var pitch: Int, beat: Double, length: Double, bar: Int
    public init(pitch: Int, beat: Double, length: Double, bar: Int) { self.pitch = pitch; self.beat = beat; self.length = length; self.bar = bar }
}

/// A pencil mark the teacher makes on the printed tune.
public enum PencilMark: Equatable, Sendable {
    case ring(note: Int)
    case pause(before: Int)
    case bracket(bar: Int)
    case wave(notes: Set<Int>)
}

/// Prints a one-line tune as sheet music.
public struct Engraving: Sendable {
    public var notes: [EngravedNote]
    public var beatsPerBar: Int
    public var sharps: Int
    public var gap = 10.0
    public init(notes: [EngravedNote], beatsPerBar: Int, sharps: Int = 0, gap: Double = 10) {
        self.notes = notes; self.beatsPerBar = beatsPerBar; self.sharps = sharps; self.gap = gap
    }
    public var bars: Int { (notes.last?.bar ?? 0) + 1 }
    public static func barsPerRow(width: Double) -> Int { width > 820 ? 4 : width > 520 ? 3 : 2 }

    public struct Look: Sendable {
        public var note: @Sendable (Int) -> InkColor
        public var wrong: [(slot: Int, pitch: Int)] = []
        public var pencil: [PencilMark] = []
        public var next: Int?
        public init(note: @escaping @Sendable (Int) -> InkColor = { _ in .ink }) { self.note = note }
    }

    public static func rowHeight(gap: Double) -> Double { gap * 11.6 }
    public func rowHeight() -> Double { Self.rowHeight(gap: gap) }
    public func rows(width: Double) -> Int { (bars + Self.barsPerRow(width: width) - 1) / Self.barsPerRow(width: width) }

    /// The tune on as many rows as it needs, and the row that holds each note.
    public func page(width: Double, bars range: ClosedRange<Int>? = nil, look: Look) -> (page: InkPage, row: [Int: Int]) {
        let shown = range ?? 0...max(0, bars - 1), per = range == nil ? Self.barsPerRow(width: width) : range!.count
        let rows = (shown.count + per - 1) / per
        var page = InkPage(size: CGSize(width: width, height: Double(rows) * rowHeight())), rowOf: [Int: Int] = [:]
        for row in 0..<rows {
            let first = shown.lowerBound + row * per, last = min(shown.upperBound, first + per - 1)
            let used = width * Double(last - first + 1) / Double(per)
            for index in draw(&page, x: 0, y: Double(row) * rowHeight() + gap * 3.7, width: used, bars: first...last, opening: row == 0, number: range == nil && row > 0, look: look) { rowOf[index] = row }
        }
        return (page, rowOf)
    }

    private struct Placed { var note: EngravedNote; var index: Int; var x: Double; var y: Double }

    private func draw(_ page: inout InkPage, x: Double, y top: Double, width: Double, bars: ClosedRange<Int>, opening: Bool, number: Bool, look: Look) -> [Int] {
        let s = gap, bottom = top + 4 * s, e4 = StaffPosition.line(64), middle = StaffPosition.line(71)
        func height(_ pitch: Int) -> Double { bottom - Double(StaffPosition.line(pitch) - e4) * s / 2 }
        for i in 0..<5 { page.stroke(.segment(x, top + Double(i) * s, x + width, top + Double(i) * s), .line) }

        // Clef, key and time. Each symbol is fitted to a box measured in staff spaces.
        var lead = s * 0.4
        page.symbol("\u{1D11E}", CGRect(x: x + lead, y: top - s * 1.45, width: s * 2.65, height: s * 7.1), .ink); lead += s * 3.2
        for i in 0..<sharps {
            let row = [0.0, 1.5, -0.5, 1, 2.5, 0.5, 2][i % 7]
            page.symbol("\u{266F}", CGRect(x: x + lead, y: top + (row - 1.35) * s, width: s * 0.95, height: s * 2.7), .ink); lead += s * 1.05
        }
        if opening {
            if sharps > 0 { lead += s * 0.35 }
            page.text("\(beatsPerBar)", x: x + lead, y: top + 2 * s - s * 0.12, size: s * 2.75, serif: true, .ink)
            page.text("4", x: x + lead, y: bottom - s * 0.12, size: s * 2.75, serif: true, .ink); lead += s * 1.9
        }
        if number { page.text("\(bars.lowerBound + 1)", x: x, y: top - s * 2.1, size: 11, .soft) }
        lead += s * 0.7

        let barWidth = (width - lead) / Double(bars.count)
        for bar in bars {
            let end = x + lead + Double(bar - bars.lowerBound + 1) * barWidth - 0.5
            if bar == self.bars - 1 {
                page.stroke(.segment(end - s * 0.75, top, end - s * 0.75, bottom), .soft)
                page.stroke(.segment(end - 1, top - 0.5, end - 1, bottom + 0.5), .soft, width: 3)
            } else { page.stroke(.segment(end, top, end, bottom), .line) }
        }

        // Longer notes get more room, but not in proportion.
        var used: [Int: Double] = [:], placed: [Placed] = []
        for (index, note) in notes.enumerated() where bars.contains(note.bar) {
            placed.append(Placed(note: note, index: index, x: used[note.bar, default: 0], y: height(note.pitch)))
            used[note.bar, default: 0] += pow(note.length, 0.6)
        }
        for i in placed.indices {
            let bar = placed[i].note.bar
            placed[i].x = x + lead + Double(bar - bars.lowerBound) * barWidth + s * 1.5 + placed[i].x / used[bar]! * (barWidth - s * 1.8)
        }

        var groups: [[Placed]] = []
        for p in placed {
            if p.note.length == 0.5, let last = groups.last, last.allSatisfy({ $0.note.length == 0.5 }), last.last!.note.bar == p.note.bar,
               beatsPerBar == 3 || Int(last[0].note.beat) == Int(p.note.beat) { groups[groups.count - 1].append(p) } else { groups.append([p]) }
        }
        for group in groups {
            let up = Double(group.map { StaffPosition.line($0.note.pitch) }.reduce(0, +)) / Double(group.count) < Double(middle)
            let side = up ? s * 0.57 : -s * 0.57
            // A beam leans with the tune, a little.
            let a = group[0], z = group[group.count - 1], lean = group.count > 1 ? max(-s * 0.7, min(s * 0.7, (z.y - a.y) * 0.35)) : 0
            func slope(_ px: Double) -> Double { group.count > 1 ? lean * (px - a.x) / max(1, z.x - a.x) : 0 }
            let stem = s * 3.3, base = up ? group.map { $0.y - stem - slope($0.x) }.min()! : group.map { $0.y + stem - slope($0.x) }.max()!
            for p in group {
                let color = look.note(p.index), line = StaffPosition.line(p.note.pitch)
                var ledger = e4 - 2
                while ledger >= line { let ly = bottom - Double(ledger - e4) * s / 2; page.stroke(.segment(p.x - s, ly, p.x + s, ly), .soft); ledger -= 2 }
                ledger = e4 + 10
                while ledger <= line { let ly = bottom - Double(ledger - e4) * s / 2; page.stroke(.segment(p.x - s, ly, p.x + s, ly), .soft); ledger += 2 }
                if p.note.length < 4 {
                    let end = base + slope(p.x), sx = p.x + side
                    page.stroke(.segment(sx, p.y + (up ? -s * 0.15 : s * 0.15), sx, end), color, width: s * 0.13)
                    if p.note.length == 0.5, group.count == 1 {
                        let d = up ? 1.0 : -1.0; var flag = InkPath()
                        flag.move(sx, end)
                        flag.quad(sx + s * 0.95, end + d * s * 1.75, via: sx + s * 0.1, end + d * s * 0.95)
                        flag.quad(sx + s * 0.62, end + d * s * 2.75, via: sx + s * 1.15, end + d * s * 2.2)
                        flag.quad(sx, end + d * s * 0.95, via: sx + s * 0.85, end + d * s * 1.6)
                        flag.close(); page.fill(flag, color)
                    }
                }
                if p.note.length >= 2 {
                    page.stroke(.ellipse(x: p.x, y: p.y, rx: s * 0.56, ry: s * 0.37, tilt: -0.42), color, width: s * 0.22)
                } else { page.fill(.ellipse(x: p.x, y: p.y, rx: s * 0.67, ry: s * 0.46, tilt: -0.38), color) }
                if [1.5, 3].contains(p.note.length) {
                    let onLine = (line - e4) % 2 == 0
                    page.fill(.ellipse(x: p.x + s * 1.2, y: p.y - (onLine ? s / 2 : 0), rx: s * 0.2, ry: s * 0.2), color)
                }
            }
            if group.count > 1 {
                let x1 = a.x + side - s * 0.065, x2 = z.x + side + s * 0.065, y1 = base + slope(a.x), y2 = base + slope(z.x), thick = up ? s * 0.5 : -s * 0.5
                var beam = InkPath(); beam.move(x1, y1); beam.line(x2, y2); beam.line(x2, y2 + thick); beam.line(x1, y1 + thick); beam.close()
                page.fill(beam, look.note(a.index))
            }
        }

        // What was played instead, as a small cross at the height it sounded.
        for miss in look.wrong { if let p = placed.first(where: { $0.index == miss.slot }) {
            let wx = p.x + s * ([1.5, 3].contains(p.note.length) ? 2.05 : 1.35), wy = height(miss.pitch), d = s * 0.38
            page.stroke(.segment(wx - d, wy - d, wx + d, wy + d), .ink, width: 1.8); page.stroke(.segment(wx + d, wy - d, wx - d, wy + d), .ink, width: 1.8)
        } }
        for mark in look.pencil {
            switch mark {
            case .ring(let index): if let p = placed.first(where: { $0.index == index }) {
                page.stroke(.ellipse(x: p.x + s * 0.35, y: p.y, rx: s * 1.95, ry: s * 1.5, tilt: -0.12, from: 0.05, to: 1.09), .pencil, width: 2) }
            case .pause(let index): if let p = placed.first(where: { $0.index == index }) {
                let px = p.x - s * 1.6
                for dx in [0, s * 0.65] { page.stroke(.segment(px - s * 0.7 + dx, bottom - s * 3.1, px + dx, bottom - s * 4.9), .pencil, width: 2) } }
            case .bracket(let bar) where bars.contains(bar):
                let left = x + lead + Double(bar - bars.lowerBound) * barWidth + 4, right = left + barWidth - 9, y = bottom + s * 3
                var path = InkPath(); path.move(left, y - s * 0.55); path.line(left, y); path.line(right, y); path.line(right, y - s * 0.55)
                page.stroke(path, .pencil, width: 2)
            case .bracket: break
            case .wave(let wanted):
                var run: [Placed] = []
                func flush() {
                    guard run.count > 1 else { run = []; return }
                    let left = run[0].x - s * 0.6, right = run[run.count - 1].x + s * 0.6, y = bottom + s * 2.5, count = max(2, Int((right - left) / (s * 1.05)))
                    var path = InkPath(); path.move(left, y)
                    for i in 0..<count { let step = (right - left) / Double(count), at = left + Double(i) * step; path.quad(at + step, y, via: at + step / 2, y + (i % 2 == 0 ? -s * 0.62 : s * 0.62)) }
                    page.stroke(path, .pencil, width: 2); run = []
                }
                for p in placed { if wanted.contains(p.index) { if let last = run.last, last.index != p.index - 1 { flush() }; run.append(p) } }
                flush()
            }
        }
        if let next = look.next, let p = placed.first(where: { $0.index == next }) {
            let stemIsDown = p.note.length >= 1 && StaffPosition.line(p.note.pitch) >= middle
            let y = min(top, p.y - s * (stemIsDown ? 0.8 : 3.4)) - s * 0.9
            var arrow = InkPath(); arrow.move(p.x, y); arrow.line(p.x - s * 0.5, y - s * 0.75); arrow.line(p.x + s * 0.5, y - s * 0.75); arrow.close(); page.fill(arrow, .pencil)
        }
        return placed.map(\.index)
    }
}
