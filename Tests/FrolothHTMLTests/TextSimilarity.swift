import Foundation

/// The text match of spec AC-21.3: the length of the longest common subsequence of Unicode scalars,
/// divided by the length of the longer text.
enum TextSimilarity {
    struct Match: Equatable {
        let commonLength: Int
        let longerLength: Int

        /// 1 for two empty texts.
        var ratio: Double { longerLength == 0 ? 1 : Double(commonLength) / Double(longerLength) }
    }

    static func match(_ first: String, _ second: String) -> Match {
        if first == second {
            let length = first.unicodeScalars.count
            return Match(commonLength: length, longerLength: length)
        }
        let left = first.unicodeScalars.map(\.value)
        let right = second.unicodeScalars.map(\.value)
        return Match(commonLength: lcsLength(left, right), longerLength: max(left.count, right.count))
    }

    /// The exact LCS length. It removes the common prefix and suffix, tries the O((N+M)D) distance search
    /// for similar texts, and else runs the bit-parallel O(N·M/64) algorithm.
    static func lcsLength(_ left: [UInt32], _ right: [UInt32]) -> Int {
        var start = 0
        while start < left.count, start < right.count, left[start] == right[start] { start += 1 }
        var leftEnd = left.count
        var rightEnd = right.count
        while leftEnd > start, rightEnd > start, left[leftEnd - 1] == right[rightEnd - 1] {
            leftEnd -= 1
            rightEnd -= 1
        }
        let shared = start + (left.count - leftEnd)
        let leftMiddle = Array(left[start..<leftEnd])
        let rightMiddle = Array(right[start..<rightEnd])
        if leftMiddle.isEmpty || rightMiddle.isEmpty { return shared }
        // The search costs about limit² steps: worth it only while it stays below the bit-parallel cost.
        let limit = min(4096, max(64, (leftMiddle.count + rightMiddle.count) / 16))
        if let distance = editDistance(leftMiddle, rightMiddle, limit: limit) {
            return shared + (leftMiddle.count + rightMiddle.count - distance) / 2
        }
        return shared + bitParallelLCS(leftMiddle, rightMiddle)
    }

    /// Myers' greedy search for the insert-and-delete distance. Nil when the distance is above `limit`.
    static func editDistance(_ left: [UInt32], _ right: [UInt32], limit: Int) -> Int? {
        let leftCount = left.count
        let rightCount = right.count
        let maximum = min(limit, leftCount + rightCount)
        let offset = maximum + 1
        var furthest = [Int](repeating: 0, count: 2 * maximum + 3)
        return left.withUnsafeBufferPointer { leftBuffer in
            right.withUnsafeBufferPointer { rightBuffer in
                furthest.withUnsafeMutableBufferPointer { reach -> Int? in
                    for distance in 0...maximum {
                        for diagonal in stride(from: -distance, through: distance, by: 2) {
                            let down = diagonal == -distance
                                || (diagonal != distance && reach[offset + diagonal - 1] < reach[offset + diagonal + 1])
                            var column = down ? reach[offset + diagonal + 1] : reach[offset + diagonal - 1] + 1
                            var row = column - diagonal
                            while column < leftCount, row < rightCount, leftBuffer[column] == rightBuffer[row] {
                                column += 1
                                row += 1
                            }
                            reach[offset + diagonal] = column
                            if column >= leftCount, row >= rightCount { return distance }
                        }
                    }
                    return nil
                }
            }
        }
    }

    /// Hyyrö's bit-vector LCS (2004): one bit per scalar of the shorter text.
    static func bitParallelLCS(_ first: [UInt32], _ second: [UInt32]) -> Int {
        let (pattern, text) = first.count <= second.count ? (first, second) : (second, first)
        let words = (pattern.count + 63) / 64
        var rows: [UInt32: Int] = [:]
        for scalar in pattern where rows[scalar] == nil { rows[scalar] = rows.count }
        var masks = [UInt64](repeating: 0, count: rows.count * words)
        for (index, scalar) in pattern.enumerated() {
            masks[rows[scalar, default: 0] * words + index / 64] |= 1 << UInt64(index % 64)
        }
        let vector = UnsafeMutablePointer<UInt64>.allocate(capacity: words)
        vector.initialize(repeating: .max, count: words)
        defer { vector.deallocate() }
        masks.withUnsafeBufferPointer { maskBuffer in
            guard let maskBase = maskBuffer.baseAddress else { return }
            for scalar in text {
                guard let row = rows[scalar] else { continue }
                var mask = maskBase + row * words
                var bits = vector
                let end = vector + words
                var carry: UInt64 = 0
                // Wrapping operations and pointer steps keep the loop fast in debug builds.
                while bits < end {
                    let value = bits.pointee
                    let matched = value & mask.pointee
                    let partial = value &+ matched
                    let sum = partial &+ carry
                    carry = (partial < value || sum < partial) ? 1 : 0
                    bits.pointee = sum | (value ^ matched)
                    bits += 1
                    mask += 1
                }
            }
        }
        var zeros = 0
        for word in 0..<words {
            let value = vector[word]
            let used = min(64, pattern.count - word * 64)
            let usedMask: UInt64 = used == 64 ? .max : (1 << UInt64(used)) - 1
            zeros += (~value & usedMask).nonzeroBitCount
        }
        return zeros
    }
}
