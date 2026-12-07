import Foundation
import FrolothHTML
import Testing

struct SelectorTests {
    static let sample = """
        <!doctype html><html><head><title>T</title></head><body>
        <div id="main" class="post body">
          <h2 class="a">One</h2><p>x <a href="/1">l</a></p>
          <div><a href="/2">m</a></div>
          <p data-k="pre-mid-post">y</p><ul><li>1</li><li>2</li><li>3</li><li>4</li></ul>
          <template><p>hidden</p></template>
          <code>c</code>
        </div></body></html>
        """

    /// Element-scoped queries, relative `:has`, and `:scope` on an element.
    @Test func scopedQueries() throws {
        let document = HTMLParser.parse(Self.sample)
        let main = try #require(try document.querySelector("#main"))
        #expect(try main.querySelectorAll(":scope > p").count == 2)
        #expect(try main.querySelectorAll(":scope > code").count == 1)
        #expect(try document.querySelectorAll(":scope > body").count == 1)
        #expect(try document.querySelectorAll("div:has(> a)").count == 1)
        #expect(try document.querySelectorAll("div:has(a)").count == 2)
        #expect(try document.querySelectorAll(":is(h2, h3).a").count == 1)
        #expect(try document.querySelectorAll("li:nth-child(odd)").count == 2)
        #expect(try document.querySelectorAll("li:nth-child(2n+3)").count == 1)
        #expect(try document.querySelectorAll("h2 + p").count == 1)
        #expect(try document.querySelectorAll("h2 ~ p").count == 2)
        #expect(try document.querySelectorAll("[data-k^=pre][data-k$=post][data-k*=\"-mid-\"]").count == 1)
        #expect(try document.querySelectorAll(".post.body").count == 1)
        #expect(try document.querySelectorAll("[class~=post]").count == 1)
        #expect(try document.querySelectorAll("DIV").count == 2)
        #expect(try document.querySelectorAll("p").count == 2, "template contents are not queried")
        let link = try #require(try document.querySelector("a[href=\"/2\"]"))
        #expect(try link.matches("div > a"))
        #expect(try !link.matches("p > a"))
        #expect(try link.closest("#main") === main)
        #expect(try link.closest("p") == nil)
    }

    /// AC-22.2: a selector outside the supported list throws instead of guessing.
    @Test(arguments: [
        "a:hover", "p::before", "li:first-child", "p:not(.a)", "li:nth-of-type(2)", "svg|rect",
        "[href=x i]", "p:last-child"
    ])
    func ac22_2(_ selector: String) throws {
        let document = HTMLParser.parse(Self.sample)
        #expect(throws: HTMLSelectorError.unsupported(selector)) { try document.querySelectorAll(selector) }
    }

    @Test(arguments: ["div[", "div >", "", "a,,b"])
    func invalidSelectors(_ selector: String) throws {
        let document = HTMLParser.parse(Self.sample)
        #expect(throws: HTMLSelectorError.invalid(selector)) { try document.querySelectorAll(selector) }
    }
}

struct ScriptingContentTests {
    /// The attributes WebKit `DOMParser` keeps with page JavaScript off (checked 2026-11-27).
    @Test func removesWhatWebKitDropsWithoutJavaScript() throws {
        let document = HTMLParser.parse("""
            <body><a id=a href="javascript:print();" rel=x>p</a><a id=b href=" JavaScript:void(0)">q</a>
            <a id=c href="https://e.org/" onclick="go()">r</a><img id=d src="javascript:x" onerror="y">
            <form id=e action="javascript:z"><button id=f formaction="javascript:w">b</button></form>
            <iframe id=g src="javascript:1"></iframe><div id=h data-x="javascript:1" style="color:red">d</div>
            <script>x()</script><template><script>y()</script><b onclick="z">t</b></template></body>
            """)
        document.removeScriptingContent()
        let summary = try document.querySelectorAll("[id]").map { element in
            let attributes = element.attributes.map { "\($0.name)=\($0.value)" }.joined(separator: " ")
            return (element.attribute("id") ?? "") + "{" + attributes + "}"
        }
        #expect(summary == [
            "a{id=a rel=x}", "b{id=b}", "c{id=c href=https://e.org/}", "d{id=d}", "e{id=e}", "f{id=f}", "g{id=g}",
            "h{id=h data-x=javascript:1 style=color:red}"
        ])
        #expect(try document.querySelectorAll("script").isEmpty)
        let template = try #require(try document.querySelector("template")?.templateContent)
        #expect(template.descendants.filter(\.isElement).map(\.localName) == ["b"])
        #expect(template.descendants.first?.attributes.isEmpty == true)
    }
}
