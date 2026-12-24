// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import CoreGraphics
import DimensionalCore
import Foundation
import Metal
import simd

/// A still of the model with light followed properly: every part reflects
/// the others and itself, glass bends what is behind it, and shadows are
/// soft where the light is.
///
/// The canvas cannot do this. RealityKit lights a surface from a picture of
/// the surroundings (see `EnvironmentProbe`), which is quick and is wrong
/// wherever what a surface reflects is close to it. This follows each ray of
/// light back from the eye instead, bounce by bounce, through Metal's ray
/// tracing, in the same studio the Visualized style draws. The picture
/// starts grainy and settles as passes are added; it is a still, not a view
/// to work in.
@MainActor
final class RayTracer {
    enum Failure: Error {
        case noDevice
        case noShader(String)
        case nothingToDraw
        case noMemory
    }

    let width: Int
    let height: Int
    /// How many passes the picture is the average of.
    private(set) var samples = 0

    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLComputePipelineState
    private let accumulation: MTLTexture
    private let scene: Scene
    private let studio: Studio
    private var uniforms: Uniforms

    /// Laid out as the kernel's `Uniforms`.
    struct Uniforms: Equatable, Sendable {
        /// The eye, and in `w` how far off a surface a new ray starts.
        var eye: SIMD4<Float>
        var forward: SIMD4<Float>
        /// Across and up the picture, each as long as half of it.
        var right: SIMD4<Float>
        var up: SIMD4<Float>
        /// Towards the sun, and in `w` how brightly it lights.
        var sun: SIMD4<Float>
        var frame: UInt32 = 0
        var orthographic: UInt32
        var width: UInt32
        var height: UInt32
        /// The colors of what is picked and of what is under the pointer,
        /// as light, and in `w` how far a face marked so is colored by
        /// it. Only the canvas marks any (see `Scene.mark`).
        var picked = SIMD4<Float>.zero
        var pointed = SIMD4<Float>.zero
        /// The sun's color.
        var sunColor = SIMD4<Float>(1, 1, 1, 0)
        /// The model's middle and its radius, which the floor fades by,
        /// and the grid on it: its step, how far the lines between have
        /// come in, and whether it is drawn (see `CanvasGrid`); and in the
        /// grid's `w` whether there is a floor at all, which there is not
        /// when it is turned off or the eye is under it.
        var middle = SIMD4<Float>.zero
        var grid = SIMD4<Float>.zero
        /// In `x`, how many of the picture's pixels go across one of the
        /// screen's it is shown on: fewer than one where the canvas traces
        /// fewer rays than it has pixels and scales the picture up. The
        /// grid's lines are as wide as they are on the screen.
        var shown = SIMD4<Float>(1, 0, 0, 0)
        /// The cosine and sine of how far the studio's picture is turned
        /// about Z from the world, to stay where the eye is
        /// (`CanvasLighting.turn`); the sun is turned already.
        var turn = SIMD4<Float>(1, 0, 0, 0)
        /// What a part drawn fainter goes over to, as light, and in `w`
        /// how far: the canvas's color, for what is outside the part
        /// being worked in while a thing is dragged. Only the canvas
        /// marks any so (see `Scene.mark`).
        var faded = SIMD4<Float>.zero

        static func == (a: Uniforms, b: Uniforms) -> Bool {
            a.eye == b.eye && a.forward == b.forward && a.right == b.right && a.up == b.up && a.sun == b.sun
                && a.frame == b.frame && a.orthographic == b.orthographic && a.width == b.width
                && a.height == b.height && a.picked == b.picked && a.pointed == b.pointed
                && a.sunColor == b.sunColor && a.middle == b.middle && a.grid == b.grid
                && a.shown == b.shown && a.turn == b.turn && a.faded == b.faded
        }

        /// What `viewpoint` sees of `model`, in a picture of `width` by
        /// `height` pixels: the canvas's own camera (see `Viewpoint.ray`).
        init(
            model: DimensionalModel, viewpoint: Viewpoint, width: Int, height: Int,
            lighting: CanvasLighting = .current, turnsModel: Bool = CanvasLighting.turnsModel,
            showsGrid: Bool = CanvasGrid.showsInVisualized, showsFloor: Bool = CanvasGrid.showsFloor
        ) {
            let (eye, up) = viewpoint.camera(in: model)
            let forward = simd_normalize(viewpoint.lookAt(in: model) - eye)
            let right = simd_normalize(simd_cross(forward, up))
            let screenUp = simd_cross(right, forward)
            let aspect = Float(width) / Float(height)
            let radius = viewpoint.radius(in: model)
            let isOrthographic = viewpoint.projection == .orthographic
            let half = isOrthographic ? radius * viewpoint.zoom : viewpoint.perspectiveHalf
            self.eye = SIMD4(eye, max(model.bounds.radius, 1e-3) * 2e-4)
            self.forward = SIMD4(forward, 0)
            self.right = SIMD4(right * (half * aspect), 0)
            self.up = SIMD4(screenUp * half, 0)
            // Where the Visualized style's sun is (see `CanvasScene`),
            // turned with the studio.
            let lit = lighting.sun
            let turned = viewpoint.lightingTurn(turnsModel: turnsModel)
            turn = SIMD4(cos(turned), sin(turned), 0, 0)
            sun = SIMD4(simd_quatf(angle: turned, axis: SIMD3(0, 0, 1)).act(lit.toward), lit.strength)
            sunColor = SIMD4(lit.color, 0)
            let size = max(model.bounds.radius, 1e-3)
            middle = SIMD4(model.bounds.center, size)
            let ruling = CanvasGrid(span: viewpoint.visibleHalfHeight(in: model), isShown: showsGrid)
            let isUnder = CanvasGrid.isUnder(
                floor: CanvasScene.floorHeight(model.bounds), eye: eye, forward: forward, isParallel: isOrthographic
            )
            grid = SIMD4(ruling.step, ruling.coming, ruling.isShown ? 1 : 0, showsFloor && !isUnder ? 1 : 0)
            orthographic = isOrthographic ? 1 : 0
            self.width = UInt32(width)
            self.height = UInt32(height)
        }
    }

    /// How a surface answers light, laid out as the kernel's `Material`.
    struct Surface: Hashable {
        var color: SIMD3<Float>
        var roughness: Float
        /// How much of it reflects as a metal does: 1 for a metal or a
        /// mirror coating, a half for a beamsplitter.
        var metallic: Float = 0
        /// 1 for what light goes through.
        var transmission: Float = 0
        var refractiveIndex: Float = 1.5
        /// What is left of a non-metal's reflection: an anti-reflection
        /// coating takes most of it.
        var specular: Float = 1
        /// Where the decals on its face are in the table of them, and how
        /// many there are.
        var decalFirst: UInt32 = 0
        var decalCount: UInt32 = 0
        /// How much of what is behind it the document shows it hiding, as
        /// a view blends it: not glass, which is `transmission`, but a part
        /// shown see-through, as FreeCAD can show one.
        var opacity: Float = 1
        /// The floor, which is ruled and goes over to the canvas with
        /// distance (see the kernel's `ruled`).
        var isFloor = false

        /// What a part is made of, as its `finish` leaves a face of it.
        init(part: DimensionalPart, finish: SurfaceFinish?) {
            // A cut face is drawn as a drawing shows one, not as stock.
            let stock = part.isSectionCap ? nil : part.object.material
            color = part.object.color ?? stock?.color ?? SIMD3(repeating: 0.72)
            roughness = stock?.roughness ?? 0.5
            metallic = stock?.isMetal == true ? 1 : 0
            transmission = stock?.isTransparent == true ? 1 : 0
            refractiveIndex = Float(stock?.properties.refractiveIndex ?? 1.5)
            // The document's own, cut faces and all; a glass's own is in
            // how light goes through it.
            opacity = min(max(part.object.opacity ?? 1, 0), 1)
            guard let finish else { return }
            if let drawn = finish.drawnRoughness { roughness = drawn }
            switch finish.coating {
            case .mirror?:
                metallic = 1
                transmission = 0
                color = SIMD3(0.93, 0.94, 0.96)
            case .highReflection?:
                metallic = 1
                transmission = 0
                color = SIMD3(0.96, 0.90, 0.80)
            case .antiReflection?:
                specular = 0.1
            case .beamsplitter?:
                metallic = 0.5
            case .protective?, nil:
                break
            }
        }

        init(color: SIMD3<Float>, roughness: Float) {
            self.color = color
            self.roughness = roughness
        }
    }

    /// The model's triangles, flattened, with the floor under them.
    struct Geometry {
        var positions: [Float] = []
        var normals: [Float] = []
        var indices: [UInt32] = []
        var triangleMaterials: [UInt32] = []
        /// The part each triangle is of and its face there, for marking
        /// what is picked; a triangle of the floor is of neither.
        var triangleParts: [Int32] = []
        var triangleFaces: [UInt32] = []
        var materials: [Surface] = []
        /// The decals, each `RayTracer.decalRows` rows, and the pictures
        /// they show, each once.
        var decals: [SIMD4<Float>] = []
        var pictures: [DecalImage] = []

        /// `floor` is how light the floor is, the dark canvas's unless said.
        init(model: DimensionalModel, hiddenPart: Int?, floor floorWhite: Float = 0.2) {
            var places: [Surface: UInt32] = [:]
            func place(_ surface: Surface) -> UInt32 {
                if let at = places[surface] { return at }
                let at = UInt32(materials.count)
                materials.append(surface)
                places[surface] = at
                return at
            }
            func add(_ mesh: DimensionalMesh, part: Int = -1, material: (UInt32) -> Surface) {
                let base = UInt32(positions.count / 3)
                for vertex in mesh.vertices {
                    positions += [vertex.position.x, vertex.position.y, vertex.position.z]
                    normals += [vertex.normal.x, vertex.normal.y, vertex.normal.z]
                }
                var known: [UInt32: UInt32] = [:]
                for triangle in 0..<mesh.triangleCount {
                    let first = mesh.indices[triangle * 3]
                    indices += [first + base, mesh.indices[triangle * 3 + 1] + base, mesh.indices[triangle * 3 + 2] + base]
                    let face = mesh.vertices[Int(first)].faceID
                    let at = known[face] ?? place(material(face))
                    known[face] = at
                    triangleMaterials.append(at)
                    triangleParts.append(Int32(truncatingIfNeeded: part))
                    triangleFaces.append(face)
                }
            }

            if model.parts.isEmpty {
                add(model.mesh) { _ in Surface(color: SIMD3(repeating: 0.72), roughness: 0.5) }
            }
            for part in model.parts where !part.isSketch && !part.isThermalSlice && !part.isStudyGlyph && part.id != hiddenPart {
                // The decals on each of its faces, in the order they were
                // made, which is the order they lie over one another.
                var lying: [UInt32: (first: UInt32, count: UInt32)] = [:]
                let patches = part.decals.filter { !$0.indices.isEmpty }
                for face in Set(patches.flatMap(\.faces)) {
                    let first = UInt32(decals.count / RayTracer.decalRows)
                    for patch in patches where patch.faces.contains(face) {
                        let picture = pictures.firstIndex(of: patch.image) ?? {
                            pictures.append(patch.image)
                            return pictures.count - 1
                        }()
                        decals += RayTracer.rows(of: patch, picture: picture)
                    }
                    lying[UInt32(face)] = (first, UInt32(decals.count / RayTracer.decalRows) - first)
                }
                add(part.mesh, part: part.id) { face in
                    var surface = Surface(part: part, finish: part.finishes[Int(face)])
                    // A box standing in for a solid still being built is
                    // seen through, as the canvas draws one.
                    if part.isPlaceholder { surface.opacity = 0.2 }
                    if let on = lying[face] {
                        surface.decalFirst = on.first
                        surface.decalCount = on.count
                    }
                    return surface
                }
            }
            guard !indices.isEmpty else { return }

            // The floor of the Visualized style: far wider than the model
            // and just under it.
            let bounds = model.bounds
            let radius = max(bounds.radius, 1e-3)
            let half = radius * 20, z = CanvasScene.floorHeight(bounds)
            let base = UInt32(positions.count / 3)
            for (x, y) in [(-half, -half), (half, -half), (half, half), (-half, half)] {
                positions += [bounds.center.x + x, bounds.center.y + y, z]
                normals += [0, 0, 1]
            }
            indices += [base, base + 1, base + 2, base, base + 2, base + 3]
            var ground = Surface(color: SIMD3(repeating: floorWhite), roughness: 0.95)
            ground.isFloor = true
            let floor = place(ground)
            triangleMaterials += [floor, floor]
            triangleParts += [.min, .min]
            triangleFaces += [0, 0]
        }
    }

    /// A model's triangles where the kernels can reach them, with what
    /// finds the first of them along a ray.
    ///
    /// What finds it is in two levels, so that a part can be drawn moved
    /// without the model's triangles being gone over again (`move`). Under
    /// it is one structure of everything that stands where it was built,
    /// which is all of the model until a drag moves some of it, and one of
    /// each lot of parts a drag moves together; over those is one that
    /// says where each of them stands. A step of a drag makes only that
    /// one again, which is a matrix for each lot. The triangles themselves
    /// stay as they were built: a kernel that reads one puts it where its
    /// lot stands (`Placed`).
    ///
    /// Made and used on one thread at a time, whichever it is: the still's
    /// on the main one, the canvas's on its own (see `LiveRayTracer`).
    final class Scene: @unchecked Sendable {
        private let device: MTLDevice
        private let queue: MTLCommandQueue
        private let positions: MTLBuffer
        private let normals: MTLBuffer
        private let indices: MTLBuffer
        private let triangleMaterials: MTLBuffer
        private let materials: MTLBuffer
        /// The pictures on the faces (see `RayTracerDecals`): where each
        /// is, and the pictures themselves, one to a layer.
        private let decals: MTLBuffer
        private let decalPictures: MTLTexture
        /// Each triangle's material as it is with nothing marked, and whose
        /// the triangle is.
        private let unmarked: [UInt32]
        private let parts: [Int32]
        private let faces: [UInt32]

        /// Triangles that come one after another.
        private struct Run {
            var first: Int
            var count: Int
        }

        /// Some of the model's triangles under one structure, which is
        /// what a ray is tried against as one thing.
        private struct Lot {
            var structure: MTLAccelerationStructure
            var runs: [Run]
        }

        /// The triangles of each part, which come together, and of
        /// whatever is no part and never moves: the floor.
        private let partRuns: [Int: [Run]]
        private let fixedRuns: [Run]
        /// The parts that have structures of their own, apart from the
        /// rest's: those the drag under way has moved, or the last one did.
        private var apart: Set<Int> = []
        /// What stands where it was built, as one; nil if nothing does.
        private var rest: Lot?
        /// What is moved, by the parts that move together.
        private var moved: [[Int]: Lot] = [:]
        /// How the parts are drawn moved, and how they were for the frame
        /// before, which is what the canvas's denoiser follows them by.
        private var moves: [Int: simd_float4x4] = [:]
        private var before: [Int: simd_float4x4] = [:]
        /// The lots in the order the structure over them has them, and
        /// that structure: where each lot stands.
        private var standing: [(lot: Lot, parts: [Int])] = []
        private var structure: MTLAccelerationStructure?
        private var scratch: MTLBuffer?
        private var instances: MTLBuffer?
        /// Where each lot stands, as the kernels read it (`Placed`), and
        /// the first triangle of each run of each lot.
        private var places: MTLBuffer?
        private var bases: MTLBuffer?

        /// Laid out as the kernel's `Placed`.
        private struct Placed {
            var now: simd_float4x4
            var before: simd_float4x4
            var first: UInt32
            var spare: (UInt32, UInt32, UInt32) = (0, 0, 0)
        }

        init(_ geometry: Geometry, device: MTLDevice, queue: MTLCommandQueue) throws {
            self.device = device
            self.queue = queue
            func buffer<T>(_ values: [T]) throws -> MTLBuffer {
                guard let made = values.withUnsafeBytes({
                    device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared)
                }) else { throw Failure.noMemory }
                return made
            }
            positions = try buffer(geometry.positions)
            normals = try buffer(geometry.normals)
            indices = try buffer(geometry.indices)
            triangleMaterials = try buffer(geometry.triangleMaterials)
            unmarked = geometry.triangleMaterials
            parts = geometry.triangleParts
            faces = geometry.triangleFaces
            materials = try buffer(geometry.materials.flatMap { surface in
                [
                    SIMD4(RayTracer.light(surface.color), surface.roughness),
                    SIMD4(surface.metallic, surface.transmission, surface.refractiveIndex, surface.specular),
                    SIMD4(Float(surface.decalFirst), Float(surface.decalCount), surface.opacity, surface.isFloor ? 1 : 0),
                ]
            })
            // With no decal there is still a table and a picture to hand over.
            decals = try buffer(
                geometry.decals.isEmpty ? [SIMD4<Float>](repeating: .zero, count: RayTracer.decalRows) : geometry.decals
            )
            guard let pictures = RayTracer.decalTexture(of: geometry.pictures, on: device) else { throw Failure.noMemory }
            decalPictures = pictures

            var partRuns: [Int: [Run]] = [:]
            var fixedRuns: [Run] = []
            var first = 0
            while first < parts.count {
                var next = first + 1
                while next < parts.count, parts[next] == parts[first] { next += 1 }
                // The floor is no part, nor is a model that has none.
                if parts[first] >= 0 {
                    partRuns[Int(parts[first]), default: []].append(Run(first: first, count: next - first))
                } else {
                    fixedRuns.append(Run(first: first, count: next - first))
                }
                first = next
            }
            self.partRuns = partRuns
            self.fixedRuns = fixedRuns
            rest = try lots(of: [[Run(first: 0, count: parts.count)]]).first
            try stand()
        }

        /// A structure of each of `runs`, all made at once.
        private func lots(of runs: [[Run]]) throws -> [Lot] {
            guard !runs.isEmpty else { return [] }
            guard let commands = queue.makeCommandBuffer(),
                  let encoder = commands.makeAccelerationStructureCommandEncoder()
            else { throw Failure.noMemory }
            var made: [Lot] = []
            for runs in runs {
                let descriptor = MTLPrimitiveAccelerationStructureDescriptor()
                descriptor.geometryDescriptors = runs.map { run in
                    let triangles = MTLAccelerationStructureTriangleGeometryDescriptor()
                    triangles.vertexBuffer = positions
                    triangles.vertexStride = 12
                    triangles.indexBuffer = indices
                    triangles.indexBufferOffset = run.first * 12
                    triangles.indexType = .uint32
                    triangles.triangleCount = run.count
                    return triangles
                }
                let sizes = device.accelerationStructureSizes(descriptor: descriptor)
                guard let structure = device.makeAccelerationStructure(size: sizes.accelerationStructureSize),
                      let scratch = device.makeBuffer(length: sizes.buildScratchBufferSize, options: .storageModePrivate)
                else { throw Failure.noMemory }
                encoder.build(
                    accelerationStructure: structure, descriptor: descriptor, scratchBuffer: scratch, scratchBufferOffset: 0
                )
                made.append(Lot(structure: structure, runs: runs))
            }
            encoder.endEncoding()
            commands.commit()
            commands.waitUntilCompleted()
            return made
        }

        /// `runs` in the order the triangles come, with those that follow
        /// straight on from one another as one.
        private static func joined(_ runs: [Run]) -> [Run] {
            var joined: [Run] = []
            for run in runs.sorted(by: { $0.first < $1.first }) {
                if let last = joined.last, last.first + last.count == run.first {
                    joined[joined.count - 1].count += run.count
                } else {
                    joined.append(run)
                }
            }
            return joined
        }

        /// Draws the parts in `moves` moved, each by its matrix, and the
        /// rest where they stand: a step of a drag. True when that is not
        /// how they were drawn. Not while a pass is under way.
        ///
        /// The first step of a drag takes the parts it moves out of the
        /// structure of what stands, which is made again without them
        /// once; every step after makes again only the one structure that
        /// says where each lot stands, and a structure of any parts that
        /// have come to move together that did not. When the drag is
        /// over they are left apart, standing where they were built,
        /// until another drag moves others or the model is built again.
        @discardableResult
        func move(_ moves: [Int: simd_float4x4]) -> Bool {
            let moves = moves.filter { partRuns[$0.key] != nil }
            guard moves != self.moves else { return false }
            let was = (apart, rest, moved, self.moves)
            do {
                if !moves.keys.allSatisfy(apart.contains) {
                    let parts = Set(moves.keys)
                    let standing = Self.joined(
                        fixedRuns + partRuns.flatMap { parts.contains($0.key) ? [] : $0.value }
                    )
                    rest = try lots(of: standing.isEmpty ? [] : [standing]).first
                    apart = parts
                    moved = [:]
                }
                // The parts that are apart, by how each is moved. With
                // none moved, the drag is over, and they are left in the
                // lots they were in.
                if !moves.isEmpty {
                    var together: [[SIMD4<Float>]: [Int]] = [:]
                    for part in apart.sorted() {
                        let move = moves[part] ?? matrix_identity_float4x4
                        together[[move.columns.0, move.columns.1, move.columns.2, move.columns.3], default: []]
                            .append(part)
                    }
                    let wanted = Set(together.values)
                    let missing = wanted.filter { moved[$0] == nil }.sorted { $0[0] < $1[0] }
                    let made = try lots(of: missing.map { parts in Self.joined(parts.flatMap { partRuns[$0] ?? [] }) })
                    moved = moved.filter { wanted.contains($0.key) }
                    for (parts, lot) in zip(missing, made) { moved[parts] = lot }
                }
                self.moves = moves
                try stand()
            } catch {
                // Drawn as it was, then.
                (apart, rest, moved, self.moves) = was
                return false
            }
            return true
        }

        /// A frame has been drawn of the parts as they are moved now: the
        /// one after it is of parts that have not moved since, unless they
        /// are moved again.
        func drawn() {
            guard before != moves else { return }
            before = moves
            write()
        }

        /// Makes the structure that says where each lot stands.
        private func stand() throws {
            var standing: [(lot: Lot, parts: [Int])] = rest.map { [($0, [])] } ?? []
            standing += moved.sorted { $0.key[0] < $1.key[0] }.map { ($0.value, $0.key) }
            self.standing = standing
            guard !standing.isEmpty else {
                structure = nil
                return
            }
            let stride = MemoryLayout<MTLAccelerationStructureInstanceDescriptor>.stride
            if instances.map({ $0.length < standing.count * stride }) ?? true {
                instances = device.makeBuffer(length: standing.count * stride * 2, options: .storageModeShared)
            }
            guard let instances else { throw Failure.noMemory }
            let rows = instances.contents().bindMemory(
                to: MTLAccelerationStructureInstanceDescriptor.self, capacity: standing.count
            )
            for (index, stood) in standing.enumerated() {
                let move = stood.parts.first.flatMap { moves[$0] } ?? matrix_identity_float4x4
                var row = MTLAccelerationStructureInstanceDescriptor()
                row.transformationMatrix = MTLPackedFloat4x3(columns: (
                    MTLPackedFloat3Make(move.columns.0.x, move.columns.0.y, move.columns.0.z),
                    MTLPackedFloat3Make(move.columns.1.x, move.columns.1.y, move.columns.1.z),
                    MTLPackedFloat3Make(move.columns.2.x, move.columns.2.y, move.columns.2.z),
                    MTLPackedFloat3Make(move.columns.3.x, move.columns.3.y, move.columns.3.z)
                ))
                row.options = .opaque
                row.mask = 0xff
                row.accelerationStructureIndex = UInt32(index)
                rows[index] = row
            }
            let descriptor = MTLInstanceAccelerationStructureDescriptor()
            descriptor.instancedAccelerationStructures = standing.map(\.lot.structure)
            descriptor.instanceCount = standing.count
            descriptor.instanceDescriptorBuffer = instances
            let sizes = device.accelerationStructureSizes(descriptor: descriptor)
            if structure.map({ $0.size < sizes.accelerationStructureSize }) ?? true {
                structure = device.makeAccelerationStructure(size: sizes.accelerationStructureSize)
            }
            if scratch.map({ $0.length < sizes.buildScratchBufferSize }) ?? true {
                scratch = device.makeBuffer(length: max(sizes.buildScratchBufferSize, 1), options: .storageModePrivate)
            }
            guard let structure, let scratch, let commands = queue.makeCommandBuffer(),
                  let encoder = commands.makeAccelerationStructureCommandEncoder()
            else { throw Failure.noMemory }
            encoder.build(
                accelerationStructure: structure, descriptor: descriptor, scratchBuffer: scratch, scratchBufferOffset: 0
            )
            encoder.endEncoding()
            // Not waited for: the pass that uses it is on the same queue.
            commands.commit()

            runsBefore = standing.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1.lot.runs.count) }
            let firsts = standing.flatMap { $0.lot.runs.map { UInt32($0.first) } }
            if bases.map({ $0.length < firsts.count * 4 }) ?? true {
                bases = device.makeBuffer(length: firsts.count * 4 * 2, options: .storageModeShared)
            }
            if places.map({ $0.length < standing.count * MemoryLayout<Placed>.stride }) ?? true {
                places = device.makeBuffer(
                    length: standing.count * MemoryLayout<Placed>.stride * 2, options: .storageModeShared
                )
            }
            guard let bases, places != nil else { throw Failure.noMemory }
            firsts.withUnsafeBytes { bases.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
            write()
        }

        /// Where each lot's runs begin in `bases`.
        private var runsBefore: [Int] = []

        /// Writes where each lot stands, and stood, for the kernels.
        private func write() {
            guard let places else { return }
            let rows = places.contents().bindMemory(to: Placed.self, capacity: standing.count)
            for (index, stood) in standing.enumerated() {
                let part = stood.parts.first
                rows[index] = Placed(
                    now: part.flatMap { moves[$0] } ?? matrix_identity_float4x4,
                    before: part.flatMap { before[$0] } ?? matrix_identity_float4x4,
                    first: UInt32(runsBefore[index])
                )
            }
        }

        /// Hands a kernel the triangles: buffers 1 to 6, 9, 11 and 12, and
        /// texture 2.
        func bind(to encoder: MTLComputeCommandEncoder) {
            encoder.setBuffer(positions, offset: 0, index: 1)
            encoder.setBuffer(normals, offset: 0, index: 2)
            encoder.setBuffer(indices, offset: 0, index: 3)
            encoder.setBuffer(triangleMaterials, offset: 0, index: 4)
            encoder.setBuffer(materials, offset: 0, index: 5)
            encoder.setAccelerationStructure(structure, bufferIndex: 6)
            // Which the one over them refers to, and nothing else says so.
            for stood in standing { encoder.useResource(stood.lot.structure, usage: .read) }
            encoder.setTexture(decalPictures, index: 2)
            encoder.setBuffer(decals, offset: 0, index: 9)
            encoder.setBuffer(places, offset: 0, index: 11)
            encoder.setBuffer(bases, offset: 0, index: 12)
        }

        /// Marks the triangles of what is picked and of what is under the
        /// pointer, for the kernels to color (see `Uniforms.picked`), and
        /// of the parts in `faded`, for them to draw fainter
        /// (`Uniforms.faded`). Not while a pass that reads them is under
        /// way.
        func mark(
            selectedObjects: Set<Int>, selectedElements: [Int: Set<DimensionalElement>],
            hovered: DimensionalSubElement?, faded: Set<Int> = []
        ) {
            let marks = triangleMaterials.contents().bindMemory(to: UInt32.self, capacity: unmarked.count)
            var hoveredFace: UInt32?
            if let hovered, case let .face(face) = hovered.element { hoveredFace = UInt32(face) }
            let hoveredPart = hovered.map { Int32(truncatingIfNeeded: $0.objectID) }
            // Part by part, as the triangles come: what is picked of a
            // part is looked up once for all of its triangles.
            var part = Int32.min
            var whole = false
            var picked: Set<DimensionalElement>?
            var fainter = false
            for triangle in unmarked.indices {
                if parts[triangle] != part {
                    part = parts[triangle]
                    whole = selectedObjects.contains(Int(part))
                    picked = selectedElements[Int(part)]
                    fainter = !faded.isEmpty && faded.contains(Int(part))
                }
                var mark: UInt32 = fainter ? 4 : 0
                let face = faces[triangle]
                if part != .min, face > 0 || whole {
                    if whole || picked?.contains(.face(Int(face))) == true { mark |= 1 }
                    if part == hoveredPart, face == hoveredFace { mark |= 2 }
                }
                marks[triangle] = unmarked[triangle] | mark << 24
            }
        }
    }

    /// The studio's picture and where its light is, where the kernels can
    /// reach them.
    final class Studio: @unchecked Sendable {
        let picture: MTLTexture
        /// Where the studio's light is, for asking it directly (see
        /// `environmentTexture`).
        private let lampRows: MTLBuffer
        private let lampColumns: MTLBuffer

        nonisolated init(device: MTLDevice, queue: MTLCommandQueue, lighting: CanvasLighting = .current) throws {
            guard let studio = RayTracer.environmentTexture(on: device, queue: queue, lighting: lighting),
                  let rows = device.makeBuffer(bytes: studio.rows, length: studio.rows.count * 4, options: .storageModeShared),
                  let columns = device.makeBuffer(
                      bytes: studio.columns, length: studio.columns.count * 4, options: .storageModeShared
                  )
            else { throw Failure.noMemory }
            picture = studio.texture
            lampRows = rows
            lampColumns = columns
        }

        /// Hands a kernel the studio: texture 1, and buffers 7 and 8.
        func bind(to encoder: MTLComputeCommandEncoder) {
            encoder.setTexture(picture, index: 1)
            encoder.setBuffer(lampRows, offset: 0, index: 7)
            encoder.setBuffer(lampColumns, offset: 0, index: 8)
        }
    }

    /// A color written for a screen, as light: light is added up in its
    /// own measure.
    nonisolated static func light(_ color: SIMD3<Float>) -> SIMD3<Float> {
        func linear(_ c: Float) -> Float { c <= 0.04045 ? c / 12.92 : powf((c + 0.055) / 1.055, 2.4) }
        return SIMD3(linear(color.x), linear(color.y), linear(color.z))
    }

    /// Sets up to draw `model` as `viewpoint` sees it, in a picture of
    /// `width` by `height` pixels.
    init(
        model: DimensionalModel, viewpoint: Viewpoint, hiddenPart: Int? = nil, width: Int, height: Int,
        lighting: CanvasLighting = .current
    ) throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing,
              let queue = device.makeCommandQueue()
        else { throw Failure.noDevice }
        self.device = device
        self.queue = queue
        self.width = max(width, 1)
        self.height = max(height, 1)
        pipeline = try Self.pipeline("trace", on: device)

        let geometry = Geometry(model: model, hiddenPart: hiddenPart)
        guard !geometry.indices.isEmpty else { throw Failure.nothingToDraw }
        scene = try Scene(geometry, device: device, queue: queue)

        let target = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba32Float, width: self.width, height: self.height, mipmapped: false
        )
        target.usage = [.shaderRead, .shaderWrite]
        target.storageMode = .shared
        guard let accumulation = device.makeTexture(descriptor: target) else { throw Failure.noMemory }
        self.accumulation = accumulation
        studio = try Studio(device: device, queue: queue, lighting: lighting)
        uniforms = Uniforms(
            model: model, viewpoint: viewpoint, width: self.width, height: self.height, lighting: lighting
        )
    }

    /// How many rows of the picture a lot of commands does: as many as
    /// take the graphics about `bandTime`, found as it goes. In eights,
    /// which is how the kernel's threads are grouped.
    private var band = 64
    /// How long the graphics are kept by one lot of rows, in seconds: a
    /// good deal less than a frame, which is how long a canvas that has
    /// a frame to draw may have to wait for them.
    private static let bandTime = 0.004

    /// Adds `passes` passes to the picture, or fewer if the task is
    /// canceled.
    ///
    /// A band of rows at a time, each its own list of commands and waited
    /// for, and none while a canvas is at work (`CanvasHaste`). The
    /// graphics do one list of commands at a time, to its end: with every
    /// pass of a lot in one list, as it was, a canvas in any window that
    /// had a frame to draw waited behind all of them, for as long as a
    /// second, and a view turned while a render sharpened in another
    /// window stuck and jumped. A pass begun is finished, canceled or
    /// not, so that the picture is never of some rows more than others.
    func accumulate(passes: Int) async {
        let trace = Trace.begin("Ray trace passes")
        defer { trace.end() }
        let group = MTLSize(width: 8, height: 8, depth: 1)
        for _ in 0..<passes {
            uniforms.frame = UInt32(samples)
            var row = 0
            while row < height {
                while !CanvasHaste.isOver, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(25)) }
                guard let commands = queue.makeCommandBuffer(), let encoder = commands.makeComputeCommandEncoder()
                else { return }
                var first = UInt32(row)
                let rows = min(band, height - row)
                encoder.setComputePipelineState(pipeline)
                encoder.setTexture(accumulation, index: 0)
                encoder.setBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
                scene.bind(to: encoder)
                studio.bind(to: encoder)
                encoder.setBytes(&first, length: MemoryLayout<UInt32>.stride, index: 13)
                encoder.dispatchThreadgroups(
                    MTLSize(width: (width + 7) / 8, height: (rows + 7) / 8, depth: 1), threadsPerThreadgroup: group
                )
                encoder.endEncoding()
                await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                    commands.addCompletedHandler { _ in done.resume() }
                    commands.commit()
                }
                row += band
                // No more than twice or half as many at a step: one lot
                // that waited its turn says little of how long a row takes.
                let took = commands.gpuEndTime - commands.gpuStartTime
                if took > 0 {
                    let fitting = Double(band) * min(max(Self.bandTime / took, 0.5), 2)
                    band = min(max(Int(fitting) / 8 * 8, 8), (height + 7) / 8 * 8)
                }
            }
            samples += 1
            if Task.isCancelled { break }
        }
    }

    /// The picture so far, for a screen: toned down from the light it
    /// measures, over the canvas's own background where nothing was hit.
    func image() -> CGImage? {
        let count = width * height
        var light = [Float](repeating: 0, count: count * 4)
        accumulation.getBytes(
            &light, bytesPerRow: width * 16, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0
        )
        var bytes = [UInt8](repeating: 255, count: count * 4)
        let background: Float = 0.12
        light.withUnsafeBufferPointer { light in
            bytes.withUnsafeMutableBufferPointer { bytes in
                for pixel in 0..<count {
                    let at = pixel * 4
                    let cover = light[at + 3]
                    for channel in 0..<3 {
                        bytes[at + channel] = Self.byte(Self.toned(light[at + channel]) + background * (1 - cover))
                    }
                }
            }
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                  space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              )
        else { return nil }
        return context.makeImage()
    }

    /// A share of full brightness as a byte. A white surface part covering
    /// a pixel, as the floor does where it goes over to the canvas, comes
    /// to more than full with the background added in; and a pass that went
    /// wrong may leave a pixel not a number. Neither stops the picture.
    nonisolated static func byte(_ share: Float) -> UInt8 {
        guard share.isFinite else { return 0 }
        return UInt8(min(max(share, 0), 1) * 255 + 0.5)
    }

    /// Light as a screen can show it: a film's curve, which lets a lamp's
    /// reflection be white without the wall beside it being so, and then
    /// the screen's own.
    nonisolated static func toned(_ light: Float) -> Float {
        let x = max(light, 0) * exposure
        let filmed = min(max(x * (2.51 * x + 0.03) / (x * (2.43 * x + 0.59) + 0.14), 0), 1)
        return filmed <= 0.0031308 ? filmed * 12.92 : 1.055 * powf(filmed, 1 / 2.4) - 0.055
    }

    private nonisolated static let exposure: Float = 1.0

    /// How much more of the sun and less of the room the floor is lit by
    /// than a surface of its shade would be. Lit as the parts are, the
    /// lamps gave it three quarters of its light and the sun a quarter,
    /// so the model's shadow on it took a quarter off, which near white
    /// on the light canvas's floor, at the top of the film's curve, was
    /// next to nothing; RealityKit's sun gives its floor two thirds and
    /// draws a shadow anyone can see. These give the ray tracers' floor
    /// the same share about as brightly as before.
    nonisolated static let floorSun: Float = 2.7
    nonisolated static let floorRoom: Float = 0.6
    /// How much darker than the light floor its grid's lines are: more
    /// than RealityKit's floor has them (`CanvasGrid.lineDark`), since
    /// near white the film's curve takes most of a difference away, and
    /// the canvas's tracing at fewer pixels than the screen's, which the
    /// denoiser makes up, softens a line a pixel wide.
    nonisolated static let floorLineDark: Float = 0.6

    // MARK: Set-up

    /// The studio's picture (see `CanvasMaterials.studioImage`) as a texture,
    /// with the tables that say where its light is.
    ///
    /// Nearly all of the studio's light comes from a few lamps that fill a
    /// small part of the picture. A matt surface that looked for them by
    /// scattering at random would find one now and then, which is grain;
    /// asked for in proportion to how bright each part of the picture is,
    /// they are found every time. The tables are running totals of that
    /// brightness, down the rows and along each row, to pick from.
    nonisolated static func environmentTexture(
        on device: MTLDevice, queue: MTLCommandQueue, lighting: CanvasLighting = .current
    ) -> (texture: MTLTexture, rows: [Float], columns: [Float])? {
        guard let studio = CanvasMaterials.studioImage(for: lighting),
              let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB),
              let context = CGContext(
                  data: nil, width: studio.width, height: studio.height, bitsPerComponent: 32, bytesPerRow: 0,
                  space: space,
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
                      | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              )
        else { return nil }
        context.draw(studio, in: CGRect(x: 0, y: 0, width: studio.width, height: studio.height))
        guard let data = context.data else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float, width: studio.width, height: studio.height, mipmapped: false
        )
        descriptor.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        // Half floats, which every GPU can blend between; whole ones not all.
        let floats = data.bindMemory(to: Float.self, capacity: context.bytesPerRow * studio.height / 4)
        var halves = [Float16](repeating: 0, count: studio.width * studio.height * 4)
        var rows = [Float](repeating: 0, count: studio.height + 1)
        var columns = [Float](repeating: 0, count: studio.height * (studio.width + 1))
        var total = 0.0
        var rowTotals = [Double](repeating: 0, count: studio.height)
        for row in 0..<studio.height {
            // A row near the top or bottom of the picture is a small ring
            // of the sky, and counts for as much less.
            let ring = sin(Double.pi * (Double(row) + 0.5) / Double(studio.height))
            var running = 0.0
            var along = [Double](repeating: 0, count: studio.width + 1)
            for column in 0..<studio.width {
                let at = row * context.bytesPerRow / 4 + column * 4
                for channel in 0..<4 {
                    halves[(row * studio.width + column) * 4 + channel] = Float16(floats[at + channel])
                }
                let brightness = Double(0.2126 * floats[at] + 0.7152 * floats[at + 1] + 0.0722 * floats[at + 2])
                running += max(brightness, 1e-4) * ring
                along[column + 1] = running
            }
            for column in 0...studio.width {
                columns[row * (studio.width + 1) + column] = Float(along[column] / running)
            }
            rowTotals[row] = running
            total += running
        }
        var running = 0.0
        for row in 0..<studio.height {
            running += rowTotals[row]
            rows[row + 1] = Float(running / total)
        }
        halves.withUnsafeBytes {
            texture.replace(
                region: MTLRegionMake2D(0, 0, studio.width, studio.height), mipmapLevel: 0,
                withBytes: $0.baseAddress!, bytesPerRow: studio.width * 8
            )
        }
        return (texture, rows, columns)
    }

    private static var library: MTLLibrary?
    private static var compiled: [String: MTLComputePipelineState] = [:]

    /// The kernel of that name: `trace`, which this class runs, or one of
    /// the canvas's (see `LiveRayTracer`), all compiled together and once.
    static func pipeline(_ name: String, on device: MTLDevice) throws -> MTLComputePipelineState {
        if let made = compiled[name] { return made }
        let options = MTLCompileOptions()
        options.languageVersion = .version3_0
        do {
            let library = try library ?? device.makeLibrary(source: kernel + liveKernels, options: options)
            Self.library = library
            guard let function = library.makeFunction(name: name) else { throw Failure.noShader("no kernel") }
            let made = try device.makeComputePipelineState(function: function)
            compiled[name] = made
            return made
        } catch let failure as Failure {
            throw failure
        } catch {
            throw Failure.noShader("\(error)")
        }
    }

    private static let kernel = #"""
    #include <metal_stdlib>
    #include <metal_raytracing>
    using namespace metal;
    using namespace metal::raytracing;

    struct Uniforms {
        float4 eye;
        float4 forward;
        float4 right;
        float4 up;
        float4 sun;
        uint frame;
        uint orthographic;
        uint width;
        uint height;
        // the colors of what is picked and of what is under the pointer,
        // and how far each colors a face marked so
        float4 picked;
        float4 pointed;
        // the sun's color
        float4 sunColor;
        // the model's middle and its radius, and the floor's grid: its
        // step, how far the lines between have come in, whether it is drawn
        float4 middle;
        float4 grid;
        // how many of the picture's pixels go across one of the screen's
        float4 shown;
        // the cosine and sine of the studio's turn about Z from the world
        float4 turn;
        // what a part drawn fainter goes over to, and how far
        float4 faded;
    };

    // A triangle's material is the low three bytes of what the table has
    // for it; the top one is how it is marked: 1 picked, 2 under the
    // pointer, 4 drawn fainter.
    static uint materialOf(uint tagged) { return tagged & 0xffffffu; }

    struct Material {
        float4 colorRoughness;
        // metallic, transmission, refractive index, specular
        float4 optics;
        // where its decals are in the table of them, and how many; how
        // much of what is behind it the document shows it hiding; and
        // whether it is the floor
        float4 decals;
    };

    // Some of the model's triangles that a ray is tried against as one
    // thing: all that stands where it was built, or parts that a drag
    // moves together (see `Scene`).
    struct Placed {
        // from where its triangles were built to where it is drawn, and to
        // where it was drawn for the frame before
        float4x4 now;
        float4x4 before;
        // where the first triangles of its runs begin in the table of them
        uint first;
        uint spare0;
        uint spare1;
        uint spare2;
    };

    typedef intersection_result<triangle_data, instancing> Met;

    // Which of the model's triangles a ray met.
    static uint triangleMet(Met met, const device Placed *places, const device uint *bases) {
        return bases[places[met.instance_id].first + met.geometry_id] + met.primitive_id;
    }

    // A corner of a triangle, where what it is of is drawn.
    static float3 corner(const device packed_float3 *positions, uint index, float4x4 stands) {
        return (stands * float4(float3(positions[index]), 1.0f)).xyz;
    }

    // A point of something drawn at `stands`, where it was built: a drag
    // moves a thing and does not bend it.
    static float3 built(float3 point, float4x4 stands) {
        float3 from = point - stands[3].xyz;
        return float3(dot(from, stands[0].xyz), dot(from, stands[1].xyz), dot(from, stands[2].xyz));
    }

    // A picture on a face (see `RayTracer.rows`).
    struct Decal {
        // the middle of a flat face, or of a cylinder's axis, and the
        // cylinder's radius: none for a flat face, less than none for the
        // wall of a hole
        float4 origin;
        // across the face, and how solid the decal is
        float4 x;
        // up the face, and which picture it shows
        float4 y;
        float4 normal;
        // its middle from the face's, and the cosine and sine of its turn
        float4 place;
        // how wide and how high
        float4 size;
    };

    static float chance(thread uint &state) {
        state = state * 747796405u + 2891336453u;
        uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
        word = (word >> 22u) ^ word;
        return float(word >> 8) * (1.0f / 16777216.0f);
    }

    static uint mixed(uint x) {
        x ^= x >> 16; x *= 0x7feb352du; x ^= x >> 15; x *= 0x846ca68bu; x ^= x >> 16;
        return x;
    }

    // A direction in the world as the studio's picture has it, which may
    // be turned about Z from the world (`Uniforms.turn`), and back.
    static float3 intoStudio(float3 w, constant Uniforms &u) {
        return float3(u.turn.x * w.x + u.turn.y * w.y, -u.turn.y * w.x + u.turn.x * w.y, w.z);
    }

    static float3 outOfStudio(float3 w, constant Uniforms &u) {
        return float3(u.turn.x * w.x - u.turn.y * w.y, u.turn.y * w.x + u.turn.x * w.y, w.z);
    }

    // The studio's picture in the direction `w`, whose up is Z (the same
    // way round as `EnvironmentProbe` lays it).
    static float3 studio(texture2d<float> picture, float3 w) {
        constexpr sampler smooth(filter::linear, s_address::repeat, t_address::clamp_to_edge);
        float around = atan2(w.x, w.y) / (2.0f * M_PI_F) + 0.5f;
        float down = acos(clamp(w.z, -1.0f, 1.0f)) / M_PI_F;
        return picture.sample(smooth, float2(around - floor(around), down), level(0)).rgb;
    }

    // The last place in `table[first ... first + count]`, a running total
    // from 0 to 1, that is not past `xi`.
    static uint place(const device float *table, uint first, uint count, float xi) {
        uint low = 0, high = count;
        while (high - low > 1) {
            uint middle = (low + high) / 2;
            if (table[first + middle] <= xi) { low = middle; } else { high = middle; }
        }
        return low;
    }

    // How likely the lamps' tables are to give the direction `w`.
    static float lampLikelihood(
        texture2d<float> picture, const device float *rows, const device float *columns, float3 w
    ) {
        uint high = picture.get_height(), wide = picture.get_width();
        float around = atan2(w.x, w.y) / (2.0f * M_PI_F) + 0.5f;
        float polar = acos(clamp(w.z, -1.0f, 1.0f));
        uint row = min(uint(polar / M_PI_F * float(high)), high - 1);
        uint column = min(uint((around - floor(around)) * float(wide)), wide - 1);
        uint first = row * (wide + 1);
        return (rows[row + 1] - rows[row]) * float(high)
            * (columns[first + column + 1] - columns[first + column]) * float(wide)
            / (2.0f * M_PI_F * M_PI_F * max(sin(polar), 1e-4f));
    }

    // How much of the light from `origin` towards `towards` arrives: none
    // past anything solid, most of it past glass, and past what is shown
    // see-through as much as it does not hide.
    static float reach(
        instance_acceleration_structure structure, const device uint *triangleMaterials,
        const device Material *materials, const device Placed *places, const device uint *bases,
        float3 origin, float3 towards, float clearance
    ) {
        intersector<triangle_data, instancing> finder;
        finder.assume_geometry_type(geometry_type::triangle);
        finder.force_opacity(forced_opacity::opaque);
        ray shadow;
        shadow.origin = origin;
        shadow.direction = towards;
        shadow.min_distance = 0.0f;
        shadow.max_distance = INFINITY;
        float reaching = 1.0f;
        for (int pane = 0; pane < 6; pane++) {
            Met blocker = finder.intersect(shadow, structure, 0xffu);
            if (blocker.type == intersection_type::none) { return reaching; }
            Material blocking = materials[materialOf(triangleMaterials[triangleMet(blocker, places, bases)])];
            float passes = 1.0f - blocking.decals.z * (blocking.optics.y > 0.5f ? 0.1f : 1.0f);
            if (passes <= 0.0f || pane == 5) { return 0.0f; }
            reaching *= passes;
            shadow.origin += towards * (blocker.distance + clearance);
        }
        return reaching;
    }

    // What the decals on a face lay over it at `point`: their color, as
    // light and times how much of the face it hides there, and in `a` how
    // much of the face they hide between them.
    static float4 pictured(
        const device Decal *decals, uint first, uint count, texture2d_array<float> pictures, float3 point
    ) {
        constexpr sampler smooth(filter::linear, address::clamp_to_edge);
        float4 over = float4(0.0f);
        for (uint index = first; index < first + count; index++) {
            Decal decal = decals[index];
            float3 from = point - decal.origin.xyz;
            float radius = decal.origin.w;
            float2 at = float2(dot(from, decal.x.xyz), dot(from, decal.y.xyz));
            if (radius != 0.0f) {
                // Round a cylinder across is along the surface, and comes
                // by again a turn later.
                float3 out = (from - decal.y.xyz * at.y) / radius;
                float turn = 2.0f * M_PI_F * abs(radius);
                float away = radius * atan2(dot(out, decal.x.xyz), dot(out, decal.normal.xyz)) - decal.place.x;
                at.x = decal.place.x + away - turn * rint(away / turn);
            }
            at -= decal.place.xy;
            float2 uv = float2(
                dot(at, decal.place.zw), dot(at, float2(-decal.place.w, decal.place.z))
            ) / decal.size.xy + 0.5f;
            if (uv.x < 0.0f || uv.x > 1.0f || uv.y < 0.0f || uv.y > 1.0f) { continue; }
            float4 color = pictures.sample(smooth, float2(uv.x, 1.0f - uv.y), uint(decal.y.w), level(0)) * decal.x.w;
            over = color + over * (1.0f - color.a);
        }
        return over;
    }

    static float shadowing(float cosine, float alpha) {
        return 2.0f * cosine / (cosine + sqrt(alpha * alpha + (1.0f - alpha * alpha) * cosine * cosine));
    }

    // What a surface sends towards `out` of light arriving from `in`, by
    // the cosine of how squarely it arrives: what it scatters, `matt`, and
    // the gloss over it, which reflects `mirror` head on and more at a
    // glance. `likelihood` is how likely the bounce is to pick `in` when it
    // follows the gloss `glossy` of the time.
    static float3 answered(
        float3 n, float3 out, float3 in, float3 matt, float3 mirror, float alpha, float glossy,
        thread float &likelihood
    ) {
        float ni = dot(n, in), no = max(dot(n, out), 1e-3f);
        likelihood = 0.0f;
        if (ni <= 0.0f) { return float3(0.0f); }
        float3 halfway = normalize(in + out);
        float nh = clamp(dot(n, halfway), 0.0f, 1.0f), oh = max(dot(out, halfway), 1e-4f);
        float spread = nh * nh * (alpha * alpha - 1.0f) + 1.0f;
        float facets = alpha * alpha / (M_PI_F * spread * spread);
        float3 glance = mirror + (1.0f - mirror) * pow(1.0f - clamp(oh, 0.0f, 1.0f), 5.0f);
        likelihood = glossy * facets * nh / (4.0f * oh) + (1.0f - glossy) * ni / M_PI_F;
        return glance * (facets * shadowing(ni, alpha) * shadowing(no, alpha) / (4.0f * no))
            + matt * (1.0f - glance) * (ni / M_PI_F);
    }

    static void frame(float3 n, thread float3 &a, thread float3 &b) {
        float3 other = abs(n.z) < 0.9f ? float3(0, 0, 1) : float3(1, 0, 0);
        a = normalize(cross(other, n));
        b = cross(n, a);
    }

    // A direction about `n`, likelier the nearer it: how a matt surface
    // scatters.
    static float3 scattered(float3 n, float2 xi) {
        float3 a, b;
        frame(n, a, b);
        float r = sqrt(xi.x), phi = 2.0f * M_PI_F * xi.y;
        return normalize(a * (r * cos(phi)) + b * (r * sin(phi)) + n * sqrt(max(0.0f, 1.0f - xi.x)));
    }

    // The facet a rough surface turns to the light: `n` itself for a
    // mirror, and spread about it as `alpha` grows.
    static float3 facet(float3 n, float alpha, float2 xi) {
        float3 a, b;
        frame(n, a, b);
        float phi = 2.0f * M_PI_F * xi.x;
        float cosine = sqrt((1.0f - xi.y) / (1.0f + (alpha * alpha - 1.0f) * xi.y));
        float sine = sqrt(max(0.0f, 1.0f - cosine * cosine));
        return normalize(a * (sine * cos(phi)) + b * (sine * sin(phi)) + n * cosine);
    }

    // Where a ray inside glass lands.
    //
    // Glass often has something standing right against it, as a lens does
    // on its mount or a block on a plate: the far side of the glass and
    // the face of the other thing are the same distance off, and which of
    // the two a ray finds is the toss of a coin from pixel to pixel. What
    // is there is this: light that meets the glass's skin at too much of a
    // glance to leave is turned back by it, whatever stands behind; the
    // rest goes out and meets the other thing at once. So of the two it is
    // the glass that is met where the ray would be turned back, and the
    // other thing otherwise, whichever was found.
    struct Landing {
        uint triangle;
        // which lot the triangle is of
        uint lot;
        float2 across;
        float3 origin;
        float distance;
    };

    static Landing landed(
        instance_acceleration_structure structure, const device packed_float3 *positions,
        const device uint *indices, const device uint *triangleMaterials, const device Material *materials,
        const device Placed *places, const device uint *bases,
        ray r, uint triangle, uint lot, float2 across, float distance, float clearance
    ) {
        Landing landing;
        landing.triangle = triangle;
        landing.lot = lot;
        landing.across = across;
        landing.origin = r.origin;
        landing.distance = distance;
        float3 d = r.direction;
        float4x4 stands = places[lot].now;
        float3 p0 = corner(positions, indices[triangle * 3], stands);
        float3 p1 = corner(positions, indices[triangle * 3 + 1], stands);
        float3 p2 = corner(positions, indices[triangle * 3 + 2], stands);
        float3 flat = normalize(cross(p1 - p0, p2 - p0));
        bool leaving = dot(flat, d) > 0.0f;
        Material material = materials[materialOf(triangleMaterials[triangle])];
        bool glass = material.optics.y > 0.5f && material.decals.z >= 1.0f;
        if (glass && !leaving) { return landing; }

        ray probe;
        probe.origin = r.origin + d * (distance - clearance);
        probe.direction = d;
        probe.min_distance = 0.0f;
        probe.max_distance = clearance * 4.0f;
        intersector<triangle_data, instancing> other;
        other.assume_geometry_type(geometry_type::triangle);
        other.force_opacity(forced_opacity::opaque);
        other.set_triangle_front_facing_winding(winding::clockwise);
        if (glass) {
            // The glass's skin, from inside: unless it turns the ray
            // back, what faces the ray right behind it.
            if (length_squared(refract(d, -flat, material.optics.z)) < 1e-8f) { return landing; }
            other.set_triangle_cull_mode(triangle_cull_mode::back);
            Met against = other.intersect(probe, structure, 0xffu);
            if (against.type == intersection_type::none) { return landing; }
            uint found = triangleMet(against, places, bases);
            Material behind = materials[materialOf(triangleMaterials[found])];
            if (behind.optics.y > 0.5f) { return landing; }
            landing.triangle = found;
            landing.lot = against.instance_id;
            landing.across = against.triangle_barycentric_coord;
            landing.origin = probe.origin;
            landing.distance = against.distance;
        } else {
            // Something else: the glass's skin instead, if that is right
            // here and turns the ray back.
            other.set_triangle_cull_mode(triangle_cull_mode::front);
            Met against = other.intersect(probe, structure, 0xffu);
            if (against.type == intersection_type::none) { return landing; }
            uint found = triangleMet(against, places, bases);
            Material skin = materials[materialOf(triangleMaterials[found])];
            if (skin.optics.y <= 0.5f || skin.decals.z < 1.0f) { return landing; }
            float4x4 stood = places[against.instance_id].now;
            float3 q0 = corner(positions, indices[found * 3], stood);
            float3 q1 = corner(positions, indices[found * 3 + 1], stood);
            float3 q2 = corner(positions, indices[found * 3 + 2], stood);
            float3 out = normalize(cross(q1 - q0, q2 - q0));
            if (dot(out, d) > 0.0f) { out = -out; }
            if (length_squared(refract(d, out, skin.optics.z)) >= 1e-8f) { return landing; }
            landing.triangle = found;
            landing.lot = against.instance_id;
            landing.across = against.triangle_barycentric_coord;
            landing.origin = probe.origin;
            landing.distance = against.distance;
        }
        return landing;
    }

    // The lines of one step of the floor's grid where a pixel of the
    // screen covers `wide` of the floor at `p`, across X and across Y:
    // `width` of those pixels wide whatever the view, as
    // `CanvasMaterials.floor` draws them, and gone where the step is down
    // to a few pixels.
    static float floorLines(float2 p, float cell, float2 wide, float width) {
        float2 off = abs(fract(p / cell + 0.5f) - 0.5f) * cell / max(wide, float2(1e-9f));
        float2 on = clamp(0.5f + width * 0.5f - off, 0.0f, 1.0f);
        return max(on.x, on.y) * (1.0f - smoothstep(cell * 0.06f, cell * 0.25f, max(wide.x, wide.y)));
    }

    // The floor at `point`, met by a ray along `d` that has come `along`:
    // its color, ruled with the sketch's grid at the step the view has
    // it at, and in `a` how much of it is there at all. It goes over to
    // whatever is behind it with distance from the model, so that it has
    // no edge and no horizon (see `CanvasMaterials.floor`, which draws
    // the same).
    static float4 ruled(float3 color, float3 point, float3 d, float along, constant Uniforms &u) {
        float radius = u.middle.w, step = u.grid.x, coming = u.grid.y;
        float pixel = (u.orthographic != 0 ? 1.0f : along) * length(u.up.xyz) * 2.0f / float(u.height) * u.shown.x;
        // A pixel's patch of the floor is drawn out along the way the eye
        // looks, by how low it looks, and not across it: a line running
        // away from the eye is no wider for it.
        float low = 1.0f / max(abs(d.z), 0.05f);
        float2 away = length(d.xy) > 1e-6f ? normalize(d.xy) : float2(1.0f, 0.0f);
        float2 wide = pixel * sqrt(away * away * (low * low) + away.yx * away.yx);
        float light = \#(CanvasGrid.light)f;
        float thin = \#(CanvasGrid.thinLine)f, thick = \#(CanvasGrid.thickLine)f;
        float on = u.grid.z < 0.5f ? 0.0f : max(
            floorLines(point.xy, step, wide, thin) * light * coming,
            max(
                floorLines(point.xy, step * 10.0f, wide, mix(thin, thick, coming)) * mix(light, 1.0f, coming),
                floorLines(point.xy, step * 100.0f, wide, thick)
            )
        );
        float3 line = color.x < 0.5f
            ? mix(color, float3(1.0f), \#(CanvasGrid.lineLight)f) : mix(color, float3(0.0f), \#(floorLineDark)f);
        // None at all where it is turned off or the eye is under it: the
        // ray goes straight on past it.
        float there = u.grid.w * (1.0f - smoothstep(
            \#(CanvasGrid.begins)f * radius, \#(CanvasGrid.ends)f * radius, distance(point.xy, u.middle.xy)
        ));
        return float4(mix(color, line, on), there);
    }

    // The first surface the eye's ray comes to that it does not go
    // straight on past: where, which way it faces, and what it is made
    // of. `met` is zero if there was none. The canvas's denoiser goes
    // by it (see `sight`). Glass is gone straight on past too, bent as it
    // bends: what the denoiser is told of is what is seen through it, as
    // the glass leaves it colored, since that is what the pixel shows
    // and what moves in it as the view turns. Told of the glass's own
    // face instead, it smears whatever is behind it.
    struct First {
        float3 point;
        // where that point of the surface was for the frame before, which
        // is elsewhere if a drag has moved what it is of since
        float3 before;
        float3 normal;
        float3 matt;
        float3 mirror;
        float roughness;
        float met;
        // how far the path went on from there before it met something
        // else, or less than zero if it never did
        float onward;
    };

    // The light that comes to the eye through the pixel `at`, at `within`
    // of the way across and down it, along one path that chance picks;
    // and in `a` whether the eye's ray met anything.
    //
    // A `forced` path goes through every face of glass the eye's ray
    // comes to rather than off it, counted for as much as goes through,
    // so that `first` is the same surface every frame and not, one frame
    // in twenty, whatever the glass reflects. The paths followed beside
    // it make up for what it leaves out: each counts what comes off the
    // glass `boost` times over, which is as many paths as there are over
    // as many as are not forced.
    static float4 followed(
        uint2 at, float2 within, thread uint &state, thread First &first, bool forced, float boost,
        texture2d<float> picture,
        constant Uniforms &u,
        const device packed_float3 *positions,
        const device packed_float3 *normals,
        const device uint *indices,
        const device uint *triangleMaterials,
        const device Material *materials,
        instance_acceleration_structure structure,
        const device float *lampRows,
        const device float *lampColumns,
        texture2d_array<float> pictures,
        const device Decal *decals,
        const device Placed *places,
        const device uint *bases
    ) {
        float clearance = u.eye.w;
        first.met = 0.0f;
        first.onward = -1.0f;
        bool second = false;
        float x = (float(at.x) + within.x) / float(u.width) * 2.0f - 1.0f;
        float y = 1.0f - (float(at.y) + within.y) / float(u.height) * 2.0f;
        ray r;
        r.min_distance = 0.0f;
        r.max_distance = INFINITY;
        if (u.orthographic != 0) {
            r.origin = u.eye.xyz + u.right.xyz * x + u.up.xyz * y;
            r.direction = u.forward.xyz;
        } else {
            r.origin = u.eye.xyz;
            r.direction = normalize(u.forward.xyz + u.right.xyz * x + u.up.xyz * y);
        }

        intersector<triangle_data, instancing> finder;
        finder.assume_geometry_type(geometry_type::triangle);
        finder.force_opacity(forced_opacity::opaque);

        float3 light = float3(0.0f);
        float3 carried = float3(1.0f);
        float cover = 1.0f;
        bool inside = false;
        // How likely the ray's direction was where it last left a surface,
        // which had also asked the studio's lamps directly: what it finds
        // of the studio is shared with that. Zero off glass, which asked
        // nothing.
        float bounced = 0.0f;
        // Still the eye's own ray, gone on past only what is shown
        // see-through.
        bool straight = true;
        // Still on the way to the first surface, through glass or past
        // what is see-through.
        bool guiding = true;
        for (int bounce = 0; bounce < 14; bounce++) {
            Met hit = finder.intersect(r, structure, 0xffu);
            if (hit.type == intersection_type::none) {
                // Past everything: the canvas's background for the eye's
                // own ray, the studio for one that has bounced.
                if (straight) {
                    cover = 0.0f;
                } else {
                    float3 seen = intoStudio(r.direction, u);
                    float asked = bounced > 0.0f ? lampLikelihood(picture, lampRows, lampColumns, seen) : 0.0f;
                    light += carried * studio(picture, seen) * (bounced > 0.0f ? bounced / (bounced + asked) : 1.0f);
                }
                break;
            }
            uint triangle = triangleMet(hit, places, bases);
            uint lot = hit.instance_id;
            float2 across = hit.triangle_barycentric_coord;
            float3 from = r.origin;
            float along = hit.distance;
            if (second) {
                first.onward = hit.distance;
                second = false;
            }
            if (inside) {
                Landing landing = landed(
                    structure, positions, indices, triangleMaterials, materials, places, bases,
                    r, triangle, lot, across, along, clearance
                );
                triangle = landing.triangle;
                lot = landing.lot;
                across = landing.across;
                from = landing.origin;
                along = landing.distance;
            }
            uint i0 = indices[triangle * 3], i1 = indices[triangle * 3 + 1], i2 = indices[triangle * 3 + 2];
            // Where the lot it is of is drawn, which is where it was built
            // unless a drag has moved it.
            float4x4 stands = places[lot].now;
            float3 p0 = corner(positions, i0, stands), p1 = corner(positions, i1, stands);
            float3 p2 = corner(positions, i2, stands);
            float3 flat = normalize(cross(p1 - p0, p2 - p0));
            float3 d = r.direction;
            // Whichever way the triangle was wound, the side the ray came to.
            if (dot(flat, d) > 0.0f) { flat = -flat; }
            float3 n = (stands * float4(float3(normals[i0]) * (1.0f - across.x - across.y)
                + float3(normals[i1]) * across.x + float3(normals[i2]) * across.y, 0.0f)).xyz;
            n = length_squared(n) > 1e-12f ? normalize(n) : flat;
            if (dot(n, flat) < 0.0f) { n = -n; }
            if (dot(n, d) > -1e-4f) { n = flat; }
            float3 point = from + d * along;

            uint tagged = triangleMaterials[triangle];
            Material material = materials[materialOf(tagged)];
            float3 color = material.colorRoughness.rgb;
            float roughness = max(material.colorRoughness.w, 0.02f);
            float alpha = roughness * roughness;
            float metallic = material.optics.x;
            float specular = material.optics.w;
            float facing = clamp(-dot(d, n), 0.0f, 1.0f);
            float transmission = material.optics.y;
            // What is picked, or under the pointer, is colored so and
            // glows a little, so that a mirror picked shows it too.
            float3 glow = float3(0.0f);
            if (((tagged >> 24u) & 3u) != 0u) {
                float4 mark = (tagged >> 24u) & 2u ? u.pointed : u.picked;
                color = mix(color, mark.rgb, mark.a);
                glow = mark.rgb * mark.a * 0.35f;
            }

            // A decal on the face: its picture over the face's own color,
            // and lit as the face is. On metal or glass it is neither: as
            // often as it hides the face there, the ray meets a matt
            // surface of the picture's color instead.
            if (material.decals.y > 0.5f) {
                // Laid where the face was built.
                float4 over = pictured(
                    decals, uint(material.decals.x), uint(material.decals.y), pictures, built(point, stands)
                );
                if (over.a > 1e-4f) {
                    if (metallic > 0.0f || transmission > 0.5f) {
                        if (chance(state) < over.a) {
                            color = over.rgb / over.a;
                            metallic = 0.0f;
                            transmission = 0.0f;
                            specular = 1.0f;
                            roughness = 0.5f;
                            alpha = roughness * roughness;
                        }
                    } else {
                        color = color * (1.0f - over.a) + over.rgb;
                    }
                }
            }

            // What is drawn fainter, and neither picked nor pointed at,
            // answers so much less of the light and is so much of the
            // canvas's color instead, whatever lights it (as
            // `CanvasMaterials` fades it).
            if ((tagged >> 24u) == 4u) {
                color *= 1.0f - u.faded.a;
                glow = u.faded.rgb * u.faded.a;
            }

            // Something shown see-through: as often as it does not hide
            // what is behind it, the ray goes on past it as though it were
            // not there, neither bent nor tinted, which is how a view
            // blends it over what is behind.
            float opacity = material.decals.z;
            // The floor is there by degrees. To the eye's own ray it is
            // so much of the floor over so much of what is behind it; to
            // any other it is there as often as that.
            if (material.decals.w > 0.5f) {
                float4 floor = ruled(color, point, d, along, u);
                color = floor.rgb;
                if (!straight) {
                    opacity = floor.a;
                } else if (floor.a < 0.002f) {
                    opacity = 0.0f;
                } else {
                    cover = floor.a;
                    carried *= floor.a;
                }
            }
            if (opacity < 1.0f && chance(state) >= opacity) {
                r.origin = point - flat * clearance;
                continue;
            }
            if (guiding && transmission <= 0.5f) {
                // Colored by the glass it is seen through, if any.
                float3 through = min(carried, float3(1.0f));
                first.point = point;
                first.before = (places[lot].before * float4(built(point, stands), 1.0f)).xyz;
                first.normal = n;
                first.matt = color * (1.0f - metallic) * through;
                first.mirror = mix(float3(0.04f * specular), color, metallic) * through;
                first.roughness = roughness;
                first.met = 1.0f;
                second = true;
                guiding = false;
            }
            straight = false;
            light += carried * glow;

            if (transmission > 0.5f) {
                // Something light goes through. A little of it comes off
                // the surface, more the more it glances; the rest bends
                // on its way in and again on its way out.
                float index = material.optics.z;
                float base = (index - 1.0f) / (index + 1.0f);
                base *= base;
                float glance = base + (1.0f - base) * pow(1.0f - facing, 5.0f);
                float3 bent = refract(d, n, inside ? index : 1.0f / index);
                bool trapped = length_squared(bent) < 1e-8f;
                float back = trapped ? 1.0f : clamp(max(glance * specular, metallic), 0.0f, 1.0f);
                bool off;
                if (guiding && forced && !trapped) {
                    off = false;
                    carried *= 1.0f - back;
                } else {
                    off = chance(state) < back;
                    if (off && guiding && !trapped) {
                        carried *= boost;
                        guiding = false;
                    }
                }
                if (off) {
                    r.direction = reflect(d, n);
                    r.origin = point + flat * clearance;
                } else {
                    r.direction = normalize(bent);
                    r.origin = point - flat * clearance;
                    // Its color is what it takes out of the light inside.
                    if (!inside) { carried *= color; }
                    inside = !inside;
                }
                bounced = 0.0f;
                continue;
            }

            bool asMetal = chance(state) < metallic;
            // What it reflects head on, as a mirror does: its own color
            // for a metal, a few parts in a hundred for anything else.
            float3 mirror = asMetal ? color : float3(0.04f * specular);
            float3 matt = asMetal ? float3(0.0f) : color;
            float3 out = -d;
            // How often the next ray follows the gloss rather than the
            // scatter: as often as the gloss matters, seen from here.
            float glossy = asMetal ? 1.0f
                : clamp(mirror.x + (1.0f - mirror.x) * pow(1.0f - facing, 5.0f), 0.08f, 0.92f);
            float likelihood;
            bool onFloor = material.decals.w > 0.5f;

            // The sun, which no bounce would ever find: asked for directly,
            // from somewhere on its disc so that a shadow's edge is soft.
            float3 a, b;
            frame(u.sun.xyz, a, b);
            float2 disc = float2(chance(state), chance(state)) * 2.0f - 1.0f;
            float3 sunward = normalize(u.sun.xyz + (a * disc.x + b * disc.y) * 0.02f);
            if (dot(n, sunward) > 0.0f && dot(flat, sunward) > 0.0f) {
                float reaching = reach(
                    structure, triangleMaterials, materials, places, bases, point + flat * clearance, sunward, clearance
                );
                if (reaching > 0.0f) {
                    // The sun's own glint is a point of any brightness;
                    // held to what the lamps' reflections come to.
                    float3 answer = min(answered(n, out, sunward, matt, mirror, alpha, glossy, likelihood), float3(12.0f));
                    light += carried * answer * u.sunColor.rgb * (u.sun.w * reaching * (onFloor ? \#(floorSun)f : 1.0f));
                }
            }
            // The floor takes less of the room than it would, as it takes
            // more of the sun: what it is lit by after this.
            if (onFloor) { carried *= \#(floorRoom)f; }

            // The studio's lamps: asked for where the studio is bright
            // rather than waited for, and shared fairly with the bounce
            // below, which finds the same lamps its own way.
            {
                uint high = picture.get_height(), wide = picture.get_width();
                float xi = chance(state);
                uint row = place(lampRows, 0, high, xi);
                float rowShare = lampRows[row + 1] - lampRows[row];
                float v = (float(row) + (xi - lampRows[row]) / max(rowShare, 1e-12f)) / float(high);
                xi = chance(state);
                uint first = row * (wide + 1);
                uint column = place(lampColumns, first, wide, xi);
                float columnShare = lampColumns[first + column + 1] - lampColumns[first + column];
                float across = (float(column) + (xi - lampColumns[first + column]) / max(columnShare, 1e-12f)) / float(wide);
                float polar = v * M_PI_F, turn = (across - 0.5f) * 2.0f * M_PI_F;
                float3 lampward = outOfStudio(float3(sin(polar) * sin(turn), sin(polar) * cos(turn), cos(polar)), u);
                float asked = rowShare * float(high) * columnShare * float(wide)
                    / (2.0f * M_PI_F * M_PI_F * max(sin(polar), 1e-4f));
                if (dot(n, lampward) > 0.0f && dot(flat, lampward) > 0.0f && asked > 0.0f) {
                    float3 answer = answered(n, out, lampward, matt, mirror, alpha, glossy, likelihood);
                    float reaching = reach(
                        structure, triangleMaterials, materials, places, bases, point + flat * clearance, lampward,
                        clearance
                    );
                    if (reaching > 0.0f) {
                        constexpr sampler smooth(filter::linear, s_address::repeat, t_address::clamp_to_edge);
                        float3 lamp = picture.sample(smooth, float2(across, v), level(0)).rgb;
                        light += carried * answer * lamp * (reaching / (asked + likelihood));
                    }
                }
            }

            // And on: off a facet of the gloss, or scattered.
            float3 onward;
            if (chance(state) < glossy) {
                onward = reflect(d, facet(n, alpha, float2(chance(state), chance(state))));
            } else {
                onward = scattered(n, float2(chance(state), chance(state)));
            }
            if (dot(onward, flat) <= 0.0f || dot(onward, n) <= 0.0f) { break; }
            float3 answer = answered(n, out, onward, matt, mirror, alpha, glossy, likelihood);
            if (likelihood <= 0.0f) { break; }
            carried *= answer / likelihood;
            bounced = likelihood;
            r.direction = onward;
            r.origin = point + flat * clearance;

            // A ray that carries little is dropped, by chance, and the
            // ones kept made up for it.
            if (bounce > 3) {
                float worth = clamp(max(carried.x, max(carried.y, carried.z)), 0.05f, 1.0f);
                if (chance(state) > worth) { break; }
                carried /= worth;
            }
        }

        // One freak path would leave a white speck for hundreds of passes.
        return float4(min(light, float3(24.0f)), cover);
    }

    kernel void trace(
        uint2 within_band [[thread_position_in_grid]],
        texture2d<float, access::read_write> accumulation [[texture(0)]],
        texture2d<float> picture [[texture(1)]],
        constant Uniforms &u [[buffer(0)]],
        const device packed_float3 *positions [[buffer(1)]],
        const device packed_float3 *normals [[buffer(2)]],
        const device uint *indices [[buffer(3)]],
        const device uint *triangleMaterials [[buffer(4)]],
        const device Material *materials [[buffer(5)]],
        instance_acceleration_structure structure [[buffer(6)]],
        const device float *lampRows [[buffer(7)]],
        const device float *lampColumns [[buffer(8)]],
        texture2d_array<float> pictures [[texture(2)]],
        const device Decal *decals [[buffer(9)]],
        const device Placed *places [[buffer(11)]],
        const device uint *bases [[buffer(12)]],
        // The row of the picture that this lot of rows begins at: a pass
        // is made a band at a time (see `RayTracer.accumulate`).
        constant uint &firstRow [[buffer(13)]]
    ) {
        uint2 at = uint2(within_band.x, within_band.y + firstRow);
        if (at.x >= u.width || at.y >= u.height) { return; }
        uint state = mixed(at.x + at.y * u.width) ^ mixed(u.frame * 9781u + 17u);
        // Through somewhere in the pixel, a different place each pass,
        // which is what smooths the edges.
        float2 within = float2(chance(state), chance(state));
        First first;
        float4 now = followed(
            at, within, state, first, false, 1.0f, picture, u, positions, normals, indices, triangleMaterials, materials,
            structure, lampRows, lampColumns, pictures, decals, places, bases
        );
        float4 before = accumulation.read(at);
        accumulation.write((before * float(u.frame) + now) / float(u.frame + 1u), at);
    }
    """#
}
