// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation

/// How a surface is finished, as apart from what the part is made of: its
/// texture, how well it is polished, and what it is coated with.
///
/// A material belongs to a body; a finish belongs to faces. A window is
/// glass throughout, but only its two flats are polished and coated, and
/// its edge is ground. Everything here is optional, so a finish says as
/// much as is known and no more; `spec` and `note` take whatever does not
/// fit the fields.
public struct SurfaceFinish: Codable, Hashable, Sendable {
    public enum Texture: String, CaseIterable, Codable, Sendable, Identifiable {
        case asMachined
        case ground
        case lapped
        case polished
        case beadBlasted
        case anodized

        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .asMachined: "As machined"
            case .ground: "Ground"
            case .lapped: "Lapped"
            case .polished: "Polished"
            case .beadBlasted: "Bead blasted"
            case .anodized: "Anodized"
            }
        }

        /// How far a reflection is spread, 0 a mirror and 1 chalk; nil
        /// leaves the material's own.
        var roughness: Float? {
            switch self {
            case .asMachined: nil
            case .ground: 0.34
            case .lapped: 0.2
            case .polished: 0.05
            case .beadBlasted: 0.8
            case .anodized: 0.55
            }
        }
    }

    public enum Coating: String, CaseIterable, Codable, Sendable, Identifiable {
        case antiReflection
        case highReflection
        case mirror
        case beamsplitter
        case protective

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .antiReflection: "Anti-reflection"
            case .highReflection: "High reflection"
            case .mirror: "Mirror"
            case .beamsplitter: "Beamsplitter"
            case .protective: "Protective"
            }
        }

        /// As a summary says it: AR and HR, and the others by name.
        public var short: String {
            switch self {
            case .antiReflection: "AR"
            case .highReflection: "HR"
            default: title
            }
        }

        /// What the canvas's shader knows it by.
        public var code: Int {
            switch self {
            case .mirror: 1
            case .antiReflection: 2
            case .beamsplitter: 3
            case .highReflection: 4
            case .protective: 5
            }
        }
    }

    public var texture: Texture?
    /// Ra, in micrometers.
    public var roughness: Double?
    /// An optical polish as scratch-dig: "60-40", "20-10".
    public var scratchDig: String?
    /// Flatness or irregularity: "λ/10 at 633 nm".
    public var flatness: String?
    public var coating: Coating?
    /// The wavelength or band the coating is for: "1064 nm", "400–700 nm".
    public var wavelength: String?
    /// The coating's angle of incidence, in degrees.
    public var angle: Double?
    /// The coating's target: "R < 0.25 %".
    public var reflectance: String?
    /// A vendor's code, or a specification by name.
    public var spec: String?
    public var note: String?

    public init(texture: Texture? = nil, coating: Coating? = nil) {
        self.texture = texture
        self.coating = coating
    }

    public var isEmpty: Bool { self == SurfaceFinish() }

    /// One line that says the lot: "Polished · 20-10 · λ/10 · AR 1064 nm".
    public var summary: String {
        var parts = [String]()
        if let texture { parts.append(texture.title) }
        if let roughness { parts.append("Ra \(Self.number(roughness)) µm") }
        if let scratchDig, !scratchDig.isEmpty { parts.append(scratchDig) }
        if let flatness, !flatness.isEmpty { parts.append(flatness) }
        if let coating {
            var words = [coating.short]
            if let wavelength, !wavelength.isEmpty { words.append(wavelength) }
            if let angle { words.append("at \(Self.number(angle))°") }
            if let reflectance, !reflectance.isEmpty { words.append(reflectance) }
            parts.append(words.joined(separator: " "))
        }
        if let spec, !spec.isEmpty { parts.append(spec) }
        if parts.isEmpty, let note, !note.isEmpty { parts.append(note) }
        return parts.isEmpty ? "Unspecified" : parts.joined(separator: " · ")
    }

    /// How far a reflection is spread on a surface finished like this, for
    /// drawing it; nil leaves the material's own. A measured Ra says most;
    /// a scratch-dig figure means it is polished whatever else is said.
    public var drawnRoughness: Float? {
        if let roughness {
            // 1.6 µm, a fair machined finish, comes to about what the
            // materials are drawn with; 0.05 µm is nearly a mirror.
            return Float(min(1, max(0.03, 0.02 + 0.34 * roughness.squareRoot())))
        }
        if let scratchDig, !scratchDig.isEmpty { return 0.04 }
        if coating != nil, texture == nil { return 0.05 }
        return texture?.roughness
    }

    static func number(_ value: Double) -> String {
        value == value.rounded() ? String(Int64(value)) : String(format: "%g", value)
    }
}

extension DimensionalModel {
    /// Every finish a face of the model has, each once, in an order that
    /// does not change as faces come and go: what a view that colors faces
    /// by their finish lists beside it.
    public var finishLegend: [SurfaceFinish] {
        Set(parts.flatMap { $0.finishes.values }).sorted { $0.summary < $1.summary }
    }
}
