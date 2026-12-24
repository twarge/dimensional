// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import os
import SwiftUI
import simd

/// Every color of the canvas and of what floats over it that depends on
/// whether the window is light or dark, the two side by side.
///
/// The canvas is not the system's to color: RealityKit bakes a color
/// into a material and a shader, and the overlays draw straight onto the
/// model, so none of it follows the appearance by itself. What reads on a
/// dark ground — white lines, pale yellow, white names with a dark edge —
/// is lost on a light one, so each has a value for both, kept here rather
/// than decided where it is drawn. The sidebar, the inspector and the
/// bars are the system's own and follow it without help.
struct CanvasPalette: Equatable {
    var isLight: Bool

    // MARK: The scene

    /// The canvas behind the model, a gray.
    var canvas: Double
    /// A solid's edges where they lie over its lit faces.
    var edge: Float
    /// Lines with nothing behind them but the canvas: a wireframe's and an
    /// X-ray's edges, their dashes, and a sketch.
    var line: Float
    /// What is under the pointer, and what is picked. What is picked is in
    /// the system's color for it, which `of(light:)` puts here: the two
    /// palettes below have only what stands in until it is asked.
    var hover: SIMD3<Float>
    var selection: SIMD3<Float>
    /// What the visualized style's model stands on.
    var floor: Float

    // MARK: Over the canvas

    /// Names, marks and lines drawn straight onto the canvas, and the soft
    /// edge that keeps a name readable over a part.
    var ink: Color
    var halo: Color
    /// The shadow that lifts a card or a pill off a light canvas. (A
    /// rail's tiles are glass: see `RailButton`.)
    var tileShadow: Color
    /// Behind a key's name, and behind a rail name under the pointer.
    var chip: Color
    var nameHovered: Color
    /// A card that floats over the canvas, its edge, and what is set into
    /// it: a symbol's ground, a pill.
    var card: Color
    var cardEdge: Color
    var well: Color
    var inset: Color
    /// A button that floats by itself, and the key named on it.
    var pill: Color
    var pillKey: Color
    /// Behind a legend of what the model's colors mean.
    var legend: Color
    /// A plane offered to sketch on, at rest and under the pointer.
    var planeTile: Color
    var planeTileHovered: Color
    /// The world's axes, X, Y and Z.
    var axes: [Color]
    /// The same beside the view cube.
    var cubeAxes: [Color]
    /// The view cube: a face and a bevel seen edge on, how much lighter
    /// each is seen square on, the one under the pointer, its lines and
    /// its names.
    var cubeFace: Double
    var cubeBevel: Double
    var cubeFacing: Double
    var cubeHovered: Double
    var cubeEdge: Double
    var cubeName: Double
    var cubeNameHovered: Double

    // MARK: A sketch being edited

    var sketchFree: Color
    var sketchConstrained: Color
    var sketchConstruction: Color
    /// What the sketch projects of the model: it follows the model, and
    /// nothing in the sketch moves it.
    var sketchProjected: Color
    var sketchSelected: Color
    var sketchHovered: Color
    var sketchConflicting: Color
    var sketchHighlighted: Color
    var sketchPreview: Color
    var sketchDriving: Color
    var sketchReference: Color
    var sketchGlyph: Color
    /// The sketch's own axes, X and Y, faint.
    var sketchAxes: [Color]
    /// Behind a dimension's number, and behind it while it is typed over.
    var sketchLabel: Color
    var sketchField: Color

    // MARK: A drawing's sheet

    /// A blueprint in the dark and paper in the light: the sheet, what is
    /// drawn on it, what is picked on it, and the desk it lies on.
    var sheet: Color
    var sheetInk: CGColor
    /// How solid a shaded view's part is drawn on the sheet: all of it on
    /// paper, which it is made for, and thinly on the blueprint, so that
    /// the light lines still stand on it (`SheetDrawing.draw`).
    var sheetShade: Double
    var sheetPicked: CGColor
    var desk: Color

    /// After FreeCAD's defaults, as they read against a dark canvas.
    static let dark = CanvasPalette(
        isLight: false,
        canvas: 0.12,
        edge: 0.08,
        line: 0.85,
        hover: SIMD3(0.88, 0.88, 0.08),
        selection: SIMD3(0.04, 0.52, 1),
        floor: 0.2,
        ink: .white,
        halo: .black.opacity(0.8),
        tileShadow: .clear,
        chip: Color(white: 0.28),
        nameHovered: Color(white: 0.24),
        card: Color(white: 0.17),
        cardEdge: .white.opacity(0.08),
        well: Color(white: 0.3),
        inset: .black.opacity(0.55),
        pill: Color(white: 0.26),
        pillKey: Color(white: 0.4),
        legend: .black.opacity(0.6),
        planeTile: .white.opacity(0.14),
        planeTileHovered: .white.opacity(0.38),
        axes: [
            Color(red: 0.9, green: 0.25, blue: 0.2),
            Color(red: 0.3, green: 0.75, blue: 0.3),
            Color(red: 0.3, green: 0.5, blue: 1),
        ],
        cubeAxes: [
            Color(red: 0.86, green: 0.24, blue: 0.24),
            Color(red: 0.3, green: 0.72, blue: 0.3),
            Color(red: 0.2, green: 0.45, blue: 0.95),
        ],
        cubeFace: 0.2,
        cubeBevel: 0.27,
        cubeFacing: 0.16,
        cubeHovered: 0.55,
        cubeEdge: 0.08,
        cubeName: 0.88,
        cubeNameHovered: 1,
        sketchFree: .white,
        sketchConstrained: Color(red: 0.3, green: 0.95, blue: 0.4),
        sketchConstruction: Color(red: 0.4, green: 0.6, blue: 1),
        sketchProjected: Color(red: 0.75, green: 0.5, blue: 1),
        sketchSelected: Color(red: 1, green: 0.85, blue: 0.2),
        sketchHovered: Color(red: 1, green: 0.95, blue: 0.6),
        sketchConflicting: Color(red: 1, green: 0.25, blue: 0.2),
        sketchHighlighted: Color(red: 1, green: 0.35, blue: 0.95),
        sketchPreview: Color(red: 0.45, green: 0.9, blue: 1),
        sketchDriving: Color(red: 1, green: 0.55, blue: 0.35),
        sketchReference: Color(red: 0.55, green: 0.75, blue: 1),
        sketchGlyph: Color(white: 0.75),
        sketchAxes: [
            Color(red: 0.9, green: 0.3, blue: 0.3).opacity(0.5),
            Color(red: 0.3, green: 0.85, blue: 0.4).opacity(0.5),
        ],
        sketchLabel: .black.opacity(0.75),
        sketchField: .black.opacity(0.85),
        sheet: Color(red: 0.07, green: 0.11, blue: 0.2),
        sheetInk: CGColor(red: 0.86, green: 0.91, blue: 1, alpha: 1),
        sheetShade: 0.38,
        sheetPicked: CGColor(red: 1, green: 0.78, blue: 0.3, alpha: 1),
        desk: Color.gray.opacity(0.12)
    )

    /// The same things on a light gray ground: the lines dark, the marks
    /// deeper and more saturated than their dark counterparts, since a
    /// pale color that glows on black is nothing on near-white.
    /// The light palette's ink, a gray, which the canvas's grid is drawn
    /// in too (`CanvasMaterials.floor`).
    static let lightInk: Float = 0.1

    static let light = CanvasPalette(
        isLight: true,
        canvas: 0.925,
        edge: 0.08,
        line: 0.13,
        hover: SIMD3(0.96, 0.5, 0.0),
        selection: SIMD3(0, 0.48, 1),
        floor: 0.82,
        ink: Color(white: Double(lightInk)),
        halo: .white.opacity(0.9),
        tileShadow: .black.opacity(0.16),
        chip: Color(white: 0.84),
        nameHovered: Color(white: 0.86),
        card: Color(white: 0.975),
        cardEdge: .black.opacity(0.1),
        well: Color(white: 0.88),
        inset: .black.opacity(0.07),
        pill: Color(white: 0.985),
        pillKey: Color(white: 0.84),
        legend: .white.opacity(0.88),
        planeTile: .black.opacity(0.05),
        planeTileHovered: .black.opacity(0.16),
        axes: [
            Color(red: 0.84, green: 0.22, blue: 0.2),
            Color(red: 0.2, green: 0.62, blue: 0.25),
            Color(red: 0.2, green: 0.42, blue: 0.9),
        ],
        cubeAxes: [
            Color(red: 0.84, green: 0.22, blue: 0.2),
            Color(red: 0.2, green: 0.62, blue: 0.25),
            Color(red: 0.2, green: 0.42, blue: 0.9),
        ],
        cubeFace: 0.84,
        cubeBevel: 0.76,
        cubeFacing: 0.15,
        cubeHovered: 0.62,
        cubeEdge: 0.5,
        cubeName: 0.2,
        cubeNameHovered: 0,
        sketchFree: Color(white: 0.1),
        sketchConstrained: Color(red: 0.0, green: 0.55, blue: 0.2),
        sketchConstruction: Color(red: 0.15, green: 0.35, blue: 0.9),
        sketchProjected: Color(red: 0.5, green: 0.2, blue: 0.8),
        sketchSelected: Color(red: 0.95, green: 0.5, blue: 0.0),
        sketchHovered: Color(red: 0.8, green: 0.62, blue: 0.0),
        sketchConflicting: Color(red: 0.86, green: 0.1, blue: 0.1),
        sketchHighlighted: Color(red: 0.8, green: 0.1, blue: 0.75),
        sketchPreview: Color(red: 0.0, green: 0.52, blue: 0.72),
        sketchDriving: Color(red: 0.7, green: 0.3, blue: 0.08),
        sketchReference: Color(red: 0.2, green: 0.4, blue: 0.8),
        sketchGlyph: Color(white: 0.4),
        sketchAxes: [
            Color(red: 0.84, green: 0.22, blue: 0.2).opacity(0.6),
            Color(red: 0.2, green: 0.62, blue: 0.25).opacity(0.6),
        ],
        sketchLabel: .white.opacity(0.85),
        sketchField: .white.opacity(0.95),
        sheet: .white,
        sheetInk: CGColor(gray: 0, alpha: 1),
        sheetShade: 1,
        sheetPicked: CGColor(red: 0, green: 0.4, blue: 0.95, alpha: 1),
        desk: Color.gray.opacity(0.22)
    )

    /// The canvas's ground, for a view and for a renderer.
    var canvasColor: Color { Color(white: canvas) }
    var canvasCGColor: CGColor { CGColor(gray: canvas, alpha: 1) }

    /// How far towards the canvas the model is taken behind a sketch being
    /// edited. Further on the dark canvas: the faces are faded in linear
    /// light, where the same share looks less on a dark ground than on a
    /// light one.
    var sketchFade: Float { isLight ? 0.6 : 0.75 }

    /// The same at `share` of that: none at 0, `sketchFade` at 1, and
    /// further where the model is asked to be dimmer still (see
    /// `Preference.sketchDimming`), short of gone: what is behind a sketch
    /// is still there to snap to and to pick.
    func sketchFade(share: Float) -> Float { min(max(share, 0) * sketchFade, 0.94) }

    /// A gray or a color taken `amount` of the way to the canvas: what
    /// fades the model back behind a sketch (see `CanvasScene.sketchFade`).
    func faded(_ gray: Float, by amount: Float) -> Float {
        gray + (Float(canvas) - gray) * amount
    }

    func faded(_ color: SIMD3<Float>, by amount: Float) -> SIMD3<Float> {
        color + (SIMD3(repeating: Float(canvas)) - color) * amount
    }
}

extension CanvasPalette {
    /// The palette for a view's color scheme.
    init(_ scheme: ColorScheme) {
        self = .of(light: scheme == .light)
    }

    static func of(light: Bool) -> CanvasPalette {
        var palette = light ? Self.light : dark
        palette.selection = systemSelection(light: light)
        return palette
    }

    /// The system's color for what is selected, on the light canvas or the
    /// dark: the accent the user chose in System Settings, which is what a
    /// list's selected row and a control's are drawn in, as it is in that
    /// appearance. What is picked on the canvas is lit in it.
    ///
    /// Kept once asked, since every palette made asks; let go when the
    /// system says its colors have changed, and by whoever draws again
    /// for that (`forgetSystemColors`).
    static func systemSelection(light: Bool) -> SIMD3<Float> {
        _ = watchesSystemColors
        if let kept = systemSelections.withLock({ $0[light] }) { return kept }
        var found = (light ? Self.light : dark).selection
        #if os(macOS)
        // A system color is whatever it is in the appearance it is asked
        // in, which is the canvas's and not always the app's.
        let asked = OSAllocatedUnfairLock<SIMD3<Float>?>(initialState: nil)
        NSAppearance(named: light ? .aqua : .darkAqua)?.performAsCurrentDrawingAppearance {
            guard let color = NSColor.controlAccentColor.usingColorSpace(.sRGB) else { return }
            let rgb = SIMD3(Float(color.redComponent), Float(color.greenComponent), Float(color.blueComponent))
            asked.withLock { $0 = rgb }
        }
        if let rgb = asked.withLock({ $0 }) { found = rgb }
        #else
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        let color = UIColor.tintColor.resolvedColor(with: UITraitCollection(userInterfaceStyle: light ? .light : .dark))
        if color.getRed(&red, green: &green, blue: &blue, alpha: &alpha) {
            found = SIMD3(Float(red), Float(green), Float(blue))
        }
        #endif
        let kept = found
        systemSelections.withLock { $0[light] = kept }
        return kept
    }

    /// Has the system's colors asked for again: they have changed.
    static func forgetSystemColors() {
        systemSelections.withLock { $0 = [:] }
    }

    private static let systemSelections = OSAllocatedUnfairLock<[Bool: SIMD3<Float>]>(initialState: [:])

    private static let watchesSystemColors: Bool = {
        #if os(macOS)
        NotificationCenter.default.addObserver(
            forName: NSColor.systemColorsDidChangeNotification, object: nil, queue: nil
        ) { _ in forgetSystemColors() }
        #endif
        return true
    }()
}
