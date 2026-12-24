// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import CoreGraphics
import DimensionalCore
import QuickLookThumbnailing

/// A document's icon in the Finder and in Files: a picture of its model,
/// made when it is asked for and kept by the system, not by the document.
///
/// The document is built as the app builds it and drawn by the canvas's own
/// scene, offscreen: from the standard corner, fitted, shaded, on the light
/// canvas. A document with no solid in it yet keeps the app's icon.
final class ThumbnailProvider: QLThumbnailProvider {
    private struct Nothing: Error {}

    override func provideThumbnail(
        for request: QLFileThumbnailRequest, _ handler: @escaping (QLThumbnailReply?, Error?) -> Void
    ) {
        let url = request.fileURL
        let scale = request.scale
        // The shape asked for is the most there is room for; a model is
        // drawn four wide by three high inside it.
        let room = request.maximumSize
        let width = min(room.width, room.height * 4 / 3)
        let size = CGSize(width: width, height: width * 3 / 4)
        let reply = Reply(handler)
        Task { @MainActor in
            do {
                var document = try Headless(opening: url)
                var picture = Headless.Picture()
                picture.width = max(64, Int(size.width * scale))
                picture.height = max(48, Int(size.height * scale))
                let image = try await document.image(picture)
                reply.send(Self.reply(drawing: image, in: size), nil)
            } catch {
                reply.send(nil, error)
            }
        }
    }

    /// The system draws the reply when it likes and on a thread of its
    /// own, so what draws it belongs to no actor.
    private nonisolated static func reply(drawing image: CGImage, in size: CGSize) -> QLThumbnailReply {
        QLThumbnailReply(contextSize: size) { context in
            context.interpolationQuality = .high
            // The whole of it, in whatever units the context was handed
            // over in: points on one system, pixels on another.
            context.draw(image, in: context.boundingBoxOfClipPath)
            return true
        }
    }

    /// The system's handler, which is not marked as safe to hand to a task
    /// though it is called once and from anywhere.
    private struct Reply: @unchecked Sendable {
        let send: (QLThumbnailReply?, Error?) -> Void
        init(_ send: @escaping (QLThumbnailReply?, Error?) -> Void) { self.send = send }
    }
}
