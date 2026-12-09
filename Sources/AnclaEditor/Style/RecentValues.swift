/// Values kept by key, at most `limit` of them: keeping one more lets go of the one kept longest ago.
public struct RecentValues<Key: Hashable, Value> {
    public let limit: Int
    private var values: [Key: Value] = [:]
    /// The keys in the order they were first kept, as a ring that starts at `oldest`.
    private var order: [Key] = []
    private var oldest = 0

    public init(limit: Int) {
        precondition(limit > 0, "a cache keeps at least one value")
        self.limit = limit
    }

    public var count: Int { values.count }

    public subscript(key: Key) -> Value? { values[key] }

    /// Keeps `value` for `key`, replacing the value kept for it, else letting go of the oldest value when full.
    public mutating func keep(_ value: Value, for key: Key) {
        if values.updateValue(value, forKey: key) != nil { return }
        if order.count < limit {
            order.append(key)
            return
        }
        values[order[oldest]] = nil
        order[oldest] = key
        oldest = (oldest + 1) % limit
    }

    /// Lets go of the values for which `isKept` is false.
    public mutating func keep(where isKept: (Key, Value) -> Bool) {
        let ordered = order[oldest...] + order[..<oldest]
        order = ordered.filter { key in values[key].map { isKept(key, $0) } ?? false }
        oldest = 0
        values = values.filter { isKept($0.key, $0.value) }
    }
}
