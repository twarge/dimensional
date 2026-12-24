// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

// SF Mono's measures, by name only: every figure 0.6 of its size wide.
@_exported import CoreGraphics
import Foundation
public final class CTFont: NSObject, @unchecked Sendable { let size: Double; init(size: Double) { self.size = size } }
public final class CTLine { let width: Double; init(_ w: Double) { width = w } }
public typealias UniChar = UInt16
public typealias CGGlyph = UInt16
public enum CTFontOrientation { case horizontal }
public let kCTFontAttributeName = "NSFont", kCTForegroundColorAttributeName = "CTForegroundColor"
public func CTFontCreateWithName(_ n: CFString, _ size: CGFloat, _ m: UnsafePointer<CGAffineTransform>?) -> CTFont { CTFont(size: Double(size)) }
public func CTFontGetCapHeight(_ f: CTFont) -> CGFloat { f.size * 0.7 }
public func CTFontGetGlyphsForCharacters(_ f: CTFont, _ c: UnsafePointer<UniChar>, _ g: UnsafeMutablePointer<CGGlyph>, _ n: Int) -> Bool { true }
@discardableResult public func CTFontGetAdvancesForGlyphs(_ f: CTFont, _ o: CTFontOrientation, _ g: UnsafePointer<CGGlyph>, _ a: UnsafeMutablePointer<CGSize>?, _ n: Int) -> Double {
    a?.pointee = CGSize(width: f.size * 0.6, height: 0); return f.size * 0.6
}
public func CTLineCreateWithAttributedString(_ s: NSAttributedString) -> CTLine {
    let font = s.length > 0 ? s.attribute(NSAttributedString.Key(kCTFontAttributeName), at: 0, effectiveRange: nil) as? CTFont : nil
    return CTLine(Double(s.string.count) * 0.6 * (font?.size ?? 0))
}
public func CTLineGetTypographicBounds(_ l: CTLine, _ a: UnsafeMutablePointer<CGFloat>?, _ d: UnsafeMutablePointer<CGFloat>?, _ g: UnsafeMutablePointer<CGFloat>?) -> Double { l.width }
public func CTLineDraw(_ l: CTLine, _ c: CGContext) {}
