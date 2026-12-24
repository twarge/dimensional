// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing

@testable import DimensionalCore

/// Lenses, glasses and first-order optics, checked against the textbook:
/// Snell's law at a face, the lensmaker's equation, the Gaussian lens
/// equation for where an image is and how large, and the spot the traced
/// rays make there.
@Suite struct LensTests {
    private static let fixture = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures").appendingPathComponent("Optics.dimensional")

    /// A lens at the origin, a point source `distance` in front of it on
    /// the axis or `height` off it, and a detector that follows focus.
    private static func bench(
        lens: Feature.Lens = Feature.Lens(), distance: Double = 100, height: Double = 0, halfAngle: Double = 0.5,
        fill: Bool = false, wavelengths: [Double] = [587.6], material: PartMaterial = .glass
    ) -> DocumentContents {
        var contents = DocumentContents()
        _ = contents.add(.lens(lens), named: "Lens")
        contents.features[contents.features.count - 1].material = material
        var source = Feature.LightSource()
        source.halfAngle = halfAngle
        source.fillsLens = fill
        source.wavelengths = wavelengths
        source.placement.position = SIMD3(0, height, -distance)
        _ = contents.add(.source(source), named: "Light")
        var detector = Feature.Detector()
        detector.followsFocus = true
        (detector.width, detector.height) = (40, 40)
        detector.placement.position = SIMD3(0, 0, 60)
        _ = contents.add(.detector(detector), named: "Detector")
        return contents
    }

    // MARK: Glass

    @Test func theCatalogGlassesHaveTheirPublishedIndices() throws {
        // n_d at 587.6 nm and the Abbe number, from the makers' sheets.
        let published: [(PartMaterial, Double, Double)] = [
            (.glass, 1.5168, 64.17), (.fusedSilica, 1.4585, 67.8), (.nSF11, 1.78472, 25.68), (.pmma, 1.4917, 57.4),
            (.sLAH64, 1.788, 47.37), (PartMaterial(.nSF5), 1.67271, 32.25), (PartMaterial(.nSF6), 1.80518, 25.36),
            (PartMaterial(.nSF10), 1.72828, 28.53), (PartMaterial(.nSF57), 1.84666, 23.78), (PartMaterial(.nF2), 1.62005, 36.43),
            (PartMaterial(.nBaF10), 1.67003, 47.11), (PartMaterial(.nBaK4), 1.56883, 55.98), (PartMaterial(.nLaK22), 1.65113, 55.89),
            (PartMaterial(.sTIH53), 1.84666, 23.78), (PartMaterial(.b270), 1.5230, 58.8), (PartMaterial(.borosilicate), 1.4714, 66),
            // As molded, by LightPath's sheets.
            (PartMaterial(.dZK3), 1.5865, 60.71), (PartMaterial(.dZLaF52LA), 1.806, 40.79),
        ]
        for (material, index, abbe) in published {
            let n = try #require(material.refractiveIndex(at: 587.56))
            #expect(abs(n - index) < 2e-4, "\(material.title): \(n)")
            let v = try #require(material.abbeNumber)
            #expect(abs(v - abbe) / abbe < 0.03, "\(material.title): V = \(v)")
            // Normal dispersion: blue is bent more than red.
            #expect(material.refractiveIndex(at: 486.1)! > material.refractiveIndex(at: 656.3)!)
        }
        #expect(PartMaterial(scriptName: "N-BK7") == .glass)
        #expect(PartMaterial(scriptName: "N-SF11") == .nSF11)
        #expect(PartMaterial(scriptName: "acrylic") == .pmma)
        #expect(PartMaterial.aluminum.abbeNumber == nil)
    }

    @Test func infraredCrystalsPassOnlyWhatTheyPass() throws {
        // Crystran's tabulated indices.
        for (material, nanometers, index) in [
            (StockMaterial.zincSelenide, 10600.0, 2.4028), (.germanium, 11000, 4.0026), (.silicon, 4000, 3.4255),
            (.calciumFluoride, 588, 1.4339), (.bariumFluoride, 589, 1.4744), (.magnesiumFluoride, 546, 1.379), (.sapphire, 590, 1.768),
        ] {
            let n = try #require(PartMaterial(material).refractiveIndex(at: nanometers))
            #expect(abs(n - index) < 2e-3, "\(material): \(n)")
        }
        #expect(PartMaterial(.germanium).refractiveIndex(at: 587.6) == nil)
        #expect(PartMaterial.silicon.refractiveIndex(at: 976) == nil)
        #expect(PartMaterial(.germanium).designWavelength == 10600 && PartMaterial.glass.designWavelength == 587.56)
        for (name, material) in [("SF-11", StockMaterial.nSF11), ("borosilicate", .borosilicate), ("Pyrex", .borosilicate), ("CaF2", .calciumFluoride), ("N-SF6HT", .nSF6)] {
            #expect(StockMaterial(scriptName: name) == material, "\(name)")
        }
    }

    // MARK: Snell's law

    /// A beam leaning 30° into a block of glass, caught inside it: its
    /// direction there is Snell's, sin θ′ = sin θ / n.
    @Test func lightBendsAtAFaceAsSnellSays() async throws {
        var contents = DocumentContents()
        var box = Feature.Box()
        (box.length, box.width, box.height) = (200, 200, 20)
        box.corner = Placement(position: SIMD3(-100, -100, 0))
        _ = contents.add(.box(box), named: "Block")
        contents.features[0].material = .nSF11
        let lean = 30.0
        var source = Feature.LightSource()
        source.shape = .beam
        source.radius = 1
        source.rays = 7
        source.placement = Placement(position: SIMD3(0, 0, -10), axis: SIMD3(0, 1, 0), angle: lean)
        _ = contents.add(.source(source), named: "Light")
        var detector = Feature.Detector()
        (detector.width, detector.height) = (100, 100)
        detector.placement.position = SIMD3(0, 0, 10)
        _ = contents.add(.detector(detector), named: "Detector")

        let analysis = try #require(await Evaluator().evaluate(contents).optics)
        #expect(analysis.problem == nil)
        #expect(analysis.count(.detector) == 7)
        let n = PartMaterial.nSF11.refractiveIndex(at: 587.6)!
        for ray in analysis.rays {
            let sine = simd_length(SIMD2(ray.direction.x, ray.direction.y))
            #expect(abs(sine - sin(lean * .pi / 180) / n) < 1e-12)
            // Whatever it lost is what Fresnel says one face of N-SF11 reflects at 30°.
            #expect(ray.weight < 1 && ray.weight > 0.9)
        }
    }

    // MARK: The lens

    @Test func aLensFocalLengthIsTheLensmakers() throws {
        let n = 1.5168
        var lens = Feature.Lens()
        let (r, d) = (lens.front.radius, lens.thickness)
        // 1/f = (n−1)[1/R₁ − 1/R₂ + (n−1)d/(n R₁ R₂)], R₂ = −R₁.
        let thick = 1 / ((n - 1) * (2 / r - (n - 1) * d / (n * r * r)))
        #expect(abs(try #require(lens.focalLength(index: n)) - thick) < 1e-9)
        // Thin, it is the plain lensmaker's equation.
        lens.thickness = 1e-6
        lens.diameter = 1e-3
        #expect(abs(try #require(lens.focalLength(index: n)) - r / (2 * (n - 1))) < 1e-5)
        // Flat on one side: f = R / (n − 1) whichever way round. With the
        // flat to the light the rear principal plane is on the curved face,
        // so the back focus is f; turned round, it is short of f by d/n.
        lens = Feature.Lens()
        lens.front.radius = 0
        lens.back.radius = -40
        #expect(abs(try #require(lens.focalLength(index: n)) - 40 / (n - 1)) < 1e-9)
        #expect(abs(try #require(lens.backFocalDistance(index: n)) - 40 / (n - 1)) < 1e-9)
        var turned = lens
        (turned.front.radius, turned.back.radius) = (40, 0)
        #expect(abs(try #require(turned.focalLength(index: n)) - 40 / (n - 1)) < 1e-9)
        #expect(abs(try #require(turned.backFocalDistance(index: n)) - (40 / (n - 1) - lens.thickness / n)) < 1e-9)
        // A window has no power.
        lens.back.radius = 0
        #expect(lens.focalLength(index: n) == nil)
        // A meniscus, both centers ahead, is weak and positive.
        lens.front.radius = 30
        lens.back.radius = 60
        #expect(try #require(lens.focalLength(index: n)) > 100)
    }

    @Test func aLensIsBuiltWithTheFacesItSays() async throws {
        let lens = Feature.Lens()
        let rim = lens.diameter / 2
        let sag = lens.front.sag(at: rim)
        #expect(abs(lens.edgeThickness - (lens.thickness - 2 * sag)) < 1e-12)
        var contents = DocumentContents()
        _ = contents.add(.lens(lens), named: "Lens")
        let evaluation = await Evaluator().evaluate(contents)
        let state = try #require(evaluation.states[contents.features[0].id])
        #expect(state.error == nil)
        // A cylinder the edge thickness long and a spherical cap each side.
        let cap = Double.pi * sag * sag * (3 * lens.front.radius - sag) / 3
        let volume = Double.pi * rim * rim * lens.edgeThickness + 2 * cap
        #expect(abs(try #require(state.info?.volume) - volume) < 1e-4 * volume)
        // Of N-BK7 when it says nothing else.
        #expect(evaluation.model.parts.first?.object.material == .glass)

        // One that cannot be made says why.
        var bad = Feature.Lens()
        bad.front.radius = 10
        #expect(bad.problem != nil)
        bad = Feature.Lens()
        bad.thickness = 2
        #expect(bad.problem != nil)
        // Hollowed faces are cut, not met: a biconcave lens is thinnest in the middle.
        var concave = Feature.Lens()
        (concave.front.radius, concave.back.radius, concave.thickness) = (-40, 40, 2)
        #expect(concave.problem == nil && concave.edgeThickness > concave.thickness)
        var hollow = DocumentContents()
        _ = hollow.add(.lens(concave), named: "Lens")
        let built = await Evaluator().evaluate(hollow).states[hollow.features[0].id]
        #expect(built?.error == nil)
        let concaveSag = Feature.LensFace(radius: 40).sag(at: rim)
        let concaveVolume = Double.pi * rim * rim * concave.edgeThickness
            - 2 * Double.pi * concaveSag * concaveSag * (3 * 40 - concaveSag) / 3
        #expect(abs((built?.info?.volume ?? 0) - concaveVolume) < 1e-4 * concaveVolume)
    }

    // MARK: Imaging

    /// A point 100 mm in front of the lens: first-order optics puts its image
    /// where the Gaussian lens equation does, measured from the principal
    /// planes; the traced rays, from a cone narrow enough to have little
    /// spherical aberration, focus there; and a point off the axis lands
    /// where the magnification says.
    @Test func theImageIsWhereTheLensEquationSaysAndAsLarge() async throws {
        let lens = Feature.Lens()
        let n = PartMaterial.glass.refractiveIndex(at: 587.6)!
        let f = try #require(lens.focalLength(index: n))
        // The principal planes, from each vertex: h = −f(n−1)d/(nR₂), h′ = −f(n−1)d/(nR₁).
        let h = -f * (n - 1) * lens.thickness / (n * lens.back.radius)
        let h2 = -f * (n - 1) * lens.thickness / (n * lens.front.radius)
        let s = 100 + h
        let s2 = 1 / (1 / f - 1 / s)
        let gaussian = s2 + h2

        let analysis = try #require(await Evaluator().evaluate(Self.bench()).optics)
        #expect(analysis.problem == nil)
        let order = try #require(analysis.firstOrder.first)
        #expect(order.lenses == 1)
        #expect(abs(try #require(order.focalLength) - f) < 1e-9)
        #expect(abs(try #require(order.objectDistance) - 100) < 1e-9)
        #expect(abs(try #require(order.imageDistance) - gaussian) < 1e-6)
        #expect(abs(try #require(order.magnification) - -s2 / s) < 1e-6)

        // The detector followed the focus to the paraxial image, less a
        // little for what spherical aberration does even at 0.5° (about
        // 50 µm).
        let plate = try #require(analysis.detectorPlacement)
        let traced = plate.position.z - lens.thickness
        #expect(abs(traced - gaussian) < 0.1, "traced \(traced), paraxial \(gaussian)")
        #expect(traced < gaussian)
        let spot = try #require(analysis.spot)
        #expect(spot.points.count == analysis.rays.count)
        #expect(simd_length(spot.centroid) < 1e-9)
        #expect(spot.rmsRadius < 1e-3)

        // 3 mm off the axis, the image is 3m mm off it the other way.
        let field = try #require(await Evaluator().evaluate(Self.bench(height: 3)).optics)
        let offOrder = try #require(field.firstOrder.first)
        let m = try #require(offOrder.magnification)
        #expect(abs(m - (order.magnification ?? 0)) < 1e-12)
        #expect(abs(try #require(offOrder.image).y - 3 * m) < 1e-9)
        // Its best focus is off the paraxial plane (field curvature), and
        // there it follows the chief ray; carried on to the paraxial image
        // plane, it is within 2% of m h: about 1% is the lens's coma and
        // distortion, which pull the centroid of an off-axis spot outward.
        let fieldSpot = try #require(field.spot)
        let toImage = try #require(offOrder.image).z - (try #require(field.detectorPlacement)).position.z
        let centroid = fieldSpot.shifted(by: toImage).centroid
        #expect(abs(centroid.y - 3 * m) < 0.02 * 3, "centroid \(centroid.y), paraxial \(3 * m)")
        #expect(abs(centroid.x) < 1e-9)
    }

    @Test func blueComesToFocusBeforeRed() async throws {
        let analysis = try #require(await Evaluator().evaluate(Self.bench(wavelengths: [587.6, 486.1, 656.3])).optics)
        let order = try #require(analysis.firstOrder.first)
        #expect(order.colors.count == 3)
        let blue = try #require(order.colors.first { $0.wavelength == 486.1 }).imageDistance
        let red = try #require(order.colors.first { $0.wavelength == 656.3 }).imageDistance
        // Longitudinal color at unit magnification is about 4f/V for a thin lens.
        let f = try #require(order.focalLength)
        let v = try #require(PartMaterial.glass.abbeNumber)
        #expect(red > blue)
        #expect(abs((red - blue) - 4 * f / v) < 0.1 * 4 * f / v)
        // Each color's rays are traced and drawn apart.
        #expect(Set(analysis.rays.map(\.wavelength)) == [587.6, 486.1, 656.3])
        let spot = try #require(analysis.spot)
        #expect(spot.wavelengths == [486.1, 587.6, 656.3])
        let model = await Evaluator().evaluate(Self.bench(wavelengths: [587.6, 486.1, 656.3])).model
        #expect(model.parts.count { $0.object.name == "Light" } == 3)
    }

    @Test func aSourceCanFillTheLens() async throws {
        let analysis = try #require(await Evaluator().evaluate(Self.bench(fill: true)).optics)
        // Every ray meets the lens, the outermost close to its rim.
        #expect(analysis.count(.detector) == analysis.rays.count)
        let reach = analysis.rays.map { ray in ray.path.count > 1 ? simd_length(SIMD2(ray.path[1].x, ray.path[1].y)) : 0 }.max() ?? 0
        let rim = Feature.Lens().diameter / 2
        #expect(reach < rim && reach > rim * 0.95)
    }

    /// Two sources make two images: focus is judged by how sharp each is,
    /// not by how close together they are.
    @Test func focusWithTwoSourcesIsTheSharpestForEach() {
        let a = UUID(), b = UUID()
        // Each converges to a point a distance 1 past the detector, 10 apart.
        var points = [SpotDiagram.Point]()
        for (source, middle) in [(a, SIMD2(0.0, 0)), (b, SIMD2(10.0, 0))] {
            for angle in stride(from: 0.0, to: 2 * .pi, by: .pi / 4) {
                let slope = -SIMD2(cos(angle), sin(angle)) * 0.1
                points.append(SpotDiagram.Point(position: middle - slope, slope: slope, weight: 1, source: source))
            }
        }
        let spot = SpotDiagram(points: points, launched: points.count)
        let best = spot.bestFocus
        #expect(abs(best.shift - 1) < 1e-12)
        #expect(best.rmsRadius < 1e-12)
        #expect(abs(spot.spread - 0.1) < 1e-12)
        #expect(spot.rmsRadius > 4)
    }

    // MARK: A diode laser

    /// The angle a ray leaves at across one axis of its source, in degrees.
    private static func lean(_ direction: SIMD3<Double>, _ axis: Int) -> Double {
        atan2(direction[axis], direction.z) * 180 / .pi
    }

    /// A bar's rays each carry as much light, so half of them are within
    /// the full width at half maximum less what a Gaussian has past it, 95%
    /// within the 1/e² angle, and their spread is the Gaussian's.
    @Test func aBarsRaysAreSpreadAsItsLightIs() throws {
        var source = Feature.LightSource()
        source.shape = .bar
        source.pattern = .even
        source.slowOrder = Feature.LightSource.singleMode
        source.stripe = 0.105
        source.rays = 3999
        let rays = source.emitted()
        #expect(rays.count == 4000)
        #expect(rays.allSatisfy { abs(simd_length($0.direction) - 1) < 1e-12 && $0.direction.z > 0 })
        for (axis, width) in [(0, 30.0), (1, 8.0)] {
            let angles = rays.map { Self.lean($0.direction, axis) }
            let mean = angles.reduce(0, +) / Double(angles.count)
            #expect(abs(mean) < 1e-9)
            let deviation = (angles.reduce(0) { $0 + $1 * $1 } / Double(angles.count)).squareRoot()
            #expect(abs(deviation - width / 2.354820045) < 0.01 * width, "axis \(axis): \(deviation)")
            func share(within angle: Double) -> Double { Double(angles.count { abs($0) <= angle }) / Double(angles.count) }
            // erf(√ln 2) and erf(√2).
            #expect(abs(share(within: width / 2) - 0.76096) < 0.005)
            #expect(abs(share(within: Feature.LightSource.halfAngle(ofWidth: width)) - 0.95450) < 0.005)
        }
        // 30° by 8° is what a beam's divergence calls 25.5° by 6.8°.
        #expect(abs(Feature.LightSource.halfAngle(ofWidth: 30) - 25.48) < 0.01)
        #expect(abs(Feature.LightSource.halfAngle(ofWidth: 8) - 6.79) < 0.01)

        // They start evenly along the stripe, which is along the slow axis:
        // a tenth of them in each tenth of it.
        #expect(rays.allSatisfy { $0.origin.x == 0 && $0.origin.z == 0 && abs($0.origin.y) <= 0.0525 })
        for tenth in 0..<10 {
            let low = -0.0525 + 0.0105 * Double(tenth)
            let held = rays.count { $0.origin.y >= low && $0.origin.y < low + 0.0105 }
            #expect(abs(held - 400) < 12, "\(held) in tenth \(tenth)")
        }
        // Where a ray starts says nothing of where it goes.
        let together = rays.reduce(0) { $0 + $1.origin.y * $1.direction.y } / Double(rays.count)
        let apart = (rays.reduce(0) { $0 + $1.origin.y * $1.origin.y } * rays.reduce(0) { $0 + $1.direction.y * $1.direction.y })
            .squareRoot() / Double(rays.count)
        #expect(abs(together / apart) < 0.02)
        // The same every time.
        #expect(source.emitted().map(\.direction) == rays.map(\.direction))
    }

    @Test func aBarsRaysAreMirroredAndTurnWithIt() throws {
        var source = Feature.LightSource()
        source.shape = .bar
        source.pattern = .even
        for (asked, sent) in [(1, 4), (4, 4), (5, 8), (127, 128)] {
            source.rays = asked
            let rays = source.emitted()
            #expect(rays.count == sent)
            // With no stripe they leave one point.
            #expect(rays.allSatisfy { $0.origin == .zero })
            #expect(simd_length(rays.reduce(.zero) { $0 + $1.direction * SIMD3(1, 1, 0) }) < 1e-12)
        }
        // Turned a quarter about Y, it shines along X with its fast axis up Z.
        source.placement = Placement(position: SIMD3(1, 2, 3), axis: SIMD3(0, 1, 0), angle: 90)
        let turned = source.emitted()
        let up = turned.map { abs($0.direction.z / $0.direction.x) }.max()!
        let across = turned.map { abs($0.direction.y / $0.direction.x) }.max()!
        #expect(turned.allSatisfy { $0.direction.x > 0 } && up > 3 * across)
        // Light so wide that some would go backward goes forward all the same,
        // and none at all is a line.
        source.placement = .identity
        source.fastAngle = Feature.LightSource.widestFarField
        source.slowAngle = 0
        source.rays = 5000
        #expect(source.emitted().allSatisfy { $0.direction.z > 0 && $0.direction.y == 0 && $0.direction.x.isFinite })
    }

    // MARK: Patterns

    /// Whichever way a source's rays are spread, they are spread as its light
    /// is, at least as many as asked, and the same every time.
    @Test(arguments: Feature.LightSource.Pattern.allCases)
    func everyPatternIsOfTheSameLight(pattern: Feature.LightSource.Pattern) {
        // Random rays are as far out as chance puts them: 4000 of them come
        // within a few parts in a hundred.
        let within = pattern == .random ? 0.05 : 0.02
        var bar = Feature.LightSource()
        (bar.shape, bar.pattern, bar.rays, bar.stripe) = (.bar, pattern, 4000, 0.1)
        bar.slowOrder = Feature.LightSource.singleMode
        let rays = bar.emitted()
        #expect(rays.count >= 4000 && rays.count < 4100)
        for (axis, width) in [(0, 30.0), (1, 8.0)] {
            let angles = rays.map { Self.lean($0.direction, axis) }
            let deviation = (angles.reduce(0) { $0 + $1 * $1 } / Double(angles.count)).squareRoot()
            #expect(abs(deviation / (width / 2.354820045) - 1) < within, "\(pattern), axis \(axis): \(deviation)")
            #expect(abs(angles.reduce(0, +) / Double(angles.count)) < (pattern == .random ? width * 0.03 : 1e-9))
        }
        // Even along the stripe: its deviation is its length over √12.
        let starts = rays.map(\.origin.y)
        #expect(starts.allSatisfy { abs($0) <= 0.05 })
        #expect(abs((starts.reduce(0) { $0 + $1 * $1 } / Double(starts.count)).squareRoot() / (0.1 / 12.0.squareRoot()) - 1) < within)

        // A round beam is as full at its edge as in its middle: a quarter of
        // its light is in half its radius.
        var beam = Feature.LightSource()
        (beam.shape, beam.pattern, beam.rays) = (.beam, pattern, 4000)
        let round = beam.emitted().map { simd_length($0.origin) }
        #expect(round.count >= 4000 && round.allSatisfy { $0 <= 5 + 1e-9 })
        #expect(abs(Double(round.count { $0 <= 2.5 }) / Double(round.count) - 0.25) < within)
        #expect(beam.emitted().map(\.origin) == beam.emitted().map(\.origin))
        for count in [1, 2, 7] {
            for shape in Feature.LightSource.Shape.allCases {
                var few = Feature.LightSource()
                (few.shape, few.pattern, few.rays) = (shape, pattern, count)
                #expect(few.emitted().count >= count && few.emitted().allSatisfy { $0.direction.z.isFinite })
            }
        }
    }

    /// A wide stripe's slow axis is even across the middle and steep at its
    /// sides: as wide at half the maximum as it says, and with the share of
    /// its light in there, and the spread, of a super-Gaussian of its order.
    @Test(arguments: Feature.LightSource.Pattern.allCases)
    func aWideStripeIsFlatTopped(pattern: Feature.LightSource.Pattern) {
        let within = pattern == .random ? 0.03 : 0.01
        // Of order m and half width h at half the maximum, with a = h/(ln 2)^(1/m):
        // the variance is a² Γ(3/m)/Γ(1/m), and P(1/m, ln 2) is within h.
        for (order, inside) in [(3.0, 0.84849), (4, 0.89020), (8, 0.94854), (20, 0.98037)] {
            var bar = Feature.LightSource()
            (bar.shape, bar.pattern, bar.rays, bar.slowOrder) = (.bar, pattern, 10_000, order)
            let angles = bar.emitted().map { Self.lean($0.direction, 1) }
            func share(_ angle: Double) -> Double { Double(angles.count { abs($0) <= angle }) / Double(angles.count) }
            #expect(abs(share(4) - inside) < within, "\(pattern), order \(order): \(share(4))")
            let deviation = (angles.reduce(0) { $0 + $1 * $1 } / Double(angles.count)).squareRoot()
            let known = 4 / pow(log(2), 1 / order) * (tgamma(3 / order) / tgamma(1 / order)).squareRoot()
            #expect(abs(deviation / known - 1) < within, "\(pattern), order \(order): \(deviation), not \(known)")
            // Its fast axis is a Gaussian all the same.
            let fast = bar.emitted().map { Self.lean($0.direction, 0) }
            #expect(abs((fast.reduce(0) { $0 + $1 * $1 } / Double(fast.count)).squareRoot() / (30 / 2.354820045) - 1) < within)
        }
        // Nearly a Gaussian comes out as one: the table and the formula agree.
        let table = Feature.LightSource.FlatTop(width: 0.14, order: 2), deviation = 0.14 / 2.354820045
        for held in [0.0, 0.1, 0.5, 0.9, 0.999] {
            #expect(abs(table.angle(holding: held) - Feature.LightSource.angle(holding: held, deviation: deviation)) < 1e-6)
        }
        #expect(abs(Feature.LightSource.halfAngle(ofWidth: 8, order: 4) - 5.213) < 0.001)
    }

    /// A row of stripes has as much light in each, evenly along it, and
    /// stands about the source's middle.
    @Test(arguments: Feature.LightSource.Pattern.allCases)
    func aRowOfEmittersSharesTheLight(pattern: Feature.LightSource.Pattern) {
        for count in [2, 3, 19] {
            var bar = Feature.LightSource()
            (bar.shape, bar.pattern, bar.rays) = (.bar, pattern, 9500)
            (bar.stripe, bar.emitters, bar.pitch) = (0.1, count, 0.5)
            let starts = bar.emitted().map(\.origin.y)
            var held = [Int](repeating: 0, count: count)
            for start in starts {
                let place = start / 0.5 + Double(count - 1) / 2, index = place.rounded()
                #expect(index >= 0 && Int(index) < count && abs(place - index) <= 0.1 + 1e-9, "\(start)")
                held[min(max(Int(index), 0), count - 1)] += 1
            }
            let each = Double(starts.count) / Double(count)
            #expect(held.allSatisfy { abs(Double($0) / each - 1) < (pattern == .random ? 0.2 : 0.03) }, "\(pattern): \(held)")
            if pattern != .random { #expect(abs(starts.reduce(0, +)) < 1e-6) }
        }
        // One stripe starts where it always did, and a row's ends are its own.
        var bar = Feature.LightSource()
        (bar.shape, bar.stripe) = (.bar, 0.1)
        #expect(bar.start(0.5) == 0.05 && bar.start(-0.25) == -0.025)
        (bar.emitters, bar.pitch) = (4, 1)
        #expect(abs(bar.start(0.5) - 1.55) < 1e-12 && abs(bar.start(-0.5) + 1.55) < 1e-12)
        bar.emitters = 3
        #expect(abs(bar.start(0.5) - 1.05) < 1e-12 && bar.start(0) == 0)
    }

    /// Another seed is another pattern, and only a random one has any.
    @Test func aSeedChoosesTheRandomRays() throws {
        var source = Feature.LightSource()
        (source.shape, source.pattern) = (.bar, .random)
        let first = source.emitted().map(\.direction)
        source.seed = 2
        #expect(source.emitted().map(\.direction) != first)
        source.seed = 1
        #expect(source.emitted().map(\.direction) == first)

        let text = try DocumentContents(script: """
        A = lightSource(shape = beam, radius = 2, rays = 50, pattern = random, seed = 7, wavelength = 633)
        B = lightSource(shape = point, halfAngle = 5deg, rays = 50, pattern = random, wavelength = 633)
        C = lightSource(shape = bar, rays = 50, pattern = even, wavelength = 633)
        D = lightSource(shape = bar, rays = 50, pattern = regular, wavelength = 633)
        """).script
        for said in ["rays = 50, pattern = random, seed = 7, wave", "rays = 50, pattern = random, wave", "rays = 50, pattern = even, wave", "rays = 50, wave"] {
            #expect(text.contains(said), "\(said) in\n\(text)")
        }
        #expect(try DocumentContents(script: text).script == text)
        for bad in ["pattern = scattered", "pattern = even, seed = 3", "seed = 3", "pattern = random, seed = 0", "pattern = random, seed = 1.5"] {
            #expect(throws: (any Error).self, "\(bad)") { try DocumentContents(script: "A = lightSource(\(bad))") }
        }
        #expect(throws: (any Error).self) { try DocumentContents(script: "A = lightSource(shape = diode)") }
    }

    /// As many are drawn as are wanted, from both sides of the pattern.
    @Test func theRaysDrawnAreFromAllOverThePattern() {
        let few = (0..<20_000).filter { Feature.LightSource.isDrawn($0, of: 20_000, most: 2000) }
        #expect(abs(few.count - 2000) < 5)
        for side in 0..<4 { #expect(abs(few.count { $0 % 4 == side } - 500) < 25) }
        #expect((0..<50).allSatisfy { Feature.LightSource.isDrawn($0, of: 50, most: 2000) })
    }

    // MARK: Intensity

    /// A spot of parallel light sent by `source`, on a detector it faces.
    private static func spot(_ source: Feature.LightSource, _ place: (SIMD3<Double>, SIMD3<Double>) -> SIMD2<Double>) -> SpotDiagram {
        let id = UUID()
        let points = source.emitted().map {
            SpotDiagram.Point(position: place($0.origin, $0.direction), slope: .zero, weight: 0.5, source: id)
        }
        return SpotDiagram(points: points, launched: points.count)
    }

    /// A single mode's far field is a Gaussian each way, and the widths told of it
    /// are that Gaussian's, as much wider as the smoothing makes them.
    @Test(arguments: Feature.LightSource.Pattern.allCases)
    func aGaussianBeamIsAsWideAsItIs(pattern: Feature.LightSource.Pattern) throws {
        var source = Feature.LightSource()
        (source.shape, source.pattern, source.rays) = (.bar, pattern, 4000)
        source.slowOrder = Feature.LightSource.singleMode
        // By the angles themselves: a deviation of 3 mm by 0.1, off to a side.
        let spot = Self.spot(source) { _, way in
            SIMD2(Self.lean(way, 0) / 30 * 2.354820045 * 3 + 40, Self.lean(way, 1) / 8 * 2.354820045 * 0.1 - 7)
        }
        let map = try #require(IntensityMap(spot))
        #expect(simd_length(map.center - SIMD2(40, -7)) < 0.2)
        let within = pattern == .random ? 0.12 : 0.04
        for (cut, deviation, smoothing) in [(map.acrossWidth, 3.0, map.smoothing.x), (map.acrossHeight, 0.1, map.smoothing.y)] {
            #expect(smoothing > 0.1 * deviation && smoothing < 0.3 * deviation)
            let wide = (deviation * deviation + smoothing * smoothing).squareRoot()
            #expect(abs(cut.fourSigma / (4 * deviation) - 1) < within)
            #expect(abs(cut.halfMaximum / (2.354820045 * wide) - 1) < within, "\(pattern): \(cut.halfMaximum), not \(2.354820045 * wide)")
            #expect(abs(cut.thirteenPercent / (4 * wide) - 1) < within, "\(pattern): \(cut.thirteenPercent), not \(4 * wide)")
        }
        // Half the light sent arrives, at its brightest 1/2πσσ of it.
        let wide = SIMD2(3.0, 0.1) * SIMD2(3.0, 0.1) + map.smoothing * map.smoothing
        #expect(abs(map.peak * 2 * 2 * .pi * (wide.x * wide.y).squareRoot() - 1) < 2 * within, "\(map.peak)")
        #expect(map.values.max() == 1 && map.values.min()! >= 0)
    }

    /// A round beam as full at its edge as its middle is flat across, and
    /// all of its light is on the map.
    @Test func anEvenBeamIsFlatAcross() throws {
        var source = Feature.LightSource()
        (source.shape, source.pattern, source.rays) = (.beam, .even, 10_000)
        let map = try #require(IntensityMap(Self.spot(source) { start, _ in SIMD2(start.x, start.y) }))
        #expect(abs(map.acrossWidth.halfMaximum - 10) < 0.2 && abs(map.acrossHeight.halfMaximum - 10) < 0.2)
        #expect(abs(map.acrossWidth.fourSigma - 10) < 0.05)
        let cut = map.acrossWidth
        for (index, light) in cut.values.enumerated() where abs(cut.start + Double(index) * cut.step) < 3 { #expect(light > 0.93) }
        let side = 2 * map.reach / Double(IntensityMap.cells)
        let held = map.values.reduce(0) { $0 + Double($1) } * side * side * map.peak
        #expect(abs(held - 0.5) < 0.01, "\(held)")
    }

    /// Smoothed less it is narrower; of too few rays there is nothing to
    /// say; and light in a line, or all in one place, is told of all the same.
    @Test func anIntensityIsToldOfWhatThereIs() throws {
        var source = Feature.LightSource()
        (source.shape, source.pattern, source.rays) = (.bar, .even, 1000)
        let spot = Self.spot(source) { _, way in SIMD2(way.x, way.y) }
        let usual = try #require(IntensityMap(spot)), less = try #require(IntensityMap(spot, scale: 0.5))
        #expect(simd_length(less.smoothing * 2 - usual.smoothing) < 1e-12)
        #expect(less.acrossWidth.thirteenPercent < usual.acrossWidth.thirteenPercent)
        #expect(IntensityMap(SpotDiagram(points: Array(spot.points.prefix(19)), launched: 1000)) == nil)
        let line = try #require(IntensityMap(Self.spot(source) { _, way in SIMD2(way.x, 0) }))
        #expect(line.acrossHeight.fourSigma == 0 && line.acrossHeight.halfMaximum < 0.01 * line.acrossWidth.halfMaximum)
        let point = try #require(IntensityMap(Self.spot(source) { _, _ in SIMD2(3, 4) }))
        #expect(point.peak.isFinite && point.acrossWidth.halfMaximum < 1e-5 && point.center == SIMD2(3, 4))
        // Brighter is always lighter.
        let lightness = (0...100).map { simd_dot(IntensityMap.color(Float($0) / 100), SIMD3(0.2126, 0.7152, 0.0722)) }
        #expect(zip(lightness, lightness.dropFirst()).allSatisfy { $0 < $1 })
    }

    // MARK: The cylinder lens

    /// Its volume is its section's area times its length, however it is
    /// turned and whichever way it runs, and it is glass.
    @Test func aCylinderLensIsBuiltWithTheFacesItSays() async throws {
        /// The area between a chord `height` long and its arc.
        func cap(_ radius: Double, _ height: Double) -> Double {
            let half = asin(height / 2 / radius)
            return radius * radius * (half - sin(half) * cos(half))
        }
        for along in Feature.CylinderLens.Along.allCases {
            for (front, back) in [(0.0, -2.07), (2.5, 0), (0, 2.07), (-3, 0), (3, -2.5), (-3, 2.5), (2.2, 4), (0, 0)] {
                var lens = Feature.CylinderLens()
                (lens.front.radius, lens.back.radius, lens.thickness, lens.height, lens.length) = (front, back, 3.56, 4, 6)
                lens.along = along
                lens.placement = Placement(position: SIMD3(5, -3, 2), axis: SIMD3(1, 2, 3), angle: 50)
                var contents = DocumentContents()
                _ = contents.add(.cylinderLens(lens), named: "Lens")
                let evaluation = await Evaluator().evaluate(contents)
                let state = try #require(evaluation.states[contents.features[0].id])
                #expect(state.error == nil, "\(front), \(back): \(state.error ?? "")")
                // A block through the vertices, less each cap that bulges
                // and more each that is hollowed in.
                var area = 3.56 * 4
                for (radius, isFront) in [(front, true), (back, false)] where radius != 0 {
                    let edge = abs(Feature.LensFace(radius: radius).sag(at: 2)) * 4
                    let outer = edge - cap(abs(radius), 4)
                    area += (isFront ? radius > 0 : radius < 0) ? -outer : outer
                }
                let volume = area * 6
                #expect(abs((state.info?.volume ?? 0) - volume) < 1e-6 * volume, "\(front), \(back) along \(along): \(state.info?.volume ?? 0), not \(volume)")
                #expect(evaluation.model.parts.first?.object.material == .glass)
                // Six faces: a back thick for its radius takes nothing off
                // the front. Each is there to be coated by its name.
                let names = Set((state.topology?.faces ?? []).flatMap(\.names))
                #expect(names == ["Lens.front", "Lens.back", "Lens.low", "Lens.high", "Lens.start", "Lens.end"], "\(names)")
            }
        }
        // One that cannot be made says why.
        var bad = Feature.CylinderLens()
        bad.back.radius = -4
        #expect(bad.problem?.contains("half the height") == true)
        bad.back.radius = -5.1
        #expect(bad.problem?.contains("before the edge") == true)
        #expect(Feature.CylinderLens.planoConvex.problem == nil)
    }

    /// A fan of parallel light through a cylinder lens comes to a line: as
    /// narrow across the curve as a lens focuses, where the lensmaker's
    /// equation says, and as long along the cylinder as the beam was.
    @Test(arguments: Feature.CylinderLens.Along.allCases)
    func aCylinderLensFocusesABeamToALine(along: Feature.CylinderLens.Along) async throws {
        var lens = Feature.CylinderLens.planoConvex
        lens.along = along
        let n = PartMaterial.glass.refractiveIndex(at: 587.6)!
        let focus = try #require(lens.section.backFocalDistance(index: n))
        #expect(abs(focus - 20 / (n - 1)) < 1e-9)

        var contents = DocumentContents()
        _ = contents.add(.cylinderLens(lens), named: "Lens")
        var source = Feature.LightSource()
        source.shape = .beam
        source.radius = 0.5
        source.placement.position = SIMD3(0, 0, -10)
        _ = contents.add(.source(source), named: "Light")
        var detector = Feature.Detector()
        detector.placement.position = SIMD3(0, 0, lens.thickness + focus)
        _ = contents.add(.detector(detector), named: "Detector")
        let analysis = try #require(await Evaluator().evaluate(contents).optics)
        #expect(analysis.problem == nil)
        #expect(analysis.count(.detector) == analysis.rays.count)
        let points = try #require(analysis.spot).points
        let (line, across) = along == .y ? (1, 0) : (0, 1)
        // Spherical aberration at f/39 is well under a micrometer.
        #expect(points.map { abs($0.position[across]) }.max()! < 1e-3)
        #expect(abs(points.map { abs($0.position[line]) }.max()! - 0.5) < 1e-9)
    }

    /// A bar at the focus of a cylinder lens leaves it parallel across its
    /// fast axis, and as wide across its slow axis as it was; and there are
    /// no first-order figures, which are a round lens's.
    @Test func aCylinderLensCollimatesABarsFastAxis() async throws {
        var contents = DocumentContents()
        var lens = Feature.CylinderLens.planoConvex
        // Its flat face to the bar, as far off as its front focus is.
        let n = PartMaterial.glass.refractiveIndex(at: 976)!
        let front = try #require(Paraxial.image(of: nil, through: [
            ParaxialSurface(z: 0, curvature: 1 / 20, indexAfter: n), ParaxialSurface(z: 4, curvature: 0, indexAfter: 1),
        ])).z - 4
        lens.placement.position = SIMD3(0, 0, front)
        _ = contents.add(.cylinderLens(lens), named: "Lens")
        var round = Feature.Lens()
        round.placement.position = SIMD3(0, 0, 60)
        _ = contents.add(.lens(round), named: "Round")
        var source = Feature.LightSource()
        source.shape = .bar
        (source.fastAngle, source.slowAngle) = (1, 2)
        source.wavelength = 976
        _ = contents.add(.source(source), named: "Light")
        let both = try #require(await Evaluator().evaluate(contents).optics)
        #expect(both.firstOrder.isEmpty)
        // Out of the way, the round lens has them.
        contents.features[0].isHidden = true
        let alone = try #require(await Evaluator().evaluate(contents).optics)
        #expect(alone.firstOrder.count == 1 && alone.firstOrder.first?.objectDistance == 60)

        contents.features[0].isHidden = false
        contents.features[1].isHidden = true
        let analysis = try #require(await Evaluator().evaluate(contents).optics)
        #expect(analysis.count(.escaped) == analysis.rays.count)
        let sent = source.emitted()
        for (ray, start) in zip(analysis.rays, sent) {
            #expect(abs(Self.lean(ray.direction, 0)) < 0.002)
            #expect(abs(ray.direction.y - start.direction.y) < 1e-12)
        }
    }

    // MARK: Aspheres

    /// Light along the axis into the flat of a lens whose back is a
    /// hyperbola with k = −n² comes to a point: the exact answer, however
    /// steep. The ray down the middle goes straight on.
    @Test func aHyperbolaFocusesToAPoint() async throws {
        let n = PartMaterial.glass.refractiveIndex(at: 587.6)!
        var lens = Feature.Lens()
        lens.front = Feature.LensFace()
        lens.back = Feature.LensFace(radius: -20, conic: -n * n)
        (lens.thickness, lens.diameter) = (10, 25)
        #expect(lens.problem == nil)
        var contents = DocumentContents()
        _ = contents.add(.lens(lens), named: "Lens")
        var source = Feature.LightSource()
        (source.shape, source.radius, source.rays) = (.beam, 11, 127)
        source.wavelength = 587.6
        source.placement.position = SIMD3(0, 0, -10)
        _ = contents.add(.source(source), named: "Light")
        var detector = Feature.Detector()
        detector.placement.position = SIMD3(0, 0, 10 + 20 / (n - 1))
        _ = contents.add(.detector(detector), named: "Detector")
        let analysis = try #require(await Evaluator().evaluate(contents).optics)
        #expect(analysis.count(.detector) == analysis.rays.count)
        let furthest = analysis.rays.compactMap(\.at).map(simd_length).max() ?? 1
        #expect(furthest < 1e-5, "\(furthest) mm")
        #expect(analysis.rays.contains { abs($0.direction.z - 1) < 1e-12 })
    }

    /// Every term of an asphere, on either kind of lens, bends each ray as
    /// Snell's law says of the slope the equation has where the ray is.
    @Test(arguments: [false, true])
    func anAsphereBendsLightAsItsEquationSays(isCylinder: Bool) async throws {
        let back = Feature.LensFace(radius: -11.653, conic: -0.541, aspheric: [7.5260568e-6, 7.2065825e-8, 2.7040888e-10, 5.5002321e-13])
        var contents = DocumentContents()
        if isCylinder {
            var lens = Feature.CylinderLens()
            (lens.back, lens.thickness, lens.height, lens.length) = (back, 6, 18, 18)
            _ = contents.add(.cylinderLens(lens), named: "Lens")
        } else {
            var lens = Feature.Lens()
            (lens.front, lens.back, lens.thickness, lens.diameter) = (Feature.LensFace(), back, 6, 18)
            _ = contents.add(.lens(lens), named: "Lens")
        }
        contents.features[0].material = .sLAH64
        var source = Feature.LightSource()
        (source.shape, source.radius, source.rays, source.wavelength) = (.beam, 8, 91, 976)
        source.placement.position = SIMD3(0, 0, -10)
        _ = contents.add(.source(source), named: "Light")
        let analysis = try #require(await Evaluator().evaluate(contents).optics)
        let n = PartMaterial.sLAH64.refractiveIndex(at: 976)!
        #expect(analysis.count(.escaped) == analysis.rays.count && analysis.rays.count >= 91)
        var worst = 0.0
        for ray in analysis.rays {
            let start = ray.path[0]
            let way = isCylinder ? SIMD2(start.x, 0) : SIMD2(start.x, start.y)
            let h = simd_length(way)
            // The slope of the published equation, worked out here.
            let c = -1 / 11.653, root = (1 - (1 - 0.541) * h * h * c * c).squareRoot()
            let slope = c * h / root + 4 * 7.5260568e-6 * pow(h, 3) + 6 * 7.2065825e-8 * pow(h, 5)
                + 8 * 2.7040888e-10 * pow(h, 7) + 10 * 5.5002321e-13 * pow(h, 9)
            let inside = atan(slope)
            let out = asin(n * sin(inside)) - inside
            let across = h > 0 ? simd_dot(SIMD2(ray.direction.x, ray.direction.y), way / h) : 0
            worst = max(worst, abs(across - sin(out)))
            #expect(abs(simd_length(SIMD2(ray.direction.x, ray.direction.y)) - abs(across)) < 1e-9)
        }
        #expect(worst < 1e-8, "\(worst)")
    }

    @Test func theScriptKeepsAspheres() throws {
        let written = """
        A = lens(front = 2.725382, frontConic = -0.542123, frontAspheric = [-2.07771e-5, -0.000137393], back = -2.97904, backConic = -12.10285, thickness = 3.214, diameter = 6.325, material = "D-ZK3")
        B = cylinderLens(back = -11.653, backConic = -0.541, backAspheric = [7.5260568e-6, 7.2065825e-8, 2.7040888e-10, 5.5002321e-13], thickness = 6, height = 18, length = 18, material = "S-LAH64")
        """
        let contents = try DocumentContents(script: written)
        guard case let .lens(a) = contents.features[0].kind, case let .cylinderLens(b) = contents.features[1].kind else {
            Issue.record("the features are not what was written")
            return
        }
        #expect(a.front == Feature.LensFace(radius: 2.725382, conic: -0.542123, aspheric: [-2.07771e-5, -0.000137393]))
        #expect(b.back.aspheric.count == 4 && b.back.aspheric[3] == 5.5002321e-13 && b.front == Feature.LensFace())
        let again = try DocumentContents(script: contents.script)
        #expect(again.features.map(\.kind) == contents.features.map(\.kind), "\(contents.script)")
        #expect(!contents.script.contains("frontConic = 0") && contents.script.contains("5.5002321e-13"))
        for bad in [
            "A = lens(front = 10, back = 0, thickness = 3, diameter = 5, frontAspheric = [1, 2, 3, 4, 5, 6, 7, 8])",
            "A = lens(front = 10, back = 0, thickness = 3, diameter = 5, frontAspheric = 2)",
        ] {
            #expect(throws: (any Error).self, "\(bad)") { try DocumentContents(script: bad) }
        }
        // A curve that comes round before the rim is refused, by name.
        var lens = Feature.Lens()
        lens.front.conic = 40
        #expect(lens.problem?.contains("conic") == true)
    }

    // MARK: The catalog

    @Test func theCatalogsLensesCanBeMadeAndFocusWhereTheirMakersSay() throws {
        #expect(LensCatalog.items.count == LensCatalog.thorlabs.split(separator: "\n").count + LensCatalog.edmund.split(separator: "\n").count)
        #expect(LensCatalog.items.count > 700)
        #expect(Set(LensCatalog.items.map(\.id)).count == LensCatalog.items.count)
        for item in LensCatalog.items {
            #expect(item.section.problem == nil, "\(item.part): \(item.section.problem ?? "")")
            #expect(item.focalLength(at: PartMaterial(item.glass).designWavelength) != nil, "\(item.part)")
        }
        // By their catalogs, at the wavelength each is given for.
        for (part, nanometers, focal) in [
            ("LA1509", 587.6, 99.7), ("LJ1054L1", 587.6, 75.6), ("ACL2520U", 633, 20.07), ("354330", 830, 3.1), ("AYL1815", 780, 15.0),
            ("43-857", 587.6, 20.0),
        ] {
            let item = try #require(LensCatalog.items.first { $0.part == part }, "\(part)")
            let found = try #require(item.focalLength(at: nanometers))
            #expect(abs(found - focal) / focal < 0.012, "\(part): \(found)")
        }
    }

    @Test func aLensIsSwappedForACatalogOne() throws {
        var contents = try DocumentContents(script: """
        Bar = lightSource(shape = bar, fastAngle = 30deg, slowAngle = 8deg, rays = 100, wavelength = 976)
        Glass = lens(front = 0, back = -20, thickness = 4, diameter = 12, position = [0, 0, var 38.7 <= spacing], material = "glass")
        """)
        let id = contents.features[1].id
        #expect(LensCatalog.item(of: contents.features[1]) == nil)
        #expect(contents.heldFocus(of: id) == .frontFocus)
        let item = try #require(LensCatalog.items.first { $0.part == "LA1509" })
        #expect(item.numbers.contains("LA1509") && item.numbers.contains("LA1509-B"))

        // As it stands: the flat stays to the light, and where it was.
        var swapped = contents
        try swapped.swapLens(id, for: item)
        guard case let .lens(lens) = swapped.features[1].kind else { Issue.record("not a lens"); return }
        #expect(lens.front.radius == 0 && lens.front.radius.sign == .plus && lens.back.radius == -51.51 && lens.thickness == 3.59 && lens.diameter == 25.4)
        #expect(lens.placement.position.z == 38.7)
        #expect(swapped.features[1].formulas == contents.features[1].formulas && !contents.features[1].formulas.isEmpty)
        #expect(LensCatalog.item(of: swapped.features[1])?.part == "LA1509")

        // Held by the focus the light is at, it moves by the difference.
        let n = PartMaterial.glass.refractiveIndex(at: 976)!
        try contents.swapLens(id, for: item, holding: .frontFocus)
        guard case let .lens(moved) = contents.features[1].kind else { Issue.record("not a lens"); return }
        let (before, after) = (20 / (n - 1) - 4 / n, 51.51 / (n - 1) - 3.59 / n)
        #expect(abs(moved.placement.position.z - (38.7 - before + after)) < 1e-9, "\(moved.placement.position.z)")
        #expect(contents.features[1].formulas.isEmpty)
        // Its glass comes with it, and a lens of the other kind does not.
        let asphere = try #require(LensCatalog.items.first { $0.part == "354330" })
        try contents.swapLens(id, for: asphere)
        #expect(contents.features[1].material == PartMaterial(.dZK3))
        #expect(LensCatalog.item(of: contents.features[1])?.isAspheric == true)
        let cylinder = try #require(LensCatalog.items.first { $0.part == "LJ1054L1" })
        #expect(throws: (any Error).self) { try contents.swapLens(id, for: cylinder) }
        // Written and read, it is still that lens.
        let again = try DocumentContents(script: contents.script)
        #expect(LensCatalog.item(of: again.features[1])?.part == "354330")
    }

    /// The example's lenses are the parts its values say they are.
    @Test func theDiodeLasersLensesAreStockOnes() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Examples").appendingPathComponent("Diode Laser.dimensional")
        let contents = try DocumentContents.open(url).contents
        #expect(contents.features.compactMap { LensCatalog.item(of: $0)?.part } == ["AYL1815", "LJ1054L1"])
    }

    // MARK: The document

    @Test func theScriptKeepsBarsAndCylinderLenses() throws {
        let written = """
        Fast = cylinderLens(back = -2.07, thickness = 3.56, height = 4, length = 6, material = "glass", position = [0, 0, 1.43])
        Slow = cylinderLens(front = 6.56, thickness = 4.31, height = 10, length = 12, along = X, material = "glass", position = [0, 0, 11])
        Diode = lightSource(shape = bar, fastAngle = 30deg, slowAngle = 8deg, stripe = 0.105, rays = 1000, wavelength = 976)
        Point = lightSource(shape = bar, fastAngle = 40deg, slowAngle = 10deg, slowOrder = 2, rays = 127, wavelength = 808)
        Row = lightSource(shape = bar, fastAngle = 35deg, slowAngle = 9deg, stripe = 0.1, emitters = 19, pitch = 0.5, rays = 1900, wavelength = 940)
        """
        let contents = try DocumentContents(script: written)
        guard case let .cylinderLens(fast) = contents.features[0].kind, case let .cylinderLens(slow) = contents.features[1].kind,
              case let .source(diode) = contents.features[2].kind else {
            Issue.record("the features are not what was written")
            return
        }
        #expect(fast.front.radius == 0 && fast.back.radius == -2.07 && fast.along == .y && fast.height == 4 && fast.length == 6)
        #expect(slow.front.radius == 6.56 && slow.back.radius == 0 && slow.along == .x && slow.thickness == 4.31)
        #expect(diode.shape == .bar && diode.fastAngle == 30 && diode.slowAngle == 8 && diode.stripe == 0.105)
        guard case let .source(row) = contents.features[4].kind else { Issue.record("the row is not a source"); return }
        #expect(diode.slowOrder == Feature.LightSource.multimode && diode.emitters == 1 && row.emitters == 19 && row.pitch == 0.5)
        // Only what differs from the default is written: no flat face, no
        // `along = Y`, no stripe of 0, no order of a wide stripe's.
        for line in written.split(separator: "\n") {
            let call = line.split(separator: "material").first ?? line
            #expect(contents.script.contains(call.trimmingCharacters(in: .whitespaces)), "\(line)\nis written\n\(contents.script)")
        }
        let again = try DocumentContents(script: contents.script)
        #expect(again.features.map(\.kind) == contents.features.map(\.kind))
        let coded = try JSONDecoder().decode([Feature].self, from: JSONEncoder().encode(contents.features))
        #expect(coded.map(\.kind) == contents.features.map(\.kind))

        // What is one shape's is refused on another, and so is what cannot be.
        for bad in [
            "A = lightSource(shape = point, fastAngle = 30deg)", "A = lightSource(shape = bar, halfAngle = 10deg)",
            "A = lightSource(shape = bar, radius = 2)", "A = lightSource(shape = bar, fastAngle = 170deg)",
            "A = lightSource(shape = bar, stripe = -1)",
            "A = lightSource(shape = bar, slowOrder = 1)", "A = lightSource(shape = bar, emitters = 0)",
            "A = lightSource(shape = bar, emitters = 2.5, pitch = 1)", "A = lightSource(shape = bar, pitch = 1)",
            "A = lightSource(shape = beam, emitters = 3)", "A = cylinderLens(back = -20, along = Z)",
        ] {
            #expect(throws: (any Error).self, "\(bad)") { try DocumentContents(script: bad) }
        }
    }

    @Test func theScriptKeepsLensesSourcesAndDetectors() throws {
        let contents = try DocumentContents(script: """
        Lens = lens(front = 40, back = 0, thickness = 4, diameter = 20, material = "N-SF11", position = [0, 0, 5])
        Light = lightSource(shape = point, halfAngle = fill, rays = 19, wavelength = [587.6, 486.1, 656.3], position = [0, 0, -50])
        Plate = detector(width = 10, height = 10, focus = follow, position = [0, 0, 60])
        """)
        guard case let .lens(lens) = contents.features[0].kind,
              case let .source(source) = contents.features[1].kind,
              case let .detector(detector) = contents.features[2].kind else {
            Issue.record("the features are not what was written")
            return
        }
        #expect(lens.front.radius == 40 && lens.back.radius == 0 && lens.thickness == 4 && lens.diameter == 20)
        #expect(contents.features[0].material == .nSF11)
        #expect(source.fillsLens && source.wavelengths == [587.6, 486.1, 656.3] && source.rays == 19)
        #expect(detector.followsFocus)
        let again = try DocumentContents(script: contents.script)
        #expect(again.features.map(\.kind) == contents.features.map(\.kind))
        // And as they are copied for a part shown with values of its own.
        let coded = try JSONDecoder().decode([Feature].self, from: JSONEncoder().encode(contents.features))
        #expect(coded.map(\.kind) == contents.features.map(\.kind))
    }

    /// The example in `Tests/Fixtures/Optics.dimensional`, as the scenario
    /// shows it: its named values set it up, and the image is where the
    /// lens equation says.
    @Test func theExampleImagesItsPointsWhereFirstOrderOpticsSays() async throws {
        let contents = try DocumentContents.open(Self.fixture).contents
        let evaluation = await Evaluator().evaluate(contents)
        let analysis = try #require(evaluation.optics)
        #expect(analysis.problem == nil)
        #expect(evaluation.model.warnings.isEmpty, "\(evaluation.model.warnings)")
        #expect(analysis.firstOrder.count == 2)
        let axial = try #require(analysis.firstOrder.first)
        #expect(abs(try #require(axial.objectDistance) - 100) < 1e-9)
        let m = try #require(axial.magnification)
        #expect(m < -0.9 && m > -1.1)
        // The stop ends the outer ring of each cone and lets the rest by.
        #expect(analysis.count(.stopped) > 0 && analysis.count(.detector) > analysis.count(.stopped))
        #expect(analysis.count(.escaped) == 0)
        // The detector moved itself to the image.
        let plate = try #require(analysis.detectorPlacement)
        let image = try #require(axial.image)
        // Short of the paraxial image, by what spherical aberration and the
        // blue light do with a 16 mm stop: a few millimeters.
        let short = simd_dot(plate.position - image, plate.zAxis)
        #expect(short < -1 && short > -6, "\(short)")
        #expect(abs(plate.zAxis.x - 1) < 1e-9)
        #expect(try #require(analysis.focusMove) != 0)
        // The off-axis point lands upside down, as large as m says.
        let field = try #require(analysis.firstOrder.last)
        let spot = try #require(analysis.spot)
        let offAxis = SpotDiagram(points: spot.points.filter { $0.source == field.source }, launched: 0)
        // Where it is sharpest it is near the chief ray; carried on to the
        // paraxial image plane, it is as far off the axis as m says, less
        // a little for the lens's distortion.
        let toImage = simd_dot(image - plate.position, plate.zAxis)
        #expect(abs(simd_length(offAxis.shifted(by: toImage).centroid) - 3 * abs(m)) < 0.03)
        let landed = try #require(analysis.rays.first { $0.source == field.source && $0.end == .detector }?.path.last)
        #expect(landed.z < -2)
    }
}
