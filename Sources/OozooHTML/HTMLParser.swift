import Foundation

public struct HTMLParseOptions: Sendable, Equatable {
    /// The scripting flag of WHATWG HTML §13.2.3. With `false`, the parser reads `noscript`
    /// content as markup, as WebKit `DOMParser` does with page JavaScript off.
    public var scripting: Bool
    /// The document mode of input that has no DOCTYPE because it is the `outerHTML` of a rendered page,
    /// which does not keep the DOCTYPE. With nil, the parser gives a document without DOCTYPE the quirks mode, as
    /// the specification says. A DOCTYPE in the input always decides the mode.
    public var documentMode: HTMLDocumentMode?

    public init(scripting: Bool = false, documentMode: HTMLDocumentMode? = nil) {
        self.scripting = scripting
        self.documentMode = documentMode
    }
}

/// The compatibility mode of a document (`document.compatMode`; WHATWG DOM "mode").
public enum HTMLDocumentMode: Sendable, Equatable {
    /// `BackCompat`.
    case quirks
    /// `CSS1Compat` with the limited-quirks flag. The tree is the same as in `noQuirks`.
    case limitedQuirks
    /// `CSS1Compat`.
    case noQuirks
}

/// The context element of a fragment parse (WHATWG HTML "parsing HTML fragments").
public struct HTMLFragmentContext: Sendable, Equatable {
    public var namespace: HTMLNamespace
    public var localName: String

    public init(namespace: HTMLNamespace = .html, localName: String) {
        self.namespace = namespace
        self.localName = localName
    }
}

/// A WHATWG HTML tree builder. It keeps `script` elements in the tree, as the specification does.
public enum HTMLParser {
    /// Parses a complete document and returns the document node.
    public static func parse(_ html: String, options: HTMLParseOptions = HTMLParseOptions()) -> HTMLNode {
        let builder = HTMLTreeBuilder(html, scripting: options.scripting)
        builder.defaultQuirks = options.documentMode.map(HTMLQuirksMode.init) ?? .quirks
        builder.run()
        return builder.document
    }

    /// Parses a fragment in the given context and returns the children of the fragment root.
    public static func parseFragment(
        _ html: String, context: HTMLFragmentContext, options: HTMLParseOptions = HTMLParseOptions()
    ) -> [HTMLNode] {
        let builder = HTMLTreeBuilder(html, scripting: options.scripting, context: context)
        builder.run()
        let nodes = builder.document.children.first?.children ?? []
        for node in nodes { node.parent = nil }
        return nodes
    }
}
