import CryptoKit
import Foundation
import FrolothHTML
import Testing

/// Mozilla Readability 0.6.0 `test/test-pages` (see `THIRD_PARTY.md`) and the upstream runner
/// `test/test-readability.js`.
enum UpstreamPages {
    static let count = 128
    static let files: Set<String> = ["source.html", "expected.html", "expected-metadata.json"]
    /// The runner's document URL.
    static let documentURL = URL(string: "http://fakehost/test/page.html")!

    struct Metadata: Decodable {
        let title: String?
        let byline: String?
        let dir: String?
        let lang: String?
        let excerpt: String?
        let siteName: String?
        let publishedTime: String?
        let readerable: Bool
    }

    static func folder() throws -> URL {
        try #require(Bundle.module.url(forResource: "readability-test-pages", withExtension: nil))
    }

    static func names() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: try folder().path())
            .filter { !["LICENSE.md", "SHA256SUMS"].contains($0) }
            .sorted()
    }

    /// `readFile` of `test/utils.js` trims the file.
    static func read(_ name: String, _ file: String) throws -> String {
        try String(contentsOf: try folder().appending(path: "\(name)/\(file)"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func metadata(_ name: String) throws -> Metadata {
        try JSONDecoder().decode(Metadata.self, from: Data(try read(name, "expected-metadata.json").utf8))
    }

    /// The jsdom document of the runner: scripting off, then `removeCommentNodesRecursively`.
    static func runnerDocument(_ name: String) throws -> HTMLNode {
        let document = HTMLParser.parse(try read(name, "source.html"), options: HTMLParseOptions(scripting: false))
        for node in document.descendants where node.kind == .comment { node.remove() }
        return document
    }

    /// `new Readability(doc, { classesToPreserve: ["caption"] }).parse()`.
    static func parse(_ name: String) throws -> ReadabilityArticle? {
        try Readability.parse(
            try runnerDocument(name), url: documentURL, options: ReadabilityOptions(classesToPreserve: ["caption"])
        )
    }

    /// The runner checks `dir`, `lang`, and `publishedTime` only when the expected value is truthy.
    static func truthy(_ value: String?) -> String? {
        value.flatMap { $0.isEmpty ? nil : $0 }
    }
}

struct UpstreamReadabilityTests {
    /// AC-21.4: the 128 pinned test pages, each with its three upstream files, unchanged.
    @Test func ac21_4_inventory() throws {
        let folder = try UpstreamPages.folder()
        let names = try UpstreamPages.names()
        #expect(names.count == UpstreamPages.count)
        for name in names {
            let files = try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: name).path())
            #expect(Set(files) == UpstreamPages.files, "\(name): files \(files.sorted())")
        }
        let sums = try String(contentsOf: folder.appending(path: "SHA256SUMS"), encoding: .utf8)
            .split(separator: "\n")
        #expect(sums.count == UpstreamPages.count * UpstreamPages.files.count)
        for line in sums {
            let parts = line.split(separator: " ", maxSplits: 1)
            let path = String(parts[1].drop { $0 == " " || $0 == "*" })
            let digest = SHA256.hash(data: try Data(contentsOf: folder.appending(path: path)))
                .map { String(format: "%02x", $0) }.joined()
            #expect(digest == String(parts[0]), "\(path): changed from the upstream copy")
        }
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "LICENSE.md").path()))
    }

    /// AC-21.4: the article of each test page matches `expected.html` by the AC-21.3 comparison.
    @Test(arguments: try UpstreamPages.names())
    func ac21_4(_ name: String) throws {
        let article = try #require(try UpstreamPages.parse(name), "\(name): no article")
        let differences = try ArticleComparison.differences(
            article, expectedHTML: try UpstreamPages.read(name, "expected.html")
        )
        #expect(differences.isEmpty, "\(name): \(differences.joined(separator: "; "))")
    }

    /// AC-21.4 metadata, as the upstream runner checks `expected-metadata.json`.
    @Test(arguments: try UpstreamPages.names())
    func ac21_4_metadata(_ name: String) throws {
        let article = try #require(try UpstreamPages.parse(name), "\(name): no article")
        let expected = try UpstreamPages.metadata(name)
        var differences = [
            ArticleComparison.field("title", article.title, expected.title),
            ArticleComparison.field("byline", article.byline, expected.byline),
            ArticleComparison.field("excerpt", article.excerpt, expected.excerpt),
            ArticleComparison.field("siteName", article.siteName, expected.siteName)
        ]
        if let dir = UpstreamPages.truthy(expected.dir) {
            differences.append(ArticleComparison.field("dir", article.dir, dir))
        }
        if let lang = UpstreamPages.truthy(expected.lang) {
            differences.append(ArticleComparison.field("lang", article.lang, lang))
        }
        if let published = UpstreamPages.truthy(expected.publishedTime) {
            differences.append(ArticleComparison.field("publishedTime", article.publishedTime, published))
        }
        let found = differences.compactMap(\.self)
        #expect(found.isEmpty, "\(name): \(found.joined(separator: "; "))")
    }

    /// AC-21.4 `readerable`, as `test/test-isProbablyReaderable.js` checks it: the jsdom document with its
    /// comments and the default options.
    @Test(arguments: try UpstreamPages.names())
    func ac21_4_readerable(_ name: String) throws {
        let document = HTMLParser.parse(
            try UpstreamPages.read(name, "source.html"), options: HTMLParseOptions(scripting: false)
        )
        let expected = try UpstreamPages.metadata(name).readerable
        #expect(Readability.isProbablyReaderable(document) == expected, "\(name): readerable should be \(expected)")
    }
}
