import Foundation
import FrolothHTML
import Testing

/// Checks of the Readability port beyond the frozen AC-21.3 and AC-21.4 tests: each option of
/// `ReadabilityOptions`, the shape of the result, and the limits of the walk. The expected values were taken
/// from Readability.js 0.6.0 run in jsdom 31 on the same input (Tools/extract-compare).
enum PortInput {
    static let sentence = "Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor "
        + "incididunt ut labore et dolore magna aliqua. "

    static func text(_ count: Int) -> String {
        String(repeating: sentence, count: count)
    }

    static func paragraph(_ count: Int) -> String {
        "<p>" + text(count) + "</p>"
    }

    static func page(head: String = "<title>T</title>", body: String, lang: String = "en") -> String {
        "<!doctype html><html lang=\"\(lang)\"><head><meta charset=\"utf-8\">\(head)</head>"
            + "<body>\(body)</body></html>"
    }

    static func parse(_ html: String) -> HTMLNode {
        HTMLParser.parse(html, options: HTMLParseOptions(scripting: false))
    }

    static func article(
        _ html: String, options: ReadabilityOptions = ReadabilityOptions(),
        url: String = "http://fakehost/test/page.html"
    ) throws -> ReadabilityArticle? {
        try Readability.parse(parse(html), url: URL(string: url), options: options)
    }

    /// The `class` attributes in the article, in tree order.
    static func classes(_ article: ReadabilityArticle) -> [String] {
        ([article.content] + article.content.descendants).compactMap { $0.isElement ? $0.attribute("class") : nil }
    }

    /// The values of an attribute in the article, in tree order.
    static func links(_ article: ReadabilityArticle, _ name: String) -> [String] {
        ([article.content] + article.content.descendants).compactMap { $0.isElement ? $0.attribute(name) : nil }
    }
}

struct ReadabilityOptionTests {
    @Test func keepClassesKeepsAllClasses() throws {
        let html = PortInput.page(
            body: "<div class=\"entry content foo\">\(PortInput.paragraph(6))<p class=\"caption bar\">x</p></div>"
        )
        let kept = try #require(try PortInput.article(html, options: ReadabilityOptions(keepClasses: true)))
        #expect(PortInput.classes(kept) == ["page", "entry content foo", "caption bar"])
        let dropped = try #require(try PortInput.article(html))
        #expect(PortInput.classes(dropped) == ["page"])
    }

    @Test func classesToPreserveKeepsListedClasses() throws {
        let html = PortInput.page(
            body: "<div class=\"entry content foo\">\(PortInput.paragraph(6))"
                + "<p class=\"caption bar keep\">x</p></div>"
        )
        let options = ReadabilityOptions(classesToPreserve: ["keep", "caption"])
        let article = try #require(try PortInput.article(html, options: options))
        #expect(PortInput.classes(article) == ["page", "caption keep"])
    }

    @Test func maxElemsToParseThrowsWithTheCount() throws {
        let html = PortInput.page(body: "<div>\(PortInput.paragraph(3))</div>")
        // html, head, meta, title, body, div, p.
        #expect(throws: ReadabilityError.tooManyElements(7)) {
            try PortInput.article(html, options: ReadabilityOptions(maxElemsToParse: 5))
        }
        #expect(try PortInput.article(html, options: ReadabilityOptions(maxElemsToParse: 7)) != nil)
        #expect(try PortInput.article(html, options: ReadabilityOptions(maxElemsToParse: 500)) != nil)
    }

    @Test func charThresholdChangesTheRetry() throws {
        let html = PortInput.page(
            body: "<div class=\"content\">\(PortInput.paragraph(2))</div>"
                + "<div class=\"sidebar\">\(PortInput.paragraph(1))</div>"
        )
        let low = try #require(try PortInput.article(html, options: ReadabilityOptions(charThreshold: 100)))
        #expect(low.length == 248)
        // Below the threshold in every attempt, the parse returns the attempt with the longest text.
        let high = try #require(try PortInput.article(html, options: ReadabilityOptions(charThreshold: 3000)))
        #expect(high.length == 372)
        // 0 means the default, as `options.charThreshold || 500` does.
        let zero = try #require(try PortInput.article(html, options: ReadabilityOptions(charThreshold: 0)))
        #expect(zero.length == (try #require(try PortInput.article(html))).length)
    }

    @Test func disableJSONLDIgnoresTheScript() throws {
        let script = "<script type=\"application/ld+json\">{\"@context\":\"https://schema.org\","
            + "\"@type\":\"NewsArticle\","
            + "\"headline\":\"Json Headline Here\",\"author\":{\"name\":\"Jane Doe\"},\"description\":\"Desc here\","
            + "\"publisher\":{\"name\":\"Pub\"},\"datePublished\":\"2020-01-02\"}</script>"
        let html = PortInput.page(head: "<title>Plain</title>" + script, body: "<div>\(PortInput.paragraph(5))</div>")
        let used = try #require(try PortInput.article(html))
        #expect(used.title == "Json Headline Here")
        #expect(used.byline == "Jane Doe")
        #expect(used.excerpt == "Desc here")
        #expect(used.siteName == "Pub")
        #expect(used.publishedTime == "2020-01-02")
        let ignored = try #require(try PortInput.article(html, options: ReadabilityOptions(disableJSONLD: true)))
        #expect(ignored.title == "Plain")
        #expect(ignored.byline == nil)
        #expect(ignored.siteName == nil)
        #expect(ignored.publishedTime == nil)
        #expect(ignored.excerpt?.hasPrefix("Lorem ipsum") == true)
    }

    @Test func jsonLDRemovesEachAnchoredCDATADelimiter() throws {
        let json = #"{"@context":"https://schema.org","@type":"Article","headline":"한글 😀"}"#
        for prefix in ["", "\u{FEFF}<![CDATA["] {
            for suffix in ["", "]]>\u{00A0}"] {
                let script = "<script type=\"application/ld+json\">\(prefix)\(json)\(suffix)</script>"
                let article = try PortInput.article(PortInput.page(head: script, body: PortInput.paragraph(5)))
                #expect(article?.title == "한글 😀")
            }
        }
    }

    @Test func linkDensityModifierRaisesTheLinkLimit() throws {
        let tail = "<div><span>Plain words in a span here</span> "
            + "<a href=\"/x\">A linked phrase that is long</a></div>"
        let html = PortInput.page(body: "<div class=\"content\">\(PortInput.paragraph(8))\(tail)</div>")
        let strict = try #require(try PortInput.article(html))
        #expect(!strict.textContent.contains("linked phrase"))
        #expect(strict.length == 992)
        let relaxed = try #require(try PortInput.article(html, options: ReadabilityOptions(linkDensityModifier: 0.5)))
        #expect(relaxed.textContent.contains("linked phrase"))
        #expect(relaxed.length == 1047)
        let lower = try #require(try PortInput.article(html, options: ReadabilityOptions(linkDensityModifier: -0.1)))
        #expect(lower.length == 992)
    }

    @Test func nbTopCandidatesZeroMeansTheDefault() throws {
        let blocks = ["a", "b", "c", "d"].map { "<div class=\"\($0)\">\(PortInput.paragraph(3))</div>" }.joined()
        let html = PortInput.page(body: "<div>\(blocks)</div>")
        let zero = try #require(try PortInput.article(html, options: ReadabilityOptions(nbTopCandidates: 0)))
        let one = try #require(try PortInput.article(html, options: ReadabilityOptions(nbTopCandidates: 1)))
        let ten = try #require(try PortInput.article(html, options: ReadabilityOptions(nbTopCandidates: 10)))
        #expect(zero.length == 1488)
        #expect(one.length == 1488)
        #expect(ten.length == 1488)
    }
}

struct ReadabilityResultTests {
    @Test func contentIsDetached() throws {
        let article = try #require(try PortInput.article(PortInput.page(body: "<div>\(PortInput.paragraph(5))</div>")))
        #expect(article.content.parent == nil)
        #expect(article.content.attribute("id") == "readability-page-1")
        #expect(article.content.attribute("class") == "page")
        #expect(article.textContent == article.content.textContent)
    }

    @Test func lengthCountsUTF16Units() throws {
        let text = String(repeating: "Emoji 😀 text, with commas，and variants، more words here. ", count: 10)
        let html = PortInput.page(body: "<div class=\"content\"><p>\(text)</p></div>")
        let article = try #require(try PortInput.article(html))
        #expect(article.length == 580)
        #expect(article.length == article.textContent.utf16.count)
        #expect(article.length != article.textContent.unicodeScalars.count)
    }

    @Test func nullResults() throws {
        #expect(try PortInput.article("<!doctype html><html><head><title>T</title></head><body></body></html>") == nil)
        let frames = "<html><head><title>T</title></head><frameset><frame src=\"a.html\"></frameset></html>"
        #expect(try PortInput.article(frames) == nil)
        let tiny = try #require(try PortInput.article(PortInput.page(body: "<p>tiny</p>")))
        #expect(tiny.length == 4)
        #expect(tiny.excerpt == "tiny")
    }

    @Test func languageAndDirection() throws {
        let html = "<!doctype html><html lang=\"fr\" dir=\"rtl\"><head><title>T</title></head><body>"
            + "<div dir=\"ltr\" class=\"content\">\(PortInput.paragraph(5))</div></body></html>"
        let article = try #require(try PortInput.article(html))
        #expect(article.lang == "fr")
        #expect(article.dir == "rtl")
        let none = try #require(try PortInput.article(PortInput.page(body: "<div>\(PortInput.paragraph(5))</div>")))
        #expect(none.dir == nil)
    }

    @Test func relativeURLsResolveAgainstTheDocumentURL() throws {
        let links = [
            "<a href=\"/path?q=1#h\">Rel</a>", "<a href=\"../up.html\">Up</a>", "<a href=\"#frag\">Frag</a>",
            "<a href=\"javascript:void(0)\">JS text</a>", "<a href=\"javascript:x()\"><b>JS bold</b> t</a>",
            "<a href=\"mailto:a@b.c\">mail</a>", "<a href=\"//cdn.example.com/x\">proto</a>",
            "<a href=\"http://EXAMPLE.com:80/a b\">abs</a>", "<a href=\"\">empty</a>"
        ]
        let media = "<img src=\"img.png\" srcset=\"a.jpg 1x, /b.jpg 2x,c.jpg\">"
            + "<video poster=\"p.png\" src=\"v.mp4\"></video>"
        let body = "<div class=\"content\">\(PortInput.paragraph(4))" + links.joined(separator: " ") + media + "</div>"
        let article = try #require(try PortInput.article(PortInput.page(body: body)))
        #expect(PortInput.links(article, "href") == [
            "http://fakehost/path?q=1#h", "http://fakehost/up.html", "#frag", "mailto:a@b.c",
            "http://cdn.example.com/x", "http://example.com/a%20b", ""
        ])
        #expect(PortInput.links(article, "src") == ["http://fakehost/test/img.png", "http://fakehost/test/v.mp4"])
        #expect(PortInput.links(article, "srcset") == [
            "http://fakehost/test/a.jpg 1x, http://fakehost/b.jpg 2x,http://fakehost/test/c.jpg"
        ])
        #expect(PortInput.links(article, "poster") == ["http://fakehost/test/p.png"])
        #expect(article.textContent.contains("JS text"))
        let spans = article.content.descendants.filter { $0.isElement && $0.localName == "span" }
        #expect(spans.count == 1)
    }

    @Test func baseElementChangesTheBase() throws {
        let body = "<div class=\"content\">\(PortInput.paragraph(4))<a href=\"rel.html\">Rel</a>"
            + "<a href=\"#frag\">Frag</a><img src=\"i.png\"></div>"
        let absolute = PortInput.page(head: "<title>T</title><base href=\"http://other.example/dir/\">", body: body)
        let article = try #require(try PortInput.article(absolute))
        #expect(PortInput.links(article, "href") == [
            "http://other.example/dir/rel.html", "http://other.example/dir/#frag"
        ])
        #expect(PortInput.links(article, "src") == ["http://other.example/dir/i.png"])
        let relative = PortInput.page(head: "<title>T</title><base href=\"sub/\">", body: body)
        let second = try #require(try PortInput.article(relative))
        #expect(PortInput.links(second, "href") == [
            "http://fakehost/test/sub/rel.html", "http://fakehost/test/sub/#frag"
        ])
    }

    @Test func withoutAURLRelativeLinksStayUnchanged() throws {
        let body = "<div class=\"content\">\(PortInput.paragraph(4))<a href=\"/rel\">Rel</a>"
            + "<a href=\"http://EXAMPLE.com\">Abs</a></div>"
        let article = try #require(try Readability.parse(PortInput.parse(PortInput.page(body: body)), url: nil))
        #expect(PortInput.links(article, "href") == ["/rel", "http://example.com/"])
    }

    @Test func readerableUsesItsOptions() {
        let html = PortInput.page(body: "<div>\(PortInput.paragraph(6))</div>")
        #expect(Readability.isProbablyReaderable(PortInput.parse(html)))
        #expect(!Readability.isProbablyReaderable(PortInput.parse(html), minScore: 200))
        #expect(!Readability.isProbablyReaderable(PortInput.parse(html), minContentLength: 1000))
        // The check reads the node itself: a paragraph in a hidden `div` still counts.
        let hidden = PortInput.page(
            body: "<p style=\"display:none\">\(PortInput.text(6))</p><p hidden>\(PortInput.text(6))</p>"
        )
        #expect(!Readability.isProbablyReaderable(PortInput.parse(hidden)))
        let inside = PortInput.page(body: "<div style=\"display:none\">\(PortInput.paragraph(6))</div>")
        #expect(Readability.isProbablyReaderable(PortInput.parse(inside)))
    }
}

struct ReadabilityLimitTests {
    /// A document at the depth that the tree builder allows, read on a thread with the default stack size of a
    /// secondary thread. The JSON-LD script nests deeper than ordinary data does.
    @Test func deepDocumentOnASecondaryThread() throws {
        let depth = 505
        let nesting = 150
        let script = "<script type=\"application/ld+json\">" + String(repeating: "[", count: nesting)
            + String(repeating: "]", count: nesting) + "</script>"
        let html = "<!doctype html><html><head><title>Deep</title>\(script)</head><body>"
            + String(repeating: "<div class=\"c\">", count: depth) + PortInput.paragraph(8) + "<br><br>text"
            + String(repeating: "</div>", count: depth) + "</body></html>"
        let finished = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var length = -1
        nonisolated(unsafe) var readerable = false
        let thread = Thread {
            let document = PortInput.parse(html)
            // The parse changes the tree, so the readerable check comes first.
            readerable = Readability.isProbablyReaderable(document)
            length = (try? Readability.parse(document, url: URL(string: "http://example.com/")))?.length ?? -1
            finished.signal()
        }
        thread.stackSize = 512 * 1024
        thread.start()
        finished.wait()
        #expect(length == 996)
        #expect(readerable)
    }

    /// Wide documents take time in proportion to their size: no walk repeats a scan of a long child list.
    @Test func wideDocument() throws {
        var html = "<!doctype html><html><head><title>Wide</title></head><body><div id=\"content\">"
        for index in 0..<4000 {
            html += "<div class=\"sidebar\">junk \(index)</div>"
            html += "<p>Paragraph \(index), with enough words, commas, to be scored.<br><br>More</p>"
            html += "<ul><li><a href=\"/x\(index)\">link</a></li></ul>"
        }
        html += "</div></body></html>"
        let article = try #require(try PortInput.article(html))
        #expect(article.textContent.contains("Paragraph 3999"))
        #expect(!article.textContent.contains("junk"))
    }
}
