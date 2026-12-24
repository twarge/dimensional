// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI
import simd

// A render is framed on the model's own canvas. While one is open the
// canvas goes on being the canvas — it turns, slides and zooms as it always
// does — and a frame lies on it, in the middle, the shape of the picture,
// with everything outside it dimmed. What is in the frame is the render:
// the picture is of exactly that, so that when it has been made it can be
// faded in over the model without anything moving.
//
// The frame is in the middle because a camera looks along the middle of
// what it sees. The view through a frame that is centered is the canvas's
// own camera with less to either side: for a parallel view, less of the
// plane it looks at; for a perspective one, a longer lens from the same
// place — not a nearer eye, which would see round things differently. So a
// render keeps a field of view of its own (`ExportRender.fieldOfView`).
// What is to be in the picture is moved under the frame by sliding the
// view, not by sliding the frame.
//
// The render is what is kept. Opening one works the other way: the canvas
// is turned to stand where the render's camera stands and to see enough
// more for its frame to sit in the room there is (`RenderFrame.opening`).

extension Viewpoint {
    /// The view through a frame laid on this one, in the middle of it:
    /// `fraction` of this view's height tall, and `aspect` wide for its
    /// height. It stands where this one stands and looks the same way.
    ///
    /// A fraction above 1 is a frame bigger than the view: what a canvas
    /// has to see for this view to be a frame on it (`unframed`).
    func framed(fraction: Float, aspect: Float, in model: DimensionalModel) -> Viewpoint {
        var view = self
        view.aspect = aspect
        // What the zoom is relative to follows a view's shape (`radius`).
        let scale = radius(in: model) / view.radius(in: model)
        switch projection {
        case .orthographic:
            view.fieldOfView = Viewpoint.standardFieldOfView
            view.zoom = zoom * fraction * scale
        case .perspective:
            let half = atan(perspectiveHalf * fraction)
            view.fieldOfView = half * 360 / .pi
            // As far off as this one: `distance(forRadius:)`.
            view.zoom = zoom * scale * sin(half) / sin(fieldOfView * .pi / 360)
        }
        return view
    }

    /// The view of a canvas of `aspect` on which a frame in its middle,
    /// `fraction` of its height tall, shows what this view shows.
    func unframed(fraction: Float, aspect: Float, in model: DimensionalModel) -> Viewpoint {
        var view = framed(fraction: 1 / max(fraction, 1e-4), aspect: aspect, in: model)
        // The canvas's own lens, where that is what it comes to.
        if abs(view.fieldOfView - Viewpoint.standardFieldOfView) < 0.005 {
            view.fieldOfView = Viewpoint.standardFieldOfView
        }
        return view
    }

    /// Whether this and another view are one camera: the same place,
    /// direction, lens and projection, to within what working a view out
    /// through a frame and back loses.
    func isSameCamera(as other: Viewpoint, in model: DimensionalModel) -> Bool {
        guard projection == other.projection else { return false }
        let radius = max(radius(in: model), .leastNormalMagnitude)
        let turned = max(
            abs(remainder(azimuth - other.azimuth, 2 * .pi)), abs(remainder(elevation - other.elevation, 2 * .pi)),
            abs(remainder(roll - other.roll, 2 * .pi))
        )
        guard turned < 1e-4 else { return false }
        guard simd_length(lookAt(in: model) - other.lookAt(in: model)) < radius * 1e-4 else { return false }
        // How much each shows, which is what the zoom and the lens come to.
        let shown = visibleHalfHeight(in: model), others = other.visibleHalfHeight(in: model)
        guard abs(shown - others) <= max(shown, others) * 2e-4 else { return false }
        return projection == .orthographic || abs(fieldOfView - other.fieldOfView) < 0.01
    }

    /// The widest a canvas is turned to show a render's frame on it.
    static let widestFieldOfView: Float = 110
}

/// Where a render's frame lies on a canvas.
enum RenderFrame {
    /// Kept clear at each side, for the rails.
    static let sideInset: CGFloat = 84
    /// Kept clear below, for the frame's own controls; and above, as much,
    /// or what the toolbar takes if that is more: the frame is in the
    /// middle, so what is kept at one end is kept at the other.
    static let footInset: CGFloat = 68
    /// The least a frame's shorter side is dragged to, in points.
    static let smallest: CGFloat = 72

    /// The biggest a frame can be on a canvas that runs `clearance` up
    /// under the toolbar.
    static func room(in canvas: CGSize, clearance: CGFloat) -> CGSize {
        let ends = max(clearance + 16, footInset)
        return CGSize(
            width: max(canvas.width - 2 * sideInset, smallest), height: max(canvas.height - 2 * ends, smallest)
        )
    }

    /// The most of the canvas's height a frame of `aspect` can take.
    static func fit(aspect: CGFloat, in canvas: CGSize, clearance: CGFloat) -> CGFloat {
        guard canvas.height > 0 else { return 0.7 }
        let room = room(in: canvas, clearance: clearance)
        return min(room.height, room.width / max(aspect, 0.01)) / canvas.height
    }

    /// The frame's rectangle: in the middle, `fraction` of the canvas's
    /// height tall.
    static func rect(fraction: CGFloat, aspect: CGFloat, in canvas: CGSize) -> CGRect {
        let height = fraction * canvas.height
        let width = height * aspect
        return CGRect(x: (canvas.width - width) / 2, y: (canvas.height - height) / 2, width: width, height: height)
    }

    /// How a render is opened on a canvas: the part of the canvas's height
    /// its frame takes, and the view the canvas is turned to, through which
    /// that frame shows what `picture` — the render's own view, of the
    /// shape `aspect` — shows.
    ///
    /// A perspective render opens as it was framed where it can: on a
    /// canvas at its own field of view, with the frame the size that makes
    /// of the render's lens. Where that frame would not fit — a smaller
    /// window, a render from before there were frames, whose lens is the
    /// canvas's own — the frame is as big as fits and the canvas sees
    /// wider to show it. A parallel view has no lens to say, and takes the
    /// room there is.
    static func opening(
        _ picture: Viewpoint, aspect: CGFloat, in canvas: CGSize, clearance: CGFloat, model: DimensionalModel
    ) -> (fraction: CGFloat, view: Viewpoint) {
        let fit = fit(aspect: aspect, in: canvas, clearance: clearance)
        var fraction = fit
        if picture.projection == .perspective {
            let own = CGFloat(picture.perspectiveHalf / tan(Viewpoint.standardFieldOfView * .pi / 360))
            if own <= fit * 1.0005, own * canvas.height * min(1, aspect) >= smallest * 0.999 { fraction = own }
            // Never so small that the canvas would look through a fisheye.
            fraction = max(fraction, CGFloat(picture.perspectiveHalf / tan(Viewpoint.widestFieldOfView * .pi / 360)))
        }
        let shape = Float(canvas.width / max(canvas.height, 1))
        return (fraction, picture.unframed(fraction: Float(fraction), aspect: shape, in: model))
    }

    /// The frame a handle has dragged to: `point` is where the pointer is,
    /// `canvas` the canvas it is on. A frame held to a shape keeps it, and
    /// grows or shrinks about the middle; one that is free follows the
    /// pointer, across from a side handle, up and down from one at the top
    /// or the foot, and both ways from a corner.
    static func dragged(
        _ handle: Handle, to point: CGPoint, from start: (fraction: CGFloat, aspect: CGFloat), isFree: Bool,
        in canvas: CGSize, clearance: CGFloat
    ) -> (fraction: CGFloat, aspect: CGFloat) {
        guard canvas.height > 0 else { return start }
        let room = room(in: canvas, clearance: clearance)
        // Half the frame, from the middle of the canvas to the pointer.
        let across = abs(point.x - canvas.width / 2), down = abs(point.y - canvas.height / 2)
        var halfHeight = start.fraction * canvas.height / 2
        var halfWidth = halfHeight * start.aspect
        if isFree {
            if handle.movesAcross { halfWidth = across }
            if handle.movesDown { halfHeight = down }
            halfWidth = max(smallest / 2, min(room.width / 2, halfWidth))
            halfHeight = max(smallest / 2, min(room.height / 2, halfHeight))
        } else {
            let aspect = start.aspect
            if handle.movesAcross, handle.movesDown {
                // The corner, kept on its diagonal, as near the pointer as it gets.
                halfHeight = (across * aspect + down) / (aspect * aspect + 1)
            } else if handle.movesAcross {
                halfHeight = across / aspect
            } else {
                halfHeight = down
            }
            let least = smallest / 2 / min(1, aspect)
            let most = min(room.height, room.width / aspect) / 2
            halfHeight = max(min(least, most), min(most, halfHeight))
            halfWidth = halfHeight * aspect
        }
        return (2 * halfHeight / canvas.height, halfWidth / halfHeight)
    }

    /// How near, in points, a free frame's side comes to making one of the
    /// shapes there is a name for before it is caught by it, and how far it
    /// is taken before that shape lets it go.
    static let shapeCatch: CGFloat = 5
    static let shapeHold: CGFloat = 8

    /// A free frame as a handle has dragged it, caught by the shape there
    /// is a name for that it is nearest to making — square, 4:3, 16:9 and
    /// the rest, either way up — when a side the handle moves is within a
    /// few points of where that shape would have it. `held` is the shape
    /// that has it already, which keeps it a little further than it took
    /// to catch it. The side that gives is the one the handle moves: the
    /// width from a side handle, the height from the top or the foot or a
    /// corner. A shape the room has no place for does not catch it.
    static func caught(
        _ frame: (fraction: CGFloat, aspect: CGFloat), by handle: Handle, holding held: CGFloat?,
        in canvas: CGSize, clearance: CGFloat
    ) -> (frame: (fraction: CGFloat, aspect: CGFloat), shape: CGFloat?) {
        guard canvas.height > 0 else { return (frame, nil) }
        let room = room(in: canvas, clearance: clearance)
        let halfHeight = frame.fraction * canvas.height / 2, halfWidth = halfHeight * frame.aspect
        var best: (shape: CGFloat, off: CGFloat, halfWidth: CGFloat, halfHeight: CGFloat)?
        for ratio in RenderRatio.allCases {
            for shape in Set([CGFloat(ratio.value), 1 / CGFloat(ratio.value)]) {
                // Where this shape would have the side that gives.
                var made = (halfWidth: halfWidth, halfHeight: halfHeight)
                if handle.movesDown { made.halfHeight = halfWidth / shape } else { made.halfWidth = halfHeight * shape }
                let off = abs(made.halfWidth - halfWidth) + abs(made.halfHeight - halfHeight)
                let isHeld = held.map { abs($0 - shape) < 1e-9 } ?? false
                guard off <= (isHeld ? shapeHold : shapeCatch), off < best?.off ?? .infinity,
                      made.halfWidth >= smallest / 2 - 1e-9, made.halfWidth <= room.width / 2 + 1e-9,
                      made.halfHeight >= smallest / 2 - 1e-9, made.halfHeight <= room.height / 2 + 1e-9
                else { continue }
                best = (shape, off, made.halfWidth, made.halfHeight)
            }
        }
        guard let best else { return (frame, nil) }
        return ((2 * best.halfHeight / canvas.height, best.shape), best.shape)
    }

    /// Whether a frame is as small or as large as a handle can make it:
    /// hard against the room there is for it, or at the least it is
    /// dragged to. Coming to that is felt, as the end of how far it goes.
    static func isStopped(
        _ frame: (fraction: CGFloat, aspect: CGFloat), by handle: Handle, isFree: Bool, in canvas: CGSize,
        clearance: CGFloat
    ) -> Bool {
        guard canvas.height > 0 else { return false }
        let room = room(in: canvas, clearance: clearance)
        let halfHeight = frame.fraction * canvas.height / 2, halfWidth = halfHeight * frame.aspect
        func isAt(_ side: CGFloat, _ ends: CGFloat...) -> Bool { ends.contains { abs(side - $0) < 1e-6 } }
        guard isFree else {
            let least = smallest / 2 / min(1, frame.aspect)
            let most = min(room.height, room.width / frame.aspect) / 2
            return isAt(halfHeight, min(least, most), most)
        }
        return (handle.movesAcross && isAt(halfWidth, smallest / 2, room.width / 2))
            || (handle.movesDown && isAt(halfHeight, smallest / 2, room.height / 2))
    }

    /// The eight places a frame is taken hold of.
    enum Handle: CaseIterable, Hashable {
        case topLeading, top, topTrailing, leading, trailing, bottomLeading, bottom, bottomTrailing

        /// Where on the frame it is: −1, 0 or 1 across, and down.
        var place: (x: CGFloat, y: CGFloat) {
            switch self {
            case .topLeading: (-1, -1)
            case .top: (0, -1)
            case .topTrailing: (1, -1)
            case .leading: (-1, 0)
            case .trailing: (1, 0)
            case .bottomLeading: (-1, 1)
            case .bottom: (0, 1)
            case .bottomTrailing: (1, 1)
            }
        }

        var movesAcross: Bool { place.x != 0 }
        var movesDown: Bool { place.y != 0 }
        var isCorner: Bool { movesAcross && movesDown }

        func point(on rect: CGRect) -> CGPoint {
            CGPoint(x: rect.midX + place.x * rect.width / 2, y: rect.midY + place.y * rect.height / 2)
        }
    }
}

/// The shapes a render's picture is held to: the longer side to the
/// shorter, whichever way up it is.
enum RenderRatio: String, CaseIterable, Identifiable {
    case square = "1:1"
    case fiveFour = "5:4"
    case fourThree = "4:3"
    case threeTwo = "3:2"
    case sixteenTen = "16:10"
    case sixteenNine = "16:9"
    case twoOne = "2:1"

    var id: String { rawValue }
    var title: String { rawValue }

    /// The longer side over the shorter.
    var value: Double {
        switch self {
        case .square: 1
        case .fiveFour: 5.0 / 4
        case .fourThree: 4.0 / 3
        case .threeTwo: 3.0 / 2
        case .sixteenTen: 16.0 / 10
        case .sixteenNine: 16.0 / 9
        case .twoOne: 2
        }
    }

    /// The ratio a picture of this many pixels is in, if it is one of
    /// these to the pixel, either way up.
    static func of(width: Int, height: Int) -> RenderRatio? {
        let long = max(width, height), short = min(width, height)
        return allCases.first {
            Int((Double(long) / $0.value).rounded()) == short || Int((Double(short) * $0.value).rounded()) == long
        }
    }
}

extension ExportRender {
    static let pixels = 16...8192

    /// The ratio its picture is held to; none while its shape is free,
    /// or is no ratio there is a name for.
    var ratio: RenderRatio? { isFreeform ? nil : RenderRatio.of(width: width, height: height) }

    var isUpright: Bool { height > width }

    /// Its width over its height as it is meant, which the pixels only
    /// come near: 16 to 9 exactly, where it is held to that.
    private var meantAspect: Double {
        guard let ratio else { return Double(width) / Double(max(height, 1)) }
        return isUpright ? 1 / ratio.value : ratio.value
    }

    /// Holds it to a ratio, keeping its longer side's pixels and which way
    /// up it is.
    mutating func hold(to ratio: RenderRatio) {
        isFreeform = false
        let upright = isUpright
        let long = max(width, height)
        let short = max(Self.pixels.lowerBound, Int((Double(long) / ratio.value).rounded()))
        (width, height) = upright ? (short, long) : (long, short)
    }

    /// Gives it the shape `aspect`, wide for its height, keeping its
    /// longer side's pixels: what a frame dragged freely comes to.
    mutating func reshape(to aspect: Double) {
        let long = max(width, height)
        let clamp = { (side: Double) in max(Self.pixels.lowerBound, min(Self.pixels.upperBound, Int(side.rounded()))) }
        (width, height) = aspect >= 1 ? (long, clamp(Double(long) / aspect)) : (clamp(Double(long) * aspect), long)
    }

    /// So many pixels across, and as many down as keep its shape.
    mutating func resize(across wanted: Int) {
        let shape = meantAspect
        var across = Double(max(Self.pixels.lowerBound, min(Self.pixels.upperBound, wanted)))
        // The other side has its limits too.
        across = min(across, Double(Self.pixels.upperBound) * shape)
        across = max(across, Double(Self.pixels.lowerBound) * shape)
        width = Int(across.rounded())
        height = max(Self.pixels.lowerBound, min(Self.pixels.upperBound, Int((across / shape).rounded())))
    }

    /// So many pixels down, and as many across as keep its shape.
    mutating func resize(down wanted: Int) {
        let shape = meantAspect
        var down = Double(max(Self.pixels.lowerBound, min(Self.pixels.upperBound, wanted)))
        down = min(down, Double(Self.pixels.upperBound) / shape)
        down = max(down, Double(Self.pixels.lowerBound) / shape)
        height = Int(down.rounded())
        width = max(Self.pixels.lowerBound, min(Self.pixels.upperBound, Int((down * shape).rounded())))
    }
}
