// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import simd

// A sheet drawn: into a graphics context, which is how the window shows it
// and how a PDF is made of it, and as SVG. Both are true to size: a
// millimeter on the sheet is a millimeter of the page, so that a drawing
// printed at full size can be measured with a rule.

extension SheetDrawing {
    /// Letters are sized by the height of their capitals, as drawings give
    /// it, which in this face is this much of the font's own size.
    static let capitalHeight: Double = {
        let font = systemMonospaced(size: 100)
        let height = Double(CTFontGetCapHeight(font)) / 100
        return height > 0.4 && height < 1 ? height : 0.7
    }()

    /// What an SVG is told to set its text in: the face below by the names
    /// it goes by, then whatever fixed-width face the reader has.
    static let fontFamily = "'SF Mono', SFMono-Regular, ui-monospace, Menlo, monospace"

    /// The face a sheet's figures and notes are set in: SF Mono, whose
    /// figures are all one width, so that columns of them line up and a 1
    /// is not mistaken for an l. In its light weight, which sits with the
    /// thin lines the figures are read against.
    static func font(capitals height: Double) -> CTFont {
        systemMonospaced(size: height / capitalHeight)
    }

    private static func systemMonospaced(size: Double) -> CTFont {
        #if canImport(AppKit)
        return NSFont.monospacedSystemFont(ofSize: size, weight: .light) as CTFont
        #elseif canImport(UIKit)
        return UIFont.monospacedSystemFont(ofSize: size, weight: .light) as CTFont
        #else
        return CTFontCreateWithName("Menlo" as CFString, size, nil)
        #endif
    }

    /// The symbols a drawing writes that no face it is set in has: the
    /// diameter, counterbore, countersink, depth and taper signs. Each is
    /// drawn as strokes in the space of one figure, as SF Mono's figures
    /// are all one width, so that the words round it stand where they would.
    static let symbols: Set<Character> = ["⌀", "⌴", "⌵", "↧", "⌲"]

    /// The text with each symbol a space, to set; and where each symbol
    /// is, by its place among the characters.
    /// How many letters the symbol at `place` holds: the S and F of a
    /// spotface's "⌴SF".
    static func enclosed(at place: Int, in text: String) -> Int {
        let characters = Array(text)
        guard characters.indices.contains(place), characters[place] == "⌴", place + 2 < characters.count,
              characters[place + 1] == "S", characters[place + 2] == "F"
        else { return 0 }
        return 2
    }

    static func symbolRuns(_ text: String) -> (set: String, symbols: [(Int, Character)]) {
        var set = "", found = [(Int, Character)]()
        for (index, character) in text.enumerated() {
            if symbols.contains(character) {
                found.append((index, character))
                set.append(" ")
            } else {
                set.append(character)
            }
        }
        return (set, found)
    }

    /// How wide one character is with capitals `height` high.
    static func advance(capitals height: Double) -> Double {
        let font = font(capitals: height)
        var character: UniChar = 0x30
        var glyph: CGGlyph = 0
        guard CTFontGetGlyphsForCharacters(font, &character, &glyph, 1) else { return height * 0.86 }
        var advance = CGSize.zero
        CTFontGetAdvancesForGlyphs(font, .horizontal, &glyph, &advance, 1)
        return Double(advance.width)
    }

    /// A symbol's strokes, in a figure's space from the baseline: `width`
    /// across and capitals `height` high. ASME Y14.5's shapes.
    static func strokes(of symbol: Character, width: Double, height h: Double, enclosing: Int = 0) -> [[SIMD2<Double>]] {
        let x = width / 2, y = h / 2
        if symbol == "⌴", enclosing > 0 {
            // The spotface sign: the counterbore's, wide enough to hold
            // the letters set after it.
            let (left, right) = (x - h * 0.2, width * Double(1 + enclosing) - h * 0.05)
            return [[SIMD2(left, h * 1.2), SIMD2(left, -h * 0.2), SIMD2(right, -h * 0.2), SIMD2(right, h * 1.2)]]
        }
        switch symbol {
        case "⌀":
            let circle = (0...32).map { step -> SIMD2<Double> in
                let angle = Double(step) / 32 * 2 * .pi
                return SIMD2(x + cos(angle) * h * 0.4, y + sin(angle) * h * 0.4)
            }
            return [circle, [SIMD2(x - h * 0.32, y - h * 0.58), SIMD2(x + h * 0.32, y + h * 0.58)]]
        case "⌴":
            return [[SIMD2(x - h * 0.4, h), SIMD2(x - h * 0.4, h * 0.1), SIMD2(x + h * 0.4, h * 0.1), SIMD2(x + h * 0.4, h)]]
        case "⌵":
            return [[SIMD2(x - h * 0.45, h * 0.95), SIMD2(x, h * 0.5), SIMD2(x + h * 0.45, h * 0.95)]]
        case "↧":
            return [
                [SIMD2(x - h * 0.35, h), SIMD2(x + h * 0.35, h)], [SIMD2(x, h), SIMD2(x, 0)],
                [SIMD2(x - h * 0.25, h * 0.32), SIMD2(x, 0), SIMD2(x + h * 0.25, h * 0.32)],
            ]
        case "⌲":
            return [[SIMD2(x - h * 0.4, h * 0.85), SIMD2(x + h * 0.4, h * 0.5), SIMD2(x - h * 0.4, h * 0.15)]]
        default:
            return []
        }
    }

    /// Draws the sheet into `context`, whose units are taken to be
    /// millimeters from the sheet's bottom left corner with up being up.
    /// `tints` are views to draw in a color of their own: the one picked.
    /// No line is drawn thinner than `finest`, which on a screen keeps the
    /// thin ones from breaking up where a millimeter is only a few pixels.
    /// A line held at that width is drawn fainter by as much as it was
    /// widened, so that the thin lines still stand back from the part's
    /// own and the dimension lines from both.
    ///
    /// `shade` is how solid a shaded view's part is drawn. It is made for
    /// white paper and black ink, light enough for the lines to stand on;
    /// on a dark sheet with light ink it is drawn thinly instead, so that
    /// the sheet's own dark comes through and the lines stand on that.
    public func draw(
        in context: CGContext, ink: CGColor, tints: [UUID: CGColor] = [:], finest: Double = 0, shade: Double = 1
    ) {
        context.saveGState()
        defer { context.restoreGState() }
        context.setLineCap(.round)
        context.setLineJoin(.round)
        func color(_ view: UUID?) -> CGColor { view.flatMap { tints[$0] } ?? ink }

        // The shaded parts and then the decals, under the lines.
        func draw(_ picture: Picture, solid: Double) {
            guard let image = picture.decal.image else { return }
            context.saveGState()
            if let clip = picture.clip {
                context.clip(to: CGRect(x: clip.low.x, y: clip.low.y, width: clip.size.x, height: clip.size.y))
            }
            if let round = picture.round {
                context.addEllipse(in: CGRect(
                    x: round.center.x - round.radius, y: round.center.y - round.radius,
                    width: round.radius * 2, height: round.radius * 2
                ))
                context.clip()
            }
            context.setAlpha(solid)
            context.draw(image, in: CGRect(
                x: picture.low.x, y: picture.low.y,
                width: picture.high.x - picture.low.x, height: picture.high.y - picture.low.y
            ))
            context.restoreGState()
        }
        for picture in shading { draw(picture, solid: shade) }
        for picture in pictures { draw(picture, solid: 1) }
        for stroke in strokes where stroke.points.count >= 2 {
            let width = stroke.weight.width
            let ink = color(stroke.view)
            context.setStrokeColor(
                width < finest ? ink.copy(alpha: ink.alpha * max(0.45, width / finest)) ?? ink : ink
            )
            context.setLineWidth(max(width, finest))
            context.setLineDash(phase: 0, lengths: stroke.weight.dashes.map { CGFloat($0) })
            context.beginPath()
            context.move(to: CGPoint(x: stroke.points[0].x, y: stroke.points[0].y))
            for point in stroke.points.dropFirst() { context.addLine(to: CGPoint(x: point.x, y: point.y)) }
            context.strokePath()
        }
        context.setLineDash(phase: 0, lengths: [])
        for fill in fills where fill.points.count >= 3 {
            context.setFillColor(color(fill.view))
            context.beginPath()
            context.move(to: CGPoint(x: fill.points[0].x, y: fill.points[0].y))
            for point in fill.points.dropFirst() { context.addLine(to: CGPoint(x: point.x, y: point.y)) }
            context.closePath()
            context.fillPath()
        }
        for label in labels where !label.text.isEmpty {
            let font = Self.font(capitals: label.height)
            let (set, symbols) = Self.symbolRuns(label.text)
            let text = NSAttributedString(string: set, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): color(label.view),
            ])
            let line = CTLineCreateWithAttributedString(text)
            let width = CTLineGetTypographicBounds(line, nil, nil, nil)
            let shift: Double = switch label.anchor {
            case .start: 0
            case .middle: width / 2
            case .end: width
            }
            context.saveGState()
            context.translateBy(x: label.position.x, y: label.position.y)
            context.rotate(by: label.angle)
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: -shift, y: 0)
            CTLineDraw(line, context)
            if !symbols.isEmpty {
                let advance = Self.advance(capitals: label.height)
                context.setStrokeColor(color(label.view))
                context.setLineWidth(label.height * 0.08)
                context.setLineDash(phase: 0, lengths: [])
                for (place, symbol) in symbols {
                    for run in Self.strokes(
                        of: symbol, width: advance, height: label.height, enclosing: Self.enclosed(at: place, in: label.text)
                    ) where run.count >= 2 {
                        let x = -shift + advance * Double(place)
                        context.beginPath()
                        context.move(to: CGPoint(x: x + run[0].x, y: run[0].y))
                        for point in run.dropFirst() { context.addLine(to: CGPoint(x: x + point.x, y: point.y)) }
                        context.strokePath()
                    }
                }
            }
            context.restoreGState()
        }
    }

    /// The sheet as a one-page PDF, at its true size.
    public func pdf() -> Data? {
        let data = NSMutableData()
        let points = 72 / 25.4
        var box = CGRect(x: 0, y: 0, width: size.x * points, height: size.y * points)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil)
        else { return nil }
        context.beginPDFPage(nil)
        context.scaleBy(x: points, y: points)
        draw(in: context, ink: CGColor(gray: 0, alpha: 1))
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    /// The sheet as a picture on white paper, as many dots to the inch as
    /// asked, or as many as keep its longer side within `limit`.
    public func image(dotsPerInch: Double = 300, limit: Double = 8192) -> CGImage? {
        guard size.x > 0, size.y > 0 else { return nil }
        let scale = min(dotsPerInch / 25.4, limit / max(size.x, size.y))
        let width = max(1, Int((size.x * scale).rounded())), height = max(1, Int((size.y * scale).rounded()))
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // Millimeters from the bottom left, up being up, as the sheet is drawn.
        context.scaleBy(x: scale, y: scale)
        draw(in: context, ink: CGColor(gray: 0, alpha: 1))
        return context.makeImage()
    }

    /// The sheet as a file of `format`: at its true size as PDF, SVG and
    /// DXF (`dxf`), and as a picture of it as PNG and JPEG (`image`).
    public func data(as format: DrawingFormat) -> Data? {
        switch format {
        case .pdf: return pdf()
        case .svg: return Data(svg().utf8)
        case .dxf: return Data(dxf().utf8)
        case .png, .jpeg:
            let data = NSMutableData()
            let type = format == .png ? "public.png" : "public.jpeg"
            guard let image = image(), let destination = CGImageDestinationCreateWithData(data, type as CFString, 1, nil)
            else { return nil }
            let quality = [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary
            CGImageDestinationAddImage(destination, image, format == .jpeg ? quality : nil)
            return CGImageDestinationFinalize(destination) ? data as Data : nil
        }
    }

    /// The sheet as SVG, at its true size: its units are millimeters.
    public func svg() -> String {
        func number(_ value: Double) -> String {
            var text = String(format: "%.3f", value)
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
            return text == "-0" ? "0" : text
        }
        // SVG counts down from the top, the sheet up from the bottom.
        func place(_ point: SIMD2<Double>) -> String { "\(number(point.x)),\(number(size.y - point.y))" }

        var out = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        out += "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(number(size.x))mm\" height=\"\(number(size.y))mm\" "
            + "viewBox=\"0 0 \(number(size.x)) \(number(size.y))\">\n"
        out += "<rect width=\"\(number(size.x))\" height=\"\(number(size.y))\" fill=\"white\"/>\n"
        // The shaded parts and then the decals, under the lines, each
        // picture inside the file.
        func images(_ list: [Picture], named name: String) {
            let drawn = list.compactMap { picture in picture.decal.png.map { (picture, $0) } }
            guard !drawn.isEmpty else { return }
            out += "<g id=\"\(name)\">\n"
            for (index, (picture, png)) in drawn.enumerated() {
                // A piece of a picture a break cut through shows only on
                // its own side.
                var clipped = ""
                if let clip = picture.clip {
                    out += "<clipPath id=\"\(name)-clip-\(index)\"><rect x=\"\(number(clip.low.x))\" "
                        + "y=\"\(number(size.y - clip.high.y))\" width=\"\(number(clip.size.x))\" "
                        + "height=\"\(number(clip.size.y))\"/></clipPath>\n"
                    clipped = " clip-path=\"url(#\(name)-clip-\(index))\""
                }
                // One a detail shows, only inside the detail's circle: a
                // group round it, so that both may cut it.
                if let round = picture.round {
                    out += "<clipPath id=\"\(name)-round-\(index)\"><circle cx=\"\(number(round.center.x))\" "
                        + "cy=\"\(number(size.y - round.center.y))\" r=\"\(number(round.radius))\"/></clipPath>\n"
                    out += "<g clip-path=\"url(#\(name)-round-\(index))\">\n"
                }
                out += "<image x=\"\(number(picture.low.x))\" y=\"\(number(size.y - picture.high.y))\" "
                    + "width=\"\(number(picture.high.x - picture.low.x))\" "
                    + "height=\"\(number(picture.high.y - picture.low.y))\" preserveAspectRatio=\"none\"\(clipped) "
                    + "href=\"data:image/png;base64,\(png.base64EncodedString())\"/>\n"
                if picture.round != nil { out += "</g>\n" }
            }
            out += "</g>\n"
        }
        images(shading, named: "shading")
        images(pictures, named: "decals")
        // One group for each kind of line, in the order they were drawn in,
        // so that the file says once how each kind looks.
        let weights: [(Weight, String)] = [
            (.frame, "frame"), (.hidden, "hidden"), (.thin, "thin"), (.dimension, "dimension"), (.cutting, "cutting"),
            (.cuttingEnd, "cutting-end"), (.breakLine, "break"), (.bendTangent, "bend-tangent"), (.bend, "bend"),
            (.visible, "visible"),
        ]
        for (weight, name) in weights {
            let lines = strokes.filter { $0.weight == weight && $0.points.count >= 2 }
            guard !lines.isEmpty else { continue }
            out += "<g id=\"\(name)\" fill=\"none\" stroke=\"black\" stroke-width=\"\(number(weight.width))\" "
                + "stroke-linecap=\"round\" stroke-linejoin=\"round\""
            if !weight.dashes.isEmpty {
                out += " stroke-dasharray=\"" + weight.dashes.map(number).joined(separator: " ") + "\""
            }
            out += ">\n"
            for line in lines {
                out += "<polyline points=\"" + line.points.map(place).joined(separator: " ") + "\"/>\n"
            }
            out += "</g>\n"
        }
        if !fills.isEmpty {
            out += "<g id=\"arrows\" fill=\"black\" stroke=\"none\">\n"
            for fill in fills { out += "<polygon points=\"" + fill.points.map(place).joined(separator: " ") + "\"/>\n" }
            out += "</g>\n"
        }
        out += "<g id=\"text\" fill=\"black\" font-weight=\"300\" font-family=\"\(Self.fontFamily)\">\n"
        for label in labels where !label.text.isEmpty {
            let anchor = switch label.anchor {
            case .start: "start"
            case .middle: "middle"
            case .end: "end"
            }
            let turn = label.angle == 0 ? "" : " transform=\"rotate(\(number(-label.angle * 180 / .pi)) "
                + "\(number(label.position.x)) \(number(size.y - label.position.y)))\""
            let (set, symbols) = Self.symbolRuns(label.text)
            guard !symbols.isEmpty else {
                out += "<text x=\"\(number(label.position.x))\" y=\"\(number(size.y - label.position.y))\" "
                    + "font-size=\"\(number(label.height / Self.capitalHeight))\" text-anchor=\"\(anchor)\""
                    // SVG turns clockwise, the sheet counterclockwise.
                    + turn + ">" + label.text.xmlEscaped + "</text>\n"
                continue
            }
            // With symbols: each run of words set where it falls, from the
            // start, and each symbol drawn; the whole said in a title, which
            // is what is read out and found.
            let advance = Self.advance(capitals: label.height)
            let count = Double(set.count)
            let start: Double = switch label.anchor {
            case .start: 0
            case .middle: -advance * count / 2
            case .end: -advance * count
            }
            out += "<g\(turn)><title>\(label.text.xmlEscaped)</title>\n"
            var run = "", from = 0
            func flush(_ end: Int) {
                let words = run.trimmingCharacters(in: .whitespaces)
                if !words.isEmpty {
                    let lead = run.prefix { $0 == " " }.count
                    out += "<text x=\"\(number(label.position.x + start + advance * Double(from + lead)))\" "
                        + "y=\"\(number(size.y - label.position.y))\" font-size=\"\(number(label.height / Self.capitalHeight))\">"
                        + words.xmlEscaped + "</text>\n"
                }
                run = ""
                from = end
            }
            for (index, character) in set.enumerated() {
                if symbols.contains(where: { $0.0 == index }) {
                    flush(index + 1)
                } else {
                    run.append(character)
                }
            }
            flush(set.count)
            for (spot, symbol) in symbols {
                let x = label.position.x + start + advance * Double(spot)
                for points in Self.strokes(
                    of: symbol, width: advance, height: label.height, enclosing: Self.enclosed(at: spot, in: label.text)
                ) {
                    out += "<polyline fill=\"none\" stroke=\"black\" stroke-width=\"\(number(label.height * 0.08))\" "
                        + "stroke-linecap=\"round\" stroke-linejoin=\"round\" points=\""
                        + points.map { place(SIMD2(x + $0.x, label.position.y + $0.y)) }.joined(separator: " ") + "\"/>\n"
                }
            }
            out += "</g>\n"
        }
        out += "</g>\n</svg>\n"
        return out
    }
}
