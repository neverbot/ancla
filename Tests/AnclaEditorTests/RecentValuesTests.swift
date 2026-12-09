import Testing
@testable import AnclaEditor

@Suite struct RecentValuesTests {
    @Test func keepsUpToItsLimit() {
        var cache = RecentValues<Int, String>(limit: 3)
        for key in 0..<5 { cache.keep("v\(key)", for: key) }
        let count = cache.count
        #expect(count == 3)
        #expect(cache[0] == nil)
        #expect(cache[1] == nil)
        #expect(cache[2] == "v2")
        #expect(cache[4] == "v4")
    }

    @Test func replacingAValueKeepsItsPlace() {
        var cache = RecentValues<Int, String>(limit: 2)
        cache.keep("a", for: 1)
        cache.keep("b", for: 2)
        cache.keep("c", for: 1)
        cache.keep("d", for: 3)
        // Key 1 was kept first, so it goes first, with its new value.
        #expect(cache[1] == nil)
        #expect(cache[2] == "b")
        #expect(cache[3] == "d")
    }

    @Test func filteringKeepsTheOrderOfWhatStays() {
        var cache = RecentValues<Int, Int>(limit: 4)
        for key in 0..<6 { cache.keep(key * 10, for: key) }
        cache.keep { key, _ in key != 3 }
        let count = cache.count
        #expect(count == 3)
        cache.keep(60, for: 6)
        cache.keep(70, for: 7)
        // Left were 2, 4, 5; then 6 fills the room and 7 lets 2 go.
        #expect(cache[2] == nil)
        #expect(cache[4] == 40)
        #expect(cache[5] == 50)
        #expect(cache[7] == 70)
    }
}
