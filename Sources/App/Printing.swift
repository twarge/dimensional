// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if os(macOS)
import AppKit
import PDFKit

/// Sends a PDF to a printer, through the usual panel.
///
/// A drawing is already made into a PDF to be exported, and that is what is
/// printed: a page the size of the sheet, scaled down to the paper if the
/// paper is smaller, turned if it fits better turned.
@MainActor
enum Printing {
    static func print(pdf data: Data, named name: String) -> Bool {
        guard let document = PDFDocument(data: data) else { return false }
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.horizontalPagination = .fit
        info.verticalPagination = .fit
        guard let operation = document.printOperation(for: info, scalingMode: .pageScaleDownToFit, autoRotate: true)
        else { return false }
        operation.jobTitle = name
        if let window = NSApp.keyWindow {
            operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        } else {
            operation.run()
        }
        return true
    }

    /// One page holding a picture, for printing what is not a drawing.
    static func page(of image: CGImage) -> Data? {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: image.width / 2, height: image.height / 2)
        guard let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        context.beginPDFPage(nil)
        context.draw(image, in: box)
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }
}
#endif
