import AnclaEditor
import Testing

@Suite struct TableRefreshQueueTests {
    @Test func startsEmpty() {
        var queue = TableRefreshQueue()
        let empty = queue.isEmpty
        #expect(empty)
        let next = queue.next(limit: 10) { _ in 5 }
        #expect(next == nil)
    }

    @Test func handsOutRowsInBatches() {
        var queue = TableRefreshQueue()
        queue.enqueue(2)
        let first = queue.next(limit: 4) { _ in 10 }
        #expect(first == TableRefreshQueue.Batch(table: 2, rows: 0..<4))
        let second = queue.next(limit: 4) { _ in 10 }
        #expect(second == TableRefreshQueue.Batch(table: 2, rows: 4..<8))
        let third = queue.next(limit: 4) { _ in 10 }
        #expect(third == TableRefreshQueue.Batch(table: 2, rows: 8..<10))
        let empty = queue.isEmpty
        #expect(empty)
    }

    @Test func enqueueingAgainStartsOver() {
        var queue = TableRefreshQueue()
        queue.enqueue(0)
        _ = queue.next(limit: 4) { _ in 10 }
        queue.enqueue(0)
        let next = queue.next(limit: 4) { _ in 10 }
        #expect(next == TableRefreshQueue.Batch(table: 0, rows: 0..<4))
    }

    @Test func lowestTableFirst() {
        var queue = TableRefreshQueue()
        queue.enqueue(3)
        queue.enqueue(1)
        let next = queue.next(limit: 100) { _ in 10 }
        #expect(next == TableRefreshQueue.Batch(table: 1, rows: 0..<10))
        let after = queue.next(limit: 100) { _ in 10 }
        #expect(after == TableRefreshQueue.Batch(table: 3, rows: 0..<10))
    }

    @Test func dropsTablesThatAreGoneOrShorter() {
        var queue = TableRefreshQueue()
        queue.enqueue(0)
        queue.enqueue(1)
        _ = queue.next(limit: 6) { _ in 10 }
        // Table 0 now has 5 rows, already all refreshed; table 1 no longer exists.
        let next = queue.next(limit: 6) { table in table == 0 ? 5 : nil }
        #expect(next == nil)
        let empty = queue.isEmpty
        #expect(empty)
    }

    @Test func removeAll() {
        var queue = TableRefreshQueue()
        queue.enqueue(0)
        queue.removeAll()
        let empty = queue.isEmpty
        #expect(empty)
    }

    @Test func listsTheQueuedTables() {
        var queue = TableRefreshQueue()
        queue.enqueue(4)
        queue.enqueue(2)
        #expect(queue.tables == [2, 4])
    }
}
