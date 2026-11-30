// This file is part of the Swift port of Mozilla Readability 0.6.0 (https://github.com/mozilla/readability,
// tag 0.6.0, commit 04fd32f72b448c12b02ba6c40928b67e510bac49), plan N5 and ADR-0004.
// Changes: `_unwrapNoscriptImages`, `_isSingleImage`, and `_fixLazyImages` of `Readability.js` work on
// `HTMLNode`. The original reads `img.src`, which a DOM resolves against the document URL. The port reads the
// attribute: only its presence, and the length and scheme of a `data:` URL, matter. The original sets
// `tmp.innerHTML = noscript.innerHTML`; the port clones the children of the `noscript` element, which the
// parser has already parsed as markup because scripting is off.
//
// Readability is
//
//   Copyright (c) 2010 Arc90 Inc
//
//   Licensed under the Apache License, Version 2.0 (the "License");
//   you may not use this file except in compliance with the License.
//   You may obtain a copy of the License at
//
//       http://www.apache.org/licenses/LICENSE-2.0
//
//   Unless required by applicable law or agreed to in writing, software
//   distributed under the License is distributed on an "AS IS" BASIS,
//   WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//   See the License for the specific language governing permissions and
//   limitations under the License.

import Foundation

extension ReadabilityParser {
    // MARK: Noscript images

    /// `_isSingleImage(node)`: an `img`, or a chain of single children without text that ends in an `img`.
    func isSingleImage(_ start: HTMLNode) -> Bool {
        var node: HTMLNode? = start
        while let current = node {
            if current.isHTML(.img) { return true }
            let elements = current.children.filter(\.isElement)
            if elements.count != 1 || !ReadabilityText.isBlank(current) { return false }
            node = elements[0]
        }
        return false
    }

    /// `_unwrapNoscriptImages(doc)`: replaces an image that precedes a `noscript` with the image inside it.
    func unwrapNoscriptImages() {
        // An image without a source or an attribute that can hold one is a placeholder: remove it.
        for image in descendants(of: document, named: "img") {
            let keeps = image.attributes.contains { attribute in
                ["src", "srcset", "data-src", "data-srcset"].contains(attribute.name)
                    || ReadabilityPatterns.containsImageExtension(attribute.value, ignoringCase: true)
            }
            if !keeps { removeFromParent(image) }
        }
        for noscript in descendants(of: document, named: "noscript") {
            guard isSingleImage(noscript), let previous = previousElementSibling(noscript),
                  isSingleImage(previous) else { continue }
            let container = createElement("div")
            container.children = noscript.children.map { deepClone($0) }
            for child in container.children { child.parent = container }
            let previousImage = previous.isHTML(.img) ? previous : firstDescendant(of: previous, named: "img")
            guard let previousImage, let newImage = firstDescendant(of: container, named: "img"),
                  let replacement = firstElementChild(container) else { continue }
            for attribute in previousImage.attributes where !attribute.value.isEmpty {
                guard attribute.name == "src" || attribute.name == "srcset"
                        || ReadabilityPatterns.containsImageExtension(attribute.value, ignoringCase: true) else {
                    continue
                }
                if let current = newImage.attribute(attribute.name), current.utf8.elementsEqual(attribute.value.utf8) {
                    continue
                }
                let name = hasAttribute(newImage, attribute.name) ? "data-old-" + attribute.name : attribute.name
                setAttribute(newImage, name, attribute.value)
            }
            replaceChild(replacement, with: previous)
        }
    }

    // MARK: Lazy images

    /// `_fixLazyImages(root)`: images and figures with a `data-src` or similar attribute get a real `src`.
    func fixLazyImages(_ root: HTMLNode) {
        for element in descendants(of: root, named: ["img", "picture", "figure"]) { fixLazyImage(element) }
    }

    private func fixLazyImage(_ element: HTMLNode) {
        let isImage = element.isHTML(.img)
        if isImage, let src = element.attribute("src") { removeTinyPlaceholder(element, src: src) }
        let hasSource = isImage && hasAttribute(element, "src")
        let srcset = isImage ? element.attribute("srcset") ?? "" : ""
        let className = element.attribute("class") ?? ""
        let hasLazySource = hasSource || (!srcset.isEmpty && srcset != "null")
        if hasLazySource, !JSText.contains(className.lowercased(), "lazy") { return }

        var index = 0
        while index < element.attributes.count {
            let attribute = element.attributes[index]
            index += 1
            if attribute.name == "src" || attribute.name == "srcset" || attribute.name == "alt" { continue }
            let copyTo: String
            if ReadabilityPatterns.hasImageExtensionBeforeDigit(attribute.value) {
                copyTo = "srcset"
            } else if ReadabilityPatterns.isImageFileToken(attribute.value) {
                copyTo = "src"
            } else {
                continue
            }
            if isImage || isHTMLElement(element, "picture") {
                setAttribute(element, copyTo, attribute.value)
            } else if element.isHTML(.figure), descendants(of: element, named: ["img", "picture"]).isEmpty {
                // A figure without an image gets one.
                let image = createElement("img")
                setAttribute(image, copyTo, attribute.value)
                appendChild(element, image)
            }
        }
    }

    /// A base64 `data:` URL of less than 133 characters, such as the 1px placeholder of Kotaku, is removed when
    /// another attribute holds the image. An SVG can be meaningful in that size and stays.
    private func removeTinyPlaceholder(_ element: HTMLNode, src: String) {
        let source = String(String.UnicodeScalarView(
            src.unicodeScalars.drop { $0.value <= 0x20 }.filter { $0 != "\t" && $0 != "\n" && $0 != "\r" }
        ))
        guard let parts = Self.base64DataURL(source), parts.mime != "image/svg+xml" else { return }
        let couldBeRemoved = element.attributes.contains { attribute in
            attribute.name != "src" && ReadabilityPatterns.containsImageExtension(attribute.value, ignoringCase: true)
        }
        if couldBeRemoved, source.utf16.count - parts.length < 133 { removeAttribute(element, "src") }
    }

    /// `/^data:\s*([^\s;,]+)\s*;\s*base64\s*,/i`: the type, and the length of the match in UTF-16 units.
    static func base64DataURL(_ text: String) -> (mime: String, length: Int)? {
        let scalars = Array(text.unicodeScalars)
        var index = 0
        func skipSpace() { while index < scalars.count, JSText.isSpace(scalars[index].value) { index += 1 } }
        func consume(_ word: String) -> Bool {
            let letters = Array(word.unicodeScalars)
            guard index + letters.count <= scalars.count else { return false }
            for (offset, letter) in letters.enumerated() {
                var value = scalars[index + offset].value
                if value >= 0x41, value <= 0x5A { value += 0x20 }
                if value != letter.value { return false }
            }
            index += letters.count
            return true
        }
        guard consume("data:") else { return nil }
        skipSpace()
        let mimeStart = index
        while index < scalars.count, !JSText.isSpace(scalars[index].value) {
            if scalars[index] == ";" || scalars[index] == "," { break }
            index += 1
        }
        guard index > mimeStart else { return nil }
        let mime = String(String.UnicodeScalarView(scalars[mimeStart..<index]))
        skipSpace()
        guard index < scalars.count, scalars[index] == ";" else { return nil }
        index += 1
        skipSpace()
        guard consume("base64") else { return nil }
        skipSpace()
        guard index < scalars.count, scalars[index] == "," else { return nil }
        index += 1
        return (mime, scalars[0..<index].reduce(0) { $0 + ($1.value > 0xFFFF ? 2 : 1) })
    }
}
