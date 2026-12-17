import DiffCore
import Foundation
import TreeSitter

/// A grammar's highlight query, compiled once, with its text predicates.
///
/// tree-sitter's C library matches the patterns but leaves the text predicates (`#eq?`,
/// `#match?`, `#any-of?` and their variants) to the caller. Predicates the highlighter does
/// not need, such as `#is-not? local` or `#set!`, are treated as passing.
final class CompiledQuery {
    let query: OpaquePointer
    let patternCount: Int
    /// Token kind for each capture id, or nil for captures that are not painted.
    private let kinds: [UInt8?]
    /// Text predicates for each pattern.
    private let predicates: [[Predicate]]

    enum Operand {
        case capture(UInt32)
        case string(String)
    }

    enum Predicate {
        case eq(capture: UInt32, Operand, negate: Bool, any: Bool)
        case match(capture: UInt32, NSRegularExpression, id: Int, negate: Bool, any: Bool)
        case anyOf(capture: UInt32, Set<String>, negate: Bool)
    }

    init(grammar: Grammar) throws {
        let source = try grammar.querySource()
        var offset: UInt32 = 0
        var error = TSQueryErrorNone
        let utf8 = Array(source.utf8)
        let made = utf8.withUnsafeBufferPointer { buf in
            buf.baseAddress!.withMemoryRebound(to: CChar.self, capacity: buf.count) {
                ts_query_new(grammar.language(), $0, UInt32(buf.count), &offset, &error)
            }
        }
        guard let query = made else {
            throw HighlightError.badQuery(grammar: grammar.id, offset: Int(offset), kind: Int(error.rawValue))
        }
        self.query = query
        patternCount = Int(ts_query_pattern_count(query))

        var kinds: [UInt8?] = []
        for id in 0..<ts_query_capture_count(query) {
            var length: UInt32 = 0
            let name = String(cString: ts_query_capture_name_for_id(query, id, &length))
            kinds.append(Self.kind(forCapture: name)?.rawValue)
        }
        self.kinds = kinds

        func string(_ id: UInt32) -> String {
            var length: UInt32 = 0
            return String(cString: ts_query_string_value_for_id(query, id, &length))
        }
        var all: [[Predicate]] = []
        var regexID = 0
        for pattern in 0..<UInt32(patternCount) {
            var count: UInt32 = 0
            let steps = ts_query_predicates_for_pattern(query, pattern, &count)
            var list: [Predicate] = []
            var current: [TSQueryPredicateStep] = []
            for i in 0..<Int(count) {
                let step = steps![i]
                if step.type != TSQueryPredicateStepTypeDone {
                    current.append(step)
                    continue
                }
                defer { current = [] }
                guard let head = current.first, head.type == TSQueryPredicateStepTypeString,
                      current.count >= 3, current[1].type == TSQueryPredicateStepTypeCapture else { continue }
                let name = string(head.value_id)
                let capture = current[1].value_id
                let negate = name.hasPrefix("not-") || name.hasPrefix("any-not-")
                let any = name.hasPrefix("any-")
                let operand: Operand = current[2].type == TSQueryPredicateStepTypeCapture
                    ? .capture(current[2].value_id) : .string(string(current[2].value_id))
                switch name {
                case "eq?", "not-eq?", "any-eq?", "any-not-eq?":
                    list.append(.eq(capture: capture, operand, negate: negate, any: any))
                case "match?", "not-match?", "any-match?", "any-not-match?":
                    guard case .string(let pattern) = operand,
                          let regex = try? NSRegularExpression(pattern: pattern) else {
                        throw HighlightError.badQuery(grammar: grammar.id, offset: -1, kind: -1)
                    }
                    list.append(.match(capture: capture, regex, id: regexID, negate: negate, any: any))
                    regexID += 1
                case "any-of?", "not-any-of?":
                    let values = current.dropFirst(2).compactMap { step -> String? in
                        step.type == TSQueryPredicateStepTypeString ? string(step.value_id) : nil
                    }
                    list.append(.anyOf(capture: capture, Set(values), negate: name.hasPrefix("not-")))
                default:
                    continue
                }
            }
            all.append(list)
        }
        predicates = all
    }

    deinit {
        ts_query_delete(query)
    }

    /// Runs the query over `tree` and appends every painted capture of every passing match.
    func collect(tree: OpaquePointer, bytes: [UInt8], patternBase: Int, into out: inout [Capture]) {
        guard let cursor = ts_query_cursor_new() else { return }
        defer { ts_query_cursor_delete(cursor) }
        ts_query_cursor_exec(cursor, query, ts_tree_root_node(tree))
        var regexCache: [Int: [String: Bool]] = [:]
        var match = TSQueryMatch()
        while ts_query_cursor_next_match(cursor, &match) {
            let captures = UnsafeBufferPointer(start: match.captures, count: Int(match.capture_count))
            let pattern = Int(match.pattern_index)
            if !predicates[pattern].isEmpty,
               !passes(predicates[pattern], captures, bytes, &regexCache) { continue }
            for c in captures {
                guard let kind = kinds[Int(c.index)] else { continue }
                let start = Int(ts_node_start_byte(c.node)), end = Int(ts_node_end_byte(c.node))
                guard start < end, end <= bytes.count else { continue }
                out.append(Capture(start: start, end: end, kind: kind, pattern: patternBase + pattern))
            }
        }
    }

    private func texts(_ capture: UInt32, _ captures: UnsafeBufferPointer<TSQueryCapture>, _ bytes: [UInt8]) -> [String] {
        captures.filter { $0.index == capture }.map { c in
            let start = Int(ts_node_start_byte(c.node)), end = min(Int(ts_node_end_byte(c.node)), bytes.count)
            return start < end ? String(decoding: bytes[start..<end], as: UTF8.self) : ""
        }
    }

    private func passes(_ list: [Predicate], _ captures: UnsafeBufferPointer<TSQueryCapture>, _ bytes: [UInt8],
                        _ cache: inout [Int: [String: Bool]]) -> Bool {
        func check(_ values: [String], any: Bool, negate: Bool, _ test: (String) -> Bool) -> Bool {
            if values.isEmpty { return true }
            let result = any ? values.contains { test($0) != negate } : values.allSatisfy { test($0) != negate }
            return result
        }
        for p in list {
            switch p {
            case let .eq(capture, operand, negate, any):
                let values = texts(capture, captures, bytes)
                switch operand {
                case .string(let s):
                    if !check(values, any: any, negate: negate, { $0 == s }) { return false }
                case .capture(let other):
                    let rhs = texts(other, captures, bytes)
                    if !check(values, any: any, negate: negate, { rhs.first == $0 }) { return false }
                }
            case let .match(capture, regex, id, negate, any):
                let values = texts(capture, captures, bytes)
                let ok = check(values, any: any, negate: negate) { text in
                    if let hit = cache[id]?[text] { return hit }
                    let ns = text as NSString
                    let hit = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) != nil
                    cache[id, default: [:]][text] = hit
                    return hit
                }
                if !ok { return false }
            case let .anyOf(capture, set, negate):
                if !check(texts(capture, captures, bytes), any: false, negate: negate, { set.contains($0) }) {
                    return false
                }
            }
        }
        return true
    }

    /// Maps a capture name from the bundled queries to the token kinds of contract C1.
    /// Returns nil for captures that paint nothing (`@spell`, private `@_name` captures).
    static func kind(forCapture name: String) -> TokenKind? {
        if name.hasPrefix("_") { return nil }
        switch name {
        case "none": return .plain
        case "spell", "nospell", "embedded", "text.emphasis", "text.strong": return nil
        case "string.escape", "escape", "character.special", "string.special.symbol": return .escape
        case "string.special.key": return .property
        case "variable.member": return .property
        case "variable.builtin", "boolean": return .constant
        case "text.title": return .keyword
        case "text.literal": return .string
        case "text.uri", "text.reference": return .tag
        case "constructor": return .type
        case "delimiter": return .punctuation
        default: break
        }
        let head = name.split(separator: ".").first.map(String.init) ?? name
        switch head {
        case "keyword", "conditional", "repeat", "include", "exception": return .keyword
        case "string", "character": return .string
        case "comment": return .comment
        case "number", "float": return .number
        case "type": return .type
        case "function", "method": return .function
        case "constant": return .constant
        case "variable", "parameter": return .variable
        case "operator": return .operator
        case "punctuation": return .punctuation
        case "property", "field": return .property
        case "tag": return .tag
        case "attribute": return .attribute
        case "label": return .label
        default: return nil
        }
    }
}
