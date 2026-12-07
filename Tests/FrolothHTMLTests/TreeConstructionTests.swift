import Foundation
import FrolothHTML
import Testing

/// AC-22.5: the WPT tree construction tests in `wpt-tree-construction/`.
/// A test without `#script-on` or `#script-off` runs with scripting off, which is the mode of
/// WebKit `DOMParser` with page JavaScript off. Parse errors are not compared.
/// Two kinds of cases are skipped:
/// - A case that assumes processing instructions: its data has `<?` but its expected tree has no
///   `<!-- ?` comment, or its expected tree has a `<?target data?>` node.
///   WebKit, the reference of this project, parses `<?` as a bogus comment (checked 2026-11-27).
/// - The `scripted_*.dat` files, whose expected trees need a script engine (`document.write`).
struct TreeConstructionTests {
    struct Case {
        let file: String
        let line: Int
        let data: String
        let fragment: HTMLFragmentContext?
        let scripting: Bool
        let expected: String
    }

    static func load() throws -> [Case] {
        let folder = try #require(Bundle.module.url(forResource: "wpt-tree-construction", withExtension: nil))
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "dat" && !$0.lastPathComponent.hasPrefix("scripted_") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        var cases: [Case] = []
        for file in files {
            let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
            var index = 0
            while index < lines.count {
                guard lines[index] == "#data" else { index += 1; continue }
                let start = index + 1
                var sections: [String: [String]] = [:]
                var current = "#data"
                index += 1
                while index < lines.count, !(lines[index] == "#data" && sections["#document"] != nil) {
                    let line = lines[index]
                    if line.hasPrefix("#"), ["#errors", "#new-errors", "#description", "#document-fragment",
                                             "#script-on", "#script-off", "#document"].contains(line) {
                        current = line
                        sections[current] = sections[current] ?? []
                    } else {
                        sections[current, default: []].append(line)
                    }
                    index += 1
                }
                var document = sections["#document"] ?? []
                while document.last == "" { document.removeLast() }
                let data = (sections["#data"] ?? []).joined(separator: "\n")
                let processingInstruction = document.contains { $0.drop { $0 == "|" || $0 == " " }.hasPrefix("<?") }
                if data.contains("<?"), processingInstruction || !document.contains(where: { $0.contains("<!-- ?") }) {
                    continue
                }
                let fragment = sections["#document-fragment"]?.first.map { name -> HTMLFragmentContext in
                    let parts = name.split(separator: " ", maxSplits: 1).map(String.init)
                    if parts.count == 2 {
                        return HTMLFragmentContext(namespace: parts[0] == "svg" ? .svg : .mathML, localName: parts[1])
                    }
                    return HTMLFragmentContext(localName: name)
                }
                cases.append(Case(
                    file: file.lastPathComponent, line: start,
                    data: data, fragment: fragment,
                    scripting: sections["#script-on"] != nil, expected: document.joined(separator: "\n")
                ))
            }
        }
        return cases
    }

    @Test func ac22_5() throws {
        let cases = try Self.load()
        #expect(cases.count > 1_800)
        var failures: [String] = []
        for test in cases {
            let options = HTMLParseOptions(scripting: test.scripting)
            let actual = if let context = test.fragment {
                TreeDump.dump(HTMLParser.parseFragment(test.data, context: context, options: options))
            } else {
                TreeDump.dump(HTMLParser.parse(test.data, options: options).children)
            }
            if actual != test.expected {
                failures.append("""
                    \(test.file):\(test.line) \(test.fragment.map { "fragment \($0.localName) " } ?? "")\
                    data \(test.data.debugDescription)
                    expected:
                    \(test.expected)
                    actual:
                    \(actual)
                    """)
            }
        }
        let summary = "\(failures.count) of \(cases.count) tree construction cases failed"
        #expect(failures.isEmpty, "\(summary)\n\(failures.prefix(10).joined(separator: "\n\n"))")
    }
}

/// The html5lib tree format: `| ` and two spaces per level.
enum TreeDump {
    static func dump(_ nodes: [HTMLNode]) -> String {
        var lines: [String] = []
        for node in nodes { write(node, depth: 0, into: &lines) }
        return lines.joined(separator: "\n")
    }

    static func write(_ node: HTMLNode, depth: Int, into lines: inout [String]) {
        let indent = "| " + String(repeating: "  ", count: depth)
        switch node.kind {
        case let .documentType(name, publicID, systemID):
            if publicID.isEmpty, systemID.isEmpty {
                lines.append(indent + "<!DOCTYPE \(name)>")
            } else {
                lines.append(indent + "<!DOCTYPE \(name) \"\(publicID)\" \"\(systemID)\">")
            }
        case .comment:
            lines.append(indent + "<!-- \(node.data) -->")
        case .text:
            lines.append(indent + "\"\(node.data)\"")
        case .element:
            writeElement(node, depth: depth, into: &lines)
        case .document, .documentFragment:
            for child in node.children { write(child, depth: depth, into: &lines) }
        }
    }

    static func writeElement(_ node: HTMLNode, depth: Int, into lines: inout [String]) {
        let indent = "| " + String(repeating: "  ", count: depth)
        let prefix = switch node.namespace {
        case .html: ""
        case .svg: "svg "
        case .mathML: "math "
        }
        lines.append(indent + "<\(prefix)\(node.localName)>")
        let attributes = node.attributes.map { attribute in
            (attribute.namespace.map { $0.rawValue + " " } ?? "") + attribute.name + "=\"\(attribute.value)\""
        }.sorted()
        for attribute in attributes { lines.append(indent + "  " + attribute) }
        if let content = node.templateContent {
            lines.append(indent + "  content")
            for child in content.children { write(child, depth: depth + 2, into: &lines) }
        }
        for child in node.children { write(child, depth: depth + 1, into: &lines) }
    }
}
