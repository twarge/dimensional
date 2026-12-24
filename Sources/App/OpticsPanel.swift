// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI
import simd

/// What became of the light: how much reached the detector, and the spot it
/// made there.
struct OpticsReport: View {
    var analysis: OpticalAnalysis?
    /// The light source to report on alone, or nil for all of them.
    var source: UUID?
    @AppStorage(Preference.showsIntensityFirst) private var showsIntensityFirst = true

    var body: some View {
        if let analysis {
            if let problem = analysis.problem {
                Section("Light") {
                    Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                }
            } else {
                Section("Rays") { fates(analysis) }
                if let spot = spot(analysis) {
                    if showsIntensityFirst {
                        intensities(spot)
                        spotSection(spot)
                    } else {
                        spotSection(spot)
                        intensities(spot)
                    }
                    if !spot.points.isEmpty {
                        Section("Focus") { focus(spot) }
                    }
                } else if analysis.detector == nil {
                    Section("Spot") {
                        Text("Add a detector to see where the light lands.").foregroundStyle(.secondary)
                    }
                }
                // What first-order optics says, to set the spot against.
                ForEach(analysis.firstOrder.filter { source == nil || $0.source == source }, id: \.source) { order in
                    Section(analysis.firstOrder.count > 1 && source == nil ? "First Order, Source \(Self.index(of: order, in: analysis))" : "First Order") {
                        firstOrder(order, analysis: analysis)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func spotSection(_ spot: SpotDiagram) -> some View {
        Section("Spot") {
            if spot.points.isEmpty {
                Text("No light reaches the detector.").foregroundStyle(.secondary)
            } else {
                // Several sources make several images, each seen
                // at its own scale; one, the one picture.
                let images = Self.images(of: spot)
                if images.count > 1 {
                    HStack(spacing: 8) {
                        ForEach(images.indices, id: \.self) { index in
                            VStack(spacing: 2) {
                                SpotDiagramView(spot: images[index]).frame(height: 150)
                                Text("Source \(index + 1)").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                } else {
                    SpotDiagramView(spot: spot)
                        .frame(height: 190)
                        .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                }
                figures(spot)
            }
        }
    }

    @ViewBuilder
    private func intensities(_ spot: SpotDiagram) -> some View {
        if !spot.points.isEmpty {
            // A picture for each source's image: together they
            // would be smoothed by how far apart they are.
            let images = Self.images(of: spot)
            ForEach(images.indices, id: \.self) { index in
                IntensitySection(
                    spot: images[index], title: images.count > 1 ? "Intensity, Source \(index + 1)" : "Intensity"
                )
            }
        }
    }

    /// The spot of each source, in the order the analysis has them.
    static func images(of spot: SpotDiagram) -> [SpotDiagram] {
        var order = [UUID]()
        for point in spot.points where !order.contains(point.source) { order.append(point.source) }
        return order.map { id in
            var own = spot
            own.points = spot.points.filter { $0.source == id }
            return own
        }
    }

    private static func index(of order: OpticalAnalysis.FirstOrder, in analysis: OpticalAnalysis) -> Int {
        (analysis.firstOrder.firstIndex { $0.source == order.source } ?? 0) + 1
    }

    /// What paraxial optics says: the focal length of the lenses on the
    /// source's axis, where the image is, how large, and how far the
    /// detector stands from it.
    @ViewBuilder
    private func firstOrder(_ order: OpticalAnalysis.FirstOrder, analysis: OpticalAnalysis) -> some View {
        LabeledContent(order.lenses == 1 ? "Lens" : "Lenses", value: "\(order.lenses) at \(Self.nanometers(order.wavelength))")
        if let focal = order.focalLength { LabeledContent("Focal Length", value: Self.length(focal, signed: true)) }
        if let object = order.objectDistance { LabeledContent("Object Distance", value: Self.length(object)) }
        if let image = order.imageDistance {
            LabeledContent(order.objectDistance == nil ? "Back Focus" : "Image Distance", value: Self.length(image, signed: true))
        } else {
            LabeledContent("Image", value: "At infinity")
        }
        if let magnification = order.magnification {
            LabeledContent("Magnification", value: magnification.formatted(.number.precision(.significantDigits(4))) + "×")
        }
        if order.colors.count > 1, let short = order.colors.min(by: { $0.wavelength < $1.wavelength }),
           let long = order.colors.max(by: { $0.wavelength < $1.wavelength }) {
            // Longitudinal color: how far apart the blue and red foci are.
            LabeledContent("Red Focus from Blue", value: Self.length(long.imageDistance - short.imageDistance, signed: true))
        }
        if let image = order.image, let plate = analysis.detectorPlacement {
            LabeledContent("Detector from Image", value: Self.length(simd_dot(plate.position - image, plate.zAxis), signed: true))
        }
    }

    static func nanometers(_ wavelength: Double) -> String {
        wavelength.formatted(.number.precision(.fractionLength(0...1)).grouping(.never)) + " nm"
    }

    private func spot(_ analysis: OpticalAnalysis) -> SpotDiagram? {
        guard var spot = analysis.spot else { return nil }
        if let source {
            spot.points = spot.points.filter { $0.source == source }
            spot.launched = analysis.rays.count { $0.source == source }
        }
        return spot
    }

    @ViewBuilder
    private func fates(_ analysis: OpticalAnalysis) -> some View {
        let rays = analysis.rays.filter { source == nil || $0.source == source }
        let count = { (end: OpticalAnalysis.End) in rays.count { $0.end == end } }
        LabeledContent("Sent", value: "\(rays.count)")
        if analysis.detector != nil { LabeledContent("Reach the Detector", value: "\(count(.detector))") }
        LabeledContent("Stopped by a Part", value: "\(count(.stopped))")
        LabeledContent("Leave the Model", value: "\(count(.escaped))")
        if count(.lost) > 0 { LabeledContent("Still Bouncing", value: "\(count(.lost))") }
    }

    @ViewBuilder
    private func figures(_ spot: SpotDiagram) -> some View {
        let center = spot.centroid
        LabeledContent("RMS Radius", value: Self.length(spot.rmsRadius))
        if Set(spot.points.map(\.source)).count > 1 {
            // Several sources make several images: how sharp each is.
            LabeledContent("RMS About Each Image", value: Self.length(spot.spread))
        }
        LabeledContent("Furthest Ray", value: Self.length(spot.geometricRadius))
        LabeledContent("Holds 80%", value: Self.length(spot.encircled(0.8)))
        LabeledContent("Middle", value: "\(Self.length(center.x)), \(Self.length(center.y))")
        LabeledContent("Light Arriving", value: (spot.throughput * 100).formatted(.number.precision(.fractionLength(1))) + "%")
        // Each color's own spot, when there are several: lateral color
        // shows as their middles apart, the rest as their sizes.
        let colors = spot.wavelengths
        if colors.count > 1, Self.images(of: spot).count == 1 {
            ForEach(colors, id: \.self) { wavelength in
                let own = spot.only(wavelength)
                LabeledContent {
                    Text("RMS \(Self.length(own.rmsRadius)), middle \(Self.length(own.centroid.x)), \(Self.length(own.centroid.y))")
                } label: {
                    Label {
                        Text(Self.nanometers(wavelength))
                    } icon: {
                        Circle().fill(Color(wavelength: wavelength)).frame(width: 8, height: 8)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func focus(_ spot: SpotDiagram) -> some View {
        let best = spot.bestFocus
        if let moved = analysis?.focusMove {
            LabeledContent("Moved Itself", value: Self.length(moved, signed: true))
        }
        // Ahead is the way the detector faces.
        LabeledContent(
            "Sharpest",
            value: abs(best.shift) < 1e-9
                ? "Where it is"
                : Self.length(abs(best.shift)) + (best.shift > 0 ? " ahead of it" : " behind it")
        )
        LabeledContent(Set(spot.points.map(\.source)).count > 1 ? "RMS About Each There" : "RMS Radius There", value: Self.length(best.rmsRadius))
        ThroughFocusView(spot: spot, best: best.shift)
            .frame(height: 70)
    }

    /// A length in whichever of millimeters, micrometers or nanometers
    /// reads best.
    static func length(_ millimeters: Double, signed: Bool = false) -> String {
        // Less than a picometer is the arithmetic, not the light.
        let millimeters = abs(millimeters) < 1e-9 ? 0 : millimeters
        let size = abs(millimeters)
        let (value, unit) = size >= 0.1 || size == 0
            ? (millimeters, "mm") : size >= 1e-4 ? (millimeters * 1e3, "µm") : (millimeters * 1e6, "nm")
        let figure = value.formatted(.number.precision(.significantDigits(1...3)).grouping(.never))
        return (signed && value > 0 ? "+" : "") + figure + " " + unit
    }
}

/// The detector seen face on, with a dot where each ray crossed it, a circle
/// at the RMS radius about their middle, and a bar for scale.
struct SpotDiagramView: View {
    var spot: SpotDiagram

    var body: some View {
        Canvas { context, size in
            let center = spot.centroid
            let reach = max(spot.geometricRadius, spot.rmsRadius, 1e-9) * 1.25
            let scale = min(size.width, size.height) / 2 / reach
            let middle = CGPoint(x: size.width / 2, y: size.height / 2)
            func place(_ point: SIMD2<Double>) -> CGPoint {
                CGPoint(x: middle.x + (point.x - center.x) * scale, y: middle.y - (point.y - center.y) * scale)
            }
            var cross = Path()
            cross.move(to: CGPoint(x: 0, y: middle.y)); cross.addLine(to: CGPoint(x: size.width, y: middle.y))
            cross.move(to: CGPoint(x: middle.x, y: 0)); cross.addLine(to: CGPoint(x: middle.x, y: size.height))
            context.stroke(cross, with: .color(.secondary.opacity(0.25)), lineWidth: 0.5)
            let radius = spot.rmsRadius * scale
            context.stroke(
                Path(ellipseIn: CGRect(x: middle.x - radius, y: middle.y - radius, width: radius * 2, height: radius * 2)),
                with: .color(.orange.opacity(0.8)), lineWidth: 1
            )
            // One color: the accent; several: each in its own. Found once,
            // and not for every dot.
            let wavelengths = spot.wavelengths
            let colors = wavelengths.count > 1
                ? Dictionary(uniqueKeysWithValues: wavelengths.map { ($0, Color(wavelength: $0)) }) : [:]
            for point in spot.thinned(to: 4000).points {
                let at = place(point.position)
                context.fill(
                    Path(ellipseIn: CGRect(x: at.x - 1.5, y: at.y - 1.5, width: 3, height: 3)),
                    with: .color((colors[point.wavelength] ?? .accentColor).opacity(0.35 + 0.65 * min(max(point.weight, 0), 1)))
                )
            }
            // A bar of a round length, about a quarter of the width.
            let wanted = reach / 2
            let power = pow(10, floor(log10(wanted)))
            let bar = ([5, 2, 1].first { $0 * power <= wanted } ?? 1) * power
            var rule = Path()
            rule.move(to: CGPoint(x: 8, y: size.height - 8))
            rule.addLine(to: CGPoint(x: 8 + bar * scale, y: size.height - 8))
            context.stroke(rule, with: .color(.primary), lineWidth: 1.5)
            context.draw(
                Text(OpticsReport.length(bar)).font(.caption2),
                at: CGPoint(x: 8, y: size.height - 18), anchor: .leading
            )
        }
        .accessibilityLabel("Spot diagram, RMS radius \(OpticsReport.length(spot.rmsRadius))")
    }
}

/// Works out the intensity of a spot as it is shown, and again when the spot
/// or how much it is smoothed changes; what was found stays until then.
struct FindsIntensity: ViewModifier {
    enum Found {
        case working
        case tooFew
        case map(IntensityMap)
    }

    /// What the picture is made from.
    private struct Asked: Equatable {
        var spot: SpotDiagram
        var smoothing: Double
    }

    var spot: SpotDiagram
    @Binding var found: Found
    @AppStorage(Preference.intensitySmoothing) private var smoothing = 1.0

    func body(content: Content) -> some View {
        content.task(id: Asked(spot: spot, smoothing: smoothing)) {
            let range = IntensitySection.smoothings
            let (spot, scale) = (spot, min(max(smoothing, range.lowerBound), range.upperBound))
            // Away from the window's thread: there may be many rays.
            let map = await Task.detached(priority: .userInitiated) { IntensityMap(spot, scale: scale) }.value
            guard !Task.isCancelled else { return }
            found = map.map(Found.map) ?? .tooFew
        }
    }
}

/// The intensity of a spot, small: the picture alone, with a scale. Of too
/// few rays to tell, the spot diagram.
struct IntensityPreview: View {
    var spot: SpotDiagram
    @State private var found = FindsIntensity.Found.working

    var body: some View {
        Group {
            switch found {
            case .working: IntensityMapView.darkest
            case .tooFew: SpotDiagramView(spot: spot)
            case let .map(map): IntensityMapView(map: map, isSmall: true)
            }
        }
        .modifier(FindsIntensity(spot: spot, found: $found))
    }
}

/// How bright the light is on the detector from place to place, smoothed
/// from where the rays fell, with cuts across it and how wide it is.
struct IntensitySection: View {
    var spot: SpotDiagram
    var title: String

    @AppStorage(Preference.intensitySmoothing) private var smoothing = 1.0
    @State private var found = FindsIntensity.Found.working

    static let smoothings: ClosedRange<Double> = 0.25...3

    var body: some View {
        Section(title) {
            Group {
                switch found {
                case .working: ProgressView().controlSize(.small).frame(maxWidth: .infinity)
                case .tooFew: Text("Too few rays arrive to tell: send more.").foregroundStyle(.secondary)
                case let .map(map):
                    IntensityMapView(map: map)
                        .frame(height: 260)
                        .listRowInsets(EdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 6))
                }
            }
            .modifier(FindsIntensity(spot: spot, found: $found))
            if case let .map(map) = found {
                let (width, height) = (map.acrossWidth, map.acrossHeight)
                LabeledContent("Width at 1/e²", value: Self.pair(width.thirteenPercent, height.thirteenPercent))
                    .help("How wide the beam is, across the detector's width and then its height, where it has fallen to 13.5% of its brightest. Read off the smoothed cuts.")
                LabeledContent("Width at Half", value: Self.pair(width.halfMaximum, height.halfMaximum))
                    .help("The full width at half the maximum (FWHM), across the detector's width and then its height. Read off the smoothed cuts.")
                LabeledContent("D4σ", value: Self.pair(width.fourSigma, height.fourSigma))
                    .help("Four standard deviations of the light, across the detector's width and then its height: the width ISO 11146 gives a beam. Of the rays themselves, not smoothed.")
                LabeledContent("Peak, per Watt Sent", value: Self.density(map.peak))
                    .help("How bright the brightest place is for each watt the source sends, less what is lost on the way.")
                LabeledContent("Smoothing") {
                    Slider(value: $smoothing, in: Self.smoothings) { Text("Smoothing") }
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(maxWidth: 140)
                }
                .help("Less shows more, and grainier. It starts at what the spot and the number of its rays call for.")
                LabeledContent("Smoothed By", value: Self.pair(map.smoothing.x, map.smoothing.y))
                    .help("The standard deviation of what each ray's light is spread over. More rays are each spread over less.")
            }
        }
    }

    /// Two lengths as one figure: across the width by across the height.
    static func pair(_ width: Double, _ height: Double) -> String {
        "\(OpticsReport.length(width)) × \(OpticsReport.length(height))"
    }

    /// W/mm², in the unit that reads best.
    static func density(_ peak: Double) -> String {
        let (value, unit) = peak >= 1e6 ? (peak / 1e6, "MW/mm²") : peak >= 1e3 ? (peak / 1e3, "kW/mm²")
            : peak >= 0.1 ? (peak, "W/mm²") : (peak * 1e3, "mW/mm²")
        return value.formatted(.number.precision(.significantDigits(1...3)).grouping(.never)) + " " + unit
    }
}

/// The picture itself: the light in colors, seen face on as the spot is;
/// under it the cut across the detector's width through the beam's middle,
/// and beside it the one across its height, each to the picture's own
/// scale; and in the corner what the colors stand for.
struct IntensityMapView: View {
    var map: IntensityMap
    private let isSmall: Bool
    private let picture: CGImage?

    /// The color of no light.
    static var darkest: Color { color(IntensityMap.ramp[0]) }

    /// `isSmall` is the picture alone, filling what room there is.
    init(map: IntensityMap, isSmall: Bool = false) {
        self.map = map
        self.isSmall = isSmall
        picture = Self.picture(of: map)
    }

    private static func color(_ rgb: SIMD3<Float>) -> Color {
        Color(red: Double(rgb.x), green: Double(rgb.y), blue: Double(rgb.z))
    }

    var body: some View {
        if isSmall { small } else { whole }
    }

    private var small: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            let square = CGRect(x: (size.width - side) / 2, y: (size.height - side) / 2, width: side, height: side)
            // Past the picture there is as good as no light.
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Self.darkest))
            if let picture { context.draw(Image(decorative: picture, scale: 1).interpolation(.high), in: square) }
            drawScale(in: CGRect(origin: .zero, size: size), scale: side / 2 / map.reach, context: context)
        }
        .accessibilityLabel(spoken)
    }

    private var spoken: String {
        "Intensity, \(IntensitySection.pair(map.acrossWidth.thirteenPercent, map.acrossHeight.thirteenPercent)) at 1/e²"
    }

    /// A bar of a round length, about a quarter of the picture's width.
    private func drawScale(in room: CGRect, scale: Double, context: GraphicsContext) {
        let wanted = map.reach / 2, power = pow(10, floor(log10(wanted)))
        let bar = ([5, 2, 1].first { $0 * power <= wanted } ?? 1) * power
        var rule = Path()
        rule.move(to: CGPoint(x: room.minX + 8, y: room.maxY - 8))
        rule.addLine(to: CGPoint(x: room.minX + 8 + bar * scale, y: room.maxY - 8))
        context.stroke(rule, with: .color(.white), lineWidth: 1.5)
        context.draw(
            Text(OpticsReport.length(bar)).font(.caption2).foregroundStyle(.white),
            at: CGPoint(x: room.minX + 8, y: room.maxY - 18), anchor: .leading
        )
    }

    private var whole: some View {
        Canvas { context, size in
            let gap = 6.0, strip = 58.0
            let side = max(min(size.width, size.height) - strip - gap, 10)
            // In the middle of what room there is, the cuts with it.
            let square = CGRect(x: (size.width - side - gap - strip) / 2, y: 0, width: side, height: side)
            let scale = side / 2 / map.reach
            let middle = CGPoint(x: square.midX, y: square.midY)
            if let picture { context.draw(Image(decorative: picture, scale: 1).interpolation(.high), in: square) }

            // Where the cuts are, and the ellipse of the beam's 1/e² widths.
            var inside = context
            inside.clip(to: Path(square))
            var lines = Path()
            lines.move(to: CGPoint(x: square.minX, y: middle.y)); lines.addLine(to: CGPoint(x: square.maxX, y: middle.y))
            lines.move(to: CGPoint(x: middle.x, y: square.minY)); lines.addLine(to: CGPoint(x: middle.x, y: square.maxY))
            inside.stroke(lines, with: .color(.white.opacity(0.25)), lineWidth: 0.5)
            let across = CGSize(width: map.acrossWidth.thirteenPercent * scale, height: map.acrossHeight.thirteenPercent * scale)
            inside.stroke(
                Path(ellipseIn: CGRect(x: middle.x - across.width / 2, y: middle.y - across.height / 2, width: across.width, height: across.height)),
                with: .color(.white.opacity(0.7)), style: StrokeStyle(lineWidth: 1, dash: [4, 3])
            )
            drawScale(in: square, scale: scale, context: inside)

            let under = CGRect(x: square.minX, y: square.maxY + gap, width: side, height: strip)
            let beside = CGRect(x: square.maxX + gap, y: square.minY, width: strip, height: side)
            draw(map.acrossWidth, in: under, context: context) { place, light in
                CGPoint(x: middle.x + place * scale, y: under.maxY - light * (strip - 3))
            }
            draw(map.acrossHeight, in: beside, context: context) { place, light in
                CGPoint(x: beside.minX + light * (strip - 3), y: middle.y - place * scale)
            }

            // What the colors stand for.
            let key = CGRect(x: beside.minX + 4, y: under.minY + 10, width: 9, height: strip - 14)
            let colors = IntensityMap.ramp.map(Self.color)
            context.fill(Path(key), with: .linearGradient(
                Gradient(colors: colors), startPoint: CGPoint(x: key.midX, y: key.maxY), endPoint: CGPoint(x: key.midX, y: key.minY)
            ))
            context.stroke(Path(key), with: .color(.secondary.opacity(0.5)), lineWidth: 0.5)
            for (word, y) in [("Peak", key.minY + 4), ("0", key.maxY - 4)] {
                context.draw(Text(word).font(.caption2).foregroundStyle(.secondary), at: CGPoint(x: key.maxX + 4, y: y), anchor: .leading)
            }
        }
        .help("The light on the detector, and cuts through the middle of it. The ellipse is its 1/e² widths. Dashed beside each cut is the Gaussian of the same D4σ.")
        .accessibilityLabel(spoken)
    }

    /// A cut filled in under its line, with its Gaussian dashed over it.
    private func draw(
        _ cut: IntensityMap.Cut, in room: CGRect, context: GraphicsContext, at place: (Double, Double) -> CGPoint
    ) {
        var inside = context
        inside.clip(to: Path(room))
        let samples = cut.values.enumerated().map { (cut.start + Double($0.offset) * cut.step, $0.element) }
        var line = Path(), gaussian = Path()
        line.addLines([place(-map.reach, 0), place(cut.start, 0)] + samples.map { place($0.0, $0.1) } + [place(-cut.start, 0), place(map.reach, 0)])
        gaussian.addLines((0...160).map { step in
            let along = map.reach * (Double(step) / 80 - 1)
            return place(along, cut.gaussian(at: along))
        })
        var filled = line
        filled.closeSubpath()
        inside.fill(filled, with: .color(.accentColor.opacity(0.18)))
        inside.stroke(line, with: .color(.accentColor), lineWidth: 1.5)
        inside.stroke(gaussian, with: .color(.secondary), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
    }

    /// The map as a picture, a pixel to a square, its top row the highest.
    private static func picture(of map: IntensityMap) -> CGImage? {
        let cells = IntensityMap.cells
        var pixels = [UInt8]()
        pixels.reserveCapacity(cells * cells * 4)
        for row in (0..<cells).reversed() {
            for column in 0..<cells {
                let color = IntensityMap.color(map.values[row * cells + column]) * 255
                pixels += [UInt8(color.x.rounded()), UInt8(color.y.rounded()), UInt8(color.z.rounded()), 255]
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(
            width: cells, height: cells, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: cells * 4, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil,
            shouldInterpolate: true, intent: .defaultIntent
        )
    }
}

/// The RMS radius of the spot as the detector moves along the way it faces.
struct ThroughFocusView: View {
    var spot: SpotDiagram
    var best: Double

    init(spot: SpotDiagram, best: Double) {
        // The curve is worked out at each of its points: of enough rays.
        self.spot = spot.thinned(to: 2000)
        self.best = best
    }

    var body: some View {
        Canvas { context, size in
            // Far enough either way to see the spot double from its smallest.
            let least = spot.shifted(by: best).spread
            var span = max(abs(best) * 2, 1e-6)
            for _ in 0..<40 where spot.shifted(by: best + span).spread < max(least * 3, spot.spread) { span *= 1.5 }
            let steps = 60
            let values = (0...steps).map { step -> (Double, Double) in
                let shift = best - span + 2 * span * Double(step) / Double(steps)
                return (shift, spot.shifted(by: shift).spread)
            }
            let top = max(values.map(\.1).max() ?? 1, 1e-12)
            func place(_ value: (Double, Double)) -> CGPoint {
                CGPoint(
                    x: (value.0 - (best - span)) / (2 * span) * size.width,
                    y: size.height - 14 - value.1 / top * (size.height - 18)
                )
            }
            var curve = Path()
            curve.addLines(values.map(place))
            context.stroke(curve, with: .color(.accentColor), lineWidth: 1.5)
            for (shift, color) in [(0.0, Color.secondary), (best, Color.orange)] where abs(shift - best) <= span {
                let x = (shift - (best - span)) / (2 * span) * size.width
                var mark = Path()
                mark.move(to: CGPoint(x: x, y: 0)); mark.addLine(to: CGPoint(x: x, y: size.height - 14))
                context.stroke(mark, with: .color(color.opacity(0.7)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            context.draw(
                Text(OpticsReport.length(best - span, signed: true)).font(.caption2).foregroundStyle(.secondary),
                at: CGPoint(x: 0, y: size.height - 6), anchor: .leading
            )
            context.draw(
                Text(OpticsReport.length(best + span, signed: true)).font(.caption2).foregroundStyle(.secondary),
                at: CGPoint(x: size.width, y: size.height - 6), anchor: .trailing
            )
        }
        .accessibilityLabel("RMS spot radius against detector position")
    }
}

extension Color {
    /// Roughly the color of light of `wavelength` nanometers.
    init(wavelength: Double) {
        let rgb = Feature.LightSource.color(of: wavelength)
        self.init(red: Double(rgb.x), green: Double(rgb.y), blue: Double(rgb.z))
    }
}

/// A section put away under its title until it is asked for, or open from
/// the start.
struct AsphereSection<Content: View>: View {
    var title: String
    @State private var isOpen: Bool
    private let content: Content

    init(title: String, isOpen: Bool, @ViewBuilder content: () -> Content) {
        self.title = title
        _isOpen = State(initialValue: isOpen)
        self.content = content()
    }

    var body: some View {
        Section(title, isExpanded: $isOpen) { content }
    }
}

/// What a lens does by itself, by first-order optics: its focal length and
/// where it brings light from far away, at the yellow helium line and with
/// the color its glass gives it. Of a cylinder lens, across its curve: what
/// the round lens of its section does.
struct LensFigures: View {
    var lens: Feature.Lens
    /// Why there is no such lens, in place of its figures.
    var problem: String?
    var material: PartMaterial
    /// The light it is looked at in, in nanometers, and what it stands in.
    var light: (wavelength: Double, outside: Double)

    var body: some View {
        Section("Optics at \(light.wavelength.formatted(.number.precision(.significantDigits(1...5)).grouping(.never))) nm") {
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
            } else if let index = material.refractiveIndex(at: light.wavelength) {
                if let focal = lens.focalLength(index: index, outside: light.outside) {
                    LabeledContent("Focal Length", value: OpticsReport.length(focal, signed: true))
                    if let back = lens.backFocalDistance(index: index, outside: light.outside) {
                        LabeledContent("Back Focus", value: OpticsReport.length(back, signed: true))
                    }
                    if let blue = material.refractiveIndex(at: 486.1), let red = material.refractiveIndex(at: 656.3),
                       let f = lens.focalLength(index: blue, outside: light.outside),
                       let c = lens.focalLength(index: red, outside: light.outside), abs(f - c) > 1e-9 {
                        LabeledContent("Red Focus from Blue", value: OpticsReport.length(c - f, signed: true))
                    }
                } else {
                    LabeledContent("Focal Length", value: "None: it has no power")
                }
                LabeledContent("Edge Thickness", value: OpticsReport.length(lens.edgeThickness))
            } else {
                Label("\(material.title) does not pass light: choose a glass.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
            }
        }
    }
}
