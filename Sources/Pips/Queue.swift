import Foundation

/// Ordered track IDs plus a cursor. Holds no track records, so 100,000 entries cost about 1.2 MB.
struct Queue: Codable {
    private(set) var items: [Int64] = []
    private(set) var cursor = 0
    /// Position each item had before shuffling. nil while in normal order.
    private var order: [Int32]?

    var current: Int64? { items.indices.contains(cursor) ? items[cursor] : nil }
    var hasNext: Bool { cursor + 1 < items.count }
    var isShuffled: Bool { order != nil }
    /// False for a saved queue that was damaged, which would otherwise crash on the first edit.
    var isValid: Bool { items.indices.contains(cursor) && (order == nil || order?.count == items.count) }

    /// Whether only the cursor may differ.
    func hasSameOrder(as other: Queue) -> Bool { items == other.items && order == other.order }

    mutating func play(_ ids: [Int64], at index: Int, shuffled: Bool) {
        items = ids
        cursor = index
        order = nil
        if shuffled { setShuffled(true) }
    }

    /// The current item never changes, so toggling does not interrupt playback.
    mutating func setShuffled(_ on: Bool) {
        guard on != isShuffled else { return }
        if on {
            guard !items.isEmpty else { return }
            // Current first, everything else after it, so every track still gets played.
            var positions = Array(items.indices)
            positions.swapAt(0, cursor)
            positions[1...].shuffle()
            items = positions.map { items[$0] }
            order = positions.map(Int32.init)
            cursor = 0
        } else if let order {
            let positions = items.indices.sorted { (order[$0], $0) < (order[$1], $1) }
            items = positions.map { items[$0] }
            cursor = positions.firstIndex(of: cursor) ?? 0
            self.order = nil
        }
    }

    mutating func advance() -> Bool {
        guard hasNext else { return false }
        cursor += 1
        return true
    }

    mutating func goBack() -> Bool {
        guard cursor > 0 else { return false }
        cursor -= 1
        return true
    }

    mutating func restart() { cursor = 0 }

    /// Starts another lap. A shuffled queue gets an order that differs from the last one and does not open with the track that just ended.
    mutating func startNextLap() {
        // With two tracks, the only order that avoids playing one twice in a row is the current one.
        if let old = order, items.count > 2 {
            var positions = Array(items.indices)
            repeat { positions.shuffle() } while positions[0] == cursor || positions.elementsEqual(items.indices)
            items = positions.map { items[$0] }
            order = positions.map { old[$0] }
        }
        cursor = 0
    }

    mutating func jump(to index: Int) {
        if items.indices.contains(index) { cursor = index }
    }

    mutating func playNext(_ ids: [Int64]) {
        guard !items.isEmpty else { return append(ids) }
        // Sharing the current item's position keeps these right after it when shuffle turns off.
        if let key = order?[cursor] {
            order?.insert(contentsOf: ids.map { _ in key }, at: cursor + 1)
        }
        items.insert(contentsOf: ids, at: cursor + 1)
    }

    mutating func append(_ ids: [Int64]) {
        order?.append(contentsOf: ids.map { _ in Int32.max })
        items.append(contentsOf: ids)
    }

    /// The current item stays: removing it would leave the playing track outside the queue.
    mutating func remove(_ indices: some Sequence<Int>) {
        for i in Set(indices).sorted(by: >) where i != cursor && items.indices.contains(i) {
            items.remove(at: i)
            order?.remove(at: i)
            if i < cursor { cursor -= 1 }
        }
    }

    /// Moves rows to the gap before `row`, counted before the move. The current item stays current wherever it lands.
    mutating func move(_ rows: IndexSet, to row: Int) {
        let kept = items.indices.filter { !rows.contains($0) }
        let positions = kept.filter { $0 < row } + rows.filter(items.indices.contains) + kept.filter { $0 >= row }
        items = positions.map { items[$0] }
        order = order.map { old in positions.map { old[$0] } }
        cursor = positions.firstIndex(of: cursor) ?? 0
    }

    /// Drops these tracks everywhere, even the current one. The cursor then moves to the next track left, or back to the start.
    mutating func removeAll(_ ids: Set<Int64>) {
        let kept = items.indices.filter { !ids.contains(items[$0]) }
        let next = kept.firstIndex { $0 >= cursor } ?? 0
        items = kept.map { items[$0] }
        order = items.isEmpty ? nil : order.map { old in kept.map { old[$0] } }
        cursor = next
    }

    mutating func clearUpcoming() {
        guard hasNext else { return }
        items.removeSubrange((cursor + 1)...)
        order?.removeSubrange((cursor + 1)...)
    }
}

/// Saves the lists as packed bytes, because encoding 100,000 numbers one by one takes about 18 MB.
extension Queue {
    private enum CodingKeys: CodingKey { case items, cursor, order }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        cursor = try values.decode(Int.self, forKey: .cursor)
        // Version 0.4 and older saved plain lists.
        if let plain = try? values.decode([Int64].self, forKey: .items) {
            items = plain
            order = try values.decodeIfPresent([Int32].self, forKey: .order)
        } else {
            items = Self.unpack(try values.decode(Data.self, forKey: .items))
            order = try values.decodeIfPresent(Data.self, forKey: .order).map(Self.unpack)
        }
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(items.withUnsafeBytes { Data($0) }, forKey: .items)
        try values.encode(cursor, forKey: .cursor)
        try values.encodeIfPresent(order.map { $0.withUnsafeBytes { Data($0) } }, forKey: .order)
    }

    private static func unpack<T: FixedWidthInteger>(_ data: Data) -> [T] {
        let count = data.count / MemoryLayout<T>.size
        var numbers = [T](repeating: 0, count: count)
        numbers.withUnsafeMutableBytes { _ = data.copyBytes(to: $0, count: $0.count) }
        return numbers
    }
}
