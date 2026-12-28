import Foundation

/// A TOML value decoded by `TOMLParser`.
nonisolated public enum TOMLValue: Equatable, Sendable {
    case string(String)
    case int(Int)
    case bool(Bool)
    case array([TOMLValue])
    case table([String: TOMLValue])

    public var stringValue: String? {
        guard case .string(let value) = self else { return nil }
        return value
    }

    public var intValue: Int? {
        guard case .int(let value) = self else { return nil }
        return value
    }

    public var boolValue: Bool? {
        guard case .bool(let value) = self else { return nil }
        return value
    }

    public var arrayValue: [TOMLValue]? {
        guard case .array(let value) = self else { return nil }
        return value
    }

    public var tableValue: [String: TOMLValue]? {
        guard case .table(let value) = self else { return nil }
        return value
    }

    public var stringArrayValue: [String]? {
        guard case .array(let values) = self else { return nil }
        var result: [String] = []
        result.reserveCapacity(values.count)
        for item in values {
            guard case .string(let text) = item else { return nil }
            result.append(text)
        }
        return result
    }

    /// Walks nested `.table` values along `path`.
    public func value(at path: [String]) -> TOMLValue? {
        var current: TOMLValue = self
        for segment in path {
            guard case .table(let dict) = current, let next = dict[segment] else { return nil }
            current = next
        }
        return current
    }
}

/// Diagnostic error thrown when parsing malformed TOML.
nonisolated public struct TOMLParseError: Error, Equatable, LocalizedError, Sendable {
    public let line: Int
    public let column: Int
    public let message: String

    public var errorDescription: String? {
        return "Line \(line), column \(column): \(message)"
    }
}

/// A parsed TOML document represented as a root table.
nonisolated public struct TOMLDocument: Equatable, Sendable {
    public let root: [String: TOMLValue]

    public static func parse(_ source: String) throws -> TOMLDocument {
        var parser = TOMLParser(source: source)
        let root = try parser.parse()
        return TOMLDocument(root: root)
    }

    public func table(at path: String...) -> [String: TOMLValue]? {
        return TOMLValue.table(root).value(at: path)?.tableValue
    }

    public func tableArray(at path: String...) -> [[String: TOMLValue]]? {
        guard let items = TOMLValue.table(root).value(at: path)?.arrayValue else { return nil }
        return items.compactMap(\.tableValue)
    }
}

// MARK: - Recursive-descent parser

nonisolated private enum PathSegment {
    case key(String)
    case lastArrayElement
}

nonisolated private struct TOMLParser {
    private let scalars: [UnicodeScalar]
    private var index = 0
    private var line = 1
    private var column = 1

    init(source: String) {
        var list = Array(source.unicodeScalars)
        if list.first == "\u{FEFF}" {
            list.removeFirst()
        }
        self.scalars = list
    }

    mutating func parse() throws -> [String: TOMLValue] {
        var root: TOMLValue = .table([:])
        var activePath: [PathSegment] = []
        var explicitTables = Set<String>()

        while !isAtEnd {
            skipHorizontalWhitespaceAndComments()
            if isAtEnd { break }

            if consumeNewline() {
                continue
            }

            if peek() == "[" {
                if peek(offset: 1) == "[" {
                    advance()
                    advance()
                    let keys = try parseKeyPath()
                    skipHorizontalWhitespace()
                    guard consume("]") && consume("]") else {
                        throw error("Expected ']]' to close array-of-tables header")
                    }
                    try expectEndOfLine()
                    try appendTableArrayElement(at: keys, in: &root)
                    activePath = keys.map { .key($0) } + [.lastArrayElement]
                } else {
                    advance()
                    let keys = try parseKeyPath()
                    skipHorizontalWhitespace()
                    guard consume("]") else {
                        throw error("Expected ']' to close table header")
                    }
                    try expectEndOfLine()
                    let headerKey = keys.joined(separator: "\u{001F}")
                    if explicitTables.contains(headerKey) {
                        throw error("Duplicate table header '[\(keys.joined(separator: "."))]'")
                    }
                    explicitTables.insert(headerKey)
                    try ensureTable(at: keys.map { .key($0) }, in: &root)
                    activePath = keys.map { .key($0) }
                }
                continue
            }

            let keyPath = try parseKeyPath()
            skipHorizontalWhitespace()
            guard consume("=") else {
                throw error("Expected '=' after key")
            }
            skipHorizontalWhitespace()
            let value = try parseValue()
            try expectEndOfLine()

            let fullPath = activePath + keyPath.map { .key($0) }
            try insertValue(value, at: fullPath, in: &root)
        }

        guard case .table(let dict) = root else {
            return [:]
        }
        return dict
    }

    // MARK: - Key parsing

    private mutating func parseKeyPath() throws -> [String] {
        var parts: [String] = []
        skipHorizontalWhitespace()
        parts.append(try parseSingleKey())
        while true {
            skipHorizontalWhitespace()
            if consume(".") {
                skipHorizontalWhitespace()
                parts.append(try parseSingleKey())
            } else {
                break
            }
        }
        return parts
    }

    private mutating func parseSingleKey() throws -> String {
        guard let ch = peek() else {
            throw error("Unexpected end of input while reading key")
        }
        if ch == "\"" {
            return try parseBasicString()
        }
        if ch == "'" {
            return try parseLiteralString()
        }
        var result = ""
        while let scalar = peek(), isBareKeyChar(scalar) {
            result.unicodeScalars.append(scalar)
            advance()
        }
        guard !result.isEmpty else {
            throw error("Invalid character '\(ch)' in key")
        }
        return result
    }

    // MARK: - Value parsing

    private mutating func parseValue() throws -> TOMLValue {
        guard let ch = peek() else {
            throw error("Expected value")
        }
        switch ch {
        case "\"":
            return .string(try parseBasicString())
        case "'":
            return .string(try parseLiteralString())
        case "[":
            return .array(try parseArray())
        case "{":
            return .table(try parseInlineTable())
        case "t":
            if matchWord("true") { return .bool(true) }
            throw error("Unexpected token starting with 't'")
        case "f":
            if matchWord("false") { return .bool(false) }
            throw error("Unexpected token starting with 'f'")
        default:
            if ch == "+" || ch == "-" || isDigit(ch) {
                return .int(try parseInteger())
            }
            throw error("Unexpected value starting with '\(ch)'")
        }
    }

    private mutating func parseBasicString() throws -> String {
        guard consume("\"") else { throw error("Expected '\"'") }
        var output = ""
        while let ch = peek() {
            if ch == "\"" {
                advance()
                return output
            }
            if ch == "\n" || ch == "\r" {
                throw error("Unterminated string literal")
            }
            if ch == "\\" {
                advance()
                output.append(try parseEscapeSequence())
                continue
            }
            output.unicodeScalars.append(ch)
            advance()
        }
        throw error("Unterminated string literal")
    }

    private mutating func parseEscapeSequence() throws -> String {
        guard let esc = peek() else {
            throw error("Unterminated escape sequence")
        }
        advance()
        switch esc {
        case "\"": return "\""
        case "\\": return "\\"
        case "b": return "\u{0008}"
        case "t": return "\t"
        case "n": return "\n"
        case "f": return "\u{000C}"
        case "r": return "\r"
        case "u": return try parseUnicodeEscape(digits: 4)
        case "U": return try parseUnicodeEscape(digits: 8)
        default:
            throw error("Unsupported escape sequence '\\\(esc)'")
        }
    }

    private mutating func parseUnicodeEscape(digits: Int) throws -> String {
        var hex = ""
        for _ in 0..<digits {
            guard let ch = peek(), isHexDigit(ch) else {
                throw error("Expected \(digits) hex digits in unicode escape")
            }
            hex.unicodeScalars.append(ch)
            advance()
        }
        guard let code = UInt32(hex, radix: 16), let scalar = UnicodeScalar(code) else {
            throw error("Invalid unicode scalar U+\(hex)")
        }
        return String(scalar)
    }

    private mutating func parseLiteralString() throws -> String {
        guard consume("'") else { throw error("Expected \"'\"") }
        var output = ""
        while let ch = peek() {
            if ch == "'" {
                advance()
                return output
            }
            if ch == "\n" || ch == "\r" {
                throw error("Unterminated literal string")
            }
            output.unicodeScalars.append(ch)
            advance()
        }
        throw error("Unterminated literal string")
    }

    private mutating func parseInteger() throws -> Int {
        var raw = ""
        if let sign = peek(), sign == "+" || sign == "-" {
            raw.unicodeScalars.append(sign)
            advance()
        }

        if raw.isEmpty, peek() == "0", let next = peek(offset: 1), next == "x" || next == "o" || next == "b" {
            advance()
            advance()
            let radix: Int
            switch next {
            case "x": radix = 16
            case "o": radix = 8
            default: radix = 2
            }
            var digits = ""
            while let ch = peek(), isDigitForRadix(ch, radix: radix) || ch == "_" {
                if ch != "_" { digits.unicodeScalars.append(ch) }
                advance()
            }
            guard !digits.isEmpty, let value = Int(digits, radix: radix) else {
                throw error("Invalid base-\(radix) integer")
            }
            return value
        }

        var digits = ""
        while let ch = peek(), isDigit(ch) || ch == "_" {
            if ch != "_" { digits.unicodeScalars.append(ch) }
            advance()
        }
        guard !digits.isEmpty, let value = Int(raw + digits) else {
            throw error("Invalid integer literal '\(raw)\(digits)'")
        }
        return value
    }

    private mutating func parseArray() throws -> [TOMLValue] {
        guard consume("[") else { throw error("Expected '['") }
        var items: [TOMLValue] = []
        while true {
            skipWhitespaceNewlinesAndComments()
            if consume("]") {
                return items
            }
            let value = try parseValue()
            items.append(value)
            skipWhitespaceNewlinesAndComments()
            if consume(",") {
                continue
            }
            if consume("]") {
                return items
            }
            throw error("Expected ',' or ']' in array")
        }
    }

    private mutating func parseInlineTable() throws -> [String: TOMLValue] {
        guard consume("{") else { throw error("Expected '{'") }
        var table: TOMLValue = .table([:])
        skipHorizontalWhitespace()
        if consume("}") { return [:] }
        while true {
            skipHorizontalWhitespace()
            let keyPath = try parseKeyPath()
            skipHorizontalWhitespace()
            guard consume("=") else {
                throw error("Expected '=' in inline table")
            }
            skipHorizontalWhitespace()
            let value = try parseValue()
            try insertValue(value, at: keyPath.map { .key($0) }, in: &table)
            skipHorizontalWhitespace()
            if consume(",") {
                continue
            }
            if consume("}") {
                guard case .table(let dict) = table else { return [:] }
                return dict
            }
            throw error("Expected ',' or '}' in inline table")
        }
    }

    // MARK: - Tree mutation helpers

    private func appendTableArrayElement(at keys: [String], in root: inout TOMLValue) throws {
        guard let last = keys.last else { throw error("Empty array-of-tables header") }
        let prefix = keys.dropLast().map { PathSegment.key($0) }
        try mutate(at: prefix, in: &root) { container in
            guard case .table(var dict) = container else {
                throw error("Cannot create array of tables inside non-table")
            }
            switch dict[last] {
            case nil:
                dict[last] = .array([.table([:])])
            case .array(var items):
                items.append(.table([:]))
                dict[last] = .array(items)
            default:
                throw error("Key '\(last)' already defined as a non-array")
            }
            container = .table(dict)
        }
    }

    private func ensureTable(at path: [PathSegment], in root: inout TOMLValue) throws {
        try mutate(at: path, in: &root) { node in
            if case .table = node {
                return
            }
            throw error("Path conflicts with an existing non-table value")
        }
    }

    private func insertValue(_ value: TOMLValue, at path: [PathSegment], in root: inout TOMLValue) throws {
        guard let last = path.last, case .key(let finalKey) = last else {
            throw error("Invalid assignment path")
        }
        let parentPath = Array(path.dropLast())
        try mutate(at: parentPath, in: &root) { parent in
            guard case .table(var dict) = parent else {
                throw error("Cannot assign '\(finalKey)' inside a non-table value")
            }
            if dict[finalKey] != nil {
                throw error("Duplicate key '\(finalKey)'")
            }
            dict[finalKey] = value
            parent = .table(dict)
        }
    }

    private func mutate(at path: [PathSegment], in node: inout TOMLValue, body: (inout TOMLValue) throws -> Void) throws {
        guard let first = path.first else {
            try body(&node)
            return
        }
        let rest = Array(path.dropFirst())
        switch first {
        case .key(let key):
            guard case .table(var dict) = node else {
                throw error("Expected table at '\(key)'")
            }
            var child = dict[key] ?? .table([:])
            try mutate(at: rest, in: &child, body: body)
            dict[key] = child
            node = .table(dict)

        case .lastArrayElement:
            guard case .array(var items) = node, !items.isEmpty else {
                throw error("Expected non-empty array of tables")
            }
            var element = items[items.count - 1]
            try mutate(at: rest, in: &element, body: body)
            items[items.count - 1] = element
            node = .array(items)
        }
    }

    // MARK: - Scanner primitives

    private var isAtEnd: Bool { index >= scalars.count }

    private func peek(offset: Int = 0) -> UnicodeScalar? {
        let target = index + offset
        guard target < scalars.count else { return nil }
        return scalars[target]
    }

    private mutating func advance() {
        guard index < scalars.count else { return }
        if scalars[index] == "\n" {
            line += 1
            column = 1
        } else {
            column += 1
        }
        index += 1
    }

    private mutating func consume(_ expected: UnicodeScalar) -> Bool {
        guard peek() == expected else { return false }
        advance()
        return true
    }

    private mutating func consumeNewline() -> Bool {
        if peek() == "\r" && peek(offset: 1) == "\n" {
            advance()
            advance()
            return true
        }
        if peek() == "\n" {
            advance()
            return true
        }
        return false
    }

    private mutating func matchWord(_ word: String) -> Bool {
        let wordScalars = Array(word.unicodeScalars)
        for (offset, expected) in wordScalars.enumerated() where peek(offset: offset) != expected {
            return false
        }
        if let after = peek(offset: wordScalars.count), isBareKeyChar(after) {
            return false
        }
        for _ in 0..<wordScalars.count { advance() }
        return true
    }

    private mutating func skipHorizontalWhitespace() {
        while let ch = peek(), ch == " " || ch == "\t" {
            advance()
        }
    }

    private mutating func skipHorizontalWhitespaceAndComments() {
        skipHorizontalWhitespace()
        if peek() == "#" {
            while let ch = peek(), ch != "\n" && ch != "\r" {
                advance()
            }
        }
    }

    private mutating func skipWhitespaceNewlinesAndComments() {
        while !isAtEnd {
            skipHorizontalWhitespaceAndComments()
            if !consumeNewline() {
                break
            }
        }
    }

    private mutating func expectEndOfLine() throws {
        skipHorizontalWhitespaceAndComments()
        if isAtEnd || consumeNewline() { return }
        throw error("Unexpected trailing characters '\(peek()!)'")
    }

    private func isBareKeyChar(_ ch: UnicodeScalar) -> Bool {
        let v = ch.value
        return (v >= 0x41 && v <= 0x5A)
            || (v >= 0x61 && v <= 0x7A)
            || (v >= 0x30 && v <= 0x39)
            || ch == "_" || ch == "-"
    }

    private func isDigit(_ ch: UnicodeScalar) -> Bool {
        return ch.value >= 0x30 && ch.value <= 0x39
    }

    private func isHexDigit(_ ch: UnicodeScalar) -> Bool {
        let v = ch.value
        return (v >= 0x30 && v <= 0x39)
            || (v >= 0x41 && v <= 0x46)
            || (v >= 0x61 && v <= 0x66)
    }

    private func isDigitForRadix(_ ch: UnicodeScalar, radix: Int) -> Bool {
        switch radix {
        case 16: return isHexDigit(ch)
        case 8: return ch.value >= 0x30 && ch.value <= 0x37
        default: return ch == "0" || ch == "1"
        }
    }

    private func error(_ message: String) -> TOMLParseError {
        return TOMLParseError(line: line, column: column, message: message)
    }
}
