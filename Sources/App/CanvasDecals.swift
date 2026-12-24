// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import CoreGraphics
import DimensionalCore
import ImageIO
import Metal
import RealityKit
import simd

/// The pictures on the parts' faces, in a `CanvasScene`.
///
/// Each is an entity of its own under its part's: a patch of the face's
/// triangles, already cut to the picture and lifted a hair off the face (see
/// `DecalPatch`), wearing the picture as a texture. The part's own mesh has
/// no knowledge of it, so faces and edges are numbered, lit up and picked
/// exactly as without, and moving a decal uploads its patch and nothing of
/// the part.
///
/// Kept as the parts are: a patch is made again only when its revision says
/// that what is drawn of it changed, and a picture becomes a texture once,
/// however many decals show it.
@MainActor
final class CanvasDecals {
    private struct Key: Hashable {
        var part: Int
        var decal: UUID
    }

    /// One drawn decal and what it last showed.
    private final class Record {
        let entity: ModelEntity
        var revision: Int
        var image: DecalImage
        var opacity: Float
        var look: Look?

        init(entity: ModelEntity, patch: DecalPatch) {
            self.entity = entity
            revision = patch.revision
            image = patch.image
            opacity = patch.opacity
        }
    }

    /// What a decal's material depends on.
    private struct Look: Equatable {
        var style: Viewpoint.DrawStyle
        var image: DecalImage
        var opacity: Float
    }

    /// A picture as the GPU has it, and whether any of it is clear.
    private struct Picture {
        var texture: TextureResource
        var isClear: Bool
    }

    private var records: [Key: Record] = [:]
    /// Nil for a picture that could not be made a texture of, so that it is
    /// not tried again at every edit.
    private var pictures: [DecalImage: Picture?] = [:]

    /// Brings the decals in line with `model`. `home` gives the entity a
    /// part is drawn by, which its decals go under so as to be hidden,
    /// lit and reflected with it.
    func sync(_ model: DimensionalModel, home: (Int) -> Entity?) {
        var present = Set<Key>()
        for part in model.parts {
            // One with nothing to draw is off the edge of its face.
            for patch in part.decals where !patch.indices.isEmpty {
                let key = Key(part: part.id, decal: patch.id)
                guard let parent = home(part.id) else { continue }
                present.insert(key)
                if let record = records[key] {
                    if record.entity.parent !== parent { parent.addChild(record.entity) }
                    guard record.revision != patch.revision else { continue }
                    guard let mesh = Self.mesh(of: patch) else { continue }
                    record.entity.model?.mesh = mesh
                    record.revision = patch.revision
                    record.image = patch.image
                    record.opacity = patch.opacity
                } else {
                    guard let mesh = Self.mesh(of: patch) else { continue }
                    let entity = ModelEntity(mesh: mesh, materials: [])
                    entity.name = "decal"
                    // It lies on the face, which casts the shadow for both.
                    entity.components.set(DynamicLightShadowComponent(castsShadow: false))
                    parent.addChild(entity)
                    records[key] = Record(entity: entity, patch: patch)
                }
            }
        }
        for (key, record) in records where !present.contains(key) {
            record.entity.removeFromParent()
            records[key] = nil
        }
        let used = Set(records.values.map(\.image))
        pictures = pictures.filter { used.contains($0.key) }
    }

    /// Shows the decals as `appearance` asks: in Visualized always, in
    /// Shaded unless they are switched off, and in neither where the faces
    /// are colored by something a picture would cover.
    func apply(_ appearance: CanvasScene.Appearance) {
        let style = appearance.drawStyle
        // The ray tracer draws them itself, lit as their faces are.
        let shows = !appearance.showsFinishes && !appearance.isRayTraced
            && (style == .visualized || (style == .shaded && appearance.lines.decals))
        for record in records.values {
            if record.entity.isEnabled != shows { record.entity.isEnabled = shows }
            guard shows else { continue }
            // Faded behind a sketch as the face under it is, by showing
            // more of that face.
            let amount = CanvasPalette.of(light: appearance.isLight).sketchFade(share: appearance.fade)
            let opacity = record.opacity * (1 - amount)
            let look = Look(style: style, image: record.image, opacity: opacity)
            guard record.look != look else { continue }
            record.look = look
            let picture = pictures[record.image] ?? {
                let made = Self.picture(of: record.image)
                pictures[record.image] = .some(made)
                return made
            }()
            record.entity.model?.materials = [
                CanvasMaterials.decal(
                    picture?.texture, isClear: picture?.isClear ?? false, opacity: opacity, style: style
                ),
            ]
        }
    }

    /// How many decals are drawn, for the debug snapshot to say.
    var count: Int { records.count }

    private static func mesh(of patch: DecalPatch) -> MeshResource? {
        guard !patch.indices.isEmpty else { return nil }
        var descriptor = MeshDescriptor(name: "decal")
        descriptor.positions = MeshBuffers.Positions(patch.vertices.map(\.position))
        descriptor.normals = MeshBuffers.Normals(patch.vertices.map(\.normal))
        descriptor.textureCoordinates = MeshBuffers.TextureCoordinates(patch.vertices.map(\.uv))
        descriptor.primitives = .triangles(patch.indices)
        do {
            return try MeshResource.generate(from: [descriptor])
        } catch {
            print("Dimensional: could not draw a decal: \(error)")
            return nil
        }
    }

    /// The most pixels along a picture's longer side that are kept: more
    /// than that is more than a face on screen can show.
    private static let largestSide = 4096

    private static func picture(of image: DecalImage) -> Picture? {
        // Decoded the way up it says it is, which a camera's JPEG may not
        // be stored as.
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: largestSide,
        ]
        guard let source = CGImageSourceCreateWithData(image.data as CFData, nil),
              let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let texture = try? TextureResource(image: decoded, options: .init(semantic: .color))
        else {
            print("Dimensional: could not read a decal's picture")
            return nil
        }
        let isClear: Bool = switch decoded.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: false
        default: true
        }
        return Picture(texture: texture, isClear: isClear)
    }
}

extension CanvasMaterials {
    /// A decal: its picture, lit as the face under it is, and seen through
    /// wherever the picture is clear and as far as the decal is.
    ///
    /// Opaque where it can be: RealityKit casts no shadow onto a surface it
    /// blends, and draws blended things in an order of its own.
    static func decal(
        _ texture: TextureResource?, isClear: Bool, opacity: Float, style: Viewpoint.DrawStyle
    ) -> RealityKit.Material {
        var material = PhysicallyBasedMaterial()
        if let texture {
            // The picture stops at its edges rather than starting again.
            let sampler = MTLSamplerDescriptor()
            sampler.minFilter = .linear
            sampler.magFilter = .linear
            sampler.mipFilter = .linear
            sampler.sAddressMode = .clampToEdge
            sampler.tAddressMode = .clampToEdge
            sampler.maxAnisotropy = 8
            material.baseColor = .init(
                tint: .white, texture: .init(texture, sampler: .init(sampler))
            )
        } else {
            // A picture that could not be read still shows where it is.
            material.baseColor = .init(tint: .gray)
        }
        material.roughness = style == .visualized ? 0.5 : 0.45
        material.metallic = 0.0
        // Seen from behind through a part that is seen through, as a
        // sticker on glass is.
        material.faceCulling = .none
        if isClear || opacity < 1 {
            material.blending = .transparent(opacity: .init(floatLiteral: opacity))
        }
        return material
    }
}
