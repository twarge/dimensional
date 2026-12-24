// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

// Core Graphics by name only. Nothing is drawn: every picture is nil.
@_exported import Foundation
public typealias CFData = Data
public typealias CFMutableData = NSMutableData
public typealias CFString = String
public typealias CFDictionary = [String: Any]
public final class CGDataProvider { public init?(data: CFData) { return nil } }
public final class CGDataConsumer { public init?(data: CFMutableData) { return nil } }
public final class CGColorSpace: @unchecked Sendable { public static let sRGB = "sRGB"; public init?(name: String) { return nil }; init() {} }
public func CGColorSpaceCreateDeviceRGB() -> CGColorSpace { CGColorSpace() }
public enum CGImageAlphaInfo: UInt32 { case none, premultipliedLast, premultipliedFirst, last, first, noneSkipLast, noneSkipFirst }
public struct CGBitmapInfo { public init(rawValue: UInt32) {} }
public enum CGColorRenderingIntent { case defaultIntent }
public enum CGLineCap { case butt, round, square }
public enum CGLineJoin { case miter, round, bevel }
public struct CGColor: Sendable {
    public var alpha: CGFloat
    public init(gray: CGFloat, alpha: CGFloat) { self.alpha = alpha }
    public func copy(alpha: CGFloat) -> CGColor? { CGColor(gray: 0, alpha: alpha) }
}
public final class CGImage: @unchecked Sendable {
    public let width = 0, height = 0
    public init?(width: Int, height: Int, bitsPerComponent: Int, bitsPerPixel: Int, bytesPerRow: Int, space: CGColorSpace, bitmapInfo: CGBitmapInfo,
                 provider: CGDataProvider, decode: UnsafePointer<CGFloat>?, shouldInterpolate: Bool, intent: CGColorRenderingIntent) { return nil }
}
public struct CGAffineTransform: Sendable { public static let identity = CGAffineTransform() }
public final class CGContext {
    public var textMatrix = CGAffineTransform.identity, textPosition = CGPoint.zero
    public init?(data: UnsafeMutableRawPointer?, width: Int, height: Int, bitsPerComponent: Int, bytesPerRow: Int, space: CGColorSpace, bitmapInfo: UInt32) { return nil }
    public init?(consumer: CGDataConsumer, mediaBox: UnsafePointer<CGRect>?, _ info: CFDictionary?) { return nil }
    public func saveGState() {}; public func restoreGState() {}
    public func setLineCap(_ c: CGLineCap) {}; public func setLineJoin(_ j: CGLineJoin) {}
    public func clip(to: CGRect) {}; public func clip() {}; public func addEllipse(in: CGRect) {}
    public func setAlpha(_ a: CGFloat) {}; public func draw(_ i: CGImage, in: CGRect) {}
    public func setStrokeColor(_ c: CGColor) {}; public func setFillColor(_ c: CGColor) {}
    public func setLineWidth(_ w: CGFloat) {}; public func setLineDash(phase: CGFloat, lengths: [CGFloat]) {}
    public func beginPath() {}; public func closePath() {}; public func strokePath() {}; public func fillPath() {}
    public func move(to: CGPoint) {}; public func addLine(to: CGPoint) {}; public func fill(_ r: CGRect) {}
    public func translateBy(x: CGFloat, y: CGFloat) {}; public func rotate(by: CGFloat) {}; public func scaleBy(x: CGFloat, y: CGFloat) {}
    public func beginPDFPage(_ d: CFDictionary?) {}; public func endPDFPage() {}; public func closePDF() {}
    public func makeImage() -> CGImage? { nil }
}
