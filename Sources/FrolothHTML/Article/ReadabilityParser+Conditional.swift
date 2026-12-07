// This file is part of the Swift port of Mozilla Readability 0.6.0 (https://github.com/mozilla/readability,
// tag 0.6.0, commit 04fd32f72b448c12b02ba6c40928b67e510bac49), plan N5 and ADR-0004.
// Changes: `_cleanConditionally`, `_markDataTables`, `_getRowAndColumnCount`, and `_getCharCount` of
// `Readability.js` work on `HTMLNode`. `_readabilityDataTable` is a table keyed by node. The original tests
// `tagName === "object"` against a lower-case name in `_clean` and `_cleanConditionally`; the test is
// always false, so the port leaves it out.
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
    func isDataTable(_ table: HTMLNode) -> Bool { dataTables[ObjectIdentifier(table)] != nil }

    /// `_cleanConditionally(e, tag)`: removes the elements that look like junk.
    func cleanConditionally(_ root: HTMLNode, _ tag: String) {
        guard flagIsActive(Self.flagCleanConditionally) else { return }
        for node in descendants(of: root, named: tag).reversed() where node.parent != nil {
            if shouldRemoveConditionally(node, tag: tag) { removeFromParent(node) }
        }
    }

    /// The counts and densities that `_cleanConditionally` compares.
    private struct CleanMetrics {
        var paragraphs = 0
        var images = 0
        var listItems = 0
        var inputs = 0
        var embeds = 0
        var contentLength = 0
        var headingDensity = 0.0
        var linkDensity = 0.0
        var textDensity = 0.0
        var isFigureChild = false
        var isList = false
        var weight = 0.0
    }

    /// Whether `_cleanConditionally` keeps the element without a closer look: a data table, an element inside
    /// one, a code sample, or an element that holds a data table.
    private func isProtectedFromCleaning(_ node: HTMLNode, tag: String) -> Bool {
        if tag == "table", isDataTable(node) { return true }
        if hasAncestorTag(node, "table", maxDepth: -1, filter: { [self] in isDataTable($0) }) { return true }
        if hasAncestorTag(node, "code") { return true }
        return stats(of: node).dataTables > 0
    }

    private func shouldRemoveConditionally(_ node: HTMLNode, tag: String) -> Bool {
        if isProtectedFromCleaning(node, tag: tag) { return false }
        let weight = getClassWeight(node)
        if weight < 0 { return true }
        let values = stats(of: node)
        guard values.commas < 10 else { return false }
        // Few commas: remove the element when it has more non-paragraph elements than paragraphs, or other
        // signs of junk.
        var metrics = CleanMetrics()
        metrics.weight = weight
        if values.hasAllowedVideo { return false }
        measure(values, tag: tag, into: &metrics)
        // The words of an advertisement or of a loading indicator are short.
        if values.text.core <= 20, ReadabilityPatterns.isAdOrLoadingWord(ReadabilityText.innerText(node)) {
            return true
        }
        metrics.contentLength = values.text.core
        metrics.linkDensity = getLinkDensity(node)
        metrics.textDensity = getTextDensity(node) { $0.textishLength }
        metrics.isFigureChild = hasAncestorTag(node, "figure")
        let shouldRemove = hasLowValueSigns(metrics) || hasLinkOrEmbedSigns(metrics)
        // Allow simple lists of images to remain, when every item has one child at most.
        let hasPlainItems = !node.children.contains { $0.isElement && hasManyElementChildren($0) }
        if metrics.isList, shouldRemove, hasPlainItems {
            return metrics.images != values.listItems
        }
        return shouldRemove
    }

    private func hasManyElementChildren(_ node: HTMLNode) -> Bool {
        node.children.reduce(0) { $0 + ($1.isElement ? 1 : 0) } > 1
    }

    /// Fills the counts from the values of the subtree.
    private func measure(_ values: SubtreeStats, tag: String, into metrics: inout CleanMetrics) {
        metrics.isList = tag == "ul" || tag == "ol"
        if !metrics.isList {
            metrics.isList = Double(values.listLength) / Double(values.text.core) > 0.9
        }
        metrics.paragraphs = values.paragraphs
        metrics.images = values.images
        metrics.listItems = values.listItems - 100
        metrics.inputs = values.inputs
        metrics.headingDensity = values.text.core == 0 ? 0 : Double(values.headingLength) / Double(values.text.core)
        metrics.embeds = values.embeds
    }

    /// The checks of the shadiness test about images, lists, inputs, and short text.
    private func hasLowValueSigns(_ metrics: CleanMetrics) -> Bool {
        if !metrics.isFigureChild, metrics.images > 1, Double(metrics.paragraphs) / Double(metrics.images) < 0.5 {
            return true
        }
        if !metrics.isList, metrics.listItems > metrics.paragraphs { return true }
        if metrics.inputs > metrics.paragraphs / 3 { return true }
        if !metrics.isList, !metrics.isFigureChild, metrics.headingDensity < 0.9, metrics.contentLength < 25,
           metrics.images == 0 || metrics.images > 2, metrics.linkDensity > 0 {
            return true
        }
        return metrics.images == 0 && metrics.textDensity == 0
    }

    /// The checks of the shadiness test about links and embeds.
    private func hasLinkOrEmbedSigns(_ metrics: CleanMetrics) -> Bool {
        if !metrics.isList, metrics.weight < 25, metrics.linkDensity > 0.2 + linkDensityModifier { return true }
        if metrics.weight >= 25, metrics.linkDensity > 0.5 + linkDensityModifier { return true }
        return (metrics.embeds == 1 && metrics.contentLength < 75) || metrics.embeds > 1
    }

    // MARK: Data tables

    /// `_getRowAndColumnCount(table)`.
    private func rowAndColumnCount(_ table: HTMLNode) -> (rows: Double, columns: Double) {
        var rows = 0.0
        var columns = 0.0
        for row in descendants(of: table, named: "tr") {
            rows += Self.spanValue(row.attribute("rowspan"))
            var columnsInThisRow = 0.0
            for cell in descendants(of: row, named: "td") {
                columnsInThisRow += Self.spanValue(cell.attribute("colspan"))
            }
            columns = max(columns, columnsInThisRow)
        }
        return (rows, columns)
    }

    /// `parseInt(value, 10) || 1` for a value that is not empty; 1 for an empty or missing value.
    private static func spanValue(_ value: String?) -> Double {
        guard let value, !value.isEmpty, let number = ReadabilityPatterns.parseInt(value), number != 0 else { return 1 }
        return number
    }

    /// `_markDataTables(root)`: tables that hold data, as opposed to layout.
    func markDataTables(_ root: HTMLNode) {
        for table in descendants(of: root, named: "table") {
            let key = ObjectIdentifier(table)
            dataTables.removeValue(forKey: key)
            if table.attribute("role") == "presentation" || table.attribute("datatable") == "0" { continue }
            if let summary = table.attribute("summary"), !summary.isEmpty {
                dataTables[key] = table
                continue
            }
            if let caption = firstDescendant(of: table, named: "caption"), !caption.children.isEmpty {
                dataTables[key] = table
                continue
            }
            let dataTags = ["col", "colgroup", "tfoot", "thead", "th"]
            if dataTags.contains(where: { firstDescendant(of: table, named: $0) != nil }) {
                dataTables[key] = table
                continue
            }
            // Nested tables indicate a layout table.
            if firstDescendant(of: table, named: "table") != nil { continue }
            let size = rowAndColumnCount(table)
            // Single column and single row tables are commonly used for page layout.
            if size.columns == 1 || size.rows == 1 { continue }
            if size.rows >= 10 || size.columns > 4 || size.rows * size.columns > 10 { dataTables[key] = table }
        }
        // The counts of data tables in the cached values are out of date.
        statsCache.removeAll()
    }
}
