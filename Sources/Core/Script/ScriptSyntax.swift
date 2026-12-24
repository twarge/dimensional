// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation

// Cadmium: the text a document is saved as, read into a tree of calls and
// values. It is named beside Calcium, which a document's values are written
// in: Calcium works the numbers out, and Cadmium says what is built of them.
//
// The syntax began as KCL's (Zoo's CAD language), as far as a history of
// features needs it: `name = function(first, label = value)` statements,
// `[lists]`, `{ key = value }` objects, numbers with units, `//` comments and
// a block in braces after `sketch(...)`. It goes its own way where a call
// says it better, and is not kept a subset of KCL: a dimension's value is an
// argument after what it holds, `distance(e6, 30)`, where KCL writes
// `distance(e6) == 30`; a circle is its center and radius;
// a name may have spaces and hyphens in it, `Turned Base`, and one with
// anything else in it is in backquotes, `` `1/4-20 hole` ``; and a body, part
// or drawing holds what is in it in braces.
// It is data in that shape rather than a language: there are no variables
// holding numbers, no arithmetic and no functions of the user's own, so that
// the application can write back exactly what it read.
//
// Two things in it are not Cadmium, and both are Calcium, taken as they
// stand: the lines in braces after `values` (`Lexer.rawBlock`), and what a
// number follows, written after it where the number is:
// `radius = var 30 <= holes / 2` (`Lexer.rawFormula`). The number is what the
// calculation last came to, so the text builds with nothing worked out, and
// `var` says as it does elsewhere that it is worked out rather than chosen.
// The `<=` is Calcium's own arrow seen from the answer's side: Calcium writes
// `holes / 2 => 30`, and here 30 comes from `holes / 2`. It never compares.
//
// What a size may be out by is written after it too, as Calcium writes a
// measured value: `length = 10 ± 0.1`, or `10 ±[+0.1, -0.05]` where it is out
// by more one way than the other, and before what it follows,
// `var 10 ± 0.1 <= wall`. `+/-` is read for `±`. What a size is out by only
// because its calculation is — `wall` being `5 ± 0.1 mm` — is not written:
// it is worked out again with the size.

/// What went wrong reading a document, and on which line.
public struct ScriptError: LocalizedError, Equatable {
    public var line: Int
    public var message: String

    public init(line: Int, _ message: String) {
        self.line = line
        self.message = message
    }

    public var errorDescription: String? { "Line \(line): \(message)" }
}

struct ScriptValue {
    enum Kind {
        /// `var` marks a number worked out rather than chosen: in a sketch,
        /// one the solver may change (every position is, the word is KCL's
        /// and not needed there); elsewhere, one written only for whoever
        /// reads it, as a threaded hole's diameter (`ScriptValue.isVariable`).
        case number(Double, unit: String?)
        case string(String)
        case bool(Bool)
        /// A name, or a name and what to take from it: `Pad`, `e3.start`.
        case path([String])
        case list([ScriptValue])
        case object([(key: String, value: ScriptValue)])
        case call(ScriptCall)
        /// Something the text names by where it is written and not by a
        /// name: the part or the study whose braces a statement is in,
        /// which the reader says for it (`NameTree.Entry`). Nothing
        /// written reads as this.
        case entry(Int)
    }

    var kind: Kind
    var line: Int
    /// What is said of a number besides what it is. Kept apart, and nil
    /// for all but a number with something said of it, so that a value is
    /// no larger for it: the reader's functions hold a great many values
    /// at once, and with larger ones a sketch in a body in a part runs
    /// out of stack where it is read off the main thread.
    private var said: Said?

    private final class Said {
        var isVariable = false
        var formula: String?
        var span: Range<Int>?
        var tolerance: ScriptValue?
    }

    private mutating func say(_ change: (Said) -> Void) {
        let new = Said()
        if let said {
            (new.isVariable, new.formula, new.span, new.tolerance) = (said.isVariable, said.formula, said.span, said.tolerance)
        }
        change(new)
        said = new
    }

    /// Written after `var`: a number worked out from something else, written
    /// for whoever reads the text, as a hole's diameter from its thread.
    var isVariable: Bool {
        get { said?.isVariable ?? false }
        set { say { $0.isVariable = newValue } }
    }

    /// What a number follows, written after it: the Calcium of
    /// `var 30 <= holes / 2`, as it stands.
    var formula: String? {
        get { said?.formula }
        set { say { $0.formula = newValue } }
    }

    /// What a size may be out by, written after it: the `0.1` of
    /// `10 ± 0.1`, or `[over, under]` for `10 ±[+0.1, -0.05]`, each a
    /// number with no sign.
    var tolerance: ScriptValue? {
        get { said?.tolerance }
        set { say { $0.tolerance = newValue } }
    }

    /// Where a number is in the text it was read from, by character: what
    /// `ScriptFormulas.placing` writes a formula round.
    var span: Range<Int>? {
        get { said?.span }
        set { say { $0.span = newValue } }
    }

    init(kind: Kind, line: Int) {
        self.kind = kind
        self.line = line
    }
}

struct ScriptArgument {
    var label: String?
    var value: ScriptValue
}

struct ScriptCall {
    var name: String
    var arguments: [ScriptArgument]
    /// The statements in braces after it, for a sketch.
    var body: [ScriptStatement]?
    /// The lines in braces after it, for `values`: Calcium, not Cadmium,
    /// and taken as they are written. See `Lexer.rawBlock`.
    var text: String?
    var line: Int
}

struct ScriptStatement {
    /// What it is assigned to, when it is.
    var name: String?
    var call: ScriptCall
    var line: Int
    /// The braces it is written in, and what it is there, where it is
    /// given a name: among the reader's names (`NameTree`), once it has
    /// gone through the history (`ScriptReader.named`).
    var home = 0
    var entry: Int?
}

struct ScriptFile {
    /// `@name(...)` lines at the top.
    var attributes: [ScriptCall] = []
    var statements: [ScriptStatement] = []
}

// MARK: Tokens

private enum Token: Equatable {
    /// A name, and whether it is in backquotes, where it is always a name
    /// and never a word of the notation's: `` `true` `` is what something is
    /// called.
    case name(String, isQuoted: Bool = false)
    case number(Double, unit: String?)
    case string(String)
    /// One of ( ) [ ] { } , = . @ and the arrow `<=`.
    case mark(String)
    /// What the size before it may be out by, over and under, each with
    /// its unit: `± 0.1`, `±[+0.1, -0.05]`.
    case tolerance(Double, String?, Double, String?)
    case end

    var shown: String {
        switch self {
        case let .name(name, _): "'\(name)'"
        case let .number(value, unit): "'\(value)\(unit ?? "")'"
        case .string: "a string"
        case let .mark(mark): "'\(mark)'"
        case .tolerance: "a tolerance"
        case .end: "the end of the file"
        }
    }
}

private struct Lexer {
    private let text: [Character]
    private var position = 0
    private(set) var line = 1

    init(_ text: String) { self.text = Array(text) }

    private func peek(_ ahead: Int = 0) -> Character? {
        position + ahead < text.count ? text[position + ahead] : nil
    }

    /// Where the token last read is, by character.
    private(set) var span = 0..<0

    mutating func next() throws -> (Token, Int) {
        skipSpace()
        let start = position
        defer { span = start..<position }
        guard let c = peek() else { return (.end, line) }
        let at = line
        if ScriptName.startsName(c) {
            position = ScriptName.end(in: text, from: start)
            return (.name(String(text[start..<position])), at)
        }
        if c == "`" {
            // A name that would not otherwise read as one.
            position += 1
            var name = ""
            while let c = peek(), c != "`", !c.isNewline { name.append(c); position += 1 }
            guard peek() == "`" else { throw ScriptError(line: at, "A name in backquotes is not closed.") }
            position += 1
            guard name.isOneLine else { throw ScriptError(line: at, "A name has no tabs or other control characters in it.") }
            return (.name(name, isQuoted: true), at)
        }
        // What a size may be out by, the same either way, `± 0.1`, or more
        // one way than the other, `±[+0.1, -0.05]`: a side over and a side
        // under, told apart by their signs.
        if c == "±" || (c == "+" && peek(1) == "/" && peek(2) == "-") {
            position += c == "±" ? 1 : 3
            func skipBlanks() { while let c = peek(), c == " " || c == "\t" { position += 1 } }
            skipBlanks()
            if peek() == "[" {
                let uneven = ScriptError(
                    line: at, "Out by more one way than the other is a side over and a side under: 10 ±[+0.1, -0.05]."
                )
                func side() throws -> (size: Double, unit: String?, isUnder: Bool) {
                    skipBlanks()
                    let isUnder = peek() == "-"
                    guard let c = peek(), c.isNumber || "+-.".contains(c), case let .number(size, unit) = try number() else {
                        throw uneven
                    }
                    skipBlanks()
                    return (abs(size), unit, isUnder)
                }
                position += 1
                let first = try side()
                guard peek() == "," else { throw uneven }
                position += 1
                let second = try side()
                guard peek() == "]", first.isUnder != second.isUnder else { throw uneven }
                position += 1
                let (over, under) = first.isUnder ? (second, first) : (first, second)
                return (.tolerance(over.size, over.unit, under.size, under.unit), at)
            }
            guard let c = peek(), c.isNumber || c == ".", case let .number(size, unit) = try number() else {
                throw ScriptError(line: at, "After '±' comes what a size may be out by, without a sign: 10 ± 0.1.")
            }
            return (.tolerance(size, unit, size, unit), at)
        }
        if c.isNumber || ((c == "-" || c == "." || c == "+") && (peek(1)?.isNumber == true || peek(1) == ".")) {
            let first = try number()
            if c == "+", peek() == "/", peek(1) == "-", peek(2)?.isNumber == true || peek(2) == "." {
                throw ScriptError(line: at, "Out by more one way than the other is written after a '±': 10 ±[+0.1, -0.05].")
            }
            return (first, at)
        }
        if c == "\"" { return (try string(), at) }
        position += 1
        if c == "=", peek() == "=" {
            throw ScriptError(line: at, "There is no '==': a dimension's value is an argument after what it holds, distance(e6, 30).")
        }
        // The arrow from a number back to what it follows.
        if c == "<", peek() == "=" {
            position += 1
            return (.mark("<="), at)
        }
        guard "()[]{},=.@^".contains(c) else { throw ScriptError(line: at, "Unexpected '\(c)'.") }
        return (.mark(String(c)), at)
    }

    /// The lines of a block that are not Cadmium, from just after its `{`
    /// to the `}` that closes it.
    ///
    /// Nothing follows the `{` on its line, and the block runs to the first
    /// line that is a `}` alone, set in as far as the line that opened it.
    /// Each line between is set in two spaces more, which it loses here. So
    /// nothing needs escaping, and nothing in the text can close the block
    /// early: written by `ScriptBlock.text`, a line of it that is only a
    /// `}` is set in, and the one that closes the block is not.
    mutating func rawBlock() throws -> String {
        let opened = line
        // How far the line that opened it is set in.
        var start = position
        while start > 0, !text[start - 1].isNewline { start -= 1 }
        var indent = [Character]()
        while start + indent.count < text.count, " \t".contains(text[start + indent.count]) {
            indent.append(text[start + indent.count])
        }
        while let c = peek(), !c.isNewline {
            guard c.isWhitespace else {
                throw ScriptError(line: line, "A block of values begins on the line after its '{'.")
            }
            position += 1
        }
        guard peek() != nil else { throw ScriptError(line: opened, "This block is not closed with '}'.") }
        position += 1
        line += 1
        var lines = [String]()
        while position < text.count {
            var end = position
            while end < text.count, !text[end].isNewline { end += 1 }
            var whole = Array(text[position..<end])
            var closing = whole
            while let last = closing.last, " \t".contains(last) { closing.removeLast() }
            if closing == indent + ["}"] {
                // The end of its line is the next token's to count.
                position = end
                return lines.joined(separator: "\n")
            }
            // As far in as it was written, and no further: a line someone
            // set in less by hand loses what it has.
            var cut = 0
            while cut < indent.count + 2, cut < whole.count, " \t".contains(whole[cut]) { cut += 1 }
            whole.removeFirst(cut)
            lines.append(String(whole))
            guard end < text.count else { break }
            position = end + 1
            line += 1
        }
        throw ScriptError(line: opened, "This block is not closed with '}'.")
    }

    /// What a number follows, from just after the `<=` that comes after
    /// it to the end of its argument: Calcium, taken as it stands. A `<=` in
    /// it is Calcium's, which compares.
    ///
    /// It runs to the comma or the bracket that ends the argument, or to
    /// the end of its line; brackets of its own, as a function's, are
    /// passed over with what is in them. One that would not read so, with
    /// a comma of its own outside any bracket, is written in quotes.
    mutating func rawFormula() throws -> String {
        while let c = peek(), c == " " || c == "\t" { position += 1 }
        if peek() == "\"" {
            guard case let .string(text) = try string() else { return "" }
            return text
        }
        var depth = 0
        var found = ""
        while let c = peek(), !c.isNewline {
            if "([{".contains(c) {
                depth += 1
            } else if ")]}".contains(c) {
                if depth == 0 { break }
                depth -= 1
            } else if c == ",", depth == 0 {
                break
            }
            found.append(c)
            position += 1
        }
        let formula = found.trimmingCharacters(in: .whitespaces)
        guard !formula.isEmpty else {
            throw ScriptError(line: line, "A number written 'var 10 <=' says after the arrow what it follows: var 10 <= width / 2.")
        }
        return formula
    }

    private mutating func skipSpace() {
        while let c = peek() {
            if c == "\n" {
                line += 1
                position += 1
            } else if c.isWhitespace {
                position += 1
            } else if c == "/", peek(1) == "/" {
                while let c = peek(), c != "\n" { _ = c; position += 1 }
            } else {
                break
            }
        }
    }

    private mutating func number() throws -> Token {
        var digits = ""
        if let c = peek(), c == "-" || c == "+" { digits.append(c); position += 1 }
        while let c = peek(), c.isNumber || c == "." { digits.append(c); position += 1 }
        if let c = peek(), c == "e" || c == "E" {
            let sign = peek(1) == "-" || peek(1) == "+"
            if peek(sign ? 2 : 1)?.isNumber == true {
                digits.append(c)
                position += 1
                if sign { digits.append(text[position]); position += 1 }
                while let c = peek(), c.isNumber { digits.append(c); position += 1 }
            }
        }
        guard let value = Double(digits) else { throw ScriptError(line: line, "'\(digits)' is not a number.") }
        let unit = unitExpression()
        return .number(value, unit: unit.isEmpty ? nil : unit)
    }

    /// The unit written straight after a number, as Calcium writes one: a
    /// word (`mm`, `kN`, `°`), a power of one (`cm^3`, `s^-1`), and those
    /// multiplied and divided, in brackets where need be: `g/cm^3`,
    /// `W/(m^2*K)`. It is read whole and handed to Calcium, which says
    /// what it is (`ScriptReader.converted`). What does not go on a unit is
    /// left where it is: `10mm/2` is `10mm` and then a `/` Cadmium has no
    /// use for.
    private mutating func unitExpression() -> String {
        func startsWord(_ c: Character?) -> Bool { c.map { $0.isLetter || $0 == "°" } ?? false }
        func word() -> String {
            var said = ""
            while let c = peek(), c.isLetter || c == "°" { said.append(c); position += 1 }
            // A power: `^3`, `^-1`.
            let minus = peek(1) == "-"
            if peek() == "^", peek(minus ? 2 : 1)?.isNumber == true {
                said.append("^")
                position += 1
                if minus { said.append("-"); position += 1 }
                while let c = peek(), c.isNumber { said.append(c); position += 1 }
            }
            return said
        }
        /// A word or a bracketed product, or nothing, with the place put
        /// back, where none is there.
        func factor() -> String? {
            if startsWord(peek()) { return word() }
            guard peek() == "(" else { return nil }
            let start = position
            position += 1
            guard let inner = product(), peek() == ")" else { position = start; return nil }
            position += 1
            return "(\(inner))"
        }
        func product() -> String? {
            guard var said = factor() else { return nil }
            while let mark = peek(), mark == "*" || mark == "/" {
                let start = position
                position += 1
                guard let next = factor() else { position = start; break }
                said += String(mark) + next
            }
            return said
        }
        guard startsWord(peek()) else { return "" }
        return product() ?? ""
    }

    private mutating func string() throws -> Token {
        let at = line
        position += 1
        var value = ""
        while let c = peek() {
            position += 1
            switch c {
            case "\"":
                return .string(value)
            case "\\":
                guard let escaped = peek() else { break }
                position += 1
                switch escaped {
                case "n": value.append("\n")
                case "t": value.append("\t")
                case "r": value.append("\r")
                default: value.append(escaped)
                }
            default:
                if c == "\n" { line += 1 }
                value.append(c)
            }
        }
        throw ScriptError(line: at, "A string is not closed.")
    }
}

// MARK: Parsing

struct ScriptParser {
    private var lexer: Lexer
    private var token: Token = .end
    private var line = 1
    /// Where `token` is in the text, by character.
    private var span = 0..<0
    /// One token of lookahead past `token`, when it has been asked for.
    private var following: (Token, Int, Range<Int>)?

    static func parse(_ text: String) throws -> ScriptFile {
        var parser = ScriptParser(lexer: Lexer(text))
        try parser.advance()
        var file = ScriptFile()
        file.attributes = try parser.attributes()
        while parser.token != .end {
            guard parser.token != .mark("@") else {
                throw ScriptError(line: parser.line, "An attribute such as @cadmium(…) is written at the top of the file, before anything else.")
            }
            file.statements.append(try parser.statement())
        }
        return file
    }

    /// The attribute a text begins with, read with nothing after it: which
    /// version of Cadmium a file is in is said first, and is known before
    /// anything a newer version may have added is read, another attribute
    /// or a mark this one has no use for (`Cadmium.refuseNewer`).
    static func first(_ text: String) throws -> ScriptCall? {
        var parser = ScriptParser(lexer: Lexer(text))
        try parser.advance()
        guard parser.token == .mark("@") else { return nil }
        try parser.advance()
        // Its `)` is left in hand, and what follows is not looked at.
        return try parser.unclosedCall(named: try parser.name())
    }

    private mutating func attributes() throws -> [ScriptCall] {
        var attributes = [ScriptCall]()
        while token == .mark("@") {
            let at = line
            try advance()
            let name = try name()
            guard name != "cadmium" || attributes.isEmpty else {
                throw ScriptError(line: at, "@cadmium(version = …) is written first, before any other attribute: it says how the rest is read.")
            }
            attributes.append(try call(named: name))
        }
        return attributes
    }

    private mutating func advance() throws {
        if let following {
            (token, line, span) = following
            self.following = nil
        } else {
            (token, line) = try lexer.next()
            span = lexer.span
        }
    }

    private mutating func peekFollowing() throws -> Token {
        if following == nil {
            let (token, line) = try lexer.next()
            following = (token, line, lexer.span)
        }
        return following!.0
    }

    private mutating func expect(_ mark: String) throws {
        guard token == .mark(mark) else {
            throw ScriptError(line: line, "Expected '\(mark)' but found \(token.shown).")
        }
        try advance()
    }

    private mutating func name() throws -> String {
        guard case let .name(name, _) = token else {
            throw ScriptError(line: line, "Expected a name but found \(token.shown).")
        }
        try advance()
        return name
    }

    private mutating func statement() throws -> ScriptStatement {
        let at = line
        var assigned: String?
        if case .name = token, try peekFollowing() == .mark("=") {
            assigned = try name()
            try advance()
        }
        let called = try name()
        // `values { … }` needs no arguments, and so no parentheses.
        let isValues = called == "values" && assigned == nil
        var call = isValues && token == .mark("{")
            ? ScriptCall(name: called, arguments: [], body: nil, line: at)
            : try call(named: called)
        if isValues, token == .mark("{") {
            // What is in its braces is Calcium, and is not read as Cadmium.
            // The brace is the token in hand, and nothing has been read
            // past it: a token is only looked ahead of a name.
            call.text = try lexer.rawBlock()
            try advance()
        } else if token == .mark("{") {
            try advance()
            var body = [ScriptStatement]()
            while token != .mark("}") {
                guard token != .end else { throw ScriptError(line: at, "This block is not closed with '}'.") }
                body.append(try statement())
            }
            try advance()
            call.body = body
        }
        return ScriptStatement(name: assigned, call: call, line: at)
    }

    /// The parenthesized arguments after a function's name.
    private mutating func call(named name: String) throws -> ScriptCall {
        let call = try unclosedCall(named: name)
        try expect(")")
        return call
    }

    /// The same as far as its `)`, which is left as the token in hand.
    private mutating func unclosedCall(named name: String) throws -> ScriptCall {
        let at = line
        guard token == .mark("(") else {
            throw ScriptError(line: at, "Expected '(' after '\(name)' but found \(token.shown).")
        }
        try advance()
        var arguments = [ScriptArgument]()
        while token != .mark(")") {
            var label: String?
            if case .name = token, try peekFollowing() == .mark("=") {
                let at = line
                label = try self.name()
                // Said twice, one of them would go unread. A label after
                // an argument with none may be said again after the next
                // (`load(Post, faces = […], Beam, faces = […])`): the
                // reader refuses it where nothing reads it so.
                let since = arguments.lastIndex { $0.label == nil }.map { arguments.index(after: $0) } ?? 0
                if arguments[since...].contains(where: { $0.label == label }) {
                    throw ScriptError(line: at, "'\(label!)' is said twice in '\(name)': say it once.")
                }
                try advance()
            }
            arguments.append(ScriptArgument(label: label, value: try value()))
            if token == .mark(",") { try advance() } else { break }
        }
        guard token == .mark(")") else { throw ScriptError(line: line, "Expected ')' but found \(token.shown).") }
        return ScriptCall(name: name, arguments: arguments, body: nil, line: at)
    }

    /// The names after `begun`, each after a full stop.
    private mutating func path(from begun: [String]) throws -> [String] {
        var path = begun
        while token == .mark(".") {
            try advance()
            path.append(try name())
        }
        return path
    }

    private mutating func value() throws -> ScriptValue {
        let at = line
        switch token {
        case let .number(number, unit):
            var value = ScriptValue(kind: .number(number, unit: unit), line: at)
            value.span = span
            try advance()
            // What it may be out by, after it.
            if case let .tolerance(over, overUnit, under, underUnit) = token {
                let upper = ScriptValue(kind: .number(over, unit: overUnit), line: line)
                let lower = ScriptValue(kind: .number(under, unit: underUnit), line: line)
                value.tolerance = over == under && overUnit == underUnit
                    ? upper : ScriptValue(kind: .list([upper, lower]), line: line)
                try advance()
            }
            return value
        case let .string(string):
            try advance()
            return ScriptValue(kind: .string(string), line: at)
        case .mark("["):
            try advance()
            var items = [ScriptValue]()
            while token != .mark("]") {
                items.append(try value())
                if token == .mark(",") { try advance() } else { break }
            }
            try expect("]")
            return ScriptValue(kind: .list(items), line: at)
        case .mark("{"):
            try advance()
            var fields = [(key: String, value: ScriptValue)]()
            while token != .mark("}") {
                let keyLine = line
                let key = try name()
                if fields.contains(where: { $0.key == key }) {
                    throw ScriptError(line: keyLine, "'\(key)' is said twice in these braces: say it once.")
                }
                try expect("=")
                fields.append((key, try value()))
                if token == .mark(",") { try advance() } else { break }
            }
            try expect("}")
            return ScriptValue(kind: .object(fields), line: at)
        case let .name(first, isQuoted):
            try advance()
            if !isQuoted, first == "var", case .number = token {
                var number = try value()
                number.isVariable = true
                // What it follows, after an arrow: Calcium, to the end of
                // the argument. The `<=` is the token in hand, and nothing
                // has been read past it.
                if token == .mark("=") {
                    throw ScriptError(line: line, "What a number follows is written after an arrow, '<=', not an '=': var 10 <= width / 2.")
                }
                if token == .mark("<=") {
                    number.formula = try lexer.rawFormula()
                    try advance()
                }
                return number
            }
            if !isQuoted, first == "true" || first == "false" { return ScriptValue(kind: .bool(first == "true"), line: at) }
            if token == .mark("(") {
                return ScriptValue(kind: .call(try call(named: first)), line: at)
            }
            return ScriptValue(kind: .path(try path(from: [first])), line: at)
        case .mark("."):
            // Said from the document, outside every part and body:
            // `.Base.Pad.end`.
            return ScriptValue(kind: .path(try path(from: [NameTree.fromDocument])), line: at)
        case .mark("^"):
            // Said from further out, past a pair of braces for each:
            // `^Base.Pad.end`.
            var begun = [String]()
            while token == .mark("^") {
                try advance()
                begun.append(NameTree.outward)
            }
            begun.append(try name())
            return ScriptValue(kind: .path(try path(from: begun)), line: at)
        default:
            throw ScriptError(line: at, "Expected a value but found \(token.shown).")
        }
    }
}

// MARK: Lines of another file

extension ScriptValue {
    /// The same, its lines counted on from `by`: see `ScriptReader.takeHistory`.
    func shifted(by: Int) -> ScriptValue {
        var out = self
        out.line += by
        switch kind {
        case let .list(values): out.kind = .list(values.map { $0.shifted(by: by) })
        case let .object(fields): out.kind = .object(fields.map { ($0.key, $0.value.shifted(by: by)) })
        case let .call(call): out.kind = .call(call.shifted(by: by))
        case .number, .string, .bool, .path, .entry: break
        }
        return out
    }
}

extension ScriptCall {
    func shifted(by: Int) -> ScriptCall {
        var out = self
        out.line += by
        out.arguments = arguments.map { ScriptArgument(label: $0.label, value: $0.value.shifted(by: by)) }
        out.body = body?.map { $0.shifted(by: by) }
        return out
    }
}

extension ScriptStatement {
    func shifted(by: Int) -> ScriptStatement {
        var out = self
        out.line += by
        out.call = call.shifted(by: by)
        return out
    }
}
