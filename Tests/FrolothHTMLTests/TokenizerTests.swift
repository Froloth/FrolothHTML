import Foundation
import FrolothHTML
import Testing

/// AC-22.4: the html5lib tokenizer tests in `html5lib-tokenizer/`.
/// Parse errors are not compared. Two kinds of cases are skipped:
/// - A double-escaped text with a lone surrogate, because a Swift `String` cannot hold one.
/// - A case that expects a processing instruction (a `ProcessingInstruction` token or an
///   `eof-in-processing-instruction` error). WebKit, the reference of this project, still parses `<?`
///   as a bogus comment (checked 2026-11-27 with `DOMParser` on macOS 27.2).
struct TokenizerTests {
    struct Case {
        let file: String
        let description: String
        let input: String
        let output: [Expected]
        let states: [HTMLTokenizerState]
        let lastStartTag: String?
    }

    enum Expected: Equatable, CustomStringConvertible {
        case doctype(String?, String?, String?, Bool)
        case startTag(String, [String: String], Bool)
        case endTag(String)
        case comment(String)
        case character(String)

        var description: String {
            switch self {
            case let .doctype(name, publicID, systemID, correct):
                return "DOCTYPE(\(name ?? "nil"), \(publicID ?? "nil"), \(systemID ?? "nil"), correct: \(correct))"
            case let .startTag(name, attributes, selfClosing):
                let list = attributes.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.debugDescription)" }
                return "StartTag(\(name), [\(list.joined(separator: ", "))], selfClosing: \(selfClosing))"
            case let .endTag(name):
                return "EndTag(\(name))"
            case let .comment(data):
                return "Comment(\(data.debugDescription))"
            case let .character(data):
                return "Character(\(data.debugDescription))"
            }
        }
    }

    static let stateNames: [String: HTMLTokenizerState] = [
        "Data state": .data, "PLAINTEXT state": .plaintext, "RCDATA state": .rcdata,
        "RAWTEXT state": .rawtext, "Script data state": .scriptData, "CDATA section state": .cdataSection
    ]

    /// Replaces `\uXXXX` escapes. Returns nil when the result would hold a lone surrogate.
    static func unescape(_ text: String) -> String? {
        var units: [UInt16] = []
        let scalars = Array(text.unicodeScalars)
        var index = 0
        while index < scalars.count {
            if scalars[index] == "\\", index + 5 < scalars.count, scalars[index + 1] == "u",
               let value = UInt16(String(String.UnicodeScalarView(scalars[(index + 2)..<(index + 6)])), radix: 16) {
                units.append(value)
                index += 6
            } else {
                units.append(contentsOf: String(scalars[index]).utf16)
                index += 1
            }
        }
        var result = ""
        var iterator = units.makeIterator()
        var decoder = UTF16()
        loop: while true {
            switch decoder.decode(&iterator) {
            case let .scalarValue(scalar): result.unicodeScalars.append(scalar)
            case .emptyInput: break loop
            case .error: return nil
            }
        }
        return result
    }

    static func load() throws -> (cases: [Case], skipped: Int) {
        let folder = try #require(Bundle.module.url(forResource: "html5lib-tokenizer", withExtension: nil))
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "test" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        var cases: [Case] = []
        var skipped = 0
        for file in files {
            let object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
            let tests = (object["tests"] ?? object["xmlViolationTests"]) as? [[String: Any]] ?? []
            if object["xmlViolationTests"] != nil { continue }
            for test in tests {
                do {
                    cases.append(try parse(test, file: file.lastPathComponent))
                } catch {
                    skipped += 1
                }
            }
        }
        return (cases, skipped)
    }

    struct LoneSurrogate: Error {}

    struct ProcessingInstruction: Error {}

    static func parse(_ test: [String: Any], file: String) throws -> Case {
        let errors = test["errors"] as? [[String: Any]] ?? []
        let outputs = test["output"] as? [[Any]] ?? []
        if outputs.contains(where: { $0.first as? String == "ProcessingInstruction" })
            || errors.contains(where: { $0["code"] as? String == "eof-in-processing-instruction" }) {
            throw ProcessingInstruction()
        }
        let escaped = test["doubleEscaped"] as? Bool == true
        func text(_ value: Any?) throws -> String? {
            guard let string = value as? String else { return nil }
            guard escaped else { return string }
            guard let result = unescape(string) else { throw LoneSurrogate() }
            return result
        }
        var output: [Expected] = []
        for case let token as [Any] in test["output"] as? [Any] ?? [] {
            func field(_ index: Int) throws -> String? { index < token.count ? try text(token[index]) : nil }
            switch token.first as? String {
            case "DOCTYPE":
                let correct = token.count > 4 && token[4] as? Bool == true
                output.append(.doctype(try field(1), try field(2), try field(3), correct))
            case "StartTag":
                var attributes: [String: String] = [:]
                for (key, value) in token[2] as? [String: String] ?? [:] {
                    attributes[try text(key) ?? key] = try text(value) ?? value
                }
                output.append(.startTag(try field(1) ?? "", attributes, token.count > 3 && token[3] as? Bool == true))
            case "EndTag": output.append(.endTag(try field(1) ?? ""))
            case "Comment": output.append(.comment(try field(1) ?? ""))
            default: output.append(.character(try field(1) ?? ""))
            }
        }
        let states = (test["initialStates"] as? [String] ?? ["Data state"]).compactMap { stateNames[$0] }
        return Case(
            file: file, description: test["description"] as? String ?? "", input: try text(test["input"]) ?? "",
            output: merged(output), states: states, lastStartTag: test["lastStartTag"] as? String
        )
    }

    static func merged(_ tokens: [Expected]) -> [Expected] {
        var result: [Expected] = []
        for token in tokens {
            if case let .character(next) = token, case let .character(previous)? = result.last {
                result[result.count - 1] = .character(previous + next)
            } else {
                result.append(token)
            }
        }
        return result
    }

    static func tokens(_ input: String, state: HTMLTokenizerState, lastStartTag: String?) -> [Expected] {
        var tokenizer = HTMLTokenizer(input, state: state, lastStartTag: lastStartTag)
        var result: [Expected] = []
        var count = 0
        while let token = tokenizer.nextToken() {
            count += 1
            if count > input.unicodeScalars.count * 4 + 64 { break }
            switch token {
            case let .doctype(name, publicID, systemID, forceQuirks):
                result.append(.doctype(name, publicID, systemID, !forceQuirks))
            case let .startTag(name, attributes, selfClosing):
                var map: [String: String] = [:]
                for attribute in attributes where map[attribute.name] == nil { map[attribute.name] = attribute.value }
                result.append(.startTag(name, map, selfClosing))
            case let .endTag(name): result.append(.endTag(name))
            case let .comment(data): result.append(.comment(data))
            case let .character(data): result.append(.character(data))
            }
        }
        return merged(result)
    }

    @Test func ac22_4() throws {
        let (cases, skipped) = try Self.load()
        #expect(cases.count > 6_500)
        #expect(skipped < 200, "skipped \(skipped) cases with lone surrogates or processing instructions")
        var failures: [String] = []
        for test in cases {
            for state in test.states {
                let actual = Self.tokens(test.input, state: state, lastStartTag: test.lastStartTag)
                if actual != test.output {
                    failures.append("""
                        \(test.file) «\(test.description)» state \(state) input \(test.input.debugDescription)
                          expected \(test.output)
                          actual   \(actual)
                        """)
                }
            }
        }
        let summary = "\(failures.count) of \(cases.count) tokenizer cases failed"
        #expect(failures.isEmpty, "\(summary)\n\(failures.prefix(20).joined(separator: "\n"))")
    }
}
