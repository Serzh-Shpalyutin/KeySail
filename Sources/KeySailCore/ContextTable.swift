import Foundation

/// Read-only KSX1 index. Both scripts are disjoint, and the space in a
/// bigram distinguishes it from an inflected form. No text is cached.
struct ContextTable: Sendable {
    private let bytes: Data
    private let count: Int
    private let payload: Int

    init?(_ data: Data) {
        guard data.count >= 12, data.prefix(4).elementsEqual("KSX1".utf8) else { return nil }
        let n = data.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self))) }
        guard n > 0, n <= (data.count - 12) / 6 else { return nil }
        bytes = data
        count = n
        payload = 12 + 4 * n
        guard data.withUnsafeBytes({ offset(0, $0) == payload && offset(n, $0) == data.count }) else { return nil }
    }

    private func offset(_ index: Int, _ buffer: UnsafeRawBufferPointer) -> Int {
        let start = buffer.loadUnaligned(fromByteOffset: 8 + 4 * index, as: UInt32.self)
        return payload + Int(UInt32(littleEndian: start))
    }

    /// A corrupt offset must never let a lookup read past the mapping.
    private func record(_ index: Int, _ buffer: UnsafeRawBufferPointer) -> UnsafeRawBufferPointer? {
        guard index < count else { return nil }
        let start = offset(index, buffer), end = offset(index + 1, buffer)
        guard start + 1 < end, end <= buffer.count, end - start <= 132 else { return nil }
        return UnsafeRawBufferPointer(rebasing: buffer[start..<end])
    }

    private func lowerBound(_ query: [UInt8], _ buffer: UnsafeRawBufferPointer) -> Int {
        var low = 0, high = count
        while low < high {
            let mid = low + (high - low) / 2
            guard let item = record(mid, buffer) else { return count }
            let length = item.count - 1
            let cmp = memcmp(item.baseAddress!.advanced(by: 1), query, min(length, query.count))
            if cmp < 0 || (cmp == 0 && length < query.count) { low = mid + 1 }
            else { high = mid }
        }
        return low
    }

    func occurrences(_ key: String, prefix: Bool = false) -> Int {
        let query = Array(key.utf8)
        guard !query.isEmpty else { return 0 }
        return bytes.withUnsafeBytes { buffer in
            guard let item = record(lowerBound(query, buffer), buffer),
                  prefix || item.count == query.count + 1,
                  item.dropFirst().starts(with: query) else { return 0 }
            return Int(item[0])
        }
    }

    /// Extract only static model entries. Marker-prefixed records form a sorted range.
    func collect(into words: inout Set<String>, minimum: UInt8, marker: UInt8? = nil) {
        bytes.withUnsafeBytes { buffer in
            let start = marker.map { lowerBound([$0], buffer) } ?? 0
            for index in start..<count {
                guard let item = record(index, buffer) else { break }
                if let marker, item[1] != marker { break }
                guard item[0] >= minimum else { continue }
                let word = String(decoding: item.dropFirst(marker == nil ? 1 : 2), as: UTF8.self)
                if (3...32).contains(word.count), word.allSatisfy(\.isLetter) { words.insert(word) }
            }
        }
    }

    /// Skip pairs starting with the entire prefix (space sorts before '!').
    /// Check at most three continuations, only after an eligible early match.
    func continuations(_ prefix: String) -> [String] {
        let query = Array(prefix.utf8)
        return bytes.withUnsafeBytes { buffer in
            let first = lowerBound(query + [33], buffer)
            var words = [String]()
            for index in first..<min(first + 3, count) {
                guard let item = record(index, buffer), item.dropFirst().starts(with: query) else { break }
                let word = String(decoding: item.dropFirst(), as: UTF8.self)
                if word.allSatisfy(\.isLetter) { words.append(word) }
            }
            return words
        }
    }
}
