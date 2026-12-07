import Foundation
import FrolothHTML
import Testing

/// A focused converter case. The expected values come from the production bundle in WebKit
/// (2026-11-27, `entry.cjs` at `cd06b9a`): Turndown on the HTML string without a base URL, and the
/// extractor's normalization around Readability (`normalizeMath`, `normalizeImages`,
/// `normalizeFootnotes`, absolute links, `picture`) before Turndown with a base URL.
struct RuleCase: Sendable, CustomTestStringConvertible {
    let name: String
    let html: String
    let baseURL: URL?
    let imageMarker: String?
    let expected: HTMLMarkdownResult

    init(
        _ name: String, html: String, baseURL: String? = nil, imageMarker: String? = nil,
        markdown: String, imageURLs: [String: String]
    ) {
        self.name = name
        self.html = html
        self.baseURL = baseURL.flatMap(URL.init(string:))
        self.imageMarker = imageMarker
        self.expected = HTMLMarkdownResult(markdown: markdown, imageURLs: imageURLs)
    }

    var testDescription: String { name }
}

enum RuleCases {
    /// Image markers: numbering in conversion order, repeated URLs, and numbers of discarded images.
    /// An image in an HTML table, or in `pre`, uses a number but leaves no marker in the Markdown.
    /// An image without `src` uses no number.
    static let markers: [RuleCase] = [
        RuleCase(
            "markerOrder",
            html: "<p><img src=\"https://e.org/a.png\" alt=\"A [1]\n two\"> text <img src=\"https"
            + "://e.org/b.png\"></p>",
            imageMarker: "ribbonpage-T-",
            markdown: "![A \\[1\\] two](ribbonpage-T-1-end) text ![](ribbonpage-T-2-end)",
            imageURLs: [
                "ribbonpage-T-1-end": "https://e.org/a.png",
                "ribbonpage-T-2-end": "https://e.org/b.png"
            ]
        ),
        RuleCase(
            "markerNone",
            html: "<p><img src=\"https://e.org/a.png\" alt=\"A [1]\"> text <img src=\"https://e."
            + "org/b.png\"></p>",
            markdown: "![A \\[1\\]](<https://e.org/a.png>) text ![](<https://e.org/b.png>)",
            imageURLs: [:]
        ),
        RuleCase(
            "markerEmpty",
            html: "<p><img src=\"https://e.org/a.png\" alt=\"A\"></p>",
            imageMarker: "",
            markdown: "![A](<https://e.org/a.png>)",
            imageURLs: [:]
        ),
        RuleCase(
            "markerRepeatURL",
            html: "<p><img src=\"https://e.org/a.png\"></p><p><img src=\"https://e.org/a.png\">"
            + "</p>",
            imageMarker: "ribbonpage-T-",
            markdown: "![](ribbonpage-T-1-end)\n\n![](ribbonpage-T-2-end)",
            imageURLs: [
                "ribbonpage-T-1-end": "https://e.org/a.png",
                "ribbonpage-T-2-end": "https://e.org/a.png"
            ]
        ),
        RuleCase(
            "markerDiscarded",
            html: "<table><tr><th>h</th><th>i</th></tr><tr><td colspan=\"2\"><img src=\"https:"
            + "//e.org/t.png\" alt=\"t\"></td></tr></table><pre><code>x<img src=\"https://e"
            + ".org/p.png\"></code></pre><p><img alt=\"no source\"><img src=\"https://e.org"
            + "/after.png\" alt=\"after\"></p>",
            imageMarker: "ribbonpage-T-",
            markdown: "<table><tbody><tr><th>h</th><th>i</th></tr><tr><td colspan=\"2\"></td></tr"
            + "></tbody></table>\n\n```\nx\n```\n\n![after](ribbonpage-T-3-end)",
            imageURLs: [
                "ribbonpage-T-3-end": "https://e.org/after.png"
            ]
        )
    ]

    /// Turndown rules of `entry.cjs`: tables and the table sanitizer, code fences and languages,
    /// emphasized CJK links, notation spans, removed elements, and input without a base URL.
    static let rules: [RuleCase] = [
        RuleCase(
            "tableSanitized",
            html: "<table class=\"x\" style=\"y\"><tr><td colspan=\"2\" class=\"c\" rowspan=\"a\">A <"
            + "a href=\"https://e.org/\">link</a> <span>s</span></td></tr><tr><td><p>one<"
            + "/p><p>two</p></td><td><ul><li>i1</li><li>i2</li></ul></td></tr><tr><td><"
            + "em>e</em> <code>c</code><div><p>nested</p></div></td><td>x|y</td></tr></"
            + "table>",
            markdown: "<table><tbody><tr><td colspan=\"2\">A link s</td></tr><tr><td>one<br>two</"
            + "td><td>i1<br>i2</td></tr><tr><td><em>e</em> <code>c</code><br>nested</td"
            + "><td>x|y</td></tr></tbody></table>",
            imageURLs: [:]
        ),
        RuleCase(
            "tablePipes",
            html: "<table><thead><tr><th>A</th><th>B</th></tr></thead><tbody><tr><td>1</td>"
            + "<td>2<br>3</td></tr><tr><td><strong>s</strong></td><td><code>c</code></t"
            + "d></tr></tbody></table>",
            markdown: "| A | B |\n| --- | --- |\n| 1 | 2<br>3 |\n| **s** | `c` |",
            imageURLs: [:]
        ),
        RuleCase(
            "tablePipeCharacter",
            html: "<table><tr><th>A</th><th>B</th></tr><tr><td>a|b</td><td>c</td></tr></tab"
            + "le>",
            markdown: "<table><tbody><tr><th>A</th><th>B</th></tr><tr><td>a|b</td><td>c</td></t"
            + "r></tbody></table>",
            imageURLs: [:]
        ),
        RuleCase(
            "tableCaption",
            html: "<table><caption>Cap</caption><tr><th>A</th></tr><tr><td>1</td></tr></tab"
            + "le>",
            markdown: "<table><caption>Cap</caption><tbody><tr><th>A</th></tr><tr><td>1</td></t"
            + "r></tbody></table>",
            imageURLs: [:]
        ),
        RuleCase(
            "tableListUnderHeader",
            html: "<table><tr><th>A</th><th>B</th></tr><tr><td><ol><li>x</li><li>y</li></ol"
            + "></td><td>z</td></tr></table>",
            markdown: "<table><tbody><tr><th>A</th><th>B</th></tr><tr><td>x<br>y</td><td>z</td>"
            + "</tr></tbody></table>",
            imageURLs: [:]
        ),
        RuleCase(
            "codeLanguages",
            html: "<pre><code data-language=\"swift\">let a = \"```\"\nprint(a)</code></pre><pre"
            + " class=\"lang-rust\"><code>fn main() {}</code></pre><pre><code class=\"hljs"
            + " language-js\">a()</code></pre><pre data-language=\"bad name\"><code class="
            + "\"lang-go\">go()</code></pre><p>inline <code>x</code></p>",
            markdown: "````swift\nlet a = \"```\"\nprint(a)\n````\n\n```rust\nfn main() {}\n```\n\n```js\na"
            + "()\n```\n\n```go\ngo()\n```\n\ninline `x`",
            imageURLs: [:]
        ),
        RuleCase(
            "emphasizedLink",
            html: "<p><strong><a href=\"https://e.org/\">한글 링크</a></strong> and <em><a href=\""
            + "https://e.org/x\">english</a></em> and <b><a href=\"https://e.org/y\">漢字</a"
            + "> more</b></p>",
            markdown: "[**한글 링크**](https://e.org/) and _[english](https://e.org/x)_ and **[漢字]("
            + "https://e.org/y) more**",
            imageURLs: [:]
        ),
        RuleCase(
            "notation",
            html: #"""
            <p>a<span data-froloth-math-notation="inline">x^2</span> b<span data-froloth-math-notation="1">[1]</span></p>
            <span data-froloth-math-notation="display">\sum_i x</span><div data-froloth-math-notation="note-1">
            <p>Line one</p><p>Line two</p></div>
            """#,
            markdown: "a$x^2$ b[^1]\n\n$$\n\\sum_i x\n$$\n\n[^1]: Line one\n    \n    Line two",
            imageURLs: [:]
        ),
        RuleCase(
            "removed",
            html: "<p>a</p><style>.x{}</style><iframe src=\"https://e.org/\"></iframe><script"
            + ">x()</script><p>b</p>",
            markdown: "a\n\nb",
            imageURLs: [:]
        ),
        RuleCase(
            "nilBaseKeepsInput",
            html: "<p><a href=\"/rel\">r</a> <img src=\"/i.png\" data-src=\"/lazy.png\"> <math al"
            + "ttext=\"a+b\"><mi>a</mi></math></p><picture><source srcset=\"/w.webp\"><img "
            + "src=\"/p.jpg\" alt=\"P\"></picture>",
            markdown: "[r](/rel) ![](</i.png>) a\n\n![P](</p.jpg>)",
            imageURLs: [:]
        ),
        RuleCase(
            "scripting",
            html: "<p><a href=\"javascript:alert(1)\">x</a> <a href=\"https://e.org/\" onclick="
            + "\"y()\">y</a> <img src=\"javascript:z\" alt=\"z\"></p>",
            markdown: "x [y](https://e.org/)",
            imageURLs: [:]
        ),
        RuleCase(
            "leadingStyle",
            html: "<style>p{}</style><p>a</p>",
            markdown: "a",
            imageURLs: [:]
        )
    ]

    /// Input normalization with a base URL: raw math, footnotes, links, lazy images, and `picture`.
    static let normalization: [RuleCase] = [
        RuleCase(
            "baseMath",
            html: "<p>Inline <span class=\"katex\"><span class=\"katex-mathml\"><math><semantic"
            + "s><mrow><mi>x</mi></mrow><annotation encoding=\"application/x-tex\">x^2</a"
            + "nnotation></semantics></math></span><span class=\"katex-html\" aria-hidden"
            + "=\"true\">x2</span></span> end.</p><span class=\"katex-display\"><span class"
            + "=\"katex\"><math display=\"block\"><semantics><mi>y</mi><annotation encoding"
            + "=\"application/x-tex\">\\int y</annotation></semantics></math></span></span"
            + "><p><math alttext=\"a+b\" display=\"block\"><mi>a</mi></math></p><p>t <mjx-c"
            + "ontainer><math><mi>z</mi><annotation-xml>junk</annotation-xml></math></m"
            + "jx-container></p>",
            baseURL: "https://e.org/page",
            markdown: "Inline $x^2$ end.\n\n$$\n\\int y\n$$\n\n$$\na+b\n$$\n\nt $z$",
            imageURLs: [:]
        ),
        RuleCase(
            "baseFootnotes",
            html: "<p>Text<sup id=\"cite_ref-1\"><a href=\"#cite_note-1\">[1]</a></sup> more<su"
            + "p><a href=\"https://e.org/page#cite_note-2\">[2]</a></sup> again<sup><a hr"
            + "ef=\"#cite_note-1\">[1]</a></sup> other<sup><a href=\"https://other.org/#ci"
            + "te_note-1\">x</a></sup> doc<a role=\"doc-noteref\" href=\"#fn3\">3</a></p><ol"
            + " class=\"references\"><li id=\"cite_note-1\"><a href=\"#cite_ref-1\">^</a> <sp"
            + "an class=\"reference-text\">First note <a href=\"/wiki/A\">A</a></span></li>"
            + "<li id=\"cite_note-2\"><span class=\"reference-text\">Second</span></li></ol"
            + "><aside id=\"fn3\" role=\"doc-footnote\"><p>Third <a role=\"doc-backlink\" hre"
            + "f=\"#r3\">↩</a></p></aside>",
            baseURL: "https://e.org/page",
            markdown: "Text[^1] more[^2] again[^1] other[x](https://other.org/#cite_note-1) doc"
            + "[^3]\n\n[^1]: First note [A](https://e.org/wiki/A)\n\n[^2]: Second\n\n[^3]: Th"
            + "ird",
            imageURLs: [:]
        ),
        RuleCase(
            "baseLinks",
            html: "<p><a href=\"/a\">root</a> <a href=\"../b?x=1\">up</a> <a href=\"#frag\">frag<"
            + "/a> <a href=\"mailto:x@e.org\">mail</a> <a href=\"//cdn.org/x\">proto</a> <a"
            + " href=\"ftp://e.org/f\">ftp</a></p>",
            baseURL: "https://e.org/dir/page.html",
            markdown: "[root](https://e.org/a) [up](https://e.org/b?x=1) [frag](https://e.org/d"
            + "ir/page.html#frag) mail [proto](https://cdn.org/x) ftp",
            imageURLs: [:]
        ),
        RuleCase(
            "baseHostNormalization",
            html: """
                <p><a href="https://[not-an-ip]/x">invalid IPv6</a>
                <a href="https://[ABCD::0001]/x">IPv6</a>
                <a href="https://[::ffff:192.0.2.1]/x">mapped IPv6</a>
                <a href="https://ＥＸＡＭＰＬＥ。test/x">internationalized host</a>
                <a href="https://a&#x200d;.test/x">invalid host</a>
                <a href="https://-9223372036854775808.1/x">invalid IPv4</a>
                <a href="https://example.test:00000000000000000000443/x">port</a></p>
                """,
            baseURL: "https://example.test/story",
            markdown: "invalid IPv6 [IPv6](https://[abcd::1]/x) [mapped IPv6](https://[::ffff:c000:201]/x) "
                + "[internationalized host](https://example.test/x) invalid host invalid IPv4 "
                + "[port](https://example.test/x)",
            imageURLs: [:]
        ),
        RuleCase(
            "baseImages",
            html: "<p><img src=\"data:image/gif;base64,R0\" data-src=\"/lazy.png\" alt=\"lazy\"> "
            + "<img srcset=\"/s1.png 1x, /s2.png 2x\" alt=\"set\"> <img src=\"data:image/gif"
            + ";base64,R0\" alt=\"data\"> <img src=\"rel.png\" srcset=\"/big.png 2x\" alt=\"src"
            + "\"></p><picture><source srcset=\"/w.webp\"><img src=\"/p.jpg\" alt=\"P\"></pict"
            + "ure>",
            baseURL: "https://e.org/dir/page.html",
            imageMarker: "ribbonpage-T-",
            markdown: "![lazy](ribbonpage-T-1-end) ![set](ribbonpage-T-2-end)  ![src](ribbonpag"
            + "e-T-3-end)\n\n![P](ribbonpage-T-4-end)",
            imageURLs: [
                "ribbonpage-T-1-end": "https://e.org/lazy.png",
                "ribbonpage-T-2-end": "https://e.org/s2.png",
                "ribbonpage-T-3-end": "https://e.org/dir/rel.png",
                "ribbonpage-T-4-end": "https://e.org/p.jpg"
            ]
        )
    ]
}

struct ConverterRuleTests {
    @Test func deepNestingOnWorkerStack() async {
        let html = String(repeating: "<div>", count: 600) + "<p>deep text</p>"
            + String(repeating: "</div>", count: 600)
        let markdown: String = await withCheckedContinuation { continuation in
            let worker = Thread {
                continuation.resume(returning: HTMLMarkdownConverter.convert(html).markdown)
            }
            worker.stackSize = 512 * 1024
            worker.start()
        }
        #expect(markdown == "deep text")
    }

    @Test(arguments: RuleCases.markers + RuleCases.rules + RuleCases.normalization)
    func stringEntry(_ rule: RuleCase) {
        let result = HTMLMarkdownConverter.convert(rule.html, baseURL: rule.baseURL, imageMarker: rule.imageMarker)
        #expect(result.markdown == rule.expected.markdown)
        #expect(result.imageURLs == rule.expected.imageURLs)
    }

    /// The root entry gives the same result for the parsed `body` and leaves that tree unchanged.
    @Test(arguments: RuleCases.markers + RuleCases.rules + RuleCases.normalization)
    func rootEntry(_ rule: RuleCase) throws {
        let document = HTMLParser.parse(
            "<!doctype html><body>" + rule.html, options: HTMLParseOptions(scripting: false)
        )
        document.removeScriptingContent()
        let body = try #require(try document.querySelector("body"))
        let before = TreeSnapshot.of(body)
        let result = HTMLMarkdownConverter.convert(body, baseURL: rule.baseURL, imageMarker: rule.imageMarker)
        #expect(result == rule.expected)
        #expect(TreeSnapshot.of(body) == before, "the conversion changed the caller's tree")
    }

    /// The root entry converts the children of any container, not the container itself.
    @Test func containerRoot() throws {
        let document = HTMLParser.parse("<blockquote id=q><p>Hi <em>there</em></p></blockquote><p>after</p>")
        let quote = try #require(try document.querySelector("#q"))
        #expect(HTMLMarkdownConverter.convert(quote) == HTMLMarkdownResult(markdown: "Hi _there_"))
    }

    /// Marker numbering starts at 1 in every call, and no marker state stays after a call.
    @Test func markerStateDoesNotLeak() {
        let html = "<p><img src=\"https://e.org/a.png\"> <img src=\"https://e.org/b.png\"></p>"
        let first = HTMLMarkdownConverter.convert(html, imageMarker: "m-")
        let expected = HTMLMarkdownResult(
            markdown: "![](m-1-end) ![](m-2-end)",
            imageURLs: ["m-1-end": "https://e.org/a.png", "m-2-end": "https://e.org/b.png"]
        )
        #expect(first == expected)
        #expect(HTMLMarkdownConverter.convert(html, imageMarker: "m-") == expected)
        #expect(HTMLMarkdownConverter.convert(html, imageMarker: "n-") == HTMLMarkdownResult(
            markdown: "![](n-1-end) ![](n-2-end)",
            imageURLs: ["n-1-end": "https://e.org/a.png", "n-2-end": "https://e.org/b.png"]
        ))
        #expect(HTMLMarkdownConverter.convert(html) == HTMLMarkdownResult(
            markdown: "![](<https://e.org/a.png>) ![](<https://e.org/b.png>)"
        ))
    }

    /// The normalization with a base URL works on a copy: the caller's tree keeps relative URLs,
    /// raw math, footnote lists, and `picture`, and a second conversion gives the same result.
    @Test func normalizationLeavesCallerTreeUnchanged() throws {
        let rule = try #require(RuleCases.normalization.first { $0.name == "baseFootnotes" })
        let document = HTMLParser.parse("<!doctype html><body>" + rule.html
            + "<picture><img src=\"/p.jpg\"></picture><math alttext=\"x\"><mi>x</mi></math>")
        let body = try #require(try document.querySelector("body"))
        let before = TreeSnapshot.of(document)
        let first = HTMLMarkdownConverter.convert(body, baseURL: rule.baseURL, imageMarker: "m-")
        #expect(TreeSnapshot.of(document) == before)
        #expect(HTMLMarkdownConverter.convert(body, baseURL: rule.baseURL, imageMarker: "m-") == first)
        for part in ["Text[^1]", "[^1]: First note [A](https://e.org/wiki/A)", "![](m-1-end)", "$x$"] {
            #expect(first.markdown.contains(part), "missing \(part)")
        }
        #expect(first.imageURLs == ["m-1-end": "https://e.org/p.jpg"])
    }
}
