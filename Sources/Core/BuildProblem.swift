// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation

/// Why a feature did not build, said for the person who made it.
///
/// The kernel says what stopped it in its own terms, `unsupported: blends 60
/// and 60 wide meet or overlap on face Extrude.end`, which is exact and
/// says nothing of what to do. What is known is said again plainly, with
/// what to change; anything else keeps the kernel's words after a sentence
/// on what that kind of failure means.
public enum BuildProblem {
    public static func explained(_ problem: String, for feature: Feature) -> String {
        if let blend = blendsMeet(problem, feature) { return blend }
        for (lead, meaning) in leads where problem.hasPrefix(lead) {
            let detail = String(problem.dropFirst(lead.count)).trimmingCharacters(in: .whitespaces)
            return detail.isEmpty ? meaning : "\(meaning) The kernel says: \(sentence(detail))"
        }
        return problem == "canceled" ? "Its build was stopped before it finished." : problem
    }

    /// The kernel's kinds of failure (springrep's `Error`), and what each
    /// means to whoever is modeling.
    private static let leads = [
        ("invalid input:", "It cannot be built as it is set: something it is given makes no shape."),
        ("unsupported:", "The geometry kernel cannot build this yet."),
        ("numerical failure:",
         "A calculation in the kernel did not settle. A small change to a size or a position usually gets past it."),
        ("invalid result:",
         "It would leave a solid that is not closed or not whole. A different size, or building it in another order, may get past it."),
    ]

    /// Rounds or chamfers too wide for the face between them: two of them,
    /// from edges either side of a face, run into each other across it.
    private static func blendsMeet(_ problem: String, _ feature: Feature) -> String? {
        let pattern = #"^unsupported: blends ([0-9.]+) and ([0-9.]+) wide meet or overlap on face (.+?)\.?$"#
        guard let match = problem.wholeMatch(of: try! Regex(pattern)), match.count == 4,
              let a = match[1].substring, let b = match[2].substring, let face = match[3].substring
        else { return nil }
        let what = switch feature.kind {
        case .chamfer: ("chamfers", "chamfer")
        default: ("rounds", "round")
        }
        let sizes = a == b ? "\(a) mm wide each" : "\(a) mm and \(b) mm wide"
        return "It is too big for its face: two of its \(what.0), \(sizes), run into each other across \(face). "
            + "Make it smaller, so that the two together are narrower than the face, or \(what.1) fewer edges."
    }

    private static func sentence(_ text: String) -> String {
        guard let first = text.first else { return text }
        let said = first.uppercased() + text.dropFirst()
        return said.hasSuffix(".") ? said : said + "."
    }
}
