// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI
import UniformTypeIdentifiers

/// The ray-traced still of the model as the canvas is looking at it, which
/// sharpens while it is watched and can be saved as a picture.
struct RayTracedRender: View {
    let model: DimensionalModel
    let viewpoint: Viewpoint
    let hiddenPart: Int?
    let name: String

    @Environment(\.dismiss) private var dismiss
    @State private var image: CGImage?
    @State private var passes = 0
    @State private var problem: String?

    /// Past this the grain is gone and more passes change nothing to see.
    private static let enough = 3072

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                Color(white: 0.12)
                if let image {
                    Image(decorative: image, scale: 2).resizable().aspectRatio(contentMode: .fit)
                        // The picture can be dragged out, into Mail or a folder.
                        .draggable(Image(decorative: image, scale: 2))
                } else if let problem {
                    Text(problem).foregroundStyle(.secondary).padding()
                } else {
                    ProgressView()
                }
            }
            .aspectRatio(CGFloat(max(viewpoint.aspect, 0.2)), contentMode: .fit)
            .frame(minWidth: isPhone ? nil : 640, minHeight: isPhone ? nil : 360)
            .clipShape(RoundedRectangle(cornerRadius: 6))

            HStack {
                if passes < Self.enough, problem == nil {
                    ProgressView(value: Double(passes), total: Double(Self.enough)).frame(width: 160)
                }
                Text(problem == nil ? "\(passes) of \(Self.enough) passes" : "")
                    .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                if let image {
                    ShareLink(
                        item: Image(decorative: image, scale: 2),
                        preview: SharePreview(name, image: Image(decorative: image, scale: 2))
                    )
                }
                #if os(macOS)
                Button("Save…") { save() }.disabled(image == nil)
                #endif
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .task { await render() }
    }

    private func render() async {
        // Twice the canvas's points, for a sharp screen, and no bigger than
        // settles in a few seconds.
        let aspect = max(viewpoint.aspect, 0.2)
        let height = aspect > 2 ? Int(2400 / aspect) : 1200
        do {
            let tracer = try RayTracer(
                model: model, viewpoint: viewpoint, hiddenPart: hiddenPart,
                width: Int(Float(height) * aspect), height: height
            )
            while tracer.samples < Self.enough, !Task.isCancelled {
                // Few at first, so that there is something to look at.
                await tracer.accumulate(passes: tracer.samples < 64 ? 8 : 64)
                image = tracer.image()
                passes = tracer.samples
            }
        } catch RayTracer.Failure.nothingToDraw {
            problem = "There is nothing to render."
        } catch {
            problem = "This \(isPhone ? "iPhone" : "Mac")'s graphics cannot ray trace."
        }
    }

    #if os(macOS)
    private func save() {
        guard let image else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "\(name).png"
        guard panel.runModal() == .OK, let url = panel.url,
              let destination = CGImageDestinationCreateWithURL(
                  url as CFURL, UTType.png.identifier as CFString, 1, nil
              )
        else { return }
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
    }
    #endif
}
