import SwiftUI
import AppKit
import CoreText
import UniformTypeIdentifiers
import Combine

enum DesignTool: String, CaseIterable, Identifiable, Codable {
    case select = "Select", line = "Line", rectangle = "Rectangle", circle = "Circle", text = "Text"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .select: return "cursorarrow"
        case .line: return "line.diagonal"
        case .rectangle: return "rectangle"
        case .circle: return "circle"
        case .text: return "textformat"
        }
    }
}

enum CanvasTransform {
    case move(dx: CGFloat, dy: CGFloat)
    case groupResize(from: CGRect, to: CGRect)
    case resize(end: CGPoint)
    case resizeStart(point: CGPoint)
    case lineStart(point: CGPoint)
    case lineEnd(point: CGPoint)
    case textScale(factor: Double)
}

enum PictureMode: String, CaseIterable, Identifiable, Codable {
    case grayscale = "Grayscale", dither = "Dither", outline = "Outline"
    var id: String { rawValue }
}

enum MaterialPreset: String, CaseIterable, Identifiable, Codable {
    case custom = "Custom"
    case regularWood = "Regular wood"
    case prints3D = "3D prints"
    case aluminumCard = "Aluminum card"
    case abs = "ABS"
    case envelope = "Envelope"
    case paperboard = "Paperboard"
    case leather = "Leather"
    case acrylic = "Acrylic"
    case pcb = "PCB"
    case phoneCase = "Phone case"

    var id: String { rawValue }
    var settings: (speed: Double, power: Double)? {
        switch self {
        case .custom: nil
        case .regularWood: (500, 800)
        case .prints3D: (400, 1000)
        case .aluminumCard: (300, 1000)
        case .abs: (500, 1000)
        case .envelope: (600, 400)
        case .paperboard: (600, 700)
        case .leather: (600, 1000)
        case .acrylic: (400, 1000)
        case .pcb: (400, 1000)
        case .phoneCase: (600, 1000)
        }
    }
}

enum ShapeFillMode: String, CaseIterable, Identifiable, Codable {
    case none = "None", percentage = "Percentage", graduated = "Graduated"
    var id: String { rawValue }
}

enum BorderStyle: String, CaseIterable, Identifiable, Codable {
    case solid = "Solid", dashed = "Dashed", dotted = "Dotted", wavy = "Wavy"
    var id: String { rawValue }
}

enum CornerStyle: String, CaseIterable, Identifiable, Codable {
    case square = "Square", soft = "Soft", rounded = "Rounded"
    var id: String { rawValue }
    var radiusMM: Double {
        switch self { case .square: 0; case .soft: 2; case .rounded: 5 }
    }
}

struct DesignElement: Identifiable {
    let id: UUID
    var tool: DesignTool
    var start: CGPoint
    var end: CGPoint
    var text: String = ""
    var fontFamily: String = "Helvetica"
    var fontSizePoints: Double = 12
    var isBold = false
    var isItalic = false
    var isUnderline = false
    var alignment: DesignTextAlignment = .left
    var strokeWidthMM: Double = 0.25
    var fillMode: ShapeFillMode = .none
    var fillPercent: Double = 50
    var borderStyle: BorderStyle = .solid
    var cornerStyle: CornerStyle = .square
    var groupID: UUID?

    init(id: UUID = UUID(), tool: DesignTool, start: CGPoint, end: CGPoint, text: String = "") {
        self.id = id
        self.tool = tool
        self.start = start
        self.end = end
        self.text = text
    }
}

private struct DesignElementFile: Codable {
    var id: UUID
    var tool: DesignTool
    var x1: Double
    var y1: Double
    var x2: Double
    var y2: Double
    var text: String
    var fontFamily: String
    var fontSizePoints: Double
    var isBold: Bool
    var isItalic: Bool
    var isUnderline: Bool
    var alignment: DesignTextAlignment?
    var strokeWidthMM: Double
    var fillMode: ShapeFillMode
    var fillPercent: Double
    var borderStyle: BorderStyle
    var cornerStyle: CornerStyle
    var groupID: UUID?

    init(_ element: DesignElement) {
        id = element.id; tool = element.tool
        x1 = element.start.x; y1 = element.start.y
        x2 = element.end.x; y2 = element.end.y
        text = element.text; fontFamily = element.fontFamily
        fontSizePoints = element.fontSizePoints
        isBold = element.isBold; isItalic = element.isItalic; isUnderline = element.isUnderline
        alignment = element.alignment
        strokeWidthMM = element.strokeWidthMM
        fillMode = element.fillMode; fillPercent = element.fillPercent
        borderStyle = element.borderStyle; cornerStyle = element.cornerStyle
        groupID = element.groupID
    }

    func makeElement() -> DesignElement {
        var element = DesignElement(id: id, tool: tool,
                                    start: CGPoint(x: x1, y: y1),
                                    end: CGPoint(x: x2, y: y2), text: text)
        element.fontFamily = fontFamily; element.fontSizePoints = fontSizePoints
        element.isBold = isBold; element.isItalic = isItalic; element.isUnderline = isUnderline
        element.alignment = alignment ?? .left
        element.strokeWidthMM = strokeWidthMM
        element.fillMode = fillMode; element.fillPercent = fillPercent
        element.borderStyle = borderStyle; element.cornerStyle = cornerStyle
        element.groupID = groupID
        return element
    }
}

private struct DesignProjectFile: Codable {
    var formatVersion = 1
    var quarterTurns: Int?
    var elements: [DesignElementFile]
    var imageData: Data?
    var imageName: String
    var imageMode: PictureMode
    var imageWidth: Double
    var imageX: Double?
    var imageY: Double?
    var maxPower: Double
    var feedRate: Double
    var pixelsPerMM: Double
}

struct FillSegment {
    let start: CGPoint
    let end: CGPoint
    let powerFraction: Double
}

struct FillScanline {
    let y: Double
    let segments: [FillSegment]
}

func shapeFillScanlines(_ item: DesignElement) -> [FillScanline] {
    guard item.fillMode != .none, item.tool == .rectangle || item.tool == .circle else { return [] }
    let left = min(item.start.x, item.end.x), right = max(item.start.x, item.end.x)
    let bottom = min(item.start.y, item.end.y), top = max(item.start.y, item.end.y)
    let width = right - left, height = top - bottom
    guard width > 0.2, height > 0.2 else { return [] }
    let pitch = max(0.2, 0.25 * 100 / min(100, max(1, item.fillPercent)))
    let radius = item.tool == .rectangle ? min(item.cornerStyle.radiusMM, width / 2, height / 2) : 0
    var rows: [FillScanline] = []
    var y = bottom + min(pitch / 2, height / 2)
    while y < top {
        var x0 = left, x1 = right
        if item.tool == .circle {
            let cx = (left + right) / 2, cy = (bottom + top) / 2
            let rx = width / 2, ry = height / 2
            let normalizedY = (y - cy) / ry
            let halfWidth = rx * sqrt(max(0, 1 - normalizedY * normalizedY))
            x0 = cx - halfWidth; x1 = cx + halfWidth
        } else if radius > 0 {
            let edgeDistance = min(y - bottom, top - y)
            if edgeDistance < radius {
                let inset = radius - sqrt(max(0, radius * radius - (radius - edgeDistance) * (radius - edgeDistance)))
                x0 += inset; x1 -= inset
            }
        }
        if x1 - x0 > 0.1 {
            let count = item.fillMode == .graduated ? 8 : 1
            let segments = (0..<count).map { step -> FillSegment in
                let startX = x0 + (x1 - x0) * Double(step) / Double(count)
                let endX = x0 + (x1 - x0) * Double(step + 1) / Double(count)
                let fraction = item.fillMode == .graduated ? Double(step + 1) / Double(count) : 1
                return FillSegment(start: CGPoint(x: startX, y: y), end: CGPoint(x: endX, y: y), powerFraction: fraction)
            }
            rows.append(FillScanline(y: y, segments: segments))
        }
        y += pitch
    }
    if rows.isEmpty {
        let y = (bottom + top) / 2
        rows.append(FillScanline(y: y, segments: [FillSegment(start: CGPoint(x: left, y: y), end: CGPoint(x: right, y: y), powerFraction: 1)]))
    }
    return rows
}

func shapeBorderPaths(_ item: DesignElement) -> [[CGPoint]] {
    switch item.tool {
    case .select: return []
    case .line: return [[item.start, item.end]]
    case .rectangle:
        let left = min(item.start.x, item.end.x), right = max(item.start.x, item.end.x)
        let bottom = min(item.start.y, item.end.y), top = max(item.start.y, item.end.y)
        let radius = min(item.cornerStyle.radiusMM, (right - left) / 2, (top - bottom) / 2)
        var base: [CGPoint]
        if radius <= 0 {
            base = [CGPoint(x: left, y: bottom), CGPoint(x: right, y: bottom), CGPoint(x: right, y: top), CGPoint(x: left, y: top), CGPoint(x: left, y: bottom)]
        } else {
            base = []
            let corners: [(CGPoint, Double, Double)] = [
                (CGPoint(x: right-radius, y: bottom+radius), -90, 0),
                (CGPoint(x: right-radius, y: top-radius), 0, 90),
                (CGPoint(x: left+radius, y: top-radius), 90, 180),
                (CGPoint(x: left+radius, y: bottom+radius), 180, 270)
            ]
            for (corner, from, to) in corners {
                for step in 0...8 {
                    let angle = (from + (to - from) * Double(step) / 8) * .pi / 180
                    base.append(CGPoint(x: corner.x + radius * cos(angle), y: corner.y + radius * sin(angle)))
                }
            }
            base.append(base[0])
        }
        return patterned(base, style: item.borderStyle)
    case .circle:
        let cx = (item.start.x + item.end.x) / 2, cy = (item.start.y + item.end.y) / 2
        let rx = abs(item.end.x - item.start.x) / 2, ry = abs(item.end.y - item.start.y) / 2
        let base = (0...144).map { i -> CGPoint in
            let angle = Double(i) * 2 * .pi / 144
            return CGPoint(x: cx + rx * cos(angle), y: cy + ry * sin(angle))
        }
        return patterned(base, style: item.borderStyle)
    case .text: return []
    }
}

private func patterned(_ base: [CGPoint], style: BorderStyle) -> [[CGPoint]] {
    guard base.count > 1 else { return [] }
    if style == .solid { return [base] }
    if style == .dotted {
        let spacing = 1.2, radius = 0.12
        var dots: [[CGPoint]] = []
        var traveled = 0.0, nextDot = 0.0
        for index in 1..<base.count {
            let a = base[index - 1], b = base[index]
            let length = hypot(b.x - a.x, b.y - a.y)
            while nextDot <= traveled + length {
                let t = length > 0 ? (nextDot - traveled) / length : 0
                let center = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
                dots.append((0...8).map { step in
                    let angle = Double(step) * 2 * .pi / 8
                    return CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
                })
                nextDot += spacing
            }
            traveled += length
        }
        return dots
    }
    if style == .wavy {
        var sampled: [CGPoint] = []
        var distanceAlong = 0.0
        let wavelength = 2.0, amplitude = 0.35
        for index in 1..<base.count {
            let a = base[index - 1], b = base[index]
            let dx = b.x - a.x, dy = b.y - a.y
            let length = max(0.0001, hypot(dx, dy))
            let steps = max(1, Int(ceil(length / 0.25)))
            for step in 0..<steps {
                let t = Double(step) / Double(steps)
                let wave = amplitude * sin(2 * .pi * (distanceAlong + t * length) / wavelength)
                sampled.append(CGPoint(x: a.x + dx * t + dy / length * wave,
                                       y: a.y + dy * t - dx / length * wave))
            }
            distanceAlong += length
        }
        sampled.append(base.last!)
        return [sampled]
    }
    var paths: [[CGPoint]] = [], current: [CGPoint] = []
    var distanceLeft = 2.0
    var isDrawing = true
    for index in 1..<base.count {
        let a = base[index - 1], b = base[index]
        let dx = b.x - a.x, dy = b.y - a.y
        let length = max(0.0001, hypot(dx, dy))
        var offset = 0.0
        while offset < length {
            let step = min(distanceLeft, length - offset)
            let p0 = CGPoint(x: a.x + dx * offset / length, y: a.y + dy * offset / length)
            let p1 = CGPoint(x: a.x + dx * (offset + step) / length, y: a.y + dy * (offset + step) / length)
            if isDrawing {
                if current.isEmpty { current.append(p0) }
                current.append(p1)
            }
            offset += step; distanceLeft -= step
            if distanceLeft <= 0.0001 {
                if isDrawing, current.count > 1 { paths.append(current); current = [] }
                isDrawing.toggle()
                distanceLeft = isDrawing ? 2.0 : 1.2
            }
        }
    }
    if current.count > 1 { paths.append(current) }
    return paths
}

@MainActor
private struct DesignHistoryState {
    var elements: [DesignElement]
    var image: NSImage?
    var imageName: String
    var imageMode: PictureMode
    var imageWidth: Double
    var imageX: Double
    var imageY: Double
    var maxPower: Double
    var feedRate: Double
    var pixelsPerMM: Double
    var materialPreset: MaterialPreset
    var selectedCustomMaterialID: UUID?
    var selectedID: UUID?
    var imageSelected: Bool
    var quarterTurns: Int
}

@MainActor
final class DesignDraft: ObservableObject {
    @Published var tool: DesignTool = .select
    @Published var elements: [DesignElement] = []
    @Published var activeStart: CGPoint?
    @Published var activeEnd: CGPoint?
    @Published var text = "T1"
    @Published var image: NSImage?
    @Published var imageName = ""
    @Published var imageMode: PictureMode = .grayscale
    @Published var imageWidth = 35.0
    @Published var imageX = 5.0
    @Published var imageY = 5.0
    @Published var imageSelected = false
    @Published var imagePreviewOrigin: CGPoint?
    @Published var maxPower = 500.0
    @Published var feedRate = 300.0
    @Published var pixelsPerMM = 2.0
    @Published var showImagePicker = false
    @Published var showCrop = false
    @Published var showSVGPicker = false
    @Published var errorMessage = ""
    @Published var selectedID: UUID?
    @Published var previewElement: DesignElement?
    @Published var previewGroupElements: [DesignElement]?
    @Published var fontFamily = "Helvetica"
    @Published var fontSizePoints = 12.0
    @Published var isBold = false
    @Published var isItalic = false
    @Published var isUnderline = false
    @Published var textAlignment: DesignTextAlignment = .left
    @Published var quarterTurns = 0
    @Published var strokeWidthMM = 0.25
    @Published var fillMode: ShapeFillMode = .none
    @Published var fillPercent = 50.0
    @Published var borderStyle: BorderStyle = .solid
    @Published var cornerStyle: CornerStyle = .square
    @Published var materialPreset: MaterialPreset = .custom
    @Published var selectedCustomMaterialID: UUID?
    @Published var showMaterialPresets = false
    let materialStore = MaterialPresetStore()
    private var undoHistory: [DesignHistoryState] = []
    private var redoHistory: [DesignHistoryState] = []

    private func historyState() -> DesignHistoryState {
        DesignHistoryState(elements: elements, image: image, imageName: imageName,
                           imageMode: imageMode, imageWidth: imageWidth, imageX: imageX, imageY: imageY,
                           maxPower: maxPower, feedRate: feedRate, pixelsPerMM: pixelsPerMM,
                           materialPreset: materialPreset, selectedCustomMaterialID: selectedCustomMaterialID,
                           selectedID: selectedID, imageSelected: imageSelected, quarterTurns: quarterTurns)
    }

    var materialSelection: String {
        if let id = selectedCustomMaterialID { return "saved-" + id.uuidString }
        return "builtin-" + materialPreset.rawValue
    }

    func selectMaterial(_ selection: String) {
        if selection.hasPrefix("saved-"), let id = UUID(uuidString: String(selection.dropFirst(6))),
           let preset = materialStore.presets.first(where: { $0.id == id }) {
            recordUndo()
            materialPreset = .custom
            selectedCustomMaterialID = id
            maxPower = preset.power; feedRate = preset.speed
        } else if selection.hasPrefix("builtin-"), let preset = MaterialPreset(rawValue: String(selection.dropFirst(8))) {
            recordUndo()
            materialPreset = preset
            selectedCustomMaterialID = nil
            if let settings = preset.settings { feedRate = settings.speed; maxPower = settings.power }
        }
    }

    func recordUndo() {
        undoHistory.append(historyState())
        if undoHistory.count > 100 { undoHistory.removeFirst() }
        redoHistory.removeAll()
    }

    private func restore(_ state: DesignHistoryState) {
        elements = state.elements
        image = state.image
        imageName = state.imageName
        imageMode = state.imageMode
        imageWidth = state.imageWidth
        imageX = state.imageX
        imageY = state.imageY
        maxPower = state.maxPower
        feedRate = state.feedRate
        pixelsPerMM = state.pixelsPerMM
        materialPreset = state.materialPreset
        selectedCustomMaterialID = materialStore.presets.contains(where: { $0.id == state.selectedCustomMaterialID }) ? state.selectedCustomMaterialID : nil
        selectedID = state.selectedID
        imageSelected = state.imageSelected
        quarterTurns = state.quarterTurns
        activeStart = nil
        activeEnd = nil
        previewElement = nil
        previewGroupElements = nil
        imagePreviewOrigin = nil
        tool = .select
    }

    var canUndo: Bool { !undoHistory.isEmpty }
    var canRedo: Bool { !redoHistory.isEmpty }

    func undoHistoryReset() {
        undoHistory.removeAll()
        redoHistory.removeAll()
    }

    func undo() {
        guard let state = undoHistory.popLast() else { return }
        redoHistory.append(historyState())
        restore(state)
    }

    func redo() {
        guard let state = redoHistory.popLast() else { return }
        undoHistory.append(historyState())
        restore(state)
    }

    func rotate(clockwise: Bool) {
        guard !elements.isEmpty || image != nil else { return }
        recordUndo()
        quarterTurns = (quarterTurns + (clockwise ? 1 : 3)) % 4
    }

    private static let clipboardType = NSPasteboard.PasteboardType("com.codex.hanburn.design-elements")

    func copySelection(to board: NSPasteboard = .general) {
        if imageSelected, let image {
            board.clearContents()
            board.writeObjects([image])
            return
        }
        guard let selected = elements.first(where: { $0.id == selectedID }) else { return }
        let copied = selected.groupID.map { id in elements.filter { $0.groupID == id } } ?? [selected]
        guard let data = try? JSONEncoder().encode(copied.map(DesignElementFile.init)) else { return }
        board.clearContents()
        board.setData(data, forType: Self.clipboardType)
    }

    func pasteSelection(from board: NSPasteboard = .general) {
        if let data = board.data(forType: Self.clipboardType),
           let files = try? JSONDecoder().decode([DesignElementFile].self, from: data), !files.isEmpty {
            var groups: [UUID: UUID] = [:]
            var items = files.map { source -> DesignElement in
                var file = source
                file.id = UUID()
                if let id = file.groupID {
                    if groups[id] == nil { groups[id] = UUID() }
                    file.groupID = groups[id]
                }
                return file.makeElement()
            }
            let bounds = items.reduce(CGRect.null) { bounds, item in
                let itemBounds = item.tool == .text ? DesignTextLayout.make(item).bounds :
                    CGRect(x: min(item.start.x, item.end.x), y: min(item.start.y, item.end.y),
                           width: abs(item.start.x - item.end.x), height: abs(item.start.y - item.end.y))
                return bounds.union(itemBounds)
            }
            let dx = min(2, max(0, 55 - bounds.maxX)), dy = min(2, max(0, 55 - bounds.maxY))
            for index in items.indices {
                items[index].start.x += dx; items[index].end.x += dx
                items[index].start.y += dy; items[index].end.y += dy
            }
            recordUndo()
            elements += items
            selectedID = items.first?.id
            imageSelected = false
            tool = .select
        } else if let pasted = NSImage(pasteboard: board) {
            guard image == nil else { errorMessage = "Remove the current picture before pasting another."; return }
            recordUndo()
            image = pasted; imageName = "Pasted picture"
            imageX = 5; imageY = 5; imageSelected = true; selectedID = nil; tool = .select
        } else { errorMessage = "Copy a design object or picture before pasting." }
    }

    func fitImageToCanvas() {
        guard let image else { return }
        imageWidth = min(45, max(1, imageWidth))
        let height = min(45, imageWidth * image.size.height / max(image.size.width, 1))
        imageX = min(55 - imageWidth, max(0, imageX))
        imageY = min(55 - height, max(0, imageY))
    }

    func cropImage(_ cropped: NSImage, region: CGRect) {
        guard let old = image else { return }
        recordUndo()
        let oldWidth = imageWidth, oldHeight = min(45, oldWidth * old.size.height / max(old.size.width, 1))
        image = cropped
        imageWidth = max(1, min(45, oldWidth * region.width))
        imageX = min(55 - imageWidth, max(0, imageX + oldWidth * region.minX))
        let newHeight = min(45, imageWidth * cropped.size.height / max(cropped.size.width, 1))
        imageY = min(55 - newHeight, max(0, imageY + oldHeight * (1 - region.maxY)))
        imageSelected = true; selectedID = nil
    }

    func clearShapes() {
        guard !elements.isEmpty else { return }
        recordUndo()
        selectedID = nil
        previewElement = nil
        previewGroupElements = nil
        activeStart = nil
        activeEnd = nil
        imageSelected = false
        imagePreviewOrigin = nil
        elements.removeAll()
        tool = .select
    }

}

struct DesignStudio: View {
    @ObservedObject var draft: DesignDraft
    let onGenerate: ([String], String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Design workspace").font(.title2.bold())
                    Text("Draw in the 55 × 55 mm work area, then generate G-code.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Open design…") { openDesign() }
                Button("Save design…") { saveDesign() }
                    .disabled(draft.elements.isEmpty && draft.image == nil)
                Button("Done") { dismiss() }
            }.padding(18)
            Divider()
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 10) {
                ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 5) {
                        Text("Tool").font(.caption).foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        ForEach(DesignTool.allCases) { item in
                            Button {
                                draft.tool = item
                                if item != .select { draft.selectedID = nil; draft.imageSelected = false }
                            } label: {
                                Image(systemName: item.symbol)
                                    .frame(width: 24, height: 22)
                                    .foregroundStyle(draft.tool == item ? .white : .primary)
                                    .background(draft.tool == item ? Color.accentColor : Color.clear,
                                                in: RoundedRectangle(cornerRadius: 5))
                            }
                            .buttonStyle(.plain)
                            .help(item.rawValue)
                        }
                    }
                    if draft.tool == .select {
                        Text("Click an object to select it. Drag to move; drag a handle to resize.")
                            .font(.caption).foregroundStyle(.secondary)
                    } else if draft.tool == .text {
                        InspectorRow("Text") {
                            TextEditor(text: $draft.text)
                                .font(.body).frame(height: 48)
                                .overlay(RoundedRectangle(cornerRadius: 5).stroke(.quaternary))
                                .accessibilityLabel("Text")
                        }
                        Text("Click the work area to place the text.")
                            .font(.caption).foregroundStyle(.secondary)
                    } else if draft.tool == .line {
                        Text("Drag to draw a line.").font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("Drag to draw a \(draft.tool.rawValue.lowercased()).")
                            .font(.caption).foregroundStyle(.secondary)
                    }

                    HStack {
                        Button("Undo") { draft.undo() }.disabled(!draft.canUndo)
                        Button("Redo") { draft.redo() }.disabled(!draft.canRedo)
                        Button("Clear shapes") { draft.clearShapes() }
                            .disabled(draft.elements.isEmpty)
                        if draft.selectedID != nil {
                            Button("Deselect") { draft.selectedID = nil }
                        }
                    }
                    HStack(spacing: 7) {
                        Button { draft.copySelection() } label: { Label("Copy", systemImage: "doc.on.doc") }
                            .disabled(draft.selectedID == nil && !draft.imageSelected)
                        Button { draft.pasteSelection() } label: { Label("Paste", systemImage: "doc.on.clipboard") }
                        Spacer(minLength: 2)
                        Button { draft.rotate(clockwise: false) } label: { Image(systemName: "rotate.left") }
                            .help("Rotate whole design 90° anticlockwise")
                            .disabled(draft.elements.isEmpty && draft.image == nil)
                        Button { draft.rotate(clockwise: true) } label: { Image(systemName: "rotate.right") }
                            .help("Rotate whole design 90° clockwise")
                            .disabled(draft.elements.isEmpty && draft.image == nil)
                        Text("\(draft.quarterTurns * 90)°").font(.caption).monospacedDigit()
                    }
                    if let index = draft.elements.firstIndex(where: { $0.id == draft.selectedID }) {
                        let selected = draft.elements[index]
                        GroupBox(selected.groupID == nil ? "Edit selected \(selected.tool.rawValue.lowercased())" : "Edit SVG group") {
                            VStack(alignment: .leading, spacing: 8) {
                                if let groupID = selected.groupID {
                                    let count = draft.elements.filter { $0.groupID == groupID }.count
                                    Text("\(count) vector segments")
                                    Text("Drag inside the box to move. Drag the blue corner handle to scale.")
                                        .font(.caption).foregroundStyle(.secondary)
                                } else if selected.tool == .text {
                                    HStack(spacing: 10) {
                                        LabeledNumber("X", value: coordinateBinding(index: index, axis: .x))
                                        LabeledNumber("Y", value: coordinateBinding(index: index, axis: .y), labelWidth: 48)
                                    }
                                    InspectorRow("Text") {
                                        TextEditor(text: textBinding(index: index))
                                            .font(.body).frame(height: 48)
                                            .overlay(RoundedRectangle(cornerRadius: 5).stroke(.quaternary))
                                            .accessibilityLabel("Text")
                                    }
                                    InspectorRow("Font") {
                                        FontChooser(selection: fontBinding(index: index), families: availableFontFamilies)
                                    }
                                    InspectorRow("Alignment") {
                                        alignmentPicker(alignmentBinding(index: index))
                                    }
                                    emojiMenu { symbol in
                                        if let target = draft.elements.firstIndex(where: { $0.id == selected.id }) {
                                            draft.recordUndo(); draft.elements[target].text += symbol
                                        }
                                    }
                                    LabeledNumber("Point size", value: pointSizeBinding(index: index))
                                    HStack(spacing: 6) {
                                        styleToggle("bold", help: "Bold", isOn: textStyleBinding(index: index, style: .bold))
                                        styleToggle("italic", help: "Italic", isOn: textStyleBinding(index: index, style: .italic))
                                        styleToggle("underline", help: "Underline", isOn: textStyleBinding(index: index, style: .underline))
                                    }
                                } else {
                                    if selected.tool == .line {
                                        HStack(spacing: 10) {
                                            LabeledNumber("X1", value: endpointBinding(index: index, endpoint: .start, axis: .x))
                                            LabeledNumber("Y1", value: endpointBinding(index: index, endpoint: .start, axis: .y), labelWidth: 48)
                                        }
                                        HStack(spacing: 10) {
                                            LabeledNumber("X2", value: endpointBinding(index: index, endpoint: .end, axis: .x))
                                            LabeledNumber("Y2", value: endpointBinding(index: index, endpoint: .end, axis: .y), labelWidth: 48)
                                        }
                                    } else {
                                        HStack(spacing: 10) {
                                            LabeledNumber("X", value: coordinateBinding(index: index, axis: .x))
                                            LabeledNumber("Y", value: coordinateBinding(index: index, axis: .y), labelWidth: 48)
                                        }
                                        HStack(spacing: 10) {
                                            LabeledNumber("Width", value: dimensionBinding(index: index, axis: .x))
                                            LabeledNumber("Height", value: dimensionBinding(index: index, axis: .y), labelWidth: 48)
                                        }
                                    }
                                    if selected.tool == .rectangle || selected.tool == .circle {
                                        InspectorRow("Border") {
                                            Picker("Border", selection: borderStyleBinding(index: index)) {
                                                ForEach(BorderStyle.allCases) { Text($0.rawValue).tag($0) }
                                            }.labelsHidden().pickerStyle(.menu)
                                        }
                                        if selected.tool == .rectangle {
                                            InspectorRow("Corners") {
                                                Picker("Corners", selection: cornerStyleBinding(index: index)) {
                                                    ForEach(CornerStyle.allCases) { Text($0.rawValue).tag($0) }
                                                }.labelsHidden().pickerStyle(.menu)
                                            }
                                        }
                                        InspectorRow("Fill") {
                                            Picker("Fill", selection: fillModeBinding(index: index)) {
                                                ForEach(ShapeFillMode.allCases) { Text($0.rawValue).tag($0) }
                                            }.labelsHidden().pickerStyle(.segmented)
                                        }
                                        if selected.fillMode != .none {
                                            LabeledNumber("Fill %", value: fillPercentBinding(index: index))
                                        }
                                    }
                                }
                                if selected.groupID == nil {
                                    LabeledNumber("Thickness mm", value: strokeWidthBinding(index: index))
                                }
                            }.padding(.vertical, 3)
                            Button("Delete selected", role: .destructive) {
                                draft.recordUndo()
                                if let groupID = selected.groupID {
                                    draft.elements.removeAll { $0.groupID == groupID }
                                } else {
                                    draft.elements.remove(at: index)
                                }
                                draft.selectedID = nil
                                draft.previewElement = nil
                                draft.previewGroupElements = nil
                            }.controlSize(.small)
                        }
                    } else if draft.tool == .text {
                        GroupBox("New text style") {
                            VStack(alignment: .leading, spacing: 8) {
                                InspectorRow("Font") {
                                    FontChooser(selection: $draft.fontFamily, families: availableFontFamilies)
                                }
                                InspectorRow("Alignment") { alignmentPicker($draft.textAlignment) }
                                emojiMenu { draft.text += $0 }
                                LabeledNumber("Point size", value: $draft.fontSizePoints)
                                HStack(spacing: 6) {
                                    styleToggle("bold", help: "Bold", isOn: $draft.isBold)
                                    styleToggle("italic", help: "Italic", isOn: $draft.isItalic)
                                    styleToggle("underline", help: "Underline", isOn: $draft.isUnderline)
                                }
                                LabeledNumber("Thickness mm", value: $draft.strokeWidthMM)
                            }
                        }
                    }

                    Divider()
                    Button { draft.showSVGPicker = true } label: {
                        Label("Import SVG…", systemImage: "point.3.connected.trianglepath.dotted")
                    }
                    Button { draft.showImagePicker = true } label: {
                        Label(draft.image == nil ? "Import picture…" : "Replace picture…", systemImage: "photo")
                    }
                    if draft.image != nil {
                        Text(draft.imageName).font(.caption).lineLimit(1).foregroundStyle(.secondary)
                        if draft.imageSelected {
                            HStack(spacing: 10) {
                                LabeledNumber("X", value: imageCoordinateBinding(axis: .x))
                                LabeledNumber("Y", value: imageCoordinateBinding(axis: .y), labelWidth: 48)
                            }
                        }
                        InspectorRow("Conversion") {
                            Picker("Picture conversion", selection: $draft.imageMode) {
                                ForEach(PictureMode.allCases) { Text($0.rawValue).tag($0) }
                            }.labelsHidden().pickerStyle(.menu)
                        }
                        InspectorRow("Width") {
                            HStack(spacing: 8) {
                                Slider(value: $draft.imageWidth, in: 1...45, step: 1) { editing in
                                    if editing { draft.recordUndo() }
                                }.accessibilityLabel("Picture width")
                                Text("\(Int(draft.imageWidth)) mm").monospacedDigit().frame(width: 76, alignment: .trailing)
                            }
                        }
                        if draft.imageMode == .outline {
                            Text("Outline uses an edge scan. Grayscale and dither engrave image tones.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Button { draft.showCrop = true } label: { Label("Crop / mask…", systemImage: "crop") }
                        Button("Remove picture", role: .destructive) {
                            draft.recordUndo()
                            draft.image = nil; draft.imageName = ""
                            draft.imageSelected = false; draft.imagePreviewOrigin = nil
                        }
                    }

                    Divider()
                    InspectorRow("Material") {
                        MaterialPresetPicker(draft: draft, store: draft.materialStore)
                    }
                    Button { draft.showMaterialPresets = true } label: { Label("Save / manage presets…", systemImage: "plus.circle") }
                    Text("Hanboost T1 Pro starting values • speed mm/min • power S0–S1000")
                        .font(.caption2).foregroundStyle(.secondary)
                    InspectorRow("Max power") {
                        HStack(spacing: 8) {
                            Slider(value: $draft.maxPower, in: 10...1000, step: 10) { editing in
                                if editing { draft.recordUndo(); draft.materialPreset = .custom; draft.selectedCustomMaterialID = nil }
                            }.accessibilityLabel("Max power")
                            Text("S\(Int(draft.maxPower))").monospacedDigit().frame(width: 76, alignment: .trailing)
                        }
                    }
                    InspectorRow("Feed rate") {
                        HStack(spacing: 8) {
                            Slider(value: $draft.feedRate, in: 100...1000, step: 50) { editing in
                                if editing { draft.recordUndo(); draft.materialPreset = .custom; draft.selectedCustomMaterialID = nil }
                            }.accessibilityLabel("Feed rate")
                            Text("\(Int(draft.feedRate))").monospacedDigit().frame(width: 76, alignment: .trailing)
                        }
                    }
                    if draft.image != nil {
                        InspectorRow("Resolution") {
                            HStack(spacing: 8) {
                                Slider(value: $draft.pixelsPerMM, in: 1...3, step: 0.5).accessibilityLabel("Resolution")
                                Text("\(draft.pixelsPerMM, specifier: "%.1f") px/mm").monospacedDigit().frame(width: 76, alignment: .trailing)
                            }
                        }
                    }
                    if !draft.errorMessage.isEmpty {
                        Text(draft.errorMessage).font(.caption).foregroundStyle(.red)
                    }
                }
                }
                    Divider()
                    Button {
                        do {
                            let gcode = try makeGCode()
                            onGenerate(gcode, draft.image == nil ? "HanBurn-design.nc" : "HanBurn-picture-design.nc")
                            dismiss()
                        } catch { draft.errorMessage = error.localizedDescription }
                    } label: { Label("Generate & load G-code", systemImage: "doc.badge.arrow.up") }
                        .buttonStyle(.borderedProminent).tint(.orange)
                        .disabled(draft.elements.isEmpty && draft.image == nil)
                }.frame(width: 340)

                DesignCanvas(elements: draft.elements, selectedID: draft.selectedID,
                             previewElement: draft.previewElement,
                             previewGroupElements: draft.previewGroupElements,
                             image: draft.image, imageWidth: draft.imageWidth,
                             imageOrigin: CGPoint(x: draft.imageX, y: draft.imageY),
                             imagePreviewOrigin: draft.imagePreviewOrigin,
                             imageSelected: draft.imageSelected,
                             activeStart: draft.activeStart, activeEnd: draft.activeEnd,
                             tool: draft.tool, text: draft.text, onDrag: { start, end in
                    guard draft.tool != .select && draft.tool != .text else { return }
                    draft.recordUndo()
                    var item = DesignElement(tool: draft.tool, start: start, end: end)
                    item.strokeWidthMM = draft.strokeWidthMM
                    item.fillMode = draft.fillMode
                    item.fillPercent = draft.fillPercent
                    item.borderStyle = draft.borderStyle
                    item.cornerStyle = draft.cornerStyle
                    if draft.tool == .rectangle || draft.tool == .circle {
                        item.start = CGPoint(x: min(start.x, end.x), y: min(start.y, end.y))
                        item.end = CGPoint(x: max(start.x, end.x), y: max(start.y, end.y))
                    }
                    draft.elements.append(item)
                    draft.selectedID = item.id
                    draft.imageSelected = false
                    draft.tool = .select
                }, onTextTap: { point in
                    let clean = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !clean.isEmpty else { return }
                    draft.recordUndo()
                    var item = DesignElement(tool: .text, start: point, end: point, text: clean)
                    item.fontFamily = draft.fontFamily
                    item.fontSizePoints = draft.fontSizePoints
                    item.isBold = draft.isBold
                    item.isItalic = draft.isItalic
                    item.isUnderline = draft.isUnderline
                item.alignment = draft.textAlignment
                    item.strokeWidthMM = draft.strokeWidthMM
                    draft.elements.append(item)
                    draft.selectedID = item.id
                    draft.imageSelected = false
                    draft.tool = .select
                }, onSelect: { draft.selectedID = $0 }, onPreview: { draft.previewElement = $0 },
                onImageSelect: { draft.imageSelected = $0 },
                onImagePreview: { draft.imagePreviewOrigin = $0 },
                onImageMove: { point in
                    draft.recordUndo()
                    let aspect = draft.image.map { $0.size.height / max($0.size.width, 1) } ?? 1
                    draft.imageX = min(max(0, 55 - draft.imageWidth), max(0, point.x))
                    draft.imageY = min(max(0, 55 - min(45, draft.imageWidth * aspect)), max(0, point.y))
                    draft.imagePreviewOrigin = nil
                },
                onGroupPreview: { draft.previewGroupElements = $0 },
                onTransform: { id, transform in
                    guard let index = draft.elements.firstIndex(where: { $0.id == id }) else { return }
                    draft.recordUndo()
                    if let groupID = draft.elements[index].groupID {
                        let indices = draft.elements.indices.filter { draft.elements[$0].groupID == groupID }
                        let minX = indices.map { min(draft.elements[$0].start.x, draft.elements[$0].end.x) }.min() ?? 0
                        let maxX = indices.map { max(draft.elements[$0].start.x, draft.elements[$0].end.x) }.max() ?? 55
                        let minY = indices.map { min(draft.elements[$0].start.y, draft.elements[$0].end.y) }.min() ?? 0
                        let maxY = indices.map { max(draft.elements[$0].start.y, draft.elements[$0].end.y) }.max() ?? 55
                        switch transform {
                        case let .move(dx, dy):
                            let safeDX = min(55 - maxX, max(-minX, dx))
                            let safeDY = min(55 - maxY, max(-minY, dy))
                            for groupIndex in indices {
                                draft.elements[groupIndex].start.x += safeDX
                                draft.elements[groupIndex].end.x += safeDX
                                draft.elements[groupIndex].start.y += safeDY
                                draft.elements[groupIndex].end.y += safeDY
                            }
                        case let .groupResize(from, to):
                            let sx = to.width / max(0.001, from.width)
                            let sy = to.height / max(0.001, from.height)
                            func mapPoint(_ point: CGPoint) -> CGPoint {
                                CGPoint(x: to.minX + (point.x - from.minX) * sx,
                                        y: to.minY + (point.y - from.minY) * sy)
                            }
                            for groupIndex in indices {
                                draft.elements[groupIndex].start = mapPoint(draft.elements[groupIndex].start)
                                draft.elements[groupIndex].end = mapPoint(draft.elements[groupIndex].end)
                            }
                        default: break
                        }
                        draft.previewElement = nil
                        draft.previewGroupElements = nil
                        return
                    }
                    switch transform {
                    case let .move(dx, dy):
                        let item = draft.elements[index]
                        let minX = min(item.start.x, item.end.x)
                        let maxX = max(item.start.x, item.end.x)
                        let minY = min(item.start.y, item.end.y)
                        let maxY = max(item.start.y, item.end.y)
                        let safeDX = min(55 - maxX, max(-minX, dx))
                        let safeDY = min(55 - maxY, max(-minY, dy))
                        draft.elements[index].start.x += safeDX; draft.elements[index].end.x += safeDX
                        draft.elements[index].start.y += safeDY; draft.elements[index].end.y += safeDY
                    case let .resize(end):
                        draft.elements[index].end = CGPoint(x: min(55, max(draft.elements[index].start.x + 0.1, end.x)),
                                                            y: min(55, max(draft.elements[index].start.y + 0.1, end.y)))
                    case let .resizeStart(point):
                        draft.elements[index].start = CGPoint(x: max(0, min(draft.elements[index].end.x - 0.1, point.x)),
                                                              y: max(0, min(draft.elements[index].end.y - 0.1, point.y)))
                    case let .lineStart(point): draft.elements[index].start = CGPoint(x: min(55, max(0, point.x)), y: min(55, max(0, point.y)))
                    case let .lineEnd(point): draft.elements[index].end = CGPoint(x: min(55, max(0, point.x)), y: min(55, max(0, point.y)))
                    case let .textScale(factor):
                        draft.elements[index].fontSizePoints = min(200, max(4, draft.elements[index].fontSizePoints * factor))
                    case .groupResize: break
                    }
                    draft.previewElement = nil
                    draft.previewGroupElements = nil
                }, onActiveChange: { start, end in
                    draft.activeStart = start; draft.activeEnd = end
                })
                    .frame(minWidth: 400, minHeight: 400)
                    .aspectRatio(1, contentMode: .fit)
                    .rotationEffect(.degrees(Double(draft.quarterTurns * 90)))
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(.quaternary))
            }.padding(18)
        }
        .frame(minWidth: 850, minHeight: 600)
        .onChange(of: draft.imageWidth) { _ in draft.fitImageToCanvas() }
        .sheet(isPresented: $draft.showMaterialPresets) {
            MaterialPresetsView(draft: draft, store: draft.materialStore)
        }
        .sheet(isPresented: $draft.showCrop) {
            if let image = draft.image { PictureCropView(image: image) { draft.cropImage($0, region: $1) } }
        }
        .fileImporter(isPresented: $draft.showImagePicker, allowedContentTypes: [.image], allowsMultipleSelection: false) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            if let loaded = NSImage(contentsOf: url) {
                draft.recordUndo()
                draft.image = loaded; draft.imageName = url.lastPathComponent; draft.errorMessage = ""
                draft.imageX = 5; draft.imageY = 5; draft.imageSelected = true
                draft.fitImageToCanvas()
            } else { draft.errorMessage = "Could not read that image." }
        }
        .fileImporter(isPresented: $draft.showSVGPicker,
                      allowedContentTypes: [UTType(filenameExtension: "svg", conformingTo: .xml) ?? .xml],
                      allowsMultipleSelection: false) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            do {
                let imported = try SVGDesignImporter.parse(Data(contentsOf: url))
                draft.recordUndo()
                draft.elements.append(contentsOf: imported)
                draft.selectedID = nil
                draft.previewElement = nil
                draft.previewGroupElements = nil
                draft.imageSelected = false
                draft.tool = .select
                draft.errorMessage = "Imported \(imported.count) editable SVG objects from \(url.lastPathComponent)."
            } catch {
                draft.errorMessage = "Could not import SVG: \(error.localizedDescription)"
            }
        }
    }

    private func saveDesign() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "HanBurn-design.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let project = DesignProjectFile(
            quarterTurns: draft.quarterTurns,
            elements: draft.elements.map(DesignElementFile.init),
            imageData: draft.image?.tiffRepresentation,
            imageName: draft.imageName,
            imageMode: draft.imageMode,
            imageWidth: draft.imageWidth,
            imageX: draft.imageX,
            imageY: draft.imageY,
            maxPower: draft.maxPower,
            feedRate: draft.feedRate,
            pixelsPerMM: draft.pixelsPerMM
        )
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(project).write(to: url, options: .atomic)
            draft.errorMessage = "Saved editable design: \(url.lastPathComponent)"
        } catch {
            draft.errorMessage = "Could not save design: \(error.localizedDescription)"
        }
    }

    private func openDesign() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let project = try JSONDecoder().decode(DesignProjectFile.self, from: Data(contentsOf: url))
            guard project.formatVersion == 1 else {
                draft.errorMessage = "This design file version is not supported."
                return
            }
            draft.elements = project.elements.map { $0.makeElement() }
            draft.quarterTurns = ((project.quarterTurns ?? 0) % 4 + 4) % 4
            draft.undoHistoryReset()
            draft.image = project.imageData.flatMap { NSImage(data: $0) }
            draft.imageName = project.imageName
            draft.imageMode = project.imageMode
            draft.imageWidth = project.imageWidth
            draft.imageX = project.imageX ?? 5
            draft.imageY = project.imageY ?? 5
            draft.fitImageToCanvas()
            draft.imageSelected = false
            draft.imagePreviewOrigin = nil
            draft.maxPower = project.maxPower
            draft.feedRate = project.feedRate
            draft.materialPreset = .custom
            draft.selectedCustomMaterialID = nil
            draft.pixelsPerMM = project.pixelsPerMM
            draft.selectedID = nil
            draft.previewElement = nil
            draft.previewGroupElements = nil
            draft.activeStart = nil
            draft.activeEnd = nil
            draft.tool = .select
            draft.errorMessage = "Opened editable design: \(url.lastPathComponent)"
        } catch {
            draft.errorMessage = "Could not open design: \(error.localizedDescription)"
        }
    }

    private func makeGCode() throws -> [String] {
        var result = ["; Generated in HanBurn", "G21", "G90", "M5"]
        for element in draft.elements {
            for row in shapeFillScanlines(element) {
                guard let first = row.segments.first else { continue }
                result.append("M5")
                result.append(String(format: "G0 X%.3f Y%.3f", first.start.x, first.start.y))
                result.append("M4 S\(Int(draft.maxPower))")
                for segment in row.segments {
                    let power = Int((draft.maxPower * segment.powerFraction).rounded())
                    result.append(String(format: "G1 X%.3f Y%.3f S%d F%.0f", segment.end.x, segment.end.y, power, draft.feedRate))
                }
                result.append("M5")
            }
            let paths = vectorPaths(for: element).flatMap { thickenedPaths($0, widthMM: element.strokeWidthMM) }
            for path in paths where path.count > 1 {
                let safePath = path.map { CGPoint(x: min(55, max(0, $0.x)), y: min(55, max(0, $0.y))) }
                result.append(String(format: "G0 X%.3f Y%.3f", safePath[0].x, safePath[0].y))
                result.append("M4 S\(Int(draft.maxPower))")
                for point in safePath.dropFirst() {
                    result.append(String(format: "G1 X%.3f Y%.3f F%.0f", point.x, point.y, draft.feedRate))
                }
                result.append("M5")
            }
        }
        if let image = draft.image { result += try imageGCode(image) }
        result += ["M5", "M30"]
        return DesignRotation.commands(result, quarterTurns: draft.quarterTurns)
    }

    private func thickenedPaths(_ path: [CGPoint], widthMM: Double) -> [[CGPoint]] {
        guard path.count > 1, widthMM > 0.3 else { return [path] }
        let passCount = min(25, max(2, Int(ceil(widthMM / 0.2))))
        return (0..<passCount).map { pass in
            let offset = -widthMM / 2 + (Double(pass) + 0.5) * widthMM / Double(passCount)
            return path.indices.map { index in
                let previous = path[max(0, index - 1)]
                let next = path[min(path.count - 1, index + 1)]
                let dx = next.x - previous.x, dy = next.y - previous.y
                let length = max(0.0001, hypot(dx, dy))
                return CGPoint(x: path[index].x + dy / length * offset,
                               y: path[index].y - dx / length * offset)
            }
        }
    }

    private var availableFontFamilies: [String] {
        NSFontManager.shared.availableFontFamilies.sorted()
    }

    private func coordinateBinding(index: Int, axis: Axis) -> Binding<Double> {
        guard draft.elements.indices.contains(index) else { return .constant(0) }
        let id = draft.elements[index].id
        return Binding(get: {
            guard let index = draft.elements.firstIndex(where: { $0.id == id }) else { return 0 }
            return Double(axis == .x ? draft.elements[index].start.x : draft.elements[index].start.y)
        }, set: { value in
            guard let index = draft.elements.firstIndex(where: { $0.id == id }) else { return }
            draft.recordUndo()
            let delta: CGFloat
            if axis == .x { delta = CGFloat(value) - draft.elements[index].start.x }
            else { delta = CGFloat(value) - draft.elements[index].start.y }
            if axis == .x {
                draft.elements[index].start.x = CGFloat(value)
                draft.elements[index].end.x += delta
            } else {
                draft.elements[index].start.y = CGFloat(value)
                draft.elements[index].end.y += delta
            }
        })
    }

    private func dimensionBinding(index: Int, axis: Axis) -> Binding<Double> {
        guard draft.elements.indices.contains(index) else { return .constant(0) }
        let id = draft.elements[index].id
        return Binding(get: {
            guard let index = draft.elements.firstIndex(where: { $0.id == id }) else { return 0 }
            return Double(axis == .x ? draft.elements[index].end.x - draft.elements[index].start.x
                                     : draft.elements[index].end.y - draft.elements[index].start.y)
        }, set: { value in
            guard let index = draft.elements.firstIndex(where: { $0.id == id }) else { return }
            draft.recordUndo()
            if axis == .x { draft.elements[index].end.x = draft.elements[index].start.x + CGFloat(value) }
            else { draft.elements[index].end.y = draft.elements[index].start.y + CGFloat(value) }
        })
    }

    private func endpointBinding(index: Int, endpoint: Endpoint, axis: Axis) -> Binding<Double> {
        guard draft.elements.indices.contains(index) else { return .constant(0) }
        let id = draft.elements[index].id
        return Binding(get: {
            guard let index = draft.elements.firstIndex(where: { $0.id == id }) else { return 0 }
            let point = endpoint == .start ? draft.elements[index].start : draft.elements[index].end
            return Double(axis == .x ? point.x : point.y)
        }, set: { value in
            guard let index = draft.elements.firstIndex(where: { $0.id == id }) else { return }
            draft.recordUndo()
            let safe = CGFloat(min(55, max(0, value)))
            if endpoint == .start {
                if axis == .x { draft.elements[index].start.x = safe }
                else { draft.elements[index].start.y = safe }
            } else {
                if axis == .x { draft.elements[index].end.x = safe }
                else { draft.elements[index].end.y = safe }
            }
        })
    }

    private func imageCoordinateBinding(axis: Axis) -> Binding<Double> {
        Binding(get: { axis == .x ? draft.imageX : draft.imageY }, set: { value in
            draft.recordUndo()
            if axis == .x { draft.imageX = min(55 - draft.imageWidth, max(0, value)) }
            else {
                let aspect = draft.image.map { $0.size.height / max($0.size.width, 1) } ?? 1
                draft.imageY = min(55 - min(45, draft.imageWidth * aspect), max(0, value))
            }
        })
    }

    private func fillModeBinding(index: Int) -> Binding<ShapeFillMode> {
        guard draft.elements.indices.contains(index) else { return .constant(.none) }
        let id = draft.elements[index].id
        return Binding(get: { draft.elements.first(where: { $0.id == id })?.fillMode ?? .none },
                       set: { value in
                           guard let index = draft.elements.firstIndex(where: { $0.id == id }) else { return }
                           draft.elements[index].fillMode = value
                       })
    }

    private func fillPercentBinding(index: Int) -> Binding<Double> {
        guard draft.elements.indices.contains(index) else { return .constant(50) }
        let id = draft.elements[index].id
        return Binding(get: { draft.elements.first(where: { $0.id == id })?.fillPercent ?? 50 },
                       set: { value in
                           guard let index = draft.elements.firstIndex(where: { $0.id == id }) else { return }
                           draft.elements[index].fillPercent = min(100, max(1, value))
                       })
    }

    private func borderStyleBinding(index: Int) -> Binding<BorderStyle> {
        guard draft.elements.indices.contains(index) else { return .constant(.solid) }
        let id = draft.elements[index].id
        return Binding(get: { draft.elements.first(where: { $0.id == id })?.borderStyle ?? .solid },
                       set: { value in
                           guard let index = draft.elements.firstIndex(where: { $0.id == id }) else { return }
                           draft.elements[index].borderStyle = value
                       })
    }

    private func cornerStyleBinding(index: Int) -> Binding<CornerStyle> {
        guard draft.elements.indices.contains(index) else { return .constant(.square) }
        let id = draft.elements[index].id
        return Binding(get: { draft.elements.first(where: { $0.id == id })?.cornerStyle ?? .square },
                       set: { value in
                           guard let index = draft.elements.firstIndex(where: { $0.id == id }) else { return }
                           draft.elements[index].cornerStyle = value
                       })
    }

    private func textBinding(index: Int) -> Binding<String> {
        guard draft.elements.indices.contains(index) else { return .constant("") }
        let id = draft.elements[index].id
        return Binding(get: { draft.elements.first(where: { $0.id == id })?.text ?? "" },
                       set: { value in
                           guard let index = draft.elements.firstIndex(where: { $0.id == id }) else { return }
                           draft.elements[index].text = value
                       })
    }

    private func fontBinding(index: Int) -> Binding<String> {
        guard draft.elements.indices.contains(index) else { return .constant("Helvetica") }
        let id = draft.elements[index].id
        return Binding(get: { draft.elements.first(where: { $0.id == id })?.fontFamily ?? "Helvetica" },
                       set: { value in
                           guard let index = draft.elements.firstIndex(where: { $0.id == id }) else { return }
                           draft.elements[index].fontFamily = value
                       })
    }

    private enum TextStyle { case bold, italic, underline }

    private func textStyleBinding(index: Int, style: TextStyle) -> Binding<Bool> {
        guard draft.elements.indices.contains(index) else { return .constant(false) }
        let id = draft.elements[index].id
        return Binding(get: {
            guard let index = draft.elements.firstIndex(where: { $0.id == id }) else { return false }
            switch style {
            case .bold: return draft.elements[index].isBold
            case .italic: return draft.elements[index].isItalic
            case .underline: return draft.elements[index].isUnderline
            }
        }, set: { value in
            guard let index = draft.elements.firstIndex(where: { $0.id == id }) else { return }
            switch style {
            case .bold: draft.elements[index].isBold = value
            case .italic: draft.elements[index].isItalic = value
            case .underline: draft.elements[index].isUnderline = value
            }
        })
    }

    private func styleToggle(_ symbol: String, help: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) { Image(systemName: symbol).frame(width: 20) }
            .toggleStyle(.button).help(help)
    }

    private func alignmentPicker(_ binding: Binding<DesignTextAlignment>) -> some View {
        Picker("Text alignment", selection: binding) {
            ForEach(DesignTextAlignment.allCases) { Text($0.rawValue).tag($0) }
        }.labelsHidden().pickerStyle(.segmented)
    }

    private func alignmentBinding(index: Int) -> Binding<DesignTextAlignment> {
        let id = draft.elements[index].id
        return Binding(get: { draft.elements.first(where: { $0.id == id })?.alignment ?? .left }, set: { value in
            guard let target = draft.elements.firstIndex(where: { $0.id == id }) else { return }
            draft.recordUndo(); draft.elements[target].alignment = value
        })
    }

    private func emojiMenu(_ onChoose: @escaping (String) -> Void) -> some View {
        Menu {
            ForEach(designEmojiSymbols, id: \.self) { symbol in
                Button(symbol) { onChoose(symbol) }
            }
        } label: { Label("Emoji & symbols", systemImage: "face.smiling") }
    }

    private func pointSizeBinding(index: Int) -> Binding<Double> {
        guard draft.elements.indices.contains(index) else { return .constant(12) }
        let id = draft.elements[index].id
        return Binding(get: { draft.elements.first(where: { $0.id == id })?.fontSizePoints ?? 12 },
                       set: { value in
                           guard let index = draft.elements.firstIndex(where: { $0.id == id }) else { return }
                           draft.elements[index].fontSizePoints = min(200, max(4, value))
                       })
    }

    private func strokeWidthBinding(index: Int) -> Binding<Double> {
        guard draft.elements.indices.contains(index) else { return .constant(0.25) }
        let id = draft.elements[index].id
        return Binding(get: { draft.elements.first(where: { $0.id == id })?.strokeWidthMM ?? 0.25 },
                       set: { value in
                           guard let index = draft.elements.firstIndex(where: { $0.id == id }) else { return }
                           draft.elements[index].strokeWidthMM = min(5, max(0.1, value))
                       })
    }

    private enum Axis { case x, y }
    private enum Endpoint { case start, end }

    private func vectorPaths(for item: DesignElement) -> [[CGPoint]] {
        switch item.tool {
        case .select: return []
        case .line, .rectangle, .circle: return shapeBorderPaths(item)
        case .text: return DesignTextLayout.make(item).paths
        }
    }

    private func imageGCode(_ image: NSImage) throws -> [String] {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw DesignError.imageDecode
        }
        let aspect = Double(cgImage.height) / Double(max(cgImage.width, 1))
        let widthMM = min(draft.imageWidth, 45)
        let heightMM = min(widthMM * aspect, 45)
        let width = max(2, Int((widthMM * draft.pixelsPerMM).rounded()))
        let height = max(2, Int((heightMM * draft.pixelsPerMM).rounded()))
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                      isPlanar: false, colorSpaceName: .deviceRGB,
                                      bytesPerRow: 0, bitsPerPixel: 0)
        guard let bitmap else { throw DesignError.imageDecode }
        NSGraphicsContext.saveGraphicsState()
        let context = NSGraphicsContext(bitmapImageRep: bitmap)
        NSGraphicsContext.current = context
        context?.imageInterpolation = .high
        NSColor.white.setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: width, height: height)).fill()
        image.draw(in: NSRect(x: 0, y: 0, width: width, height: height), from: .zero,
                   operation: .sourceOver, fraction: 1)
        context?.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        var gray = (0..<height).flatMap { y in
            (0..<width).map { x -> Double in
                let color = (bitmap.colorAt(x: x, y: y) ?? .white).usingColorSpace(.deviceRGB) ?? .white
                return 0.2126 * color.redComponent + 0.7152 * color.greenComponent + 0.0722 * color.blueComponent
            }
        }
        if draft.imageMode == .dither { gray = dither(gray, width: width, height: height) }
        if draft.imageMode == .outline { gray = outline(gray, width: width, height: height) }

        var output = ["; Image \(draft.imageMode.rawValue.lowercased()) scan", "M5"]
        let xOrigin = draft.imageX, yOrigin = draft.imageY
        for row in 0..<height {
            let reverse = row % 2 == 1
            let rowY = yOrigin + Double(height - 1 - row) / draft.pixelsPerMM
            let firstX = xOrigin + (reverse ? Double(width - 1) : 0) / draft.pixelsPerMM
            output.append(String(format: "G0 X%.3f Y%.3f", firstX, rowY))
            output.append("M4 S0")
            for step in 0..<width {
                let col = reverse ? width - 1 - step : step
                let shade = gray[row * width + col]
                let power = Int((draft.maxPower * (1 - shade)).rounded())
                let x = xOrigin + Double(col) / draft.pixelsPerMM
                output.append(String(format: "G1 X%.3f Y%.3f S%d F%.0f", x, rowY, power, draft.feedRate))
            }
            output.append("M5")
        }
        return output
    }

    private func dither(_ source: [Double], width: Int, height: Int) -> [Double] {
        var values = source
        for y in 0..<height {
            for x in 0..<width {
                let i = y * width + x
                let old = values[i], new = old < 0.5 ? 0.0 : 1.0
                let error = old - new
                values[i] = new
                if x + 1 < width { values[i + 1] += error * 7 / 16 }
                if y + 1 < height {
                    if x > 0 { values[i + width - 1] += error * 3 / 16 }
                    values[i + width] += error * 5 / 16
                    if x + 1 < width { values[i + width + 1] += error / 16 }
                }
            }
        }
        return values.map { min(1, max(0, $0)) }
    }

    private func outline(_ source: [Double], width: Int, height: Int) -> [Double] {
        var result = Array(repeating: 1.0, count: source.count)
        guard width > 2, height > 2 else { return result }
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                let i = y * width + x
                let gx = abs(source[i + 1] - source[i - 1])
                let gy = abs(source[i + width] - source[i - width])
                if gx + gy > 0.24 { result[i] = 0 }
            }
        }
        return result
    }


}

func sampledDesignPaths(_ path: CGPath) -> [[CGPoint]] {
    var paths: [[CGPoint]] = []
    var current: [CGPoint] = []
    var currentPoint = CGPoint.zero
    path.applyWithBlock { pointer in
        let element = pointer.pointee
        switch element.type {
        case .moveToPoint:
            if current.count > 1 { paths.append(current) }
            current = [element.points[0]]; currentPoint = element.points[0]
        case .addLineToPoint:
            current.append(element.points[0]); currentPoint = element.points[0]
        case .addQuadCurveToPoint:
            let p0 = currentPoint, p1 = element.points[0], p2 = element.points[1]
            for step in 1...8 {
                let t: CGFloat = CGFloat(step) / 8
                let u: CGFloat = 1 - t
                let w0: CGFloat = u * u
                let w1: CGFloat = 2 * u * t
                let w2: CGFloat = t * t
                let x01: CGFloat = w0 * p0.x + w1 * p1.x
                let y01: CGFloat = w0 * p0.y + w1 * p1.y
                let x: CGFloat = x01 + w2 * p2.x
                let y: CGFloat = y01 + w2 * p2.y
                current.append(CGPoint(x: x, y: y))
            }
            currentPoint = p2
        case .addCurveToPoint:
            let p0 = currentPoint, p1 = element.points[0], p2 = element.points[1], p3 = element.points[2]
            for step in 1...10 {
                let t: CGFloat = CGFloat(step) / 10
                let u: CGFloat = 1 - t
                let w0: CGFloat = u * u * u
                let w1: CGFloat = 3 * u * u * t
                let w2: CGFloat = 3 * u * t * t
                let w3: CGFloat = t * t * t
                let x01: CGFloat = w0 * p0.x + w1 * p1.x
                let y01: CGFloat = w0 * p0.y + w1 * p1.y
                let x012: CGFloat = x01 + w2 * p2.x
                let y012: CGFloat = y01 + w2 * p2.y
                let x: CGFloat = x012 + w3 * p3.x
                let y: CGFloat = y012 + w3 * p3.y
                current.append(CGPoint(x: x, y: y))
            }
            currentPoint = p3
        case .closeSubpath:
            if let first = current.first { current.append(first) }
            if current.count > 1 { paths.append(current) }
            current = []; currentPoint = .zero
        @unknown default: break
        }
    }
    if current.count > 1 { paths.append(current) }
    return paths
}

private struct InspectorRow<Content: View>: View {
    let title: String
    let labelWidth: CGFloat
    let content: Content

    init(_ title: String, labelWidth: CGFloat = 94, @ViewBuilder content: () -> Content) {
        self.title = title
        self.labelWidth = labelWidth
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(title)
                .frame(width: labelWidth, alignment: .leading)
            content
        }
        .font(.system(size: 13))
    }
}

private struct LabeledNumber: View {
    let title: String
    let labelWidth: CGFloat
    @Binding var value: Double

    init(_ title: String, value: Binding<Double>, labelWidth: CGFloat = 94) {
        self.title = title
        self.labelWidth = labelWidth
        self._value = value
    }

    var body: some View {
        InspectorRow(title, labelWidth: labelWidth) {
            TextField(title, value: $value, format: .number.precision(.fractionLength(1)))
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 68)
        }
    }
}

private struct FontChooser: View {
    @Binding var selection: String
    let families: [String]

    var body: some View {
        Menu {
            ForEach(families, id: \.self) { family in
                Button { selection = family } label: {
                    HStack {
                        Text(family)
                        Spacer()
                        Text("Aa").font(.custom(family, size: 16))
                    }
                }
            }
        } label: {
            HStack(spacing: 8) {
                Text(selection).lineLimit(1)
                Text("Aa").font(.custom(selection, size: 16))
                Image(systemName: "chevron.up.chevron.down").font(.caption2)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .menuStyle(.borderlessButton)
        .accessibilityLabel("Font family")
    }
}

private struct DesignCanvas: View {
    let elements: [DesignElement]
    let selectedID: UUID?
    let previewElement: DesignElement?
    let previewGroupElements: [DesignElement]?
    let image: NSImage?
    let imageWidth: Double
    let imageOrigin: CGPoint
    let imagePreviewOrigin: CGPoint?
    let imageSelected: Bool
    let activeStart: CGPoint?
    let activeEnd: CGPoint?
    let tool: DesignTool
    let text: String
    let onDrag: (CGPoint, CGPoint) -> Void
    let onTextTap: (CGPoint) -> Void
    let onSelect: (UUID?) -> Void
    let onPreview: (DesignElement?) -> Void
    let onImageSelect: (Bool) -> Void
    let onImagePreview: (CGPoint?) -> Void
    let onImageMove: (CGPoint) -> Void
    let onGroupPreview: ([DesignElement]?) -> Void
    let onTransform: (UUID, CanvasTransform) -> Void
    let onActiveChange: (CGPoint?, CGPoint?) -> Void

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height) - 28
            let rect = CGRect(x: (geometry.size.width - side) / 2, y: (geometry.size.height - side) / 2, width: side, height: side)
            let selectedGroupID = elements.first(where: { $0.id == selectedID })?.groupID
            Canvas { context, _ in
                var grid = Path()
                for index in 0...11 {
                    let offset = side * CGFloat(index) / 11
                    let x = rect.minX + offset
                    let y = rect.minY + offset
                    grid.move(to: CGPoint(x: x, y: rect.minY))
                    grid.addLine(to: CGPoint(x: x, y: rect.maxY))
                    grid.move(to: CGPoint(x: rect.minX, y: y))
                    grid.addLine(to: CGPoint(x: rect.maxX, y: y))
                }
                context.stroke(grid, with: .color(.gray.opacity(0.13)), lineWidth: 0.6)
                context.stroke(Path(rect), with: .color(.gray.opacity(0.55)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                if let image {
                    let aspect = image.size.height / max(image.size.width, 1)
                    let origin = imagePreviewOrigin ?? imageOrigin
                    let widthMM = imageWidth
                    let heightMM = min(45, widthMM * aspect)
                    let w = side * widthMM / 55
                    let h = side * heightMM / 55
                    let imageRect = CGRect(x: rect.minX + side * origin.x / 55,
                                           y: rect.maxY - side * (origin.y + heightMM) / 55,
                                           width: w, height: h)
                    let oldOpacity = context.opacity
                    context.opacity = 0.45
                    context.draw(Image(nsImage: image), in: imageRect)
                    context.opacity = oldOpacity
                    if imageSelected {
                        context.stroke(Path(imageRect), with: .color(.blue), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        drawHandle(at: CGPoint(x: imageRect.maxX, y: imageRect.minY), context: &context)
                    }
                }
                for item in elements {
                    let groupPreview = previewGroupElements?.first(where: { $0.id == item.id })
                    let shown = groupPreview ?? (previewElement?.id == item.id ? previewElement! : item)
                    draw(shown, in: rect, side: side,
                         selected: selectedGroupID == nil && (item.id == selectedID || previewElement?.id == item.id), context: &context)
                }
                if let selectedGroupID {
                    let group = previewGroupElements ?? elements.filter { $0.groupID == selectedGroupID }
                    if let bounds = groupBounds(group) {
                        func screen(_ point: CGPoint) -> CGPoint {
                            CGPoint(x: rect.minX + point.x / 55 * side, y: rect.maxY - point.y / 55 * side)
                        }
                        let topLeft = screen(CGPoint(x: bounds.minX, y: bounds.maxY))
                        let bottomRight = screen(CGPoint(x: bounds.maxX, y: bounds.minY))
                        let box = CGRect(x: topLeft.x, y: topLeft.y,
                                         width: bottomRight.x - topLeft.x, height: bottomRight.y - topLeft.y)
                        context.stroke(Path(box), with: .color(.blue), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        drawHandle(at: screen(CGPoint(x: bounds.maxX, y: bounds.maxY)), context: &context)
                        drawHandle(at: screen(CGPoint(x: bounds.minX, y: bounds.minY)), context: &context)
                    }
                }
                if let previewElement { drawMeasurement(previewElement, in: rect, side: side, context: &context) }
                if let start = activeStart, let end = activeEnd {
                    draw(DesignElement(tool: tool, start: start, end: end), in: rect, side: side, context: &context)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let start = toMM(value.startLocation, rect: rect)
                    let end = toMM(value.location, rect: rect)
                    if tool == .select {
                        if imageContains(start) {
                            onImageSelect(true)
                            onSelect(nil)
                            onImagePreview(clampedImageOrigin(CGPoint(x: imageOrigin.x + end.x - start.x,
                                                                      y: imageOrigin.y + end.y - start.y)))
                            onPreview(nil)
                            return
                        }
                        onImageSelect(false)
                        guard let item = itemAt(start) else {
                            onPreview(nil)
                            onGroupPreview(nil)
                            return
                        }
                        onSelect(item.id)
                        if let groupID = item.groupID {
                            let group = elements.filter { $0.groupID == groupID }
                            if let transform = groupTransform(group, from: start, to: end) {
                                onGroupPreview(transformedGroup(group, by: transform))
                            } else { onGroupPreview(nil) }
                            onPreview(nil)
                        } else if let transform = transform(for: item, from: start, to: end) {
                            onPreview(transformed(item, by: transform))
                        }
                        return
                    }
                    guard tool != .text else { return }
                    onActiveChange(start, end)
                }
                .onEnded { value in
                    let start = toMM(value.startLocation, rect: rect), end = toMM(value.location, rect: rect)
                    if tool == .select {
                        if imageContains(start) {
                            onImageSelect(true)
                            onSelect(nil)
                            onImageMove(clampedImageOrigin(CGPoint(x: imageOrigin.x + end.x - start.x,
                                                                   y: imageOrigin.y + end.y - start.y)))
                            onImagePreview(nil)
                        } else {
                            onImageSelect(false)
                            selectOrTransform(from: start, to: end)
                        }
                        onPreview(nil)
                        onGroupPreview(nil)
                    } else if tool == .text {
                        onTextTap(end)
                    } else {
                        onDrag(start, end)
                    }
                    onActiveChange(nil, nil)
                })
            .simultaneousGesture(SpatialTapGesture().onEnded { value in
                guard tool == .select else { return }
                let point = toMM(value.location, rect: rect)
                if imageContains(point) {
                    onImageSelect(true)
                    onSelect(nil)
                    return
                }
                onImageSelect(false)
                let item = itemAt(point)
                onSelect(item?.id)
            })
        }
    }

    private func toMM(_ point: CGPoint, rect: CGRect) -> CGPoint {
        CGPoint(x: min(55, max(0, (point.x - rect.minX) / rect.width * 55)),
                y: min(55, max(0, (rect.maxY - point.y) / rect.height * 55)))
    }

    private func itemAt(_ point: CGPoint) -> DesignElement? {
        if let item = elements.reversed().first(where: { hitTest(point, item: $0) }) { return item }
        var groupIDs: [UUID] = []
        for item in elements.reversed() {
            if let groupID = item.groupID, !groupIDs.contains(groupID) { groupIDs.append(groupID) }
        }
        for groupID in groupIDs {
            let group = elements.filter { $0.groupID == groupID }
            if groupBounds(group)?.insetBy(dx: -1, dy: -1).contains(point) == true,
               let first = group.first { return first }
        }
        return nil
    }

    private func groupBounds(_ items: [DesignElement]) -> CGRect? {
        guard let first = items.first else { return nil }
        var minX = min(first.start.x, first.end.x), maxX = max(first.start.x, first.end.x)
        var minY = min(first.start.y, first.end.y), maxY = max(first.start.y, first.end.y)
        for item in items.dropFirst() {
            minX = min(minX, item.start.x, item.end.x)
            maxX = max(maxX, item.start.x, item.end.x)
            minY = min(minY, item.start.y, item.end.y)
            maxY = max(maxY, item.start.y, item.end.y)
        }
        return CGRect(x: minX, y: minY, width: max(0.1, maxX - minX), height: max(0.1, maxY - minY))
    }

    private func groupTransform(_ items: [DesignElement], from start: CGPoint, to end: CGPoint) -> CanvasTransform? {
        guard distance(start, end) > 0.35, let bounds = groupBounds(items) else { return nil }
        if distance(start, CGPoint(x: bounds.maxX, y: bounds.maxY)) <= 2.8 {
            let maxX = min(55, max(bounds.minX + 0.1, end.x))
            let maxY = min(55, max(bounds.minY + 0.1, end.y))
            return .groupResize(from: bounds, to: CGRect(x: bounds.minX, y: bounds.minY,
                                                         width: maxX - bounds.minX, height: maxY - bounds.minY))
        }
        if distance(start, CGPoint(x: bounds.minX, y: bounds.minY)) <= 2.8 {
            let minX = max(0, min(bounds.maxX - 0.1, end.x))
            let minY = max(0, min(bounds.maxY - 0.1, end.y))
            return .groupResize(from: bounds, to: CGRect(x: minX, y: minY,
                                                         width: bounds.maxX - minX, height: bounds.maxY - minY))
        }
        return .move(dx: end.x - start.x, dy: end.y - start.y)
    }

    private func transformedGroup(_ items: [DesignElement], by transform: CanvasTransform) -> [DesignElement] {
        guard let bounds = groupBounds(items) else { return items }
        var minX = bounds.minX, minY = bounds.minY
        var maxX = bounds.maxX, maxY = bounds.maxY
        switch transform {
        case let .move(dx, dy):
            let safeDX = min(55 - maxX, max(-minX, dx))
            let safeDY = min(55 - maxY, max(-minY, dy))
            return items.map { source in
                var item = source
                item.start.x += safeDX; item.end.x += safeDX
                item.start.y += safeDY; item.end.y += safeDY
                return item
            }
        case let .groupResize(from, to):
            minX = from.minX; minY = from.minY; maxX = from.maxX; maxY = from.maxY
            let sx = to.width / max(0.001, from.width), sy = to.height / max(0.001, from.height)
            func map(_ point: CGPoint) -> CGPoint {
                CGPoint(x: to.minX + (point.x - minX) * sx, y: to.minY + (point.y - minY) * sy)
            }
            return items.map { source in
                var item = source
                item.start = map(item.start); item.end = map(item.end)
                return item
            }
        default: return items
        }
    }

    private func imageBoundsMM(origin: CGPoint? = nil) -> CGRect? {
        guard let image else { return nil }
        let aspect = image.size.height / max(image.size.width, 1)
        let width = imageWidth
        let height = min(45, width * aspect)
        let point = origin ?? imageOrigin
        return CGRect(x: point.x, y: point.y, width: width, height: height)
    }

    private func imageContains(_ point: CGPoint) -> Bool {
        guard let bounds = imageBoundsMM() else { return false }
        return bounds.contains(point)
    }

    private func clampedImageOrigin(_ point: CGPoint) -> CGPoint {
        guard let bounds = imageBoundsMM(origin: .zero) else { return point }
        return CGPoint(x: min(max(0, 55 - bounds.width), max(0, point.x)),
                       y: min(max(0, 55 - bounds.height), max(0, point.y)))
    }

    private func draw(_ item: DesignElement, in rect: CGRect, side: CGFloat, selected: Bool = false, context: inout GraphicsContext) {
        func screen(_ p: CGPoint) -> CGPoint { CGPoint(x: rect.minX + p.x / 55 * side, y: rect.maxY - p.y / 55 * side) }
        let a = screen(item.start), b = screen(item.end)
        switch item.tool {
        case .select: return
        case .text:
            let layout = DesignTextLayout.make(item)
            var textPath = Path()
            for points in layout.paths where points.count > 1 {
                textPath.move(to: screen(points[0]))
                for point in points.dropFirst() { textPath.addLine(to: screen(point)) }
            }
            context.stroke(textPath, with: .color(.orange), lineWidth: max(1, item.strokeWidthMM * side / 55))
            if selected {
                let bounds = textBounds(item)
                let tl = screen(CGPoint(x: bounds.minX, y: bounds.maxY))
                let br = screen(CGPoint(x: bounds.maxX, y: bounds.minY))
                let box = CGRect(x: tl.x, y: tl.y, width: br.x - tl.x, height: br.y - tl.y)
                context.stroke(Path(box), with: .color(.blue), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                drawHandle(at: screen(CGPoint(x: bounds.maxX, y: bounds.maxY)), context: &context)
            }
            return
        case .line, .rectangle, .circle:
            var fillPath = Path()
            for row in shapeFillScanlines(item) {
                for segment in row.segments {
                    fillPath.move(to: screen(segment.start))
                    fillPath.addLine(to: screen(segment.end))
                }
            }
            if !fillPath.isEmpty {
                context.stroke(fillPath, with: .color(.orange.opacity(item.fillMode == .graduated ? 0.36 : 0.24)), lineWidth: 1)
            }
            var borderPath = Path()
            for points in shapeBorderPaths(item) where points.count > 1 {
                borderPath.move(to: screen(points[0]))
                for point in points.dropFirst() { borderPath.addLine(to: screen(point)) }
            }
            let previewWidth = max(2, CGFloat(item.strokeWidthMM) * side / 55)
            context.stroke(borderPath, with: .color(.orange), lineWidth: previewWidth)
            if selected {
                drawHandle(at: a, context: &context)
                drawHandle(at: b, context: &context)
            }
        }
    }

    private func drawHandle(at point: CGPoint, context: inout GraphicsContext) {
        let rect = CGRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8)
        context.fill(Path(ellipseIn: rect), with: .color(.blue))
        context.stroke(Path(ellipseIn: rect), with: .color(.white), lineWidth: 1)
    }

    private func selectOrTransform(from start: CGPoint, to end: CGPoint) {
        guard let item = itemAt(start) else {
            onSelect(nil)
            return
        }
        onSelect(item.id)
        if let groupID = item.groupID {
            let group = elements.filter { $0.groupID == groupID }
            if let transform = groupTransform(group, from: start, to: end) {
                onTransform(item.id, transform)
            }
            return
        }
        guard let transform = transform(for: item, from: start, to: end) else { return }
        onTransform(item.id, transform)
    }

    private func transform(for item: DesignElement, from start: CGPoint, to end: CGPoint) -> CanvasTransform? {
        guard distance(start, end) > 0.35 else { return nil }
        switch item.tool {
        case .select: return nil
        case .line:
            if distance(start, item.start) <= 2.5 { return .lineStart(point: end) }
            if distance(start, item.end) <= 2.5 { return .lineEnd(point: end) }
            return .move(dx: end.x - start.x, dy: end.y - start.y)
        case .rectangle, .circle:
            if distance(start, item.end) <= 2.5 { return .resize(end: end) }
            if distance(start, item.start) <= 2.5 { return .resizeStart(point: end) }
            return .move(dx: end.x - start.x, dy: end.y - start.y)
        case .text:
            let bounds = textBounds(item)
            let handle = CGPoint(x: bounds.maxX, y: bounds.maxY)
            if distance(start, handle) <= 3 {
                let oldHeight = max(0.5, bounds.height)
                let newHeight = max(0.5, end.y - item.start.y)
                return .textScale(factor: Double(newHeight / oldHeight))
            }
            return .move(dx: end.x - start.x, dy: end.y - start.y)
        }
    }

    private func transformed(_ source: DesignElement, by transform: CanvasTransform) -> DesignElement {
        var item = source
        switch transform {
        case let .move(dx, dy):
            let minX = min(item.start.x, item.end.x), maxX = max(item.start.x, item.end.x)
            let minY = min(item.start.y, item.end.y), maxY = max(item.start.y, item.end.y)
            let safeDX = min(55 - maxX, max(-minX, dx))
            let safeDY = min(55 - maxY, max(-minY, dy))
            item.start.x += safeDX; item.end.x += safeDX
            item.start.y += safeDY; item.end.y += safeDY
        case let .resize(end):
            item.end = CGPoint(x: min(55, max(item.start.x + 0.1, end.x)),
                               y: min(55, max(item.start.y + 0.1, end.y)))
        case let .resizeStart(point):
            item.start = CGPoint(x: max(0, min(item.end.x - 0.1, point.x)),
                                 y: max(0, min(item.end.y - 0.1, point.y)))
        case let .lineStart(point):
            item.start = CGPoint(x: min(55, max(0, point.x)), y: min(55, max(0, point.y)))
        case let .lineEnd(point):
            item.end = CGPoint(x: min(55, max(0, point.x)), y: min(55, max(0, point.y)))
        case let .textScale(factor):
            item.fontSizePoints = min(200, max(4, item.fontSizePoints * factor))
        case .groupResize:
            break
        }
        return item
    }

    private func drawMeasurement(_ item: DesignElement, in rect: CGRect, side: CGFloat, context: inout GraphicsContext) {
        let label: String
        let center: CGPoint
        switch item.tool {
        case .line:
            label = String(format: "L %.1f mm", distance(item.start, item.end))
            center = CGPoint(x: (item.start.x + item.end.x) / 2, y: (item.start.y + item.end.y) / 2)
        case .rectangle, .circle:
            label = String(format: "%.1f × %.1f mm", abs(item.end.x - item.start.x), abs(item.end.y - item.start.y))
            center = CGPoint(x: (item.start.x + item.end.x) / 2, y: (item.start.y + item.end.y) / 2)
        case .text:
            label = String(format: "%.0f pt", item.fontSizePoints)
            let bounds = textBounds(item)
            center = CGPoint(x: bounds.midX, y: bounds.midY)
        case .select: return
        }
        let point = CGPoint(x: rect.minX + center.x / 55 * side, y: rect.maxY - center.y / 55 * side)
        context.draw(Text(label).font(.system(size: 11, weight: .semibold)).foregroundColor(.blue), at: point)
    }

    private func hitTest(_ point: CGPoint, item: DesignElement) -> Bool {
        switch item.tool {
        case .select: return false
        case .line: return distanceFromSegment(point, item.start, item.end) <= 2.2
        case .rectangle, .circle:
            let minX = min(item.start.x, item.end.x) - 1.5
            let maxX = max(item.start.x, item.end.x) + 1.5
            let minY = min(item.start.y, item.end.y) - 1.5
            let maxY = max(item.start.y, item.end.y) + 1.5
            return point.x >= minX && point.x <= maxX && point.y >= minY && point.y <= maxY
        case .text:
            let b = textBounds(item)
            return point.x >= b.minX - 1 && point.x <= b.maxX + 1 && point.y >= b.minY - 1 && point.y <= b.maxY + 1
        }
    }

    private func textBounds(_ item: DesignElement) -> CGRect {
        DesignTextLayout.make(item).bounds
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }

    private func distanceFromSegment(_ point: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let length2 = dx * dx + dy * dy
        guard length2 > 0 else { return distance(point, a) }
        let t = min(1, max(0, ((point.x - a.x) * dx + (point.y - a.y) * dy) / length2))
        return distance(point, CGPoint(x: a.x + t * dx, y: a.y + t * dy))
    }
}

private enum DesignError: LocalizedError {
    case imageDecode
    var errorDescription: String? { "The image could not be converted to G-code." }
}
