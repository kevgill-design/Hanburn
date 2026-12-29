import SwiftUI
import AppKit
import CoreText

enum DesignTextAlignment: String, CaseIterable, Codable, Identifiable {
    case left = "Left", center = "Centre", right = "Right"
    var id: String { rawValue }
    func offset(for width: CGFloat) -> CGFloat {
        switch self {
        case .left: 0
        case .center: -width / 2
        case .right: -width
        }
    }
}

let designEmojiSymbols = ["♥︎", "★", "☀︎", "☾", "☺︎", "☘︎", "✿", "♫", "⚓︎", "✈︎", "☕︎", "❄︎", "⚡︎", "✓", "☯︎", "♻︎", "✦", "☂︎", "☁︎", "♛"]

struct DesignTextLayout {
    let paths: [[CGPoint]]
    let bounds: CGRect

    static func make(_ item: DesignElement) -> DesignTextLayout {
        let size = CGFloat(item.fontSizePoints * 25.4 / 72)
        let base = CTFontCreateWithName(item.fontFamily as CFString, size, nil)
        var traits: CTFontSymbolicTraits = []
        if item.isBold { traits.insert(.traitBold) }
        if item.isItalic { traits.insert(.traitItalic) }
        let font = CTFontCreateCopyWithSymbolicTraits(base, size, nil, traits, traits) ?? base
        let lineHeight = max(size, CTFontGetAscent(font) + CTFontGetDescent(font) + CTFontGetLeading(font))
        let strings = item.text.components(separatedBy: .newlines)
        var paths: [[CGPoint]] = []
        var bounds = CGRect.null
        for (index, string) in strings.enumerated() {
            let attributed = NSAttributedString(string: string, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
            let line = CTLineCreateWithAttributedString(attributed)
            var ascent: CGFloat = 0, descent: CGFloat = 0
            let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
            let origin = CGPoint(x: item.start.x + item.alignment.offset(for: width),
                                 y: item.start.y + CGFloat(strings.count - 1 - index) * lineHeight)
            let lineBounds = CGRect(x: origin.x, y: origin.y - max(descent, size * 0.15),
                                    width: max(width, size * 0.3), height: max(ascent, size * 0.7) + max(descent, size * 0.15))
            bounds = bounds.union(lineBounds)
            for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                let attributes = CTRunGetAttributes(run) as NSDictionary
                guard let value = attributes[kCTFontAttributeName as String] else { continue }
                let runFont = value as! CTFont
                let count = CTRunGetGlyphCount(run)
                var glyphs = [CGGlyph](repeating: 0, count: count)
                var positions = [CGPoint](repeating: .zero, count: count)
                CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
                CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions)
                for (glyph, position) in zip(glyphs, positions) {
                    guard let path = CTFontCreatePathForGlyph(runFont, glyph, nil) else { continue }
                    var transform = CGAffineTransform(translationX: origin.x + position.x, y: origin.y + position.y)
                    paths += sampledDesignPaths(path.copy(using: &transform) ?? path)
                }
            }
            if item.isUnderline, width > 0 {
                let baseline = origin.y - size * 0.12
                paths.append([CGPoint(x: origin.x, y: baseline), CGPoint(x: origin.x + width, y: baseline)])
            }
        }
        return DesignTextLayout(paths: paths, bounds: bounds.isNull ? CGRect(origin: item.start, size: .zero) : bounds)
    }
}

enum DesignRotation {
    static func point(_ point: CGPoint, quarterTurns: Int) -> CGPoint {
        switch (quarterTurns % 4 + 4) % 4 {
        case 1: CGPoint(x: point.y, y: 55 - point.x)
        case 2: CGPoint(x: 55 - point.x, y: 55 - point.y)
        case 3: CGPoint(x: 55 - point.y, y: point.x)
        default: point
        }
    }

    // HanBurn's generated movement lines always specify both absolute X and Y.
    static func commands(_ commands: [String], quarterTurns: Int) -> [String] {
        guard quarterTurns % 4 != 0 else { return commands }
        return commands.map { line in
            var tokens = line.split(separator: " ").map(String.init)
            guard let first = tokens.first, first == "G0" || first == "G1",
                  let xIndex = tokens.firstIndex(where: { $0.hasPrefix("X") }),
                  let yIndex = tokens.firstIndex(where: { $0.hasPrefix("Y") }),
                  let x = Double(tokens[xIndex].dropFirst()), let y = Double(tokens[yIndex].dropFirst()) else { return line }
            let rotated = point(CGPoint(x: x, y: y), quarterTurns: quarterTurns)
            tokens[xIndex] = String(format: "X%.3f", rotated.x)
            tokens[yIndex] = String(format: "Y%.3f", rotated.y)
            return tokens.joined(separator: " ")
        }
    }
}

enum PictureMask: String, CaseIterable, Identifiable {
    case rectangle = "Rectangle", ellipse = "Ellipse"
    var id: String { rawValue }
}

@MainActor
private final class PictureCropState: ObservableObject {
    @Published var left = 0.0
    @Published var right = 0.0
    @Published var top = 0.0
    @Published var bottom = 0.0
    @Published var mask: PictureMask = .rectangle
    @Published var error = ""
}

struct PictureCropView: View {
    @Environment(\.dismiss) private var dismiss
    let image: NSImage
    let onApply: (NSImage, CGRect) -> Void
    @StateObject private var state = PictureCropState()

    private var crop: CGRect { CGRect(x: state.left, y: state.top, width: 1 - state.left - state.right, height: 1 - state.top - state.bottom) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Crop or mask picture").font(.title2.bold())
            GeometryReader { proxy in
                let aspect = image.size.width / max(image.size.height, 1)
                let w = min(proxy.size.width, proxy.size.height * aspect)
                let h = w / max(aspect, 0.001)
                let rect = CGRect(x: (proxy.size.width - w) / 2, y: (proxy.size.height - h) / 2, width: w, height: h)
                let cutout = CGRect(x: rect.minX + crop.minX * w, y: rect.minY + crop.minY * h,
                                    width: crop.width * w, height: crop.height * h)
                Canvas { context, _ in
                    context.draw(Image(nsImage: image), in: rect)
                    var shade = Path(rect)
                    if state.mask == .ellipse { shade.addEllipse(in: cutout) } else { shade.addRect(cutout) }
                    context.fill(shade, with: .color(.black.opacity(0.6)), style: FillStyle(eoFill: true))
                    let border = state.mask == .ellipse ? Path(ellipseIn: cutout) : Path(cutout)
                    context.stroke(border, with: .color(.orange), lineWidth: 2)
                }
            }.frame(height: 260).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            Picker("Mask", selection: $state.mask) {
                ForEach(PictureMask.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            cropSlider("Left", value: $state.left, maximum: 0.95 - state.right)
            cropSlider("Right", value: $state.right, maximum: 0.95 - state.left)
            cropSlider("Top", value: $state.top, maximum: 0.95 - state.bottom)
            cropSlider("Bottom", value: $state.bottom, maximum: 0.95 - state.top)
            if !state.error.isEmpty { Text(state.error).foregroundStyle(.red).font(.caption) }
            HStack {
                Button("Reset") { state.left = 0; state.right = 0; state.top = 0; state.bottom = 0; state.mask = .rectangle }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply") {
                    if let result = Self.makeImage(image, crop: crop, mask: state.mask) {
                        onApply(result, crop); dismiss()
                    } else { state.error = "Could not crop this picture." }
                }.buttonStyle(.borderedProminent)
            }
        }.padding(22).frame(width: 470)
    }

    private func cropSlider(_ title: String, value: Binding<Double>, maximum: Double) -> some View {
        HStack {
            Text(title).frame(width: 55, alignment: .leading)
            Slider(value: value, in: 0...max(0.001, maximum))
            Text("\(Int(value.wrappedValue * 100))%").monospacedDigit().frame(width: 44, alignment: .trailing)
        }
    }

    static func makeImage(_ image: NSImage, crop: CGRect, mask: PictureMask) -> NSImage? {
        guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let pixels = CGRect(x: crop.minX * CGFloat(source.width), y: crop.minY * CGFloat(source.height),
                            width: crop.width * CGFloat(source.width), height: crop.height * CGFloat(source.height)).integral
            .intersection(CGRect(x: 0, y: 0, width: source.width, height: source.height))
        guard pixels.width >= 1, pixels.height >= 1, let clipped = source.cropping(to: pixels) else { return nil }
        guard mask == .ellipse else { return NSImage(cgImage: clipped, size: pixels.size) }
        let width = clipped.width, height = clipped.height
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(CGColor(gray: 1, alpha: 1)); context.fill(rect)
        context.addEllipse(in: rect); context.clip(); context.draw(clipped, in: rect)
        guard let result = context.makeImage() else { return nil }
        return NSImage(cgImage: result, size: rect.size)
    }
}
