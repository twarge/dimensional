// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

// no picture is read or written.
@_exported import CoreGraphics
public final class CGImageSource {}
public final class CGImageDestination {}
public let kCGImagePropertyPixelWidth = "PixelWidth", kCGImagePropertyPixelHeight = "PixelHeight", kCGImagePropertyOrientation = "Orientation"
public let kCGImageSourceCreateThumbnailFromImageAlways = "a", kCGImageSourceCreateThumbnailWithTransform = "b", kCGImageSourceThumbnailMaxPixelSize = "c"
public let kCGImageDestinationLossyCompressionQuality = "q"
public func CGImageSourceCreateWithData(_ d: CFData, _ o: CFDictionary?) -> CGImageSource? { nil }
public func CGImageSourceGetType(_ s: CGImageSource) -> CFString? { nil }
public func CGImageSourceCopyPropertiesAtIndex(_ s: CGImageSource, _ i: Int, _ o: CFDictionary?) -> CFDictionary? { nil }
public func CGImageSourceCreateThumbnailAtIndex(_ s: CGImageSource, _ i: Int, _ o: CFDictionary?) -> CGImage? { nil }
public func CGImageDestinationCreateWithData(_ d: CFMutableData, _ t: CFString, _ n: Int, _ o: CFDictionary?) -> CGImageDestination? { nil }
public func CGImageDestinationAddImage(_ d: CGImageDestination, _ i: CGImage, _ o: CFDictionary?) {}
public func CGImageDestinationFinalize(_ d: CGImageDestination) -> Bool { false }
