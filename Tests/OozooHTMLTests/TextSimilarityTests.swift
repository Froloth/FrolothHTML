import Foundation
import Testing

/// The AC-21.3 text match must be the exact LCS ratio, also on texts where it takes a fast path.
struct TextSimilarityTests {
    /// The quadratic dynamic program, as the reference.
    static func referenceLCS(_ left: [UInt32], _ right: [UInt32]) -> Int {
        guard !left.isEmpty, !right.isEmpty else { return 0 }
        var previous = [Int](repeating: 0, count: right.count + 1)
        var current = previous
        for leftValue in left {
            for (index, rightValue) in right.enumerated() {
                current[index + 1] = leftValue == rightValue
                    ? previous[index] + 1 : max(previous[index + 1], current[index])
            }
            swap(&previous, &current)
        }
        return previous[right.count]
    }

    /// A deterministic text over a small alphabet, with an edit rate.
    static func text(seed: UInt64, count: Int, alphabet: UInt32) -> [UInt32] {
        var state = seed
        return (0..<count).map { _ in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return UInt32(truncatingIfNeeded: state >> 33) % alphabet + 97
        }
    }

    static func mutated(_ source: [UInt32], seed: UInt64, edits: Int) -> [UInt32] {
        var result = source
        let noise = text(seed: seed, count: edits * 3, alphabet: 1000)
        for edit in 0..<edits where !result.isEmpty {
            let position = Int(noise[edit * 3]) % result.count
            switch noise[edit * 3 + 1] % 3 {
            case 0: result.remove(at: position)
            case 1: result.insert(noise[edit * 3 + 2] % 7 + 97, at: position)
            default: result[position] = noise[edit * 3 + 2] % 7 + 97
            }
        }
        return result
    }

    @Test func knownValues() {
        #expect(TextSimilarity.match("", "") == .init(commonLength: 0, longerLength: 0))
        #expect(TextSimilarity.match("", "").ratio == 1)
        #expect(TextSimilarity.match("abc", "") == .init(commonLength: 0, longerLength: 3))
        #expect(TextSimilarity.match("ABCBDAB", "BDCABA").commonLength == 4)
        #expect(TextSimilarity.match("한글 문서", "한글 문서").ratio == 1)
        // Scalars, not UTF-16 units: "😀" is one scalar.
        #expect(TextSimilarity.match("a😀b", "ab") == .init(commonLength: 2, longerLength: 3))
    }

    /// Similar and dissimilar pairs across word boundaries match the reference: the first take the distance
    /// search, the others the bit-parallel algorithm.
    @Test(arguments: [(1, 5), (63, 3), (64, 9), (65, 40), (130, 2), (200, 120), (333, 333)])
    func matchesReference(count: Int, edits: Int) {
        for seed in UInt64(1)...8 {
            let left = Self.text(seed: seed, count: count, alphabet: 5)
            let right = Self.mutated(left, seed: seed &+ 99, edits: edits)
            let expected = Self.referenceLCS(left, right)
            #expect(TextSimilarity.lcsLength(left, right) == expected, "count \(count), edits \(edits), seed \(seed)")
            #expect(TextSimilarity.bitParallelLCS(left, right) == expected)
            #expect(TextSimilarity.bitParallelLCS(right, left) == expected)
            let unrelated = Self.text(seed: seed &+ 7, count: count / 2 + 1, alphabet: 5)
            #expect(TextSimilarity.lcsLength(left, unrelated) == Self.referenceLCS(left, unrelated))
        }
    }

    /// The largest expected article (`wikipedia-2`, about 120,000 scalars) with scattered edits.
    @Test func largeInput() {
        let left = Self.text(seed: 42, count: 120_000, alphabet: 60)
        let near = Self.mutated(left, seed: 43, edits: 300)
        let nearMatch = TextSimilarity.lcsLength(left, near)
        #expect(nearMatch >= left.count - 300 && nearMatch <= left.count)
        let far = Self.text(seed: 44, count: 40_000, alphabet: 60)
        #expect(TextSimilarity.lcsLength(left, far) == TextSimilarity.bitParallelLCS(left, far))
    }
}
