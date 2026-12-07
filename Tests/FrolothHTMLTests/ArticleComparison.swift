import Foundation
import FrolothHTML
import Testing

/// The comparison of spec AC-21.3, which AC-21.4 also uses.
enum ArticleComparison {
    /// The minimum text match: LCS of Unicode scalars divided by the longer length.
    static let minimumRatio = 0.99

    struct Shape {
        let text: String
        let headings: Int
        let images: Int
        let tables: Int
    }

    static func shape(of node: HTMLNode) -> Shape {
        var headings = 0
        var images = 0
        var tables = 0
        for element in node.descendants where element.isElement && element.namespace == .html {
            switch element.localName {
            case "h1", "h2", "h3", "h4", "h5", "h6": headings += 1
            case "img": images += 1
            case "table": tables += 1
            default: break
            }
        }
        let text = node.textContent.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return Shape(text: text, headings: headings, images: images, tables: tables)
    }

    /// The expected article HTML, parsed as a document with scripting off.
    static func expectedShape(_ html: String) throws -> Shape {
        let document = HTMLParser.parse(html, options: HTMLParseOptions(scripting: false))
        return shape(of: try #require(document.documentElement))
    }

    /// The differences between the article and the expected HTML, or an empty list.
    static func differences(_ article: ReadabilityArticle, expectedHTML: String) throws -> [String] {
        let actual = shape(of: article.content)
        let expected = try expectedShape(expectedHTML)
        var differences: [String] = []
        let match = TextSimilarity.match(actual.text, expected.text)
        if match.ratio < minimumRatio {
            differences.append(String(
                format: "text match %.4f (LCS %d of %d scalars; actual %d, expected %d)",
                match.ratio, match.commonLength, match.longerLength,
                actual.text.unicodeScalars.count, expected.text.unicodeScalars.count
            ))
        }
        for (label, value, wanted) in [
            ("headings", actual.headings, expected.headings),
            ("images", actual.images, expected.images),
            ("tables", actual.tables, expected.tables)
        ] where value != wanted {
            differences.append("\(label) \(value), expected \(wanted)")
        }
        return differences
    }

    /// One metadata field: `actual` must equal `expected`.
    static func field(_ name: String, _ actual: String?, _ expected: String?) -> String? {
        actual == expected ? nil : "\(name) \(actual.debugDescription), expected \(expected.debugDescription)"
    }
}
