import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// The lesson page is drawn as a list of marks, so the same page can go to the screen, to a test, or to an SVG file.
public enum InkColor: String, Sendable { case ink, pencil, soft, line }

public struct InkPath: Equatable, Sendable {
    public enum Element: Equatable, Sendable {
        case move(CGPoint), line(CGPoint), quad(CGPoint, control: CGPoint), close
    }
    public var elements: [Element] = []
    public init() {}
    public mutating func move(_ x: Double, _ y: Double) { elements.append(.move(CGPoint(x: x, y: y))) }
    public mutating func line(_ x: Double, _ y: Double) { elements.append(.line(CGPoint(x: x, y: y))) }
    public mutating func quad(_ x: Double, _ y: Double, via cx: Double, _ cy: Double) {
        elements.append(.quad(CGPoint(x: x, y: y), control: CGPoint(x: cx, y: cy)))
    }
    public mutating func close() { elements.append(.close) }
    public static func segment(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) -> InkPath {
        var path = InkPath(); path.move(x1, y1); path.line(x2, y2); return path
    }
    /// An ellipse, optionally tilted, as sixteen short curves. `from` and `to` are turns, so an open pencil ring is possible.
    public static func ellipse(x: Double, y: Double, rx: Double, ry: Double, tilt: Double = 0, from: Double = 0, to: Double = 1) -> InkPath {
        var path = InkPath(); let steps = 16, sweep = (to - from) * 2 * .pi / Double(steps), reach = 1 / cos(sweep / 2)
        func point(_ angle: Double, _ scale: Double) -> (Double, Double) {
            let px = cos(angle) * rx * scale, py = sin(angle) * ry * scale
            return (x + px * cos(tilt) - py * sin(tilt), y + px * sin(tilt) + py * cos(tilt))
        }
        let start = point(from * 2 * .pi, 1); path.move(start.0, start.1)
        for i in 0..<steps {
            let a = from * 2 * .pi + Double(i) * sweep, c = point(a + sweep / 2, reach), p = point(a + sweep, 1)
            path.quad(p.0, p.1, via: c.0, c.1)
        }
        if to - from >= 1 { path.close() }
        return path
    }
    static let headTilt = -0.36
    static func headRadii(_ size: Double) -> (rx: Double, ry: Double) { (size * 0.66, size * 0.47) }
    /// The head of a note, centered on the moment it sounded.
    public static func head(x: Double, y: Double, size: Double) -> InkPath {
        let r = headRadii(size); return .ellipse(x: x, y: y, rx: r.rx, ry: r.ry, tilt: headTilt)
    }
    /// One note as ink: a head where the key went down, and a line for as long as it was held.
    public static func note(x: Double, y: Double, width: Double, size: Double) -> InkPath {
        let (rx, ry) = headRadii(size), tail = max(0.8, size * 0.1), end = x + width
        guard width > rx + 3 else { return head(x: x, y: y, size: size) }
        // Go round the head from just under the line to just over it, so the two are one shape.
        let rise = rx * sin(headTilt), fall = ry * cos(headTilt), reach = (rise * rise + fall * fall).squareRoot()
        let turn = atan2(rise, fall), open = asin(tail / reach)
        var path = ellipse(x: x, y: y, rx: rx, ry: ry, tilt: headTilt, from: (open - turn) / (2 * .pi), to: 1 - (open + turn) / (2 * .pi))
        path.line(end - tail, y - tail)
        path.quad(end, y, via: end, y - tail)
        path.quad(end - tail, y + tail, via: end, y + tail)
        path.close()
        return path
    }
}

public struct InkMark: Equatable, Sendable {
    public enum Shape: Equatable, Sendable {
        case fill(InkPath)
        case stroke(InkPath, width: Double)
        /// A music symbol scaled to fill `box`, so it sits right in whichever font supplies it.
        case symbol(String, box: CGRect)
        /// Text whose baseline starts at `at`.
        case text(String, at: CGPoint, size: Double, serif: Bool)
    }
    public var shape: Shape
    public var color: InkColor
    public var opacity: Double
    public init(_ shape: Shape, _ color: InkColor, opacity: Double = 1) { self.shape = shape; self.color = color; self.opacity = opacity }
}

/// Where a pitch sits on a staff. Black keys sit half a step above the white key below them.
public enum StaffPosition {
    private static let steps: [Double] = [0, 0.5, 1, 1.5, 2, 3, 3.5, 4, 4.5, 5, 5.5, 6]
    public static func exact(_ pitch: Int) -> Double { Double(pitch / 12 * 7) + steps[((pitch % 12) + 12) % 12] }
    public static func line(_ pitch: Int) -> Int { Int(exact(pitch).rounded(.down)) }
}

public struct InkPage: Sendable {
    public var marks: [InkMark] = []
    public var size: CGSize
    public init(size: CGSize) { self.size = size }
    public mutating func fill(_ path: InkPath, _ color: InkColor, opacity: Double = 1) { marks.append(InkMark(.fill(path), color, opacity: opacity)) }
    public mutating func stroke(_ path: InkPath, _ color: InkColor, width: Double = 1, opacity: Double = 1) { marks.append(InkMark(.stroke(path, width: width), color, opacity: opacity)) }
    public mutating func symbol(_ text: String, _ box: CGRect, _ color: InkColor) { marks.append(InkMark(.symbol(text, box: box), color)) }
    public mutating func text(_ text: String, x: Double, y: Double, size: Double, serif: Bool = false, _ color: InkColor) {
        marks.append(InkMark(.text(text, at: CGPoint(x: x, y: y), size: size, serif: serif), color))
    }
}
