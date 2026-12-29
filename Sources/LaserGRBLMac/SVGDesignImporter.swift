import Foundation
import AppKit

private struct SVGMatrix {
    var a = 1.0, b = 0.0, c = 0.0, d = 1.0, e = 0.0, f = 0.0

    func apply(_ point: CGPoint) -> CGPoint {
        CGPoint(x: a * point.x + c * point.y + e,
                y: b * point.x + d * point.y + f)
    }

    func followed(by local: SVGMatrix) -> SVGMatrix {
        SVGMatrix(a: a * local.a + c * local.b,
                  b: b * local.a + d * local.b,
                  c: a * local.c + c * local.d,
                  d: b * local.c + d * local.d,
                  e: a * local.e + c * local.f + e,
                  f: b * local.e + d * local.f + f)
    }
}

private struct SVGTextCapture {
    let attributes: [String: String]
    let transform: SVGMatrix
    var value = ""
}

enum SVGDesignImporter {
    static func parse(_ data: Data) throws -> [DesignElement] {
        let parser = XMLParser(data: data)
        let delegate = SVGDesignParser()
        parser.delegate = delegate
        guard parser.parse() else {
            throw parser.parserError ?? NSError(domain: "SVGImport", code: 1,
                                                userInfo: [NSLocalizedDescriptionKey: "The SVG file could not be parsed."])
        }
        guard !delegate.elements.isEmpty else {
            throw NSError(domain: "SVGImport", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "No supported vector shapes or text were found in the SVG."])
        }
        let groupID = UUID()
        return delegate.elements.map { source in
            var element = source
            element.groupID = groupID
            return element
        }
    }
}

private final class SVGDesignParser: NSObject, XMLParserDelegate {
    var elements: [DesignElement] = []
    private var viewX = 0.0, viewY = 0.0, viewWidth = 100.0, viewHeight = 100.0
    private var transforms: [SVGMatrix] = [.init()]
    private var textCapture: SVGTextCapture?

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?, attributes: [String: String]) {
        let name = (qName ?? elementName).split(separator: ":").last.map(String.init)?.lowercased() ?? elementName.lowercased()
        if name == "svg" {
            if let box = attributes["viewBox"]?.split(whereSeparator: { $0 == "," || $0.isWhitespace }).compactMap({ Double($0) }), box.count == 4 {
                viewX = box[0]; viewY = box[1]
                viewWidth = max(0.001, box[2]); viewHeight = max(0.001, box[3])
            } else {
                viewWidth = max(0.001, Self.number(attributes["width"]) ?? 100)
                viewHeight = max(0.001, Self.number(attributes["height"]) ?? 100)
            }
        }
        let local = Self.parseTransform(attributes["transform"])
        let transform = (transforms.last ?? SVGMatrix()).followed(by: local)
        transforms.append(transform)
        switch name {
        case "rect": addRectangle(attributes, transform: transform)
        case "circle": addEllipse(attributes, transform: transform, isCircle: true)
        case "ellipse": addEllipse(attributes, transform: transform, isCircle: false)
        case "line": addLine(attributes, transform: transform)
        case "polyline", "polygon": addPoints(attributes, transform: transform, close: name == "polygon")
        case "path":
            for path in Self.parsePath(attributes["d"] ?? "") {
                addPolyline(path, transform: transform, attributes: attributes)
            }
        case "text": textCapture = SVGTextCapture(attributes: attributes, transform: transform)
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        textCapture?.value += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?) {
        let name = (qName ?? elementName).split(separator: ":").last.map(String.init)?.lowercased() ?? elementName.lowercased()
        if name == "text", let capture = textCapture {
            addText(capture)
            textCapture = nil
        }
        if transforms.count > 1 { transforms.removeLast() }
    }

    private var scale: Double { min(51 / viewWidth, 51 / viewHeight) }

    private func map(_ point: CGPoint, using transform: SVGMatrix) -> CGPoint {
        let p = transform.apply(point)
        let usedWidth = viewWidth * scale, usedHeight = viewHeight * scale
        let originX = (55 - usedWidth) / 2, originY = (55 - usedHeight) / 2
        return CGPoint(x: originX + (p.x - viewX) * scale,
                       y: 55 - originY - (p.y - viewY) * scale)
    }

    private func addRectangle(_ attrs: [String: String], transform: SVGMatrix) {
        let x = Self.number(attrs["x"]) ?? 0
        let y = Self.number(attrs["y"]) ?? 0
        guard let width = Self.number(attrs["width"]), let height = Self.number(attrs["height"]),
              width > 0, height > 0 else { return }
        let corners = [CGPoint(x: x, y: y), CGPoint(x: x + width, y: y),
                       CGPoint(x: x + width, y: y + height), CGPoint(x: x, y: y + height)]
            .map { map($0, using: transform) }
        let axisAligned = abs(corners[0].y - corners[1].y) < 0.001 && abs(corners[1].x - corners[2].x) < 0.001
        if axisAligned {
            var item = DesignElement(tool: .rectangle,
                                     start: CGPoint(x: corners[0].x, y: corners[2].y),
                                     end: CGPoint(x: corners[2].x, y: corners[0].y))
            applyStyle(attrs, to: &item)
            elements.append(item)
        } else {
            addPolyline(corners + [corners[0]], attributes: attrs, alreadyMapped: true)
        }
    }

    private func addEllipse(_ attrs: [String: String], transform: SVGMatrix, isCircle: Bool) {
        let cx = Self.number(attrs["cx"]) ?? 0
        let cy = Self.number(attrs["cy"]) ?? 0
        guard let rx = Self.number(attrs[isCircle ? "r" : "rx"]),
              let ry = isCircle ? rx : Self.number(attrs["ry"]), rx > 0, ry > 0 else { return }
        let points = (0...64).map { index -> CGPoint in
            let angle = 2 * Double.pi * Double(index) / 64
            return map(CGPoint(x: cx + rx * cos(angle), y: cy + ry * sin(angle)), using: transform)
        }
        guard let bounds = bounds(of: points) else { return }
        var item = DesignElement(tool: .circle,
                                 start: CGPoint(x: bounds.minX, y: bounds.minY),
                                 end: CGPoint(x: bounds.maxX, y: bounds.maxY))
        applyStyle(attrs, to: &item)
        elements.append(item)
    }

    private func addLine(_ attrs: [String: String], transform: SVGMatrix) {
        guard let x1 = Self.number(attrs["x1"]), let y1 = Self.number(attrs["y1"]),
              let x2 = Self.number(attrs["x2"]), let y2 = Self.number(attrs["y2"]) else { return }
        addSegment(map(CGPoint(x: x1, y: y1), using: transform),
                   map(CGPoint(x: x2, y: y2), using: transform), attributes: attrs)
    }

    private func addPoints(_ attrs: [String: String], transform: SVGMatrix, close: Bool) {
        let values = Self.numbers(attrs["points"] ?? "")
        guard values.count >= 4 else { return }
        var points = stride(from: 0, to: values.count - 1, by: 2).map {
            map(CGPoint(x: values[$0], y: values[$0 + 1]), using: transform)
        }
        if close, let first = points.first { points.append(first) }
        addPolyline(points, attributes: attrs, alreadyMapped: true)
    }

    private func addPolyline(_ points: [CGPoint], transform: SVGMatrix? = nil,
                             attributes: [String: String], alreadyMapped: Bool = false) {
        let mapped = alreadyMapped ? points : points.map { map($0, using: transform ?? SVGMatrix()) }
        guard mapped.count > 1 else { return }
        for index in 1..<mapped.count { addSegment(mapped[index - 1], mapped[index], attributes: attributes) }
    }

    private func addSegment(_ start: CGPoint, _ end: CGPoint, attributes: [String: String]) {
        var item = DesignElement(tool: .line, start: start, end: end)
        applyStyle(attributes, to: &item)
        elements.append(item)
    }

    private func addText(_ capture: SVGTextCapture) {
        let content = capture.value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else { return }
        let attrs = capture.attributes
        let point = map(CGPoint(x: Self.number(attrs["x"]) ?? 0, y: Self.number(attrs["y"]) ?? 0), using: capture.transform)
        var item = DesignElement(tool: .text, start: point, end: point, text: content)
        let style = Self.style(attrs)
        item.fontFamily = style["font-family"]?.trimmingCharacters(in: CharacterSet(charactersIn: "'\"")) ?? "Helvetica"
        let svgFontSize = Self.number(style["font-size"] ?? attrs["font-size"]) ?? 16
        item.fontSizePoints = max(4, svgFontSize * scale * 72 / 25.4)
        item.isBold = (style["font-weight"] ?? attrs["font-weight"]) == "bold"
        item.isItalic = (style["font-style"] ?? attrs["font-style"]) == "italic"
        item.isUnderline = (style["text-decoration"] ?? attrs["text-decoration"])?.contains("underline") ?? false
        elements.append(item)
    }

    private func applyStyle(_ attrs: [String: String], to item: inout DesignElement) {
        let style = Self.style(attrs)
        item.strokeWidthMM = max(0.1, (Self.number(style["stroke-width"] ?? attrs["stroke-width"]) ?? 1) * scale)
        let fill = style["fill"] ?? attrs["fill"] ?? "none"
        if fill.lowercased() != "none" && fill.lowercased() != "transparent" {
            item.fillMode = .percentage
            item.fillPercent = 50
        }
    }

    private func bounds(of points: [CGPoint]) -> CGRect? {
        guard let first = points.first else { return nil }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for point in points.dropFirst() {
            minX = min(minX, point.x); maxX = max(maxX, point.x)
            minY = min(minY, point.y); maxY = max(maxY, point.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private static func style(_ attrs: [String: String]) -> [String: String] {
        var result: [String: String] = [:]
        for pair in (attrs["style"] ?? "").split(separator: ";") {
            let parts = pair.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2 { result[parts[0]] = parts[1] }
        }
        for key in ["fill", "stroke", "stroke-width", "font-family", "font-size", "font-weight", "font-style", "text-decoration"] {
            if let value = attrs[key] { result[key] = value }
        }
        return result
    }

    private static func number(_ value: String?) -> Double? {
        guard let value else { return nil }
        let pattern = #"[-+]?(?:\d*\.\d+|\d+\.?\d*)(?:[eE][-+]?\d+)?"#
        guard let range = value.range(of: pattern, options: .regularExpression) else { return nil }
        return Double(value[range])
    }

    private static func numbers(_ value: String) -> [Double] {
        let pattern = #"[-+]?(?:\d*\.\d+|\d+\.?\d*)(?:[eE][-+]?\d+)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = value as NSString
        return regex.matches(in: value, range: NSRange(location: 0, length: ns.length))
            .compactMap { Double(ns.substring(with: $0.range)) }
    }

    private static func parseTransform(_ source: String?) -> SVGMatrix {
        guard let source, let regex = try? NSRegularExpression(pattern: #"([A-Za-z]+)\s*\(([^)]*)\)"#) else { return SVGMatrix() }
        var result = SVGMatrix()
        let ns = source as NSString
        for match in regex.matches(in: source, range: NSRange(location: 0, length: ns.length)) {
            let name = ns.substring(with: match.range(at: 1)).lowercased()
            let values = numbers(ns.substring(with: match.range(at: 2)))
            var next = SVGMatrix()
            switch name {
            case "matrix" where values.count >= 6:
                next = SVGMatrix(a: values[0], b: values[1], c: values[2], d: values[3], e: values[4], f: values[5])
            case "translate" where !values.isEmpty:
                next.e = values[0]; next.f = values.count > 1 ? values[1] : 0
            case "scale" where !values.isEmpty:
                next.a = values[0]; next.d = values.count > 1 ? values[1] : values[0]
            case "rotate" where !values.isEmpty:
                let angle = values[0] * .pi / 180, cs = cos(angle), sn = sin(angle)
                next = SVGMatrix(a: cs, b: sn, c: -sn, d: cs)
                if values.count >= 3 {
                    let cx = values[1], cy = values[2]
                    next.e = cx - cs * cx + sn * cy
                    next.f = cy - sn * cx - cs * cy
                }
            default: break
            }
            result = result.followed(by: next)
        }
        return result
    }

    private static func parsePath(_ data: String) -> [[CGPoint]] {
        let pattern = #"[A-Za-z]|[-+]?(?:\d*\.\d+|\d+\.?\d*)(?:[eE][-+]?\d+)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = data as NSString
        let tokens = regex.matches(in: data, range: NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.range) }
        var output: [[CGPoint]] = [], path: [CGPoint] = []
        var index = 0, command: Character?, x = 0.0, y = 0.0, startX = 0.0, startY = 0.0
        var previousCubic: CGPoint?, previousQuad: CGPoint?
        func isCommand(_ token: String) -> Bool { token.count == 1 && token.first?.isLetter == true }
        func append(_ point: CGPoint) { path.append(point); x = point.x; y = point.y }
        func flush() { if path.count > 1 { output.append(path) }; path = [] }
        func take(_ count: Int) -> [Double]? {
            guard index + count <= tokens.count, !tokens[index..<(index + count)].contains(where: isCommand) else { return nil }
            let values = tokens[index..<(index + count)].compactMap(Double.init)
            guard values.count == count else { return nil }
            index += count
            return values
        }
        while index < tokens.count {
            if isCommand(tokens[index]) { command = tokens[index].first; index += 1 }
            guard let cmd = command else { break }
            let relative = cmd.isLowercase
            let upper = Character(String(cmd).uppercased())
            func point(_ px: Double, _ py: Double) -> CGPoint {
                CGPoint(x: relative ? x + px : px, y: relative ? y + py : py)
            }
            switch upper {
            case "M":
                guard let v = take(2) else { command = nil; continue }
                if !path.isEmpty { flush() }
                let p = point(v[0], v[1]); append(p); startX = p.x; startY = p.y
                command = relative ? "l" : "L"
            case "L":
                guard let v = take(2) else { command = nil; continue }
                append(point(v[0], v[1])); previousCubic = nil; previousQuad = nil
            case "H":
                guard let v = take(1) else { command = nil; continue }
                append(CGPoint(x: relative ? x + v[0] : v[0], y: y)); previousCubic = nil; previousQuad = nil
            case "V":
                guard let v = take(1) else { command = nil; continue }
                append(CGPoint(x: x, y: relative ? y + v[0] : v[0])); previousCubic = nil; previousQuad = nil
            case "C":
                guard let v = take(6) else { command = nil; continue }
                let p0 = CGPoint(x: x, y: y), p1 = point(v[0], v[1]), p2 = point(v[2], v[3]), p3 = point(v[4], v[5])
                for step in 1...12 {
                    let t = Double(step) / 12, u = 1 - t
                    append(CGPoint(x: u*u*u*p0.x + 3*u*u*t*p1.x + 3*u*t*t*p2.x + t*t*t*p3.x,
                                   y: u*u*u*p0.y + 3*u*u*t*p1.y + 3*u*t*t*p2.y + t*t*t*p3.y))
                }
                previousCubic = p2; previousQuad = nil
            case "S":
                guard let v = take(4) else { command = nil; continue }
                let p0 = CGPoint(x: x, y: y)
                let p1 = previousCubic.map { CGPoint(x: 2*x - $0.x, y: 2*y - $0.y) } ?? p0
                let p2 = point(v[0], v[1]), p3 = point(v[2], v[3])
                for step in 1...12 {
                    let t = Double(step) / 12, u = 1 - t
                    append(CGPoint(x: u*u*u*p0.x + 3*u*u*t*p1.x + 3*u*t*t*p2.x + t*t*t*p3.x,
                                   y: u*u*u*p0.y + 3*u*u*t*p1.y + 3*u*t*t*p2.y + t*t*t*p3.y))
                }
                previousCubic = p2; previousQuad = nil
            case "Q":
                guard let v = take(4) else { command = nil; continue }
                let p0 = CGPoint(x: x, y: y), p1 = point(v[0], v[1]), p2 = point(v[2], v[3])
                for step in 1...10 {
                    let t = Double(step) / 10, u = 1 - t
                    append(CGPoint(x: u*u*p0.x + 2*u*t*p1.x + t*t*p2.x,
                                   y: u*u*p0.y + 2*u*t*p1.y + t*t*p2.y))
                }
                previousQuad = p1; previousCubic = nil
            case "T":
                guard let v = take(2) else { command = nil; continue }
                let p0 = CGPoint(x: x, y: y)
                let p1 = previousQuad.map { CGPoint(x: 2*x - $0.x, y: 2*y - $0.y) } ?? p0
                let p2 = point(v[0], v[1])
                for step in 1...10 {
                    let t = Double(step) / 10, u = 1 - t
                    append(CGPoint(x: u*u*p0.x + 2*u*t*p1.x + t*t*p2.x,
                                   y: u*u*p0.y + 2*u*t*p1.y + t*t*p2.y))
                }
                previousQuad = p1; previousCubic = nil
            case "A":
                guard let v = take(7) else { command = nil; continue }
                // Approximate SVG elliptical arcs with short straight segments.
                let destination = point(v[5], v[6])
                let origin = CGPoint(x: x, y: y)
                for step in 1...12 {
                    let t = Double(step) / 12
                    append(CGPoint(x: origin.x + (destination.x - origin.x) * t,
                                   y: origin.y + (destination.y - origin.y) * t))
                }
                previousCubic = nil; previousQuad = nil
            case "Z":
                if !path.isEmpty { append(CGPoint(x: startX, y: startY)); flush() }
                x = startX; y = startY; command = nil; previousCubic = nil; previousQuad = nil
            default: command = nil
            }
        }
        flush()
        return output
    }
}
