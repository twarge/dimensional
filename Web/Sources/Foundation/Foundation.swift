// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

// Foundation for the page. FoundationEssentials, the C library, and the little else the core asks for,
// written here so that the rest of Foundation and its language tables stay out of the download. English only.
@_exported import FoundationEssentials
@_exported import WASILibc

// MARK: Objects, by name
open class NSObject { public init() {}; open func isEqual(_ other: Any?) -> Bool { self === (other as AnyObject) } }
public final class NSNull: Sendable { public init() {} }
public typealias NSString = String
public typealias NSData = Data
public typealias NSMutableData = Data
public final class NSLock: @unchecked Sendable {
    public init() {}
    public func lock() {}
    public func unlock() {}
    public func withLock<R>(_ body: () throws -> R) rethrows -> R { try body() }
}
public enum QualityOfService: Int, Sendable { case userInteractive = 33, userInitiated = 25, utility = 17, background = 9, `default` = -1 }
public typealias CGFloat = Double
public struct CGPoint: Sendable, Equatable { public var x, y: Double; public init(x: Double, y: Double) { self.x = x; self.y = y }; public static let zero = CGPoint(x: 0, y: 0) }
public struct CGSize: Sendable, Equatable { public var width, height: Double; public init(width: Double, height: Double) { self.width = width; self.height = height }; public static let zero = CGSize(width: 0, height: 0) }
public struct CGRect: Sendable, Equatable {
    public var origin: CGPoint, size: CGSize
    public init(x: Double, y: Double, width: Double, height: Double) { origin = CGPoint(x: x, y: y); size = CGSize(width: width, height: height) }
    public init(x: Int, y: Int, width: Int, height: Int) { self.init(x: Double(x), y: Double(y), width: Double(width), height: Double(height)) }
}
public struct NSAttributedString {
    public struct Key: Hashable, Sendable { public let rawValue: String; public init(_ s: String) { rawValue = s } }
    public let string: String; let attributes: [Key: Any]
    public init(string: String, attributes: [Key: Any]? = nil) { self.string = string; self.attributes = attributes ?? [:] }
    public var length: Int { string.utf16.count }
    public func attribute(_ key: Key, at: Int, effectiveRange: UnsafeMutableRawPointer?) -> Any? { attributes[key] }
}
/// No XML is read here.
public protocol XMLParserDelegate: AnyObject {}
public final class XMLParser {
    public weak var delegate: (any XMLParserDelegate)?
    public var parserError: (any Error)? { nil }
    public var shouldProcessNamespaces = false, shouldResolveExternalEntities = false
    public init(data: Data) {}
    public func parse() -> Bool { false }
    public func abortParsing() {}
}

// MARK: Text
public struct CharacterSet: Sendable {
    let has: @Sendable (Unicode.Scalar) -> Bool
    public func contains(_ s: Unicode.Scalar) -> Bool { has(s) }
    public static let letters = CharacterSet { $0.properties.isAlphabetic }
    public static let whitespaces = CharacterSet { $0 == "\t" || $0.properties.generalCategory == .spaceSeparator }
    public static let whitespacesAndNewlines = CharacterSet { $0.properties.isWhitespace }
}
extension StringProtocol {
    public func trimmingCharacters(in set: CharacterSet) -> String {
        let s = unicodeScalars
        guard let a = s.firstIndex(where: { !set.contains($0) }), let b = s.lastIndex(where: { !set.contains($0) }) else { return "" }
        return String(self[a...b])
    }
    /// The first letter of each word large and the rest small.
    public var capitalized: String {
        var out = "", inside = false
        for c in self { out += c.isLetter ? (inside ? c.lowercased() : c.uppercased()) : String(c); inside = c.isLetter || c == "'" }
        return out
    }
    public func caseInsensitiveCompare(_ other: some StringProtocol) -> ComparisonResult {
        let a = lowercased(), b = other.lowercased(); return a == b ? .orderedSame : a < b ? .orderedAscending : .orderedDescending
    }
    /// As the Finder orders names: figures by what they come to, letters whatever their case.
    public func localizedStandardCompare(_ other: some StringProtocol) -> ComparisonResult {
        func pieces(_ s: String) -> [(text: String, value: Double?)] {
            var out = [(text: String, value: Double?)]()
            for c in s {
                let figure = c.isASCII && c.isNumber
                if let last = out.last, (last.value != nil) == figure { out[out.count - 1].text.append(c) } else { out.append((String(c), figure ? 0 : nil)) }
                if figure { out[out.count - 1].value = Double(out[out.count - 1].text) }
            }
            return out
        }
        let a = pieces(lowercased()), b = pieces(other.lowercased())
        for (p, q) in zip(a, b) {
            if let x = p.value, let y = q.value { if x != y { return x < y ? .orderedAscending : .orderedDescending } }
            else if p.text != q.text { return p.text < q.text ? .orderedAscending : .orderedDescending }
        }
        if a.count != b.count { return a.count < b.count ? .orderedAscending : .orderedDescending }
        return String(self) == String(other) ? .orderedSame : String(self) > String(other) ? .orderedAscending : .orderedDescending
    }
}
extension String {
    public func folding(options: CompareOptions, locale: Locale?) -> String { lowercased() }
    public var pathExtension: String {
        let name = split(separator: "/").last ?? ""
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return "" }
        return String(name[name.index(after: dot)...])
    }
    public func range(of other: String, range: Range<Index>? = nil) -> Range<Index>? {
        var at = range?.lowerBound ?? startIndex; let end = range?.upperBound ?? endIndex
        guard !other.isEmpty else { return nil }
        while at < end {
            if self[at..<end].hasPrefix(other) { return at..<index(at, offsetBy: other.count) }
            at = index(after: at)
        }
        return nil
    }
    public func range(of other: String, options: CompareOptions) -> Range<Index>? {
        if options.contains(.regularExpression) { return found(other) }
        // Where it is does not matter to who asks, only that it is.
        return lowercased().range(of: other.lowercased()) == nil ? nil : startIndex..<startIndex
    }
    private func found(_ pattern: String) -> Range<Index>? { (try? Regex(pattern)).flatMap { firstMatch(of: $0)?.range } }
    public func replacingOccurrences(of pattern: String, with text: String, options: CompareOptions) -> String {
        guard options.contains(.regularExpression), let r = try? Regex(pattern) else { return replacingOccurrences(of: pattern, with: text) }
        return replacing(r, with: text)
    }
    /// printf's own formats. None the core writes has an object in it.
    public init(format: String, locale: Locale? = nil, _ arguments: any CVarArg...) {
        self = withVaList(arguments) { list in
            withUnsafeTemporaryAllocation(of: CChar.self, capacity: 512) { room in
                _ = vsnprintf(room.baseAddress!, 512, format, list)
                return String(cString: room.baseAddress!)
            }
        }
    }
}

extension StringProtocol {
    public func replacingOccurrences(of a: String, with b: String) -> String {
        let s = Array(utf8), find = Array(a.utf8), put = Array(b.utf8); guard !find.isEmpty, s.count >= find.count else { return String(self) }
        var out = [UInt8](), i = 0; out.reserveCapacity(s.count)
        while i < s.count {
            if s[i] == find[0], i + find.count <= s.count, s[i..<i + find.count].elementsEqual(find) { out += put; i += find.count } else { out.append(s[i]); i += 1 }
        }
        return String(decoding: out, as: UTF8.self)
    }
}
extension Error {
    public var localizedDescription: String { (self as? any LocalizedError)?.errorDescription ?? "\(self)" }
}

// MARK: Numbers in words
public struct NumberLook: Sendable {
    public enum Grouping: Sendable { case automatic, never }
    public enum Notation: Sendable { case automatic, scientific }
    public enum Precision: Sendable { case fractionLength(ClosedRange<Int>), significantDigits(ClosedRange<Int>) }
    var groups = Grouping.automatic, writes = Notation.automatic, places = Precision.fractionLength(0...6)
    public static var number: NumberLook { NumberLook() }
    public func grouping(_ g: Grouping) -> Self { var s = self; s.groups = g; return s }
    public func notation(_ n: Notation) -> Self { var s = self; s.writes = n; return s }
    public func precision(_ p: Precision) -> Self { var s = self; s.places = p; return s }
    func text(_ value: Double) -> String {
        if value.isNaN { return "NaN" }
        if value.isInfinite { return value < 0 ? "-∞" : "∞" }
        var out: String, least = 0
        var (figures, power) = Self.figures(abs(value))
        let sign = value.sign == .minus ? "-" : ""
        switch places {
        case let .fractionLength(r): Self.round(&figures, &power, to: power + 1 + r.upperBound); least = r.lowerBound
        case let .significantDigits(r): Self.round(&figures, &power, to: r.upperBound)
        }
        let said = String(decoding: figures.map { $0 + 48 }, as: UTF8.self)
        if writes == .scientific {
            return sign + Self.trimmed(said.prefix(1) + "." + said.dropFirst(), 0) + "E\(power)"
        }
        if power < 0 { out = sign + "0." + String(repeating: "0", count: -power - 1) + said }
        else if said.count <= power + 1 { out = sign + said + String(repeating: "0", count: power + 1 - said.count) }
        else { let i = said.index(said.startIndex, offsetBy: power + 1); out = sign + said[..<i] + "." + said[i...] }
        out = Self.trimmed(out, least)
        guard groups == .automatic else { return out }
        let minus = out.hasPrefix("-") ? "-" : "", bare = out.drop { $0 == "-" }, dot = bare.firstIndex(of: ".") ?? bare.endIndex
        var whole = "", n = bare[..<dot].count
        for c in bare[..<dot] { whole.append(c); n -= 1; if n > 0, n % 3 == 0 { whole.append(",") } }
        return minus + whole + bare[dot...]
    }
    /// The fewest figures that say a number, and the power of ten of the first.
    static func figures(_ value: Double) -> ([UInt8], Int) {
        if value == 0 { return ([0], 0) }
        var out = [UInt8](), power = -1, whole = true, shift = 0
        let said = "\(value)", e = said.firstIndex(of: "e") ?? said.endIndex
        if e < said.endIndex { shift = Int(said[said.index(after: e)...])! }
        for c in said[..<e].utf8 {
            if c == 46 { whole = false; continue }
            if out.isEmpty, c == 48 { if !whole { power -= 1 }; continue }
            if whole { power += 1 }
            out.append(c - 48)
        }
        while out.count > 1, out.last == 0 { out.removeLast() }
        return (out, power + shift)
    }
    /// To `count` figures; a half goes to the even one, as ICU has it.
    static func round(_ figures: inout [UInt8], _ power: inout Int, to count: Int) {
        guard count < figures.count else { return }
        guard count >= 0 else { figures = [0]; power = 0; return }
        let next = figures[count], more = figures[(count + 1)...].contains { $0 > 0 }, last = count > 0 ? figures[count - 1] : 0
        let up = next > 5 || next == 5 && (more || last % 2 == 1)
        figures.removeSubrange(count...)
        if up {
            var i = count - 1
            while i >= 0, figures[i] == 9 { figures[i] = 0; i -= 1 }
            if i >= 0 { figures[i] += 1 } else { figures.insert(1, at: 0); power += 1 }
        } else if figures.isEmpty { figures = [0]; power = 0 }
    }
    static func trimmed(_ s: String, _ least: Int) -> String {
        guard let dot = s.firstIndex(of: ".") else { return s }
        var out = s; let keep = s[..<dot].count + 1 + least
        while out.count > keep, out.hasSuffix("0") { out.removeLast() }
        if out.hasSuffix(".") { out.removeLast() }
        return out
    }
}
extension BinaryFloatingPoint { public func formatted(_ look: NumberLook) -> String { look.text(Double(self)) } }
extension BinaryInteger { public func formatted() -> String { NumberLook().text(Double(self)) } }

// MARK: JSON
public enum JSONSerialization {
    public struct WritingOptions: OptionSet, Sendable {
        public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let prettyPrinted = Self(rawValue: 1), sortedKeys = Self(rawValue: 2), withoutEscapingSlashes = Self(rawValue: 8)
    }
    struct Refused: Error {}
    public static func data(withJSONObject value: Any, options: WritingOptions = []) throws -> Data {
        var out = [UInt8](); try write(value, options.contains(.sortedKeys), &out); return Data(out)
    }
    private static func write(_ value: Any, _ sorted: Bool, _ out: inout [UInt8]) throws {
        switch value {
        case let s as String: text(s, &out)
        case let d as Double: try number(d, &out)
        case let i as Int: out += "\(i)".utf8
        case let b as Bool: out += (b ? "true" : "false").utf8
        case let f as Float:
            guard f.isFinite else { throw Refused() }
            out += (f == f.rounded() && abs(f) < 1e6 ? "\(Int(f))" : "\(f)").utf8
        case let list as [Double]:
            out.append(91); for (i, x) in list.enumerated() { if i > 0 { out.append(44) }; try number(x, &out) }; out.append(93)
        case let list as [Any]:
            out.append(91); for (i, x) in list.enumerated() { if i > 0 { out.append(44) }; try write(x, sorted, &out) }; out.append(93)
        case let map as [String: Any]:
            out.append(123); var first = true
            func pair(_ k: String, _ v: Any) throws { if !first { out.append(44) }; first = false; text(k, &out); out.append(58); try write(v, sorted, &out) }
            if sorted { for k in map.keys.sorted() { try pair(k, map[k]!) } } else { for (k, v) in map { try pair(k, v) } }
            out.append(125)
        case is NSNull: out += "null".utf8
        case let n as any BinaryInteger: out += "\(n)".utf8
        default:
            let m = Mirror(reflecting: value)
            guard m.displayStyle == .optional else { throw Refused() }
            if let some = m.children.first?.value { try write(some, sorted, &out) } else { out += "null".utf8 }
        }
    }
    private static func number(_ d: Double, _ out: inout [UInt8]) throws {
        guard d.isFinite else { throw Refused() }
        if d == d.rounded(), abs(d) < 1e15, !(d == 0 && d.sign == .minus) { out += "\(Int64(d))".utf8 } else { out += "\(d)".utf8 }
    }
    private static func text(_ s: String, _ out: inout [UInt8]) {
        out.append(34)
        for c in s.utf8 {
            switch c {
            case 34: out += [92, 34]
            case 92: out += [92, 92]
            case 10: out += [92, 110]
            case 0..<32: out += String(format: "\\u%04x", Int32(c)).utf8
            default: out.append(c)
            }
        }
        out.append(34)
    }
    /// Every number is read as a Double, which is what the core asks for.
    public static func jsonObject(with data: Data) throws -> Any {
        var p = Parser(b: [UInt8](data)); let v = try p.value(); p.space()
        guard p.i == p.b.count else { throw Refused() }
        return v
    }
    private struct Parser {
        let b: [UInt8]; var i = 0
        mutating func space() { while i < b.count, b[i] == 32 || b[i] == 10 || b[i] == 13 || b[i] == 9 { i += 1 } }
        mutating func eat(_ c: UInt8) throws { space(); guard i < b.count, b[i] == c else { throw Refused() }; i += 1 }
        mutating func at(_ c: UInt8) -> Bool { space(); if i < b.count, b[i] == c { i += 1; return true }; return false }
        mutating func value() throws -> Any {
            space(); guard i < b.count else { throw Refused() }
            switch b[i] {
            case 123:
                i += 1; var out = [String: Any](); if at(125) { return out }
                repeat { space(); let k = try string(); try eat(58); out[k] = try value() } while at(44)
                try eat(125); return out
            case 91:
                i += 1; var out = [Any](); if at(93) { return out }
                repeat { out.append(try value()) } while at(44)
                try eat(93); return out
            case 34: return try string()
            case 116: i += 4; return true
            case 102: i += 5; return false
            case 110: i += 4; return NSNull()
            default:
                let from = i; while i < b.count, b[i] != 44, b[i] != 93, b[i] != 125, b[i] > 32 { i += 1 }
                guard let d = Double(String(decoding: b[from..<i], as: UTF8.self)) else { throw Refused() }
                return d
            }
        }
        mutating func string() throws -> String {
            try eat(34); var out = [UInt8]()
            while i < b.count, b[i] != 34 {
                if b[i] == 92 {
                    i += 1; guard i < b.count else { throw Refused() }
                    switch b[i] {
                    case 110: out.append(10); case 116: out.append(9); case 114: out.append(13); case 98: out.append(8); case 102: out.append(12)
                    case 117:
                        guard i + 4 < b.count, let n = UInt32(String(decoding: b[i + 1...i + 4], as: UTF8.self), radix: 16), let u = Unicode.Scalar(n) else { throw Refused() }
                        out += String(Character(u)).utf8; i += 4
                    default: out.append(b[i])
                    }
                } else { out.append(b[i]) }
                i += 1
            }
            try eat(34); return String(decoding: out, as: UTF8.self)
        }
    }
}

// MARK: Folders, of which there are none
public struct ObjCBool: ExpressibleByBooleanLiteral, Sendable { public var boolValue: Bool; public init(booleanLiteral v: Bool) { boolValue = v } }
public enum URLResourceKey: Sendable { case isRegularFileKey, isDirectoryKey, isSymbolicLinkKey, contentModificationDateKey, fileSizeKey, totalFileAllocatedSizeKey }
public struct URLResourceValues: Sendable {
    public var isRegularFile: Bool?, isDirectory: Bool?, isSymbolicLink: Bool?, contentModificationDate: Date?, fileSize: Int?, totalFileAllocatedSize: Int?
}
extension URL { public func resourceValues(forKeys: Set<URLResourceKey>) throws -> URLResourceValues { throw CocoaError(.featureUnsupported) } }
extension FileManager {
    public struct EnumerationOptions: OptionSet, Sendable {
        public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }
        public static let skipsHiddenFiles = Self(rawValue: 4), skipsPackageDescendants = Self(rawValue: 2), skipsSubdirectoryDescendants = Self(rawValue: 1)
    }
    public func enumerator(at: URL, includingPropertiesForKeys: [URLResourceKey]?, options: EnumerationOptions = [], errorHandler: ((URL, any Error) -> Bool)? = nil) -> AnyIteratorOfAny? { nil }
    public func contentsOfDirectory(at: URL, includingPropertiesForKeys: [URLResourceKey]?, options: EnumerationOptions = []) throws -> [URL] { [] }
    public func fileExists(atPath: String, isDirectory: inout ObjCBool) -> Bool { false }
}
public struct AnyIteratorOfAny: Sequence, IteratorProtocol { public mutating func next() -> Any? { nil }; public func skipDescendants() {}; public func nextObject() -> Any? { nil } }

// MARK: Writing a file whole, which FoundationEssentials says there is no such thing as here
extension Data.WritingOptions { public static var atomic: Data.WritingOptions { [] } }
