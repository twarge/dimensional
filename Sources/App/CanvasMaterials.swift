// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Metal
import DimensionalCore
import RealityKit
import simd
import SwiftUI

#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The canvas's materials, including the two that light up a face or an edge
/// without splitting a mesh.
///
/// Every surface vertex carries the FreeCAD number of its face, and every line
/// vertex the number of its edge, in the mesh's second UV channel (see
/// `CanvasScene`). A surface shader compares that number with the hovered
/// one, passed as the material's custom parameter, and with a selected flag
/// beside it in the same channel — so hovering costs a material parameter, not
/// a mesh, and a face is lit up exactly to its boundary.
///
/// The shaders are compiled from source when first needed rather than built
/// with the app. A `.metal` file needs the Metal toolchain at build time, which
/// is a separate download for Xcode and not part of every machine that builds
/// this; the Metal framework compiles source at run time on any Mac or iPad.
/// RealityKit's shader header is not available at run time either — it ships
/// in the SDK only — so the source declares the handful of RealityKit entry
/// points it calls itself, by their published names and signatures. If that
/// ever stops compiling, the canvas falls back to the stock materials: the
/// model still draws and selects, only without face and edge highlights.
@MainActor
enum CanvasMaterials {
    /// The compiled shaders, or nil when they could not be compiled. Tried
    /// once per process, for each of the dark canvas and the light: what
    /// is under the pointer and what is picked are lit up in colors that
    /// are written into the source (see `CanvasPalette`).
    ///
    /// Never in the iOS Simulator: its Metal allows 31 textures per stage, and
    /// RealityKit's pipelines for a custom surface shader bind 34, so they fail
    /// to build and whatever wears the material draws nothing at all. There the
    /// canvas takes the stock materials, as the comment above describes — the
    /// model draws and selects, without face and edge highlights. A device
    /// compiles and uses the shaders as a Mac does.
    ///
    /// Never on visionOS either: RealityKit has no `CustomMaterial` there, so
    /// it is the stock materials again.
    nonisolated static let library: MTLLibrary? = compile(for: .dark)
    nonisolated static let lightLibrary: MTLLibrary? = compile(for: .light)

    /// Compiles both libraries away from the main thread, ahead of the
    /// first material that wants either: each took about 90 ms, and the
    /// light one was otherwise first wanted while a drawing was being made.
    nonisolated static func prepare() {
        Task.detached(priority: .utility) {
            _ = library
            _ = lightLibrary
            _ = floorLibrary
            _ = lightFloorLibrary
        }
    }

    private static func library(for palette: CanvasPalette) -> MTLLibrary? {
        palette.isLight ? lightLibrary : library
    }

    /// The floor's shader, in a library of its own: making a material has
    /// RealityKit go through the whole library its shader is in, on the
    /// main thread, so what only the floor wants is kept out of the one
    /// every part's material is made from.
    nonisolated static let floorLibrary: MTLLibrary? = compile(for: .dark, floor: true)
    nonisolated static let lightFloorLibrary: MTLLibrary? = compile(for: .light, floor: true)

    private nonisolated static func compile(for palette: CanvasPalette, floor: Bool = false) -> MTLLibrary? {
        #if targetEnvironment(simulator) || os(visionOS)
        return nil
        #else
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        do {
            return try device.makeLibrary(source: floor ? floorSource(palette) : shaderSource(palette), options: nil)
        } catch {
            print("Dimensional: face and edge highlighting is off; the canvas shaders did not compile: \(error)")
            return nil
        }
        #endif
    }

    #if !os(visionOS)
    /// One material of each kind, made once and copied for every use: a
    /// material is a value, and a copy carries its own colors and
    /// parameters. Making one from its shaders each time has RealityKit
    /// register the shaders' library again, which it says so about, every
    /// time the scene is dressed.
    private static var templates: [String: CustomMaterial] = [:]

    private static func custom(
        _ surface: String, modifier: String? = nil, lit: Bool, palette: CanvasPalette, floor: Bool = false
    ) -> CustomMaterial? {
        guard let library = floor ? (palette.isLight ? lightFloorLibrary : floorLibrary) : library(for: palette)
        else { return nil }
        let key = "\(palette.isLight)|\(surface)|\(modifier ?? "")|\(lit)"
        if let made = templates[key] { return made }
        let shader = CustomMaterial.SurfaceShader(named: surface, in: library)
        let lighting: CustomMaterial.LightingModel = lit ? .lit : .unlit
        let made = modifier.flatMap {
            try? CustomMaterial(
                surfaceShader: shader, geometryModifier: CustomMaterial.GeometryModifier(named: $0, in: library),
                lightingModel: lighting
            )
        } ?? (try? CustomMaterial(surfaceShader: shader, lightingModel: lighting))
        templates[key] = made
        return made
    }
    #endif

    /// Whether faces and edges can be lit up, for the debug scenario to check.
    static var highlightsAvailable: Bool { library != nil }

    /// What a surface or line material is asked to show.
    struct Highlight: Equatable {
        /// The face or edge number under the pointer; zero for none.
        var hovered: Int = 0
        /// Whether the whole object is selected, which glows rather than
        /// recolors, so the part's own color still says which part it is.
        var objectSelected = false
        /// What is made of the faces' finishes: 0 nothing, 1 they are drawn
        /// as finished, 2 each is colored by which finish it has.
        var finishMode = 0
        /// How far a surface is faded back into the canvas, behind a sketch
        /// being edited (see `CanvasScene.Appearance.fade`). A face hovered
        /// or selected is not.
        var fade: Float = 0
    }

    /// The colors a view by finish gives the finishes, in the order of the
    /// model's legend, going round again after the last.
    nonisolated static let finishPalette: [SIMD3<Float>] = [
        SIMD3(0.20, 0.62, 0.95), SIMD3(0.98, 0.62, 0.15), SIMD3(0.35, 0.80, 0.45), SIMD3(0.90, 0.35, 0.55),
        SIMD3(0.62, 0.48, 0.95), SIMD3(0.95, 0.85, 0.25), SIMD3(0.25, 0.80, 0.80),
    ]

    /// A part's surface: lit, both sides drawn, in the document's color.
    ///
    /// Visualized shows what it is made of; the other styles keep one even
    /// finish, because their lights ride on the camera and a metal lit that
    /// way is mostly black. X-ray thins the surface so that what is behind
    /// it, its own far edges included, shows through. `opacity` is the
    /// document's own, which wins over the material's.
    static func surface(
        color: SIMD3<Float>?, material stock: PartMaterial? = nil, opacity: Float? = nil,
        style: Viewpoint.DrawStyle = .shaded, highlight: Highlight, palette: CanvasPalette = .dark
    ) -> RealityKit.Material {
        // The document's own color when it has one; otherwise a neutral gray.
        // FreeCAD stores this per object in GuiDocument.xml, so it survives the
        // round trip through either loader.
        let tint = platformColor(color ?? SIMD3(repeating: 0.72))
        let finish = style == .visualized ? stock : nil
        let roughness = finish?.roughness ?? (style == .visualized ? 0.5 : 0.45)
        let metallic: Float = finish.map { $0.isMetal ? 1 : 0 } ?? (style == .visualized ? 0 : 0.1)
        // Glass on the bench is the stock material's job: it keeps a
        // reflection at full strength over a surface that is otherwise seen
        // through, which the canvas's own shader would fade with the rest.
        let isBenchGlass = style == .visualized && finish?.isTransparent == true
        // Seen through in every style that draws surfaces: that is what the
        // thing is, or how the document shows it, not how it is lit.
        let seen = min(max(opacity ?? stock?.opacity ?? 1, 0), 1)
        // Only the near side of something seen through, whether that is
        // what it is made of or how the document shows it. Its far side,
        // drawn in whatever order the triangles come, streaks a curved
        // face. And the face it rests on another part by is a far side,
        // lying at the very depth of the face under it, so the two win by
        // turns across it: a disc of glass on a plate came out rayed, a
        // streak to each triangle of its foot. X-ray draws both sides, and
        // of them only what is nearest (see `CanvasScene.apply`).
        let nearSideOnly = isBenchGlass || (style != .xray && seen < 1)
        #if !os(visionOS)
        // X-ray's surface is drawn where its own depth is already, put there
        // by another shader: at the same depth, which of the two wins is down
        // to the last digit, and it comes out full of holes. So it is drawn a
        // hair nearer.
        let made = custom(
            "dimensionalSurface", modifier: style == .xray ? "dimensionalInFront" : nil, lit: true, palette: palette
        )
        if var material = made {
            material.emissiveColor = picked(palette)
            material.baseColor = .init(tint: tint)
            material.roughness = .init(scale: roughness)
            material.metallic = .init(scale: metallic)
            if style == .xray {
                material.blending = .transparent(opacity: 0.28)
            } else if seen < 1 {
                material.blending = .transparent(opacity: .init(scale: seen))
            }
            if let finish, finish.clearcoat > 0 {
                material.clearcoat = .init(scale: finish.clearcoat)
                material.clearcoatRoughness = .init(scale: finish.roughness)
            }
            // Both sides drawn, deliberately, closed solids included. RealityKit
            // lights a triangle seen from behind with its normal negated
            // (measured: a quad wound away from the camera with its normal
            // pointing away is lit exactly as one wound and pointing towards
            // it), and the tessellators emit winding and normals that agree, so
            // an open shell, or a solid the near plane cuts into, shades
            // correctly from either side. Culling would make those vanish from
            // behind, to save fragment work on the back of closed solids that
            // the canvas has not been short of.
            material.faceCulling = nearSideOnly ? .back : .none
            material.custom.value = parameters(highlight) + SIMD4(0, 0, Float(highlight.finishMode), highlight.fade)
            return material
        }
        #endif

        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: tint)
        material.roughness = .init(floatLiteral: roughness)
        material.metallic = .init(floatLiteral: metallic)
        // Only the near side of something seen through: its far side,
        // drawn in whatever order the triangles come, shows as blotches.
        material.faceCulling = nearSideOnly ? .back : .none
        if style == .xray {
            material.blending = .transparent(opacity: 0.28)
        } else if seen < 1 {
            material.blending = .transparent(opacity: .init(floatLiteral: seen))
        }
        if let finish, finish.clearcoat > 0 {
            material.clearcoat = .init(floatLiteral: finish.clearcoat)
            material.clearcoatRoughness = .init(floatLiteral: finish.roughness)
        }
        if highlight.objectSelected {
            material.emissiveColor = .init(color: platformColor(SIMD3(0.15, 0.5, 1)))
            material.emissiveIntensity = 0.6
        } else if highlight.fade > 0 {
            // Faded as the shader fades it: less lit, and more of the canvas.
            material.baseColor = .init(tint: platformColor((color ?? SIMD3(repeating: 0.72)) * (1 - highlight.fade)))
            material.emissiveColor = .init(color: platformColor(SIMD3(repeating: Float(palette.canvas))))
            material.emissiveIntensity = highlight.fade
        }
        return material
    }

    /// What the model stands on. In the visualized style, a matt floor a
    /// little lighter than the dark canvas behind it, so that a shadow
    /// shows; on the light canvas, light as it is. It goes over to the
    /// canvas's own color with distance from its middle, so that it has
    /// no edge and no horizon: all gone by `CanvasGrid.ends` times the
    /// model's radius, unless `fades` is false, as it is for what the
    /// parts reflect. Opaque even so, and the canvas's color by shining
    /// with it, because RealityKit casts no shadow onto a surface it
    /// blends. If the `grid` is shown it is ruled with it. In the other
    /// styles (`lit` false) there is no floor, only the grid's lines.
    ///
    /// The floor's mesh is `CanvasGrid.side` of the model's radii across,
    /// which is how the shader knows how far out it is.
    static func floor(
        palette: CanvasPalette = .dark, grid: CanvasGrid = CanvasGrid(span: 1), lit: Bool = true, fades: Bool = true
    ) -> RealityKit.Material {
        #if !os(visionOS)
        if var material = custom("dimensionalFloor", lit: lit, palette: palette, floor: true) {
            material.baseColor = .init(tint: platformColor(SIMD3(repeating: palette.floor)))
            material.custom.value = SIMD4(
                grid.step, grid.coming, lit ? (grid.isShown ? 1 : 0) : grid.reach, lit ? (fades ? 0 : 1) : 2
            )
            if !lit { material.blending = .transparent(opacity: .init(scale: 1)) }
            return material
        }
        #endif
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: platformColor(SIMD3(repeating: palette.floor)))
        material.roughness = 0.95
        material.metallic = 0.0
        return material
    }

    /// The visualized style's surroundings, drawn rather than photographed:
    /// for the studio, a dim room with a wide lamp overhead, a long strip
    /// lamp to one side and a narrow one opposite, a gray horizon and a
    /// dark floor (see `CanvasLighting` for the others).
    ///
    /// Drawn in floating point, with the lamps many times brighter than the
    /// walls. That contrast is what a reflection is: on a polished part the
    /// lamps show as crisp highlights and the horizon as a line across it,
    /// where an evenly bright room would only make it paler. A matt part
    /// averages the lot and is lit softly from above.
    static func studioEnvironment(for lighting: CanvasLighting) -> EnvironmentResource? {
        if let made = environments[lighting] { return made }
        guard let image = studioImage(for: lighting) else { return nil }
        let made = try? EnvironmentResource(equirectangular: image, options: .init(samplingQuality: .finest))
        environments[lighting] = made
        return made
    }

    private static var environments: [CanvasLighting: EnvironmentResource] = [:]
    private nonisolated(unsafe) static var images: [CanvasLighting: CGImage] = [:]
    private nonisolated static let imagesLock = NSLock()

    /// The picture the light comes from: all the way round, in linear
    /// light, the lamps many times brighter than the walls. From any
    /// thread: the canvas's ray tracing asks from its own.
    nonisolated static func studioImage(for lighting: CanvasLighting) -> CGImage? {
        imagesLock.lock()
        defer { imagesLock.unlock() }
        if let made = images[lighting] { return made }
        let width = 1024, height = 512
        guard let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB),
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 32, bytesPerRow: 0,
                  space: space,
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
                      | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              )
        else { return nil }
        func color(_ light: SIMD3<Float>) -> CGColor {
            CGColor(colorSpace: space, components: [CGFloat(light.x), CGFloat(light.y), CGFloat(light.z), 1])
                ?? CGColor(gray: CGFloat(min(light.y, 1)), alpha: 1)
        }
        // Top of the picture is straight up. Core Graphics counts from the
        // bottom, so the first stop is the floor.
        let room = lighting.room
        if let gradient = CGGradient(
            colorsSpace: space, colors: room.map { color($0.light) } as CFArray, locations: room.map(\.height)
        ) {
            context.drawLinearGradient(
                gradient, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: CGFloat(height)), options: []
            )
        }
        let w = CGFloat(width), h = CGFloat(height)
        for lamp in lighting.lamps {
            context.setFillColor(color(lamp.light))
            context.setShadow(offset: .zero, blur: lamp.soft, color: color(lamp.light * 0.5))
            // Twice where it reaches past the picture's edge, which is
            // the same way round as the other edge.
            for turn in [0, -1, 1] where turn == 0 || lamp.x + CGFloat(turn) < 1 && lamp.x + lamp.width + CGFloat(turn) > 0 {
                context.fill(CGRect(x: (lamp.x + CGFloat(turn)) * w, y: lamp.y * h, width: lamp.width * w, height: lamp.height * h))
            }
        }
        let made = context.makeImage()
        images[lighting] = made
        return made
    }

    /// What a sketch's lines close: a tint to see through and to click on,
    /// which warms when the sketch is selected.
    static func profile(selected: Bool) -> RealityKit.Material {
        let tint: SIMD3<Float> = selected ? SIMD3(0.95, 0.62, 0.12) : SIMD3(0.22, 0.42, 0.95)
        var material = UnlitMaterial(color: platformColor(tint))
        material.blending = .transparent(opacity: .init(floatLiteral: selected ? 0.42 : 0.2))
        material.faceCulling = .none
        return material
    }

    /// The gap between hatch lines and their thickness, in device pixels.
    static let hatchSpacing: Float = 10.5
    static let hatchLineWidth: Float = 2

    /// A face a section plane cut: flat color under diagonal lines drawn in
    /// screen space, so that they keep their spacing and their slant however
    /// far in the camera is and whichever way the cut faces — the way a
    /// drawing hatches a section. `viewport` is the canvas in device pixels;
    /// RealityKit tells a shader nothing of it.
    ///
    /// The cut through something seen through is seen through as far:
    /// `opacity` is the part's own, and the lines stay rather firmer than
    /// what is between them, so that it still reads as a cut.
    ///
    /// `faint` lines are a mid tone of the fill rather than nearly black:
    /// under a sketch being drawn, whose own lines are what is looked at
    /// and would otherwise be lost among them.
    static func hatch(
        color: SIMD3<Float>?, viewport: SIMD2<Float>, opacity: Float = 1, faint: Bool = false,
        palette: CanvasPalette = .dark
    ) -> RealityKit.Material {
        let fill = platformColor(color ?? SIMD3(repeating: 0.85))
        #if !os(visionOS)
        if var material = custom("dimensionalHatch", lit: false, palette: palette) {
            material.baseColor = .init(tint: fill)
            material.faceCulling = .none
            if opacity < 1 { material.blending = .transparent(opacity: .init(scale: opacity)) }
            // A faint line is told by its width's sign.
            material.custom.value = SIMD4(viewport.x, viewport.y, hatchSpacing, faint ? -hatchLineWidth : hatchLineWidth)
            return material
        }
        #endif
        var material = UnlitMaterial(color: fill)
        material.faceCulling = .none
        if opacity < 1 { material.blending = .transparent(opacity: .init(floatLiteral: opacity)) }
        return material
    }

    /// How far from a line in view each of its copies is drawn, as a part
    /// of half a canvas of `viewport` device pixels across and up: most of
    /// a pixel. There are three, evenly round the line itself (the shader
    /// puts them there, see `dimensionalNearer`), so that whichever way
    /// the line runs it is wider on both sides, a little over two pixels
    /// in all. A line a pixel wide comes out as dots (see
    /// `CanvasScene.apply`), and the dashes of the same line drawn through
    /// what hides it, a pixel wide, fall a pixel to one side of it as
    /// often as not; under a wider line they do not show beside it.
    static func reach(in viewport: SIMD2<Float>) -> SIMD2<Float> {
        SIMD2(repeating: 0.75 * 2) / simd_max(viewport, SIMD2(repeating: 1))
    }

    /// A line in view and the copies round it: how many times it is drawn.
    static let lineCopies = 4

    /// How far aside each of the further copies of a line that is picked
    /// is drawn in a wireframe, which make it wider than the lines round
    /// it: six, a pixel and a half and more from it, outside the three
    /// every line in view has. `dashed` is for its dashes where it is
    /// behind something, which have no such three and are a pixel wide: six
    /// nearer in, so that the dashes of a picked line are as much wider
    /// than other dashes as the line is than other lines.
    static func pickedSpreads(in viewport: SIMD2<Float>, dashed: Bool = false) -> [SIMD2<Float>] {
        ring(6, reach: dashed ? 1.1 : 1.75, from: .pi / 6, in: viewport)
    }

    /// The same for a picked stretch of an outline, where a curved face
    /// turns away from the eye: all to one side of it, the side its
    /// surface's normal is on, a pixel apart. A copy on the other side
    /// would be over the surface itself, which is nearer the eye there by
    /// much more than a line can be drawn nearer by, and be hidden; so
    /// that side's dashes would show beside the line where it is in view.
    /// How far, in the first of each, as a part of half the canvas's height.
    static func outwardSpreads(in viewport: SIMD2<Float>, dashed: Bool = false) -> [SIMD2<Float>] {
        (1...(dashed ? 2 : 3)).map { SIMD2(Float($0) * 2 / max(viewport.y, 1), 0) }
    }

    /// `count` places evenly round a line, `reach` device pixels from it,
    /// as parts of half a canvas of `viewport` pixels.
    private static func ring(_ count: Int, reach: Float, from start: Float, in viewport: SIMD2<Float>) -> [SIMD2<Float>] {
        (0..<count).map { index in
            let angle = start + Float(index) * 2 * .pi / Float(count)
            return SIMD2(cos(angle), sin(angle)) * reach * 2 / simd_max(viewport, SIMD2(repeating: 1))
        }
    }

    #if !os(visionOS)
    /// The color of what is picked, as a material carries it to the
    /// shaders: its glow, which a shader of ours sets itself and so has no
    /// other use for. The system's color for what is selected, which can
    /// change while the app is open, and a shader's own colors cannot.
    private static func picked(_ palette: CanvasPalette) -> CustomMaterial.EmissiveColor {
        .init(color: platformColor(palette.selection))
    }
    #endif

    /// A part's edges, or a wire's lines: unlit, in `white`, with the hovered
    /// and selected edges recolored.
    ///
    /// `dashedIn` a viewport, in device pixels, draws them dashed and through
    /// whatever is in front: the hidden edges of the styles that show them.
    ///
    /// `nearer` draws them a hair nearer the eye than they are, for where
    /// the faces they lie in are drawn as depth alone and would otherwise
    /// hide them by turns (see `dimensionalNearer`). `spread` then draws
    /// them that far to one side of where they are on screen, as a part of
    /// half the canvas across and up: a line is a pixel wide and cannot be
    /// made wider, so a wider one is the same line several times over, each
    /// a little aside. Dashed lines are drawn aside the same way, and not
    /// nearer (see `dimensionalAside`).
    ///
    /// `ring` is for lines drawn `lineCopies` times in the one draw (see
    /// `CanvasScene.draw(_:times:)`): the first where the line is and the
    /// rest evenly round it, that far from it (see `reach`). It takes the
    /// place of `spread`, and such lines are drawn nearer.
    ///
    /// `outward` is for a copy of an outline: aside by the first of
    /// `spread`, a part of half the canvas's height, to the side its
    /// surface's normal is on, whichever way that is on screen (see
    /// `outwardSpreads`).
    ///
    /// `highlight.objectSelected` draws them all as picked, in the color
    /// of what is; `onlyPicked` draws those that are and no others, for
    /// the copies that make a picked line wider than the rest (see
    /// `pickedSpreads`).
    static func lines(
        white: Float, highlight: Highlight, dashedIn viewport: SIMD2<Float>? = nil, tint: SIMD3<Float>? = nil,
        nearer: Bool = false, spread: SIMD2<Float> = .zero, ring: SIMD2<Float> = .zero, outward: Bool = false,
        overAll: Bool = false, onlyPicked: Bool = false, palette: CanvasPalette = .dark
    ) -> RealityKit.Material {
        let color = platformColor(tint ?? SIMD3(repeating: white))
        #if !os(visionOS)
        let aside = viewport != nil && spread != .zero
        let made = custom(
            "dimensionalLines", modifier: nearer ? "dimensionalNearer" : aside ? "dimensionalAside" : nil, lit: false,
            palette: palette
        )
        if var material = made {
            material.baseColor = .init(tint: color)
            material.emissiveColor = picked(palette)
            material.faceCulling = .none
            // The hovered number, how they are drawn, and two more that
            // go by that: how far aside, or for dashes the canvas's height
            // and half of how far aside, the other half where the number
            // would be (see the shader).
            var state = parameters(highlight)
            state.y = (highlight.objectSelected ? 1 : 0) + (onlyPicked ? 2 : 0) + (viewport != nil ? 4 : 0)
                + (outward ? 8 : 0) + (nearer && ring != .zero ? 16 : 0)
            if let viewport {
                state.x = spread.x
                state.z = viewport.y
                state.w = spread.y
                material.readsDepth = false
                material.writesDepth = false
            } else if nearer {
                state.z = ring != .zero ? ring.x : spread.x
                state.w = ring != .zero ? ring.y : spread.y
            }
            // Drawn whatever is in front of them, undashed.
            if overAll {
                material.readsDepth = false
                material.writesDepth = false
            }
            material.custom.value = state
            return material
        }
        #endif
        var material = UnlitMaterial(color: color)
        material.faceCulling = .none
        if overAll {
            material.readsDepth = false
            material.writesDepth = false
        }
        if viewport != nil {
            // No shader to dash them with: fainter instead.
            material.readsDepth = false
            material.writesDepth = false
            material.blending = .transparent(opacity: 0.3)
        }
        return material
    }

    /// Unlit, because a line or a point has no meaningful surface normal.
    ///
    /// Dark over a shaded surface, and over the empty canvas whatever
    /// stands out from it: shaded draws edges on top of lit geometry, where
    /// near-black reads as a drawn line, while wireframe and X-ray have
    /// little or nothing behind them but the background — where, when that
    /// is dark, the same color would be invisible.
    static func lineWhite(
        for style: Viewpoint.DrawStyle, overBackground: Bool = false, palette: CanvasPalette = .dark
    ) -> Float {
        ((style == .shaded || style == .visualized) && !overBackground) ? palette.edge : palette.line
    }

    /// The custom parameter both shaders read: the hovered id, then the
    /// whole-object flag. The hovered id is never zero when it means
    /// something — FreeCAD numbers from one — so zero is "none".
    private static func parameters(_ highlight: Highlight) -> SIMD4<Float> {
        SIMD4(Float(highlight.hovered), highlight.objectSelected ? 1 : 0, 0, 0)
    }

    static func platformColor(_ rgb: SIMD3<Float>) -> PlatformColor {
        PlatformColor(red: CGFloat(rgb.x), green: CGFloat(rgb.y), blue: CGFloat(rgb.z), alpha: 1)
    }

    /// The two surface shaders, with RealityKit's entry points declared by
    /// hand (see the type's comment). Each declaration matches the published
    /// one in name and signature, which is all the linker matches on;
    /// `surface_parameters` is, as published, a reference to RealityKit's own
    /// per-fragment data, and nothing else is read from it.
    ///
    /// UV1 holds (id, selected): the face or edge number and 1 when it is
    /// selected. Selection is in the vertices rather than a parameter because
    /// any number of faces may be selected; the hovered one is a parameter
    /// because it changes with every pointer move.
    /// What marks where a part is past its yield: stripes this many of the
    /// canvas's pixels wide, in this red and in white.
    nonisolated static let yieldStripe = 7
    nonisolated static let yieldRed = SIMD3<Float>(0.93, 0.02, 0.04)
    /// How far to each side of where the most stressed tenth of the parts
    /// begins its ring is drawn, in pixels.
    nonisolated static let highestRing: Float = 1.25

    /// The floor's library: what every shader here begins with, and the
    /// floor's own.
    private nonisolated static func floorSource(_ palette: CanvasPalette) -> String {
        let whole = shaderSource(palette)
        let head = whole.range(of: "    constant half3 finishColors").map { String(whole[..<$0.lowerBound]) } ?? whole
        return head + """

    // The floor and the grid on it. The custom parameter is (the grid's
    // step, how far the lines half way between have come in, whether the
    // grid is shown or, for the lines alone, how far they reach in the
    // model's radii, and 0 for the visualized style's floor, 1 for that
    // floor where it does not fade, 2 for the grid's lines alone).
    //
    // The lines of one step, `width` device pixels wide whatever the
    // view, and gone where the step is down to a few pixels.
    static float floorLines(float2 p, float cell, float2 wide, float width) {
        float2 off = abs(fract(p / cell + 0.5) - 0.5) * cell / max(wide, float2(1e-9));
        float2 on = clamp(0.5 + width * 0.5 - off, 0.0, 1.0);
        float broad = max(wide.x, wide.y);
        return max(on.x, on.y) * (1.0 - smoothstep(cell * 0.06, cell * 0.25, broad));
    }

    // Three steps of lines, each ten of the one before: the finest still
    // coming in, the middle ones getting strong as it does, and the
    // strong ones (see `CanvasGrid`), as thin as `PlaneGrid`'s light
    // lines and its strong ones.
    static float floorGrid(float2 p, float step, float coming, float2 wide) {
        float light = \(CanvasGrid.light);
        float thin = \(CanvasGrid.thinLine), thick = \(CanvasGrid.thickLine);
        return max(
            floorLines(p, step, wide, thin) * light * coming,
            max(
                floorLines(p, step * 10.0, wide, mix(thin, thick, coming)) * mix(light, 1.0, coming),
                floorLines(p, step * 100.0, wide, thick)
            )
        );
    }

    // The other styles' grid, as `PlaneGrid` draws it: at its step, the
    // lines still coming in; at twice it, light ones; at four times,
    // those getting strong as they come; and at eight, the strong ones.
    // Its opacity, as the canvas would lay it over its own color.
    static float planeGrid(float2 p, float step, float coming, float2 wide) {
        float light = \(PlaneGrid.lightOpacity), strong = \(PlaneGrid.strongOpacity);
        float thin = \(CanvasGrid.thinLine), thick = \(CanvasGrid.thickLine);
        return max(
            max(floorLines(p, step, wide, thin) * light * coming, floorLines(p, step * 2.0, wide, thin) * light),
            max(
                floorLines(p, step * 4.0, wide, mix(thin, thick, coming)) * mix(light, strong, coming),
                floorLines(p, step * 8.0, wide, thick) * strong
            )
        );
    }

    [[visible]]
    void dimensionalFloor(realitykit::surface_parameters params) {
        thread auto &data = params.data;
        float4 p = rk::custom_parameter(data);
        float2 at = rk::world_position(data).xy;
        float out = distance(rk::uv0(data), float2(0.5)) * \(CanvasGrid.side);
        half3 base = half3(rkm::base_color_tint(rk::material_constants(data)));
        bool dark = base.x < 0.5h;
        if (p.w > 1.5) {
            // Fading as `PlaneGrid` does, by the square of how far out.
            float near = clamp(1.0 - out / max(p.z, 1e-6) - 0.0625, 0.0, 1.0);
            float cover = planeGrid(at, p.x, p.y, fwidth(at)) * near * near;
            // The canvas lays its lines over its color as it is stored,
            // and this is laid over in linear light: the opacity that
            // comes to the same color.
            float canvasLinear = float(canvasColor.x);
            float canvasStored = pow(canvasLinear, 1.0 / 2.2);
            float inkStored = dark ? 1.0 : \(CanvasPalette.lightInk);
            float inkLinear = pow(inkStored, 2.2);
            float wanted = pow(mix(canvasStored, inkStored, cover), 2.2);
            rk::set_base_color(half3(0.0h), data);
            rk::set_emissive_color(half3(half(inkLinear)), data);
            rk::set_opacity(half(clamp((wanted - canvasLinear) / (inkLinear - canvasLinear), 0.0, 1.0)), data);
            return;
        }
        half on = p.z > 0.5 ? half(floorGrid(at, p.x, p.y, fwidth(at))) : 0.0h;
        half fade = p.w > 0.5 ? 1.0h : half(1.0 - smoothstep(\(CanvasGrid.begins), \(CanvasGrid.ends), out));
        half3 ruled = dark ? mix(base, half3(1.0h), \(CanvasGrid.lineLight)h) : mix(base, half3(0.0h), \(CanvasGrid.lineDark)h);
        base = mix(base, ruled, on);
        rk::set_base_color(base * fade, data);
        rk::set_emissive_color(canvasColor * (1.0h - fade), data);
        rk::set_roughness(0.95h, data);
        rk::set_specular(0.5h * fade, data);
        rk::set_metallic(0.0h, data);
    }

    """
    }

    private nonisolated static func shaderSource(_ palette: CanvasPalette) -> String {
        let hoverColor = palette.hover
        // In the shader's linear light, as a tint's color is turned into.
        let canvasLevel = pow(palette.canvas, 2.2)
        return """
    #include <metal_stdlib>
    using namespace metal;

    namespace realitykit {
    namespace material {
    struct material_constants_t;
    namespace api {
    [[visible]] float3 base_color_tint(thread material_constants_t &data);
    [[visible]] float roughness_scale(thread material_constants_t &data);
    [[visible]] float metallic_scale(thread material_constants_t &data);
    [[visible]] float opacity_scale(thread material_constants_t &data);
    [[visible]] float3 emissive_color(thread material_constants_t &data);
    }
    }
    namespace surface {
    struct surface_data_t;
    namespace api {
    [[visible]] thread material::material_constants_t &material_constants(thread surface_data_t &data);
    [[visible]] float4 custom_parameter(thread surface_data_t &data);
    [[visible]] float2 uv0(thread surface_data_t &data);
    [[visible]] float2 uv1(thread surface_data_t &data);
    [[visible]] float4x4 world_to_view(thread surface_data_t &data);
    [[visible]] float4x4 view_to_projection(thread surface_data_t &data);
    [[visible]] float3 world_position(thread surface_data_t &data);
    [[visible]] float4 screen_position(thread surface_data_t &data);
    [[visible]] void set_base_color(half3 value, thread surface_data_t &data);
    [[visible]] void set_emissive_color(half3 value, thread surface_data_t &data);
    [[visible]] void set_roughness(half value, thread surface_data_t &data);
    [[visible]] void set_metallic(half value, thread surface_data_t &data);
    [[visible]] void set_specular(half value, thread surface_data_t &data);
    [[visible]] void set_opacity(half value, thread surface_data_t &data);
    }
    }
    struct surface_parameters {
        thread surface::surface_data_t &data;
    };
    namespace geometry_modifier {
    struct geometry_data_t;
    namespace api {
    [[visible]] float4x4 model_to_view(thread geometry_data_t &data);
    [[visible]] float4x4 view_to_projection(thread geometry_data_t &data);
    [[visible]] float3 position(thread geometry_data_t &data);
    [[visible]] float3 normal(thread geometry_data_t &data);
    [[visible]] float4 custom_parameter(thread geometry_data_t &data);
    [[visible]] uint instance_id(thread geometry_data_t &data);
    [[visible]] void set_model_position_offset(float3 value, thread geometry_data_t &data);
    }
    }
    struct geometry_parameters {
        thread geometry_modifier::geometry_data_t &data;
    };
    }

    namespace rk = realitykit::surface::api;
    namespace rkm = realitykit::material::api;

    constant half3 hoverColor = half3(\(hoverColor.x)h, \(hoverColor.y)h, \(hoverColor.z)h);
    constant half3 canvasColor = half3(\(canvasLevel)h);

    constant half3 finishColors[\(finishPalette.count)] = {
    \(finishPalette.map { "    half3(\($0.x)h, \($0.y)h, \($0.z)h)" }.joined(separator: ",\n"))
    };

    constant half3 warmthColors[\(ThermalAnalysis.ramp.count)] = {
    \(ThermalAnalysis.ramp.map { "    half3(\($0.x)h, \($0.y)h, \($0.z)h)" }.joined(separator: ",\n"))
    };

    // The color of a temperature, from 0 for the coolest to 1 for the
    // warmest; gray below that, for where nothing says.
    static half3 warmthColor(float shade) {
        if (shade < -0.25) { return half3(0.42h); }
        float along = clamp(shade, 0.0, 1.0) * \(ThermalAnalysis.ramp.count - 1).0;
        int low = min(int(along), \(ThermalAnalysis.ramp.count - 2));
        return mix(warmthColors[low], warmthColors[low + 1], half(along - float(low)));
    }

    static bool isHovered(float2 tag, float4 state) {
        return state.x >= 0.5 && abs(tag.x - state.x) < 0.5;
    }

    [[visible]]
    void dimensionalSurface(realitykit::surface_parameters params) {
        thread auto &data = params.data;
        thread auto &constants = rk::material_constants(data);
        float2 tag = rk::uv1(data);
        float4 state = rk::custom_parameter(data);

        half3 base = half3(rkm::base_color_tint(constants));
        half3 glow = half3(0.0h);
        // What is picked is in the system's color, which is not known
        // when this is compiled and can change while the app is open: it
        // comes as the material's own glow, which is otherwise not used
        // (see `CanvasMaterials.picked`).
        half3 selectionColor = half3(rkm::emissive_color(constants));
        // The pointer wins over the selection, as in FreeCAD: what a click
        // would pick is the thing worth showing.
        if (isHovered(tag, state)) {
            base = mix(base, hoverColor, 0.7h);
            glow = hoverColor * 0.25h;
        } else if (tag.y > 0.5) {
            base = mix(base, selectionColor, 0.75h);
            glow = selectionColor * 0.2h;
        } else if (state.y > 0.5) {
            glow = half3(0.09h, 0.3h, 0.6h);
        }
        half roughness = half(rkm::roughness_scale(constants));
        half metallic = half(rkm::metallic_scale(constants));
        // A plastic or a ceramic reflects a few parts in a hundred of what
        // is in front of it; left unset, it reflects nothing and a polished
        // black part is a hole.
        half specular = 0.5h;
        half opacity = half(rkm::opacity_scale(constants));

        // The face's finish, written into its vertices: how rough it is,
        // offset by one so that nothing is zero, and its coating's number
        // with its place in the legend above that.
        float2 finish = rk::uv0(data);
        int packed = int(finish.y + 0.5);
        int coating = packed % 8;
        int legend = packed / 8;
        bool plain = !isHovered(tag, state) && tag.y <= 0.5;
        if (state.z > 1.5) {
            // Colored by finish: the finished faces stand out of a gray part.
            if (plain) {
                base = legend > 0 ? finishColors[(legend - 1) % \(finishPalette.count)] : half3(0.42h);
            }
            roughness = 0.6h;
            metallic = 0.0h;
            opacity = 1.0h;
        } else if (finish.y < -0.5) {
            // Drawn by its temperature, whatever it is made of.
            // Half of it lit and half its own light, so that a color in
            // shadow is still the color the legend shows.
            if (plain) {
                half3 warm = warmthColor(finish.x);
                base = warm * 0.5h;
                glow += warm * 0.5h;
                // Past what its material yields at (its stress as a part of
                // the yield, below the -1: see `surfaceVertices`): red and
                // white stripes, which are no color of the scale and are
                // not lit, so that they read the same wherever they fall.
                // The most stressed tenth of the parts (the stress over
                // where that tenth begins, below the -1 in the tag): a
                // little lighter within.
                bool rings = tag.y < -0.5;
                float highest = -1.0 - tag.y;
                if (rings && highest >= 1.0) { glow += half3(0.1h); }
                if (finish.y < -2.0) {
                    float2 at = rk::screen_position(data).xy;
                    bool red = fmod(at.x + at.y, \(yieldStripe * 2).0) < \(yieldStripe).0;
                    base = half3(0.0h);
                    glow = red ? half3(\(yieldRed.x)h, \(yieldRed.y)h, \(yieldRed.z)h) : half3(1.0h);
                }
                // And ringed in white where it begins, a few pixels wide
                // however steeply the stress climbs there, over the
                // stripes too: unlit, as they are.
                if (rings) {
                    float across = fwidth(highest);
                    if (across > 0.0 && abs(highest - 1.0) < across * \(highestRing)) {
                        base = half3(0.0h);
                        glow = half3(1.0h);
                    }
                }
            }
            roughness = 0.7h;
            metallic = 0.0h;
        } else if (state.z > 0.5) {
            if (finish.x > 0.5) { roughness = half(finish.x - 1.0); }
            if (coating == 1 || coating == 4) {
                // A mirror, or a high reflector: metal to look at, and
                // nothing shows through it.
                metallic = 1.0h;
                if (plain) { base = coating == 1 ? half3(0.93h, 0.94h, 0.96h) : half3(0.96h, 0.90h, 0.80h); }
                opacity = 1.0h;
            } else if (coating == 2) {
                // Anti-reflection: the reflection all but goes, and what is
                // left of it is the coating's faint violet.
                specular = 0.06h;
                if (plain) { base = mix(base, half3(0.45h, 0.30h, 0.75h), 0.14h); }
            } else if (coating == 3) {
                // A beamsplitter: half a mirror.
                metallic = 0.55h;
                opacity = max(opacity, 0.6h);
            }
        }
        // Faded back behind a sketch being edited: lit less and shining
        // with the canvas's own color more, so that it goes towards the
        // ground it lies on, light or dark, and keeps its shape. What is
        // picked or under the pointer stays as it is.
        half fade = half(clamp(state.w, 0.0, 1.0));
        if (plain && fade > 0.0h) {
            base *= 1.0h - fade;
            glow = glow * (1.0h - fade) + canvasColor * fade;
            specular *= 1.0h - fade;
        }
        // What is lit on something seen through is less seen through: at
        // X-ray's own opacity its color is all but lost on a light canvas.
        if (!plain) {
            opacity = max(opacity, 0.65h);
        } else if (state.y > 0.5) {
            opacity = max(opacity, 0.45h);
        }
        rk::set_base_color(base, data);
        rk::set_emissive_color(glow, data);
        rk::set_roughness(roughness, data);
        rk::set_specular(specular, data);
        rk::set_metallic(metallic, data);
        rk::set_opacity(opacity, data);
    }

    // A line drawn in view lies in the faces it is an edge of, at the very
    // depth the faces were drawn at, and whether it or the face wins there
    // is down to the last digit: it comes out broken, or not at all where
    // it runs across a face. So it is drawn a little nearer the eye than it
    // is, along the line of sight, which leaves it where it was on screen:
    // by about what a pixel and a half of the canvas is across, at its
    // depth. Anything thinner than that hides no line behind it.
    // How far aside a copy of a line is drawn, as a part of half the
    // canvas across and up. As it is given; or, for an outline (8 in how
    // the lines are drawn), the first of it, a part of half the canvas's
    // height, to the side its surface's normal is on as that is seen.
    // The canvas is as much wider than high as the projection says.
    static float2 dimensionalSpread(float2 aside, int how, float3 normal, float4x4 projection) {
        if ((how & 8) == 0) {
            return aside;
        }
        float across = length(normal.xy);
        if (across < 1e-6) {
            return float2(0.0);
        }
        float2 side = normal.xy / across * aside.x;
        return float2(side.x * abs(projection[0][0]) / max(abs(projection[1][1]), 1e-9), side.y);
    }

    [[visible]]
    void dimensionalNearer(realitykit::geometry_parameters params) {
        thread auto &data = params.data;
        float4x4 toView = realitykit::geometry_modifier::api::model_to_view(data);
        float4x4 projection = realitykit::geometry_modifier::api::view_to_projection(data);
        float3 seen = (toView * float4(realitykit::geometry_modifier::api::position(data), 1.0)).xyz;
        float4 state = realitykit::geometry_modifier::api::custom_parameter(data);
        int how = int(state.y + 0.5);
        float amount = 0.003 / max(abs(projection[1][1]), 1e-9);
        // A copy that makes a picked line wider is further aside than the
        // others, where a face the line lies in, seen aslant, is that
        // much nearer the eye than the line: four times as near.
        if ((how & 2) != 0) {
            amount *= 4.0;
        }
        // Seen in parallel, straight towards the eye; in perspective,
        // along the ray to it.
        bool parallel = projection[3][3] > 0.5;
        float3 step = parallel ? float3(0.0, 0.0, amount) : -seen * amount;
        float3x3 turn = float3x3(toView[0].xyz, toView[1].xyz, toView[2].xyz);
        // And a little to one side on screen, where it is one of the
        // copies that make a line wider (see `lines(spread:)`): the custom
        // parameter's last two are how far, as a part of half the canvas.
        float2 aside = state.zw;
        // Or, of lines drawn several times in the one draw (16 in how
        // the lines are drawn), how far from the line its copies are:
        // the first time it is drawn where it is, and the three after
        // that evenly round it (see `lines(ring:)`).
        if ((how & 16) != 0) {
            uint copy = realitykit::geometry_modifier::api::instance_id(data);
            float angle = 1.5707963 + float(copy) * 2.0943951;
            aside = copy == 0 ? float2(0.0) : float2(cos(angle), sin(angle)) * state.zw;
        }
        step.xy += dimensionalSpread(aside, how, turn * realitykit::geometry_modifier::api::normal(data), projection)
            * (parallel ? 1.0 : -seen.z)
            / float2(max(abs(projection[0][0]), 1e-9), max(abs(projection[1][1]), 1e-9));
        float scale = max(dot(turn[0], turn[0]), 1e-12);
        realitykit::geometry_modifier::api::set_model_position_offset(transpose(turn) * step / scale, data);
    }

    // X-ray's surfaces, nearer the eye than the depth they are tested
    // against by a third of what the lines are.
    [[visible]]
    void dimensionalInFront(realitykit::geometry_parameters params) {
        thread auto &data = params.data;
        float4x4 toView = realitykit::geometry_modifier::api::model_to_view(data);
        float4x4 projection = realitykit::geometry_modifier::api::view_to_projection(data);
        float3 seen = (toView * float4(realitykit::geometry_modifier::api::position(data), 1.0)).xyz;
        float amount = 0.001 / max(abs(projection[1][1]), 1e-9);
        float3 step = projection[3][3] > 0.5 ? float3(0.0, 0.0, amount) : -seen * amount;
        float3x3 turn = float3x3(toView[0].xyz, toView[1].xyz, toView[2].xyz);
        float scale = max(dot(turn[0], turn[0]), 1e-12);
        realitykit::geometry_modifier::api::set_model_position_offset(transpose(turn) * step / scale, data);
    }

    // The dashes of a line behind something, which are not
    // drawn nearer: only aside, where they are a copy that makes the
    // dashes of a line that is picked wider. Theirs is the custom
    // parameter's first and last (see `lines(spread:)`).
    [[visible]]
    void dimensionalAside(realitykit::geometry_parameters params) {
        thread auto &data = params.data;
        float4x4 toView = realitykit::geometry_modifier::api::model_to_view(data);
        float4x4 projection = realitykit::geometry_modifier::api::view_to_projection(data);
        float3 seen = (toView * float4(realitykit::geometry_modifier::api::position(data), 1.0)).xyz;
        bool parallel = projection[3][3] > 0.5;
        float4 state = realitykit::geometry_modifier::api::custom_parameter(data);
        float3x3 turn = float3x3(toView[0].xyz, toView[1].xyz, toView[2].xyz);
        float3 step = float3(0.0);
        step.xy = dimensionalSpread(
            state.xw, int(state.y + 0.5), turn * realitykit::geometry_modifier::api::normal(data), projection
        ) * (parallel ? 1.0 : -seen.z)
            / float2(max(abs(projection[0][0]), 1e-9), max(abs(projection[1][1]), 1e-9));
        float scale = max(dot(turn[0], turn[0]), 1e-12);
        realitykit::geometry_modifier::api::set_model_position_offset(transpose(turn) * step / scale, data);
    }

    // The custom parameter's second says how the lines are drawn, added
    // up: 1 all of them as picked, the whole thing being; 2 only those
    // that are picked, for the copies that make such a line wider; 4
    // dashed; 8 a copy aside to the side of its surface's normal (see
    // `dimensionalSpread`); 16 drawn several times in the one draw, each
    // after the first aside (see `dimensionalNearer`). A vertex's tag says of its own line, in its second: 1 picked,
    // 2 round the face under the pointer in wireframe, 3 both.
    [[visible]]
    void dimensionalLines(realitykit::surface_parameters params) {
        thread auto &data = params.data;
        float2 tag = rk::uv1(data);
        float4 state = rk::custom_parameter(data);
        int how = int(state.y + 0.5);
        bool dashed = (how & 4) != 0;
        half3 color = half3(rkm::base_color_tint(rk::material_constants(data)));
        // Dashed: state.z is the canvas's height in pixels. The distance
        // along the edge is turned into pixels, so that a dash is as long
        // on screen near as far. Measured on screen already, it comes as
        // that distance times the depth, and the depth, to be divided here
        // (see `CanvasScene.measureOnScreen`); not yet, it is the model's,
        // and is scaled by the depth of this fragment.
        if (dashed) {
            float4x4 projection = rk::view_to_projection(data);
            float2 along = rk::uv0(data);
            float run;
            if (along.y > 0.0) {
                run = along.x / along.y;
            } else {
                float4 clip = projection * (rk::world_to_view(data) * float4(rk::world_position(data), 1.0));
                run = along.x / max(abs(clip.w), 1e-6);
            }
            if (fract(run * abs(projection[1][1]) * state.z * 0.5 / 14.0) > 0.5) {
                discard_fragment();
            }
        }
        // Dashes have no number under the pointer to go by: where it
        // would be is how far aside they are.
        bool pointed = (!dashed && isHovered(tag, state)) || tag.y > 1.5;
        bool picked = (how & 1) != 0 || (tag.y > 0.5 && tag.y < 1.5) || tag.y > 2.5;
        if ((how & 2) != 0 && !picked) {
            discard_fragment();
        }
        // The pointer wins over the selection, as on a surface.
        if (pointed) {
            color = hoverColor;
        } else if (picked) {
            color = half3(rkm::emissive_color(rk::material_constants(data)));
        }
        // Unlit: the emissive color is the color.
        rk::set_emissive_color(color, data);
    }

    // The custom parameter is (viewport width, height, line spacing, line
    // width), all in device pixels; a width below zero is a faint line. The fragment is taken to the screen and
    // striped along x + y, which is a line at 45 degrees there whatever the
    // face's own direction. The stripes are counted from where the world's
    // origin falls on screen rather than from a corner of the canvas, so
    // that they stay on the part when the view pans or the window resizes.
    [[visible]]
    void dimensionalHatch(realitykit::surface_parameters params) {
        thread auto &data = params.data;
        float4 p = rk::custom_parameter(data);
        float4x4 toClip = rk::view_to_projection(data) * rk::world_to_view(data);

        float4 clip = toClip * float4(rk::world_position(data), 1.0);
        float2 pixel = (clip.xy / clip.w * 0.5 + 0.5) * p.xy;
        float4 anchorClip = toClip * float4(0.0, 0.0, 0.0, 1.0);
        float2 anchor = anchorClip.w > 1e-5 ? (anchorClip.xy / anchorClip.w * 0.5 + 0.5) * p.xy : float2(0.0);
        float2 delta = pixel - anchor;

        // x + y grows by spacing * sqrt(2) from one line to the next.
        float gap = max(p.z, 1.0);
        float phase = fract((delta.x + delta.y) / (gap * 1.41421356));
        float distance = min(phase, 1.0 - phase) * gap;
        float halfWidth = max(abs(p.w), 0.5) * 0.5;
        float line = 1.0 - smoothstep(halfWidth - 0.5, halfWidth + 0.5, distance);

        half3 fill = half3(rkm::base_color_tint(rk::material_constants(data)));
        rk::set_emissive_color(mix(fill, fill * (p.w < 0.0 ? 0.62h : 0.12h), half(line)), data);
        // As clear as the part it cuts, the lines less so.
        half opacity = half(rkm::opacity_scale(rk::material_constants(data)));
        rk::set_opacity(mix(opacity, max(opacity, 0.6h), half(line)), data);
    }
    """
    }
}

/// How the visualized style's model is lit: the room round it, the lamps
/// in the room and the sun, which is what casts the sharp shadows.
///
/// Fixed in the world, as the studio always was, and placed by where it
/// is seen from the view a document opens in: "upper left" is the upper
/// left of that view. Or, by View ▸ Turn Model in Fixed Lighting, fixed
/// where the eye is as it goes round (`turnsModel`).
enum CanvasLighting: String, CaseIterable, Identifiable, Sendable {
    /// A dim room with white lamps: what there was before there was a
    /// choice.
    case studio
    /// A dark room with a blue lamp high to the left and a red one high
    /// to the right.
    case duotone
    /// One hard warm light from high in front, and next to nothing else.
    case spotlight
    /// A low orange sun under a sky going from orange to deep blue.
    case sunset

    var id: String { rawValue }

    var title: String {
        switch self {
        case .studio: "Studio"
        case .duotone: "Blue & Red"
        case .spotlight: "Spotlight"
        case .sunset: "Sunset"
        }
    }

    var symbolName: String {
        switch self {
        case .studio: "light.panel"
        case .duotone: "circle.lefthalf.filled"
        case .spotlight: "flashlight.on.fill"
        case .sunset: "sunset"
        }
    }

    /// Where the choice is kept.
    static let preference = "canvasLighting"

    /// The choice as it stands.
    static var current: CanvasLighting {
        UserDefaults.standard.string(forKey: preference).flatMap(CanvasLighting.init(rawValue:)) ?? .studio
    }

    /// Where it is kept whether the lighting stays where the eye is, so
    /// that turning the view turns the model in it as on a turntable,
    /// rather than standing fixed in the world for the eye to go round.
    static let turnsModelPreference = "canvasLightingTurnsModel"

    /// Whether it does, as it stands: off until it is turned on.
    static var turnsModel: Bool {
        UserDefaults.standard.bool(forKey: turnsModelPreference)
    }

    /// How far about the document's Z the lighting is turned from where
    /// it stands in the world, for a view of `azimuth` (see
    /// `Viewpoint.lightingTurn`): none for the view a document opens in,
    /// where "upper left" was said of, and as far as the view has gone
    /// round from that, so the lamps keep their places on screen and the
    /// model turns under them. Only the turn about Z, as a turntable's:
    /// looking down or up the floor stays under the model and the sun
    /// above it.
    static func turn(azimuth: Float, turnsModel: Bool) -> Float {
        turnsModel ? azimuth - ViewPreset.isometric.azimuth : 0
    }

    /// The way to something that is `right` of, `up` from and `back`
    /// towards the eye from the model, as the view a document opens in
    /// sees it (`ViewPreset.isometric`).
    static func toward(right: Float, up: Float, back: Float) -> SIMD3<Float> {
        let behind = simd_normalize(SIMD3<Float>(1, -1, 1))
        let across = simd_normalize(SIMD3<Float>(1, 1, 0))
        let above = simd_cross(behind, across)
        return simd_normalize(across * right + above * up + behind * back)
    }

    /// The room's light at each height of its picture, from the floor at
    /// 0 to straight up at 1.
    var room: [(height: CGFloat, light: SIMD3<Float>)] {
        func gray(_ level: Float) -> SIMD3<Float> { SIMD3(repeating: level) }
        switch self {
        case .studio:
            // The horizon is a band a little brighter than the wall above it.
            return [
                (0, gray(0.02)), (0.44, gray(0.05)), (0.495, gray(0.16)), (0.52, gray(0.34)), (0.56, gray(0.2)),
                (0.8, gray(0.3)), (1, gray(0.45)),
            ]
        case .duotone:
            return [
                (0, gray(0.004)), (0.45, gray(0.008)), (0.5, SIMD3(0.03, 0.02, 0.04)), (0.56, gray(0.012)),
                (1, SIMD3(0.015, 0.015, 0.025)),
            ]
        case .spotlight:
            return [(0, gray(0.002)), (0.48, gray(0.004)), (0.52, gray(0.012)), (0.6, gray(0.006)), (1, gray(0.01))]
        case .sunset:
            return [
                (0, SIMD3(0.012, 0.008, 0.01)), (0.47, SIMD3(0.08, 0.04, 0.03)), (0.5, SIMD3(1.1, 0.42, 0.1)),
                (0.56, SIMD3(0.5, 0.2, 0.12)), (0.7, SIMD3(0.1, 0.06, 0.12)), (1, SIMD3(0.012, 0.02, 0.06)),
            ]
        }
    }

    /// A lamp: a rectangle of the room's picture, by fractions of it from
    /// its left and its bottom, as bright as `light`, with an edge as
    /// soft as `soft`.
    struct Lamp {
        var x: CGFloat
        var y: CGFloat
        var width: CGFloat
        var height: CGFloat
        var light: SIMD3<Float>
        var soft: CGFloat

        init(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, light: SIMD3<Float>, soft: CGFloat) {
            (self.x, self.y, self.width, self.height, self.light, self.soft) = (x, y, width, height, light, soft)
        }

        /// One of that size whose middle is `toward` from the model.
        init(toward: SIMD3<Float>, width: CGFloat, height: CGFloat, light: SIMD3<Float>, soft: CGFloat) {
            // The picture's middle column is +Y, and it turns towards +X
            // to the right (see the ray tracer's `studio`).
            let around = CGFloat(atan2(toward.x, toward.y) / (2 * .pi) + 0.5)
            let down = CGFloat(acos(min(max(toward.z, -1), 1)) / .pi)
            self.init(
                x: around - width / 2, y: 1 - down - height / 2, width: width, height: height, light: light, soft: soft
            )
        }
    }

    var lamps: [Lamp] {
        func gray(_ level: Float) -> SIMD3<Float> { SIMD3(repeating: level) }
        switch self {
        case .studio:
            return [
                // The key: a wide soft box high in front and to the left.
                Lamp(x: 0.10, y: 0.70, width: 0.22, height: 0.16, light: gray(6), soft: 24),
                // A long strip at eye height to the right, which is the
                // line that runs down a cylinder.
                Lamp(x: 0.56, y: 0.57, width: 0.05, height: 0.26, light: gray(9), soft: 8),
                // A narrow rim lamp behind.
                Lamp(x: 0.82, y: 0.66, width: 0.10, height: 0.07, light: gray(5), soft: 10),
                // The ceiling's own panel, straight up, which lights the tops.
                Lamp(x: 0, y: 0.93, width: 1, height: 0.07, light: gray(1.1), soft: 30),
            ]
        case .duotone:
            return [
                Lamp(
                    toward: Self.toward(right: -0.85, up: 0.7, back: 0.45), width: 0.17, height: 0.2,
                    light: SIMD3(0.1, 0.32, 1) * 16, soft: 22
                ),
                Lamp(
                    toward: Self.toward(right: 0.9, up: 0.6, back: 0.3), width: 0.15, height: 0.2,
                    light: SIMD3(1, 0.09, 0.06) * 16, soft: 22
                ),
                // A thin white line behind, to draw the far edges.
                Lamp(toward: Self.toward(right: 0, up: 0.45, back: -1), width: 0.2, height: 0.015, light: gray(3), soft: 6),
            ]
        case .spotlight:
            return [
                Lamp(
                    toward: Self.toward(right: 0.8, up: 0.4, back: -0.8), width: 0.05, height: 0.14,
                    light: SIMD3(0.5, 0.7, 1) * 5, soft: 8
                ),
            ]
        case .sunset:
            return [
                // The glow round the sun.
                Lamp(
                    toward: Self.toward(right: 0.9, up: 0.32, back: 0.15), width: 0.14, height: 0.09,
                    light: SIMD3(1, 0.5, 0.18) * 9, soft: 26
                ),
            ]
        }
    }

    /// Towards the sun; its color; and how brightly it lights a surface
    /// that faces it, against the room's walls at a few tenths.
    var sun: (toward: SIMD3<Float>, color: SIMD3<Float>, strength: Float) {
        switch self {
        case .studio:
            // From above, to the left of and a little behind the usual view.
            (simd_normalize(SIMD3(-0.55, -0.35, 1)), SIMD3(repeating: 1), 1.6)
        case .duotone:
            (Self.toward(right: -0.85, up: 0.7, back: 0.45), SIMD3(0.22, 0.42, 1), 1.5)
        case .spotlight:
            (Self.toward(right: -0.45, up: 0.9, back: 0.4), SIMD3(1, 0.93, 0.82), 3.2)
        case .sunset:
            (Self.toward(right: 0.9, up: 0.32, back: 0.15), SIMD3(1, 0.5, 0.2), 3.4)
        }
    }
}

/// The grid the model stands on. Its lines are a round number of the
/// document's units apart, a line a centimeter under a part ten
/// centimeters across, and the step follows the view as a sketch's grid
/// does: zooming in, lines a tenth as far apart come in between the ones
/// there, which stay where they are and get to be the strong ones.
struct CanvasGrid: Equatable, Sendable {
    /// The step between its finest lines, which are still coming in, and
    /// how far they have, from 0 to 1. The lines at rest are ten of these
    /// apart and the strong ones a hundred.
    var step: Float
    var coming: Float
    var isShown = true

    /// The grid of a view that shows `span` either side of what it looks
    /// at (`Viewpoint.visibleHalfHeight`): lines a fifth to a fiftieth of
    /// the span apart, the next finer coming in over the last of that.
    init(span: Float, isShown: Bool = true) {
        let level = log10(max(span, 1e-3) * 0.5)
        let whole = level.rounded(.down)
        let along = min(1, max(0, (0.3 - (level - whole)) / 0.3))
        step = pow(10, whole - 1)
        coming = along * along * (3 - 2 * along)
        self.isShown = isShown
    }

    /// How far the plane grid's lines run out from the model's middle, in
    /// its radii; 0 for the visualized style's floor.
    var reach: Float = 0

    /// The grid of the other styles, ruled on nothing: the grid an empty
    /// model stands on and a plane being chosen shows (`PlaneGrid`), its
    /// lines each half the step of the one before, every fourth strong,
    /// running out `PlaneGrid.reach` from the model's middle and fading as
    /// they go, as far as the floor's mesh reaches.
    init(planeSpan span: Float, radius: Float) {
        let (step, coming) = PlaneGrid.subdivision(forSpan: span)
        self.step = step
        self.coming = Float(coming)
        let radius = max(radius, 1e-3)
        reach = min(PlaneGrid.reach(forSpan: span), radius * Self.side / 2) / radius
    }

    /// Where the choices are kept: whether the visualized style's floor is
    /// ruled, which it is until it is turned off, and whether the other
    /// styles draw the grid, which they do not until it is turned on.
    static let visualizedPreference = "canvasGridVisualized"
    static let otherPreference = "canvasGrid"
    /// Where it is kept whether the visualized style stands the model on
    /// a floor, which it does until it is turned off.
    static let floorPreference = "canvasFloor"

    /// Whether the visualized style has a floor, as things stand.
    static var showsFloor: Bool {
        UserDefaults.standard.object(forKey: floorPreference) == nil || UserDefaults.standard.bool(forKey: floorPreference)
    }

    /// Whether an eye at `eye`, looking along `forward`, is under a floor
    /// at height `floor`: then the floor is not drawn, being between the
    /// eye and the model, and seen from its underside. An orthographic
    /// eye, which stands back as far as it needs, is under it when it
    /// looks up.
    static func isUnder(floor: Float, eye: SIMD3<Float>, forward: SIMD3<Float>, isParallel: Bool) -> Bool {
        isParallel ? forward.z > 1e-4 : eye.z < floor
    }

    /// Whether the visualized style's floor is ruled, as things stand.
    static var showsInVisualized: Bool {
        UserDefaults.standard.object(forKey: visualizedPreference) == nil
            || UserDefaults.standard.bool(forKey: visualizedPreference)
    }

    /// Whether the other styles draw the grid, as things stand.
    static var showsElsewhere: Bool { UserDefaults.standard.bool(forKey: otherPreference) }

    /// How far out from the model's middle the floor begins to go over to
    /// the canvas's color and where it has, in the model's radii, and how
    /// many of them its mesh is across.
    static let begins: Float = 1.1
    static let ends: Float = 4.5
    static let side: Float = 40
    /// How wide its light lines and its strong ones are drawn, in device
    /// pixels: as `PlaneGrid` draws its own, on a screen of two pixels to
    /// the point.
    static let thinLine = Float(PlaneGrid.lightWidth * 2)
    static let thickLine = Float(PlaneGrid.strongWidth * 2)
    /// A light line against a strong one; and how far the strong ones
    /// are lightened on a dark floor and darkened on a light one.
    static let light: Float = 0.35
    static let lineLight: Float = 0.2
    static let lineDark: Float = 0.3
}

/// A grid drawn on a plane: lines through its origin and at every step
/// from it, every fourth one stronger, running out far past the view and
/// fading as they go, so that the plane reads as having no edge. The plane
/// being chosen for a sketch shows it, and so does the sketch drawn on it.
enum PlaneGrid {

    /// How much of the way from one step to the next, on a log scale, the
    /// lines between take to come in. For the rest of it the grid is at
    /// rest: every line there in full, one of two strengths.
    private static let band: Float = 0.4

    /// The grid of a view that shows `span` either side of what it looks
    /// at: the step its lines are at, and how far those of them that lie
    /// half way between the lines of the step before have come in, from 0
    /// to 1. Zooming in, each square of the grid is cut in four by lines
    /// that come in between the ones already there, which stay where and
    /// as they are: the grid only ever subdivides, and no line of it
    /// moves or goes and comes back. They come in over a short stretch of
    /// the zoom rather than between one frame and the next, so a glide to
    /// a sketch does not flicker.
    static func subdivision(forSpan span: Float) -> (step: Float, coming: Double) {
        let level = log2(max(span, 1e-3) * 0.1)
        let whole = floor(level)
        let along = min(1, max(0, (1 - (level - whole)) / band))
        return (exp2(whole), Double(along * along * (3 - 2 * along)))
    }

    /// The steps that grid is drawn with, and how strongly each: the one
    /// at rest and, while it is coming in, the one half its size.
    static func levels(forSpan span: Float) -> [(step: Float, weight: Double)] {
        let (step, coming) = subdivision(forSpan: span)
        return coming < 1 ? [(step * 2, 1), (step, coming)] : [(step, 1)]
    }

    /// How far from its middle the grid of such a view runs out, fading.
    static func reach(forSpan span: Float) -> Float { max(span, 1e-3) * 5 }

    /// A light line's opacity and a strong one's, and their widths in
    /// points (the canvas's grid in the styles other than visualized,
    /// `CanvasMaterials.floor`, draws them as these).
    static let lightOpacity = 0.16
    static let strongOpacity = 0.4
    static let lightWidth: CGFloat = 0.5
    static let strongWidth: CGFloat = 0.75

    /// Draws the grid of the plane `u` and `v` lie in, about the origin of
    /// `point`'s space, which takes a place in that space to the screen,
    /// for a view that shows `span` either side of what it looks at
    /// (`Viewpoint.visibleHalfHeight`). How far it runs out and how it
    /// fades follow the span itself and not the step, so neither changes
    /// as the step does.
    static func draw(
        u: SIMD3<Float>, v: SIMD3<Float>, span: Float, in context: inout GraphicsContext, ink: Color,
        opacity: Double = 1, point: (SIMD3<Float>) -> CGPoint?
    ) {
        let reach = reach(forSpan: span)
        let (step, coming) = subdivision(forSpan: span)
        let lines = Int(reach / step)
        let shades = 8
        // A full line is cut in this many pieces; one nearer the edge, which
        // is shorter, in fewer of the same length.
        let piece = reach / 12
        // The lines of this step are those of the step before, twice its
        // size, and one between each two of them. Of the step before's,
        // every fourth was strong and stays so, and the one half way
        // between two strong ones becomes strong, which makes every fourth
        // of this step's; the rest stay light. Those between come in light.
        // So at 0 this is the step before's grid exactly, and at 1 this
        // step's, which the next step's starts from.
        enum Kind: Int, CaseIterable { case strong, rising, light, coming }
        let light = lightOpacity, strong = strongOpacity
        let looks: [Kind: (opacity: Double, width: CGFloat)] = [
            .strong: (strong, strongWidth),
            .rising: (light + (strong - light) * coming, lightWidth + (strongWidth - lightWidth) * coming),
            .light: (light, lightWidth),
            .coming: (light * coming, lightWidth),
        ]
        // One path for each strength of line, so that a few strokes draw
        // the lot: a line is cut into pieces, and each piece goes with
        // those as far from the origin as it is.
        var paths = [[Path]](repeating: [Path](repeating: Path(), count: shades), count: Kind.allCases.count)
        for (along, across) in [(u, v), (v, u)] {
            for index in -lines...lines {
                let kind: Kind = switch abs(index) % 8 {
                case 0: .strong
                case 4: .rising
                case 2, 6: .light
                default: .coming
                }
                if kind == .coming, coming < 0.02 { continue }
                let distance = Float(index) * step
                let half = sqrt(max(0, reach * reach - distance * distance))
                guard half > 0 else { continue }
                let offset = across * distance
                let pieces = max(1, Int((2 * half / piece).rounded(.up)))
                var start = point(offset - along * half)
                for part in 0..<pieces {
                    let from = -half + 2 * half * Float(part) / Float(pieces)
                    let to = -half + 2 * half * Float(part + 1) / Float(pieces)
                    let end = point(offset + along * to)
                    defer { start = end }
                    guard let start, let end else { continue }
                    let middle = simd_length(offset + along * ((from + to) / 2)) / reach
                    let shade = min(shades - 1, Int(middle * Float(shades)))
                    paths[kind.rawValue][shade].move(to: start)
                    paths[kind.rawValue][shade].addLine(to: end)
                }
            }
        }
        for shade in 0..<shades {
            let fade = 1 - (Double(shade) + 0.5) / Double(shades)
            // The lightest first, so that the strong lines lie over them
            // where they cross.
            for kind in Kind.allCases.reversed() {
                guard let look = looks[kind], !paths[kind.rawValue][shade].isEmpty else { continue }
                context.stroke(
                    paths[kind.rawValue][shade], with: .color(ink.opacity(look.opacity * fade * fade * opacity)),
                    lineWidth: look.width
                )
            }
        }
    }
}
