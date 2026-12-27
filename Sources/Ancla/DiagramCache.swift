import AnclaDiagrams
import AnclaEditor
import AppKit

/// Diagrams of one page, laid out off the main thread one at a time and kept by source and style, failures
/// included. A diagram not laid out yet starts its layout when asked for; the next one laid out is the one that
/// `priority` ranks first (nearest the visible part of the page), and sources the page no longer holds are dropped
/// from the queue. Kept diagrams hold vector drawing instructions, never bitmaps; all of them are let go under
/// memory pressure. Posts `didRender` with the source when a layout ends.
@MainActor
final class DiagramCache {
    static let didRender = Notification.Name("DiagramCacheDidRender")
    static let sourceKey = "source"
    /// Results kept, across styles.
    static let resultLimit = 64

    enum Placement {
        case drawn(RenderedDiagram)
        case failed(DiagramFailure)
        /// Being laid out; the size it was last drawn at in another style, when there is one.
        case pending(CGSize?)
    }

    private struct Key: Hashable {
        let source: String
        let style: DiagramStyle
    }

    private var results = RecentValues<Key, Result<RenderedDiagram, DiagramFailure>>(limit: DiagramCache.resultLimit)
    /// The size each source was last laid out at, so its room can be kept while it is laid out again.
    private var sizes = RecentValues<String, CGSize>(limit: 256)
    private var queued: [Key] = []
    private var running: Key?
    private var generation = 0
    /// Ranks a queued source: the lowest is laid out first.
    var priority: ((String) -> Int)?
    private let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)

    init() {
        pressure.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.dropResults() }
        }
        pressure.activate()
    }

    deinit {
        pressure.cancel()
    }

    /// How `source` shows in `style`; a layout starts when it has none yet.
    func placement(for source: String, style: DiagramStyle) -> Placement {
        let key = Key(source: source, style: style)
        switch results[key] {
        case .success(let diagram): return .drawn(diagram)
        case .failure(let failure): return .failed(failure)
        case nil:
            if running != key, !queued.contains(key) { queued.append(key) }
            startNext()
            return .pending(sizes[source])
        }
    }

    /// Whether a layout is running or waiting.
    var isBusy: Bool { running != nil || !queued.isEmpty }

    /// Drops queued layouts of sources missing from `sources`: the text changed, and they are no longer asked for.
    func keepQueued(_ sources: Set<String>) {
        queued.removeAll { !sources.contains($0.source) }
    }

    private func startNext() {
        guard running == nil, !queued.isEmpty else { return }
        let ranks = queued.map { priority?($0.source) ?? 0 }
        let next = ranks.indices.min { ranks[$0] < ranks[$1] } ?? 0
        let key = queued.remove(at: next)
        running = key
        let generation = generation
        Task.detached(priority: .userInitiated) {
            let result = Diagrams.render(key.source, style: key.style)
            await self.finish(key, generation: generation, result: result)
        }
    }

    private func finish(_ key: Key, generation: Int, result: Result<RenderedDiagram, DiagramFailure>) {
        running = nil
        // A layout that ran through a memory warning is not kept: the page asks for it again.
        if generation == self.generation {
            results.keep(result, for: key)
            if case .success(let diagram) = result { sizes.keep(diagram.size, for: key.source) }
        }
        NotificationCenter.default.post(name: Self.didRender, object: self, userInfo: [Self.sourceKey: key.source])
        startNext()
    }

    private func dropResults() {
        generation += 1
        results.keep { _, _ in false }
    }
}
