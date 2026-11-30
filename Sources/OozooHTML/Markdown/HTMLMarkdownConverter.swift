import Foundation

/// The result of an HTML to Markdown conversion.
public struct HTMLMarkdownResult: Sendable, Equatable {
    /// The Markdown text.
    public var markdown: String
    /// Image markers in `markdown` and the image URL that each marker stands for.
    /// It is empty when the conversion has no image marker.
    public var imageURLs: [String: String]

    public init(markdown: String, imageURLs: [String: String] = [:]) {
        self.markdown = markdown
        self.imageURLs = imageURLs
    }
}

/// Converts article HTML to Markdown.
///
/// - Both entries convert the children of the fragment or of the root, not the root element itself.
/// - Without a base URL, the input is HTML that is ready to convert: the Turndown input of the
///   extractor, or a reader selection.
/// - With a base URL, the converter first applies the input normalization of the extractor:
///   raw math, footnotes, HTTP(S) absolute links and images, lazy images, and `picture`.
/// - With an image marker, each converted image gets the destination `<marker><n>-end`, and
///   `imageURLs` maps each marker that stays in the Markdown to its URL. An empty marker is no marker.
///
/// The conversion is a Swift port of Turndown 7.2.5 and turndown-plugin-gfm 1.0.2 with the rules of `entry.cjs`.
/// The port keeps the rule order, the whitespace handling, and the number that each image takes, also for an
/// image that the Markdown does not keep. Site rules (the MDN code examples, `brush:` classes, `ar5iv`
/// equation tables) are not part of it.
public enum HTMLMarkdownConverter {
    /// Parses the string as Turndown parses it in WebKit: inside an `x-turndown` element of a whole document
    /// without a doctype, with scripting off, and with the scripting content that WebKit drops removed.
    ///
    /// `centersTableColumns` lets a table with a centered column become a pipe table with the delimiter `:-:`.
    /// Turndown with the GFM plugin writes such a table as HTML. The default keeps that result.
    /// Pass the lowercase HTML attribute name used by normalization to read preprocessed math and footnotes.
    public static func convert(
        _ html: String, baseURL: URL? = nil, imageMarker: String? = nil, centersTableColumns: Bool = false,
        notationAttribute: String = HTMLNode.defaultNotationAttribute
    ) -> HTMLMarkdownResult {
        guard !html.isEmpty else { return HTMLMarkdownResult(markdown: "") }
        let document = HTMLParser.parse("<x-turndown id=\"turndown-root\">" + html + "</x-turndown>")
        document.removeScriptingContent()
        guard let root = wrapper(in: document) else { return HTMLMarkdownResult(markdown: "") }
        return convert(root, baseURL: baseURL, imageMarker: imageMarker, centersTableColumns: centersTableColumns,
                       notationAttribute: notationAttribute)
    }

    /// Converts the children of `root`, for example a `body` element or any container.
    /// The conversion must leave the tree of the caller unchanged.
    public static func convert(
        _ root: HTMLNode, baseURL: URL? = nil, imageMarker: String? = nil, centersTableColumns: Bool = false,
        notationAttribute: String = HTMLNode.defaultNotationAttribute
    ) -> HTMLMarkdownResult {
        guard var tree = MarkdownTree(cloning: root) else { return HTMLMarkdownResult(markdown: "") }
        let marker = imageMarker.flatMap { $0.isEmpty ? nil : $0 }
        tree.notationAttribute = notationAttribute
        tree.imageMarker = marker
        tree.centersTableColumns = centersTableColumns
        if let baseURL { tree.normalizeForExtraction(root: 0, baseURL: baseURL.absoluteString) }
        let markdown = tree.convertToMarkdown(root: 0)
        var imageURLs: [String: String] = [:]
        if let marker {
            // `converter.options.imageURLs.map(...).filter(([marker]) => markdown.includes(marker))`.
            for (index, url) in tree.imageURLs.enumerated() {
                let key = marker + String(index + 1) + "-end"
                if JSText.contains(markdown, key) { imageURLs[key] = url }
            }
        }
        return HTMLMarkdownResult(markdown: markdown, imageURLs: imageURLs)
    }

    /// `doc.getElementById('turndown-root')`: the first element with this id, which is the wrapper.
    private static func wrapper(in document: HTMLNode) -> HTMLNode? {
        let body = document.documentElement?.children.first { $0.isElement && $0.localName == "body" }
        if let first = body?.children.first(where: \.isElement), first.attribute("id") == "turndown-root" {
            return first
        }
        return document.descendants.first { $0.isElement && $0.attribute("id") == "turndown-root" }
    }
}
