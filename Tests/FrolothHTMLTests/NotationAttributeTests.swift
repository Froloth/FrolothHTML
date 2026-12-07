import Foundation
import FrolothHTML
import Testing

@Test func customNotationAttributeSurvivesSerialization() throws {
    let attribute = "data-test-notation"
    let html = "<p>See <math alttext='x'></math><sup><a href='#fn1'>1</a></sup></p>"
        + "<ol><li id='fn1'>Note</li></ol>"
    let url = try #require(URL(string: "https://example.org/article"))
    let body = try #require(HTMLParser.parse(html).bodyElement)
    body.normalizeMath(notationAttribute: attribute)
    body.normalizeFootnotes(base: try #require(WebURL.parse(url.absoluteString)), notationAttribute: attribute)

    #expect(try body.querySelectorAll("[data-test-notation]").compactMap { $0.attribute(attribute) }
        == ["inline", "1", "note-1"])
    let markdown = HTMLMarkdownConverter.convert(body.innerHTML, notationAttribute: attribute).markdown
    #expect(markdown == "See $x$[^1]\n\n[^1]: Note")
    #expect(HTMLMarkdownConverter.convert(html, baseURL: url, notationAttribute: attribute).markdown == markdown)
}
