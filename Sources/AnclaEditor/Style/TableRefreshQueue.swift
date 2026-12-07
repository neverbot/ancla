/// Tables whose rows outside the visible text still carry the alignment of an earlier layout, each with the first
/// row not yet brought up to date. Rows are handed out in batches, so a long table is lined up over several passes.
public struct TableRefreshQueue: Sendable {
    /// Rows of one table, by their index in the table.
    public struct Batch: Equatable, Sendable {
        public let table: Int
        public let rows: Range<Int>

        public init(table: Int, rows: Range<Int>) {
            self.table = table
            self.rows = rows
        }
    }

    /// Table index to the first row still to refresh.
    private var pending: [Int: Int] = [:]

    public init() {}

    public var isEmpty: Bool { pending.isEmpty }

    /// The queued tables, lowest first.
    public var tables: [Int] { pending.keys.sorted() }

    /// Queues every row of `table`, from its first, also when the table is already queued.
    public mutating func enqueue(_ table: Int) {
        pending[table] = 0
    }

    public mutating func removeAll() {
        pending.removeAll()
    }

    /// The next rows to refresh, at most `limit`, of the lowest queued table. `rowCount` gives a table's number of
    /// rows, or nil when it no longer exists; a table leaves the queue with its last batch.
    public mutating func next(limit: Int, rowCount: (Int) -> Int?) -> Batch? {
        while let table = pending.keys.min() {
            let start = pending[table] ?? 0
            guard let count = rowCount(table), start < count else {
                pending[table] = nil
                continue
            }
            let end = min(start + max(limit, 1), count)
            pending[table] = end < count ? end : nil
            return Batch(table: table, rows: start..<end)
        }
        return nil
    }
}
