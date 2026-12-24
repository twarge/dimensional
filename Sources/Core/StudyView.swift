// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

/// How a study is looked at: where the camera stands, and where the model
/// is cut open, if it is. A study keeps its own, as a render keeps its
/// camera, apart from how the model itself was last looked at: a stress
/// worth showing is often inside a part, seen from one side with the part
/// cut through it, and the study opens on that each time its results are
/// shown — on any machine, since it is written with the study:
///
///     stress(resolution = 96, azimuth = 30deg, elevation = 20deg,
///         zoom = 1.4, section = { normal = [0, 1, 0], offset = 12.5 })
///
/// The camera's numbers are a render's (`ExportRender`), under the same
/// names. `section` is the plane the model is cut at, as the way it faces
/// and how far along that it stands from the origin: what is on the side it
/// faces is cut away, so `[0, 1, 0, 12.5]` draws what lies below y = 12.5.
public struct StudyView: Codable, Hashable, Sendable {
    public var azimuth: Float
    public var elevation: Float
    public var roll: Float = 0
    /// A multiple of the distance the parts fill the view at.
    public var zoom: Float = 1
    /// What the camera looks at, where that is not the middle of the parts.
    public var target: [Float]?
    /// The radius the zoom is a multiple of, where it is not the model's own.
    public var fitRadius: Float?
    /// By the canvas's projection's raw value: perspective or orthographic.
    public var projection = "perspective"
    /// Where the model is cut open, where it is.
    public var cut: Cut?

    /// A cut through the model: `SectionPlane` as a study keeps it.
    public struct Cut: Codable, Hashable, Sendable {
        /// The way the plane faces, towards what is cut away.
        public var normal: SIMD3<Double>
        /// How far from the origin the plane stands, along its normal.
        public var offset: Double

        public init(_ plane: SectionPlane) {
            normal = plane.normal
            offset = simd_dot(plane.origin, plane.normal)
        }

        public var plane: SectionPlane {
            SectionPlane(origin: normal * offset, normal: normal)
        }
    }

    public init(azimuth: Float, elevation: Float) {
        self.azimuth = azimuth
        self.elevation = elevation
    }

    /// The plane the model is cut at.
    public var section: SectionPlane? {
        get { cut?.plane }
        set { cut = newValue.map(Cut.init) }
    }
}

extension StudyView {
    /// What a study says of its view, after what it says of itself. The
    /// camera's numbers are written so as to read back exactly, as a
    /// render's are (`ScriptNumber.exact`): a view that came back a hair off
    /// would be taken for one the canvas had been turned from, and be
    /// written again.
    var scriptArguments: [String] {
        var arguments = [
            "azimuth = \(ScriptNumber.exactDegrees(azimuth))", "elevation = \(ScriptNumber.exactDegrees(elevation))",
        ]
        if roll != 0 { arguments.append("roll = \(ScriptNumber.exactDegrees(roll))") }
        if zoom != 1 { arguments.append("zoom = \(ScriptNumber.exact(zoom))") }
        if let target, target.count == 3 {
            arguments.append("target = [" + target.map(ScriptNumber.exactLength).joined(separator: ", ") + "]")
        }
        if let fitRadius { arguments.append("fitRadius = \(ScriptNumber.exactLength(fitRadius))") }
        if projection == "orthographic" { arguments.append("orthographic = true") }
        if let cut {
            let normal = [cut.normal.x, cut.normal.y, cut.normal.z].map(Self.exact)
            arguments.append("section = { normal = [" + normal.joined(separator: ", ") + "], offset = \(ScriptNumber.exactLength(cut.offset)) }")
        }
        return arguments
    }

    /// A double as the fewest figures that read back as exactly it.
    private static func exact(_ value: Double) -> String { ScriptNumber.exact(value) }
}

extension ScriptReader {
    /// Reads what a study says of its view, if it says anything: the
    /// camera's angles, without both of which there is no view, and the
    /// rest by a render's names.
    func studyView(_ arguments: inout Arguments) throws -> StudyView? {
        func angle(_ label: String) throws -> Float? {
            try arguments.labeled(label).map { ScriptNumber.radians(try degrees($0)) }
        }
        let azimuth = try angle("azimuth"), elevation = try angle("elevation")
        var view = StudyView(azimuth: azimuth ?? 0.785398, elevation: elevation ?? 0.615480)
        if let roll = try angle("roll") { view.roll = roll }
        var zoomed = false
        if let value = arguments.labeled("zoom") {
            zoomed = true
            view.zoom = Float(try within(value, Double.leastNonzeroMagnitude...Double.greatestFiniteMagnitude, "A zoom is more than 0.", number))
        }
        if let value = arguments.labeled("target") {
            view.target = try exactLengths(value, count: 3).map { Float($0) }
        }
        view.fitRadius = try arguments.labeled("fitRadius").map { Float(try exactLength($0)) }
        var given = [azimuth, elevation, view.fitRadius].contains { $0 != nil } || view.roll != 0 || view.target != nil
        if let value = arguments.labeled("orthographic") {
            view.projection = try bool(value) ? "orthographic" : "perspective"
            given = true
        }
        var cut: StudyView.Cut?
        if let value = arguments.labeled("section") {
            given = true
            let line = value.line
            var fields = try Fields(
                value, "section", expected: "a section: { normal = [x, y, z], offset = d }, the way the plane faces and how far from the origin it stands"
            )
            let normal = try numbers(try fields.required("normal"), count: 3, .direction)
            let offset = try exactLength(try fields.required("offset"))
            try fields.finish()
            let direction = SIMD3(normal[0], normal[1], normal[2])
            guard normal.allSatisfy(\.isFinite), offset.isFinite, simd_length(direction) > 1e-9 else {
                throw ScriptError(line: line, "A section's normal is the way its plane faces, and is not [0, 0, 0].")
            }
            let unit = simd_normalize(direction)
            cut = StudyView.Cut(SectionPlane(origin: unit * offset, normal: unit))
        }
        // A section with nothing said of the camera is no view: there is
        // nowhere to look at it from.
        guard azimuth != nil, elevation != nil else {
            guard given || zoomed else { return nil }
            throw ScriptError(
                line: arguments.call.line,
                "A study's view is where it is seen from: it needs both 'azimuth = …' and 'elevation = …'."
            )
        }
        view.cut = cut
        return view
    }
}

/// The cut through the model on its way from one place to another, as part
/// of a move of the camera (`DocumentSession.glide(to:section:)`): stepped by the same clock, over the same time
/// and with the same easing, so that the cut and the view arrive together.
///
/// - A cut made comes in from outside the model, from the side it cuts
///   away: it starts where it cuts nothing and sweeps through what it
///   removes to where it is to stand, so that what is taken away is seen
///   going rather than gone.
/// - A cut closed goes back out the way it came, and is no cut at the end.
/// - Between two cuts that face the same way it moves along; between two
///   that do not, the one goes out over the first half of the way and the
///   other comes in over the second.
public struct SectionSlide: Sendable {
    public let from: SectionPlane?
    public let goal: SectionPlane?
    /// The box of what is cut.
    private let low: SIMD3<Double>
    private let high: SIMD3<Double>

    public init(from: SectionPlane?, to goal: SectionPlane?, bounds: DimensionalBounds) {
        self.from = from
        self.goal = goal
        low = bounds.isEmpty ? .zero : SIMD3<Double>(bounds.min)
        high = bounds.isEmpty ? .zero : SIMD3<Double>(bounds.max)
    }

    /// How far `plane` is from standing clear of the model, on the side it
    /// cuts away, and a little more: a plane at a face of the box would
    /// leave the hair of it the cut is moved by.
    public func clearance(of plane: SectionPlane) -> Double {
        let ahead = plane.reach(low: low, high: high).ahead
        return Swift.max(0, ahead + Swift.max(1e-6, simd_length(high - low) * 0.02))
    }

    /// The cut `fraction` of the way along, from 0 to 1.
    public func plane(at fraction: Double) -> SectionPlane? {
        if fraction >= 1 { return goal }
        let fraction = Swift.max(0, fraction)
        switch (from, goal) {
        case (nil, nil):
            return nil
        case let (nil, goal?):
            return goal.moved(by: clearance(of: goal) * (1 - fraction))
        case let (from?, nil):
            return from.moved(by: clearance(of: from) * fraction)
        case let (from?, goal?):
            if simd_dot(from.normal, goal.normal) > 1 - 1e-9 {
                return from.moved(by: simd_dot(goal.origin - from.origin, from.normal) * fraction)
            }
            return fraction < 0.5
                ? from.moved(by: clearance(of: from) * fraction * 2)
                : goal.moved(by: clearance(of: goal) * (2 - fraction * 2))
        }
    }
}
