import SwiftUI
import CoreText
import PianoCore

/// The lesson's colors: ink on paper, the teacher's blue pencil, and the red felt above the keys.
enum Paper {
    private static func pair(_ light: UInt32, _ dark: UInt32) -> Color {
        func color(_ hex: UInt32) -> NSColor { NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1) }
        return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? color(dark) : color(light) })
    }
    static let page = pair(0xFFFFFF, 0x151413)
    static let ink = pair(0x141312, 0xF1EDE6)
    static let soft = pair(0x6A6662, 0xA19B94)
    static let line = pair(0xD6D3CF, 0x3D3A37)
    static let fill = pair(0xF1EFED, 0x262322)
    static let pencil = pair(0x1D4FD7, 0x93B2FF)
    static let felt = pair(0xA8112A, 0x7E1023)
    static func color(_ ink: InkColor) -> Color {
        switch ink { case .ink: return self.ink; case .pencil: return pencil; case .soft: return soft; case .line: return line }
    }
}

extension GraphicsContext {
    func draw(_ page: InkPage) {
        for mark in page.marks {
            let shading = Shading.color(Paper.color(mark.color).opacity(mark.opacity))
            switch mark.shape {
            case .fill(let path): fill(path.path, with: shading)
            case .stroke(let path, let width): stroke(path.path, with: shading, style: StrokeStyle(lineWidth: width, lineCap: mark.color == .pencil ? .round : .butt, lineJoin: .round))
            case .symbol(let text, let box): if let path = MusicSymbol.path(text, in: box) { fill(path, with: shading) }
            case .text(let text, let at, let size, let serif):
                let resolved = resolve(Text(text).font(serif ? .system(size: size, weight: .bold, design: .serif) : .system(size: size, weight: .medium)).foregroundColor(Paper.color(mark.color).opacity(mark.opacity)))
                draw(resolved, at: CGPoint(x: at.x, y: at.y - resolved.firstBaseline(in: CGSize(width: 1000, height: 200))), anchor: .topLeading)
            }
        }
    }
}
extension InkPath {
    var path: Path {
        Path { path in
            for element in elements {
                switch element {
                case .move(let p): path.move(to: p)
                case .line(let p): path.addLine(to: p)
                case .quad(let p, let c): path.addQuadCurve(to: p, control: c)
                case .close: path.closeSubpath()
                }
            }
        }
    }
}

/// Clefs and sharps as outlines, scaled to a box so it doesn't matter which system font draws them.
enum MusicSymbol {
    nonisolated(unsafe) private static var outlines: [String: CGPath] = [:]
    static func path(_ text: String, in box: CGRect) -> Path? {
        guard let outline = outlines[text] ?? load(text) else { return nil }
        let bounds = outline.boundingBoxOfPath
        guard bounds.height > 0 else { return nil }
        // Keep the symbol's own proportions, and center it across the box.
        let scale = box.height / bounds.height, left = box.midX - bounds.width * scale / 2
        return Path(outline).applying(CGAffineTransform(a: scale, b: 0, c: 0, d: -scale, tx: left - bounds.minX * scale, ty: box.maxY + bounds.minY * scale))
    }
    private static func load(_ text: String) -> CGPath? {
        let base = CTFontCreateWithName("Apple Symbols" as CFString, 200, nil)
        let font = CTFontCreateForString(base, text as CFString, CFRange(location: 0, length: text.utf16.count))
        var characters = Array(text.utf16), glyphs = [CGGlyph](repeating: 0, count: characters.count)
        guard CTFontGetGlyphsForCharacters(font, &characters, &glyphs, characters.count), let path = CTFontCreatePathForGlyph(font, glyphs[0], nil) else { return nil }
        outlines[text] = path
        return path
    }
}

/// All 88 keys, as they are under the player's hands.
struct LessonKeys: View {
    var player: Set<Int>
    var teacher: Set<Int>
    var next: Int?
    var press: (Int, Int) -> Void
    var release: (Int) -> Void
    @State private var held: Int?
    var body: some View {
        GeometryReader { proxy in
            let layout = KeyboardLayout(lower: 21, upper: 108, width: proxy.size.width), height = proxy.size.height
            Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.05)))
                for pitch in layout.whites {
                    let rect = layout.rect(pitch, height: size.height).insetBy(dx: 0.5, dy: 0), key = Path(roundedRect: CGRect(x: rect.minX, y: -4, width: rect.width, height: rect.height + 2), cornerRadius: 3)
                    context.fill(key, with: .linearGradient(Gradient(stops: [.init(color: Color(red: 0.86, green: 0.845, blue: 0.82), location: 0), .init(color: Color(red: 0.985, green: 0.98, blue: 0.97), location: 0.14), .init(color: Color(red: 1, green: 0.998, blue: 0.985), location: 1)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                    if let color = tint(pitch, black: false) { context.fill(key, with: .color(color)) }
                    if next == pitch, tint(pitch, black: false) == nil { context.fill(Path(ellipseIn: CGRect(x: rect.midX - 4.5, y: rect.maxY - 21, width: 9, height: 9)), with: .color(Self.blue)) }
                    if pitch == 60 { context.draw(Text("C").font(.system(size: 9, weight: .medium)).foregroundColor(.black.opacity(0.35)), at: CGPoint(x: rect.midX, y: rect.maxY - (next == 60 ? 30 : 10))) }
                }
                for pitch in 21...108 where Note.isBlack(pitch) {
                    let rect = layout.rect(pitch, height: size.height), pressed = tint(pitch, black: true)
                    context.fill(Path(roundedRect: rect.offsetBy(dx: 1.5, dy: pressed == nil ? 3 : 1), cornerRadius: 3), with: .color(.black.opacity(0.3)))
                    context.fill(Path(roundedRect: CGRect(x: rect.minX, y: -4, width: rect.width, height: rect.height + 4), cornerRadius: 2.5), with: .linearGradient(Gradient(colors: [Color(white: 0.02), Color(red: 0.2, green: 0.19, blue: 0.18), Color(white: 0.02)]), startPoint: CGPoint(x: rect.minX, y: 0), endPoint: CGPoint(x: rect.maxX, y: 0)))
                    if let pressed { context.fill(Path(roundedRect: CGRect(x: rect.minX, y: -4, width: rect.width, height: rect.height + 4), cornerRadius: 2.5), with: .color(pressed)) }
                    if next == pitch, pressed == nil { context.fill(Path(ellipseIn: CGRect(x: rect.midX - 4, y: rect.maxY - 15, width: 8, height: 8)), with: .color(Color(red: 0.58, green: 0.7, blue: 1))) }
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                let black = (21...108).filter(Note.isBlack).first { layout.rect($0, height: height).contains(value.location) }
                let key = black ?? layout.whites.first { layout.rect($0, height: height).contains(value.location) }
                guard key != held else { return }
                if let held { release(held) }
                held = key
                // Nearer the front of the key is louder.
                if let key { press(key, 45 + Int(min(1, max(0, value.location.y / height)) * 55)) }
            }.onEnded { _ in if let held { release(held) }; held = nil })
        }
        .accessibilityElement().accessibilityLabel("Piano keyboard. Click or drag to play.")
    }
    private static let blue = Color(red: 0.3, green: 0.47, blue: 0.93)
    private func tint(_ pitch: Int, black: Bool) -> Color? {
        if player.contains(pitch) { return black ? Color(red: 0.5, green: 0.47, blue: 0.44) : Color(red: 0.6, green: 0.57, blue: 0.53) }
        return teacher.contains(pitch) ? Self.blue : nil
    }
}
