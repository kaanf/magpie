import AppKit
import os

/// Work the scroll probe attributes to frames (see `ScrollProbe`).
enum ScrollWork: String, CaseIterable {
    /// The virtualization window moved (SwiftUI state change → body re-run).
    case window
    /// `CardLayerCanvas.updateNSView`, whole call.
    case update
    /// A card layer was created.
    case newLayer
    /// A text card was rendered to a bitmap with `ImageRenderer`.
    case raster
    /// A thumbnail was set as a card's contents.
    case thumb
    /// The hovered card changed.
    case hover
    /// The finger left the trackpad and momentum scrolling began.
    case momentum
}

/// Scroll performance probe. Off unless launched with
/// `--args -debugScroll YES` (DEBUG / SCROLLBENCH builds only; release builds
/// compile the calls to nothing).
///
/// While the library grid scrolls it watches every display refresh (120 Hz on
/// ProMotion) and, for each late frame, records which work ran in that frame.
/// When a scroll stops (0.4 s without movement) it prints a summary and
/// appends it to `~/Library/Logs/Magpie/scroll.log`:
/// `SCROLL 4.2s 3120pt frames=504 missed=31 hitch=9.8ms/s …`.
/// The same work is also marked with signposts (subsystem = bundle id,
/// category "Scroll") for Instruments.
///
/// Limit: it sees main-thread hitches (the display link callback is late),
/// not frames the render server or GPU dropped on its own.
enum ScrollProbe {
    #if DEBUG || SCROLLBENCH
    static let enabled = UserDefaults.standard.bool(forKey: "debugScroll")
    #else
    static let enabled = false
    #endif

    /// Counts one piece of work in the current frame.
    @inline(__always)
    static func note(_ work: ScrollWork) {
        #if DEBUG || SCROLLBENCH
        guard enabled else { return }
        ScrollProbeEngine.shared.record(work, ms: 0)
        #endif
    }

    /// Runs `body`, timing it as `work` in the current frame.
    @inline(__always)
    static func measure<T>(_ work: ScrollWork, _ body: () -> T) -> T {
        #if DEBUG || SCROLLBENCH
        guard enabled else { return body() }
        let engine = ScrollProbeEngine.shared
        let state = engine.signposter.beginInterval("work", "\(work.rawValue)")
        let start = CACurrentMediaTime()
        let result = body()
        engine.record(work, ms: (CACurrentMediaTime() - start) * 1000)
        engine.signposter.endInterval("work", state)
        return result
        #else
        return body()
        #endif
    }

    /// Starts watching the scroll view that contains `view` (the grid canvas).
    static func attach(to view: NSView, layers: @escaping () -> Int) {
        #if DEBUG || SCROLLBENCH
        guard enabled else { return }
        ScrollProbeEngine.shared.attach(to: view, layers: layers)
        #endif
    }
}

#if DEBUG || SCROLLBENCH
@MainActor
private final class ScrollProbeEngine: NSObject {
    static let shared = ScrollProbeEngine()

    let signposter = OSSignposter(subsystem: Bundle.main.bundleIdentifier ?? "Magpie", category: "Scroll")

    private struct Tally {
        var count = 0
        var ms = 0.0
        var maxMs = 0.0

        mutating func add(ms value: Double) {
            count += 1
            ms += value
            maxMs = max(maxMs, value)
        }
    }

    private struct Hitch {
        let at: Double          // seconds into the scroll
        let intervalMs: Double
        let missed: Int
        let work: String
    }

    private weak var view: NSView?
    private var layers: () -> Int = { 0 }
    private var link: CADisplayLink?
    private var boundsObserver: NSObjectProtocol?
    private var wheelMonitor: Any?

    // Current scroll session.
    private var active = false
    private var start: CFTimeInterval = 0
    private var lastMove: CFTimeInterval = 0
    private var lastTick: CFTimeInterval = 0
    private var lastY: CGFloat = 0
    private var distance: CGFloat = 0
    private var frames = 0
    private var missed = 0
    private var hitchMs = 0.0
    private var expectedMs = 1000.0 / 120
    private var layerSamples = 0
    private var layerSum = 0
    private var frameWork: [ScrollWork: Tally] = [:]
    private var totals: [ScrollWork: Tally] = [:]
    private var hitches: [Hitch] = []

    func attach(to view: NSView, layers: @escaping () -> Int) {
        detach()
        guard let clip = view.enclosingScrollView?.contentView, view.window != nil else { return }
        self.view = view
        self.layers = layers
        clip.postsBoundsChangedNotifications = true
        lastY = clip.bounds.minY
        boundsObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: clip, queue: .main
        ) { [weak self, weak clip] _ in
            MainActor.assumeIsolated {
                guard let self, let clip else { return }
                self.moved(to: clip.bounds.minY)
            }
        }
        // Read-only: the event passes through untouched.
        wheelMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            if event.momentumPhase == .began { self?.record(.momentum, ms: 0) }
            return event
        }
        let link = view.displayLink(target: self, selector: #selector(tick(_:)))
        link.isPaused = true
        link.add(to: .main, forMode: .common)
        self.link = link
        log("SCROLL probe on — scroll the library, a summary prints after each scroll stops")
    }

    private func detach() {
        if active { finish() }
        link?.invalidate()
        link = nil
        if let boundsObserver { NotificationCenter.default.removeObserver(boundsObserver) }
        boundsObserver = nil
        if let wheelMonitor { NSEvent.removeMonitor(wheelMonitor) }
        wheelMonitor = nil
    }

    func record(_ work: ScrollWork, ms: Double) {
        guard active || work == .momentum else { return }
        frameWork[work, default: Tally()].add(ms: ms)
        totals[work, default: Tally()].add(ms: ms)
    }

    private func moved(to y: CGFloat) {
        let now = CACurrentMediaTime()
        if !active {
            active = true
            start = now
            lastTick = 0
            distance = 0
            frames = 0
            missed = 0
            hitchMs = 0
            layerSamples = 0
            layerSum = 0
            frameWork = [:]
            totals = [:]
            hitches = []
            link?.isPaused = false
        }
        distance += abs(y - lastY)
        lastY = y
        lastMove = now
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard active else { return }
        let expected = (link.targetTimestamp - link.timestamp) * 1000
        if expected > 1 { expectedMs = expected }
        if lastTick > 0 {
            let interval = (link.timestamp - lastTick) * 1000
            frames += 1
            let lost = max(0, Int((interval / expectedMs).rounded()) - 1)
            if lost > 0 {
                missed += lost
                hitchMs += interval - expectedMs
                hitches.append(Hitch(at: link.timestamp - start, intervalMs: interval,
                                     missed: lost, work: describe(frameWork)))
            }
        }
        lastTick = link.timestamp
        frameWork = [:]
        layerSum += layers()
        layerSamples += 1
        if CACurrentMediaTime() - lastMove > 0.4 { finish() }
    }

    private func finish() {
        active = false
        link?.isPaused = true
        let seconds = max(lastMove - start, 0.001)
        guard frames > 10 else { return }   // a nudge, not a scroll
        let hz = Int((1000 / expectedMs).rounded())
        var lines: [String] = []
        lines.append(String(
            format: "SCROLL %.1fs %dpt (%.0fpt/s) %dHz frames=%d missed=%d (%.1f%%) hitch=%.1fms/s layers≈%d",
            seconds, Int(distance), Double(distance) / seconds, hz, frames, missed,
            Double(missed) / Double(max(frames + missed, 1)) * 100,
            hitchMs / seconds, layerSamples > 0 ? layerSum / layerSamples : 0))
        let order = ScrollWork.allCases.filter { totals[$0] != nil }
        let work = order.map { work -> String in
            let t = totals[work]!
            return t.ms > 0
                ? String(format: "%@ ×%d %.1fms (max %.1f)", work.rawValue, t.count, t.ms, t.maxMs)
                : "\(work.rawValue) ×\(t.count)"
        }
        lines.append("  work: " + (work.isEmpty ? "none" : work.joined(separator: " · ")))
        let worst = hitches.sorted { $0.intervalMs > $1.intervalMs }.prefix(8)
        for h in worst.sorted(by: { $0.at < $1.at }) {
            lines.append(String(format: "  late %5.2fs %5.1fms (-%d) ← %@",
                                h.at, h.intervalMs, h.missed, h.work.isEmpty ? "no tracked work" : h.work))
        }
        log(lines.joined(separator: "\n"))
    }

    private func describe(_ work: [ScrollWork: Tally]) -> String {
        ScrollWork.allCases.compactMap { kind in
            guard let t = work[kind] else { return nil }
            return t.ms > 0
                ? String(format: "%@×%d %.1fms", kind.rawValue, t.count, t.ms)
                : "\(kind.rawValue)×\(t.count)"
        }.joined(separator: " ")
    }

    private func log(_ text: String) {
        print(text)
        fflush(stdout)
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/Magpie", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("scroll.log")
        let stamp = ISO8601DateFormatter().string(from: Date())
        let data = Data("[\(stamp)] \(text)\n".utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }
}
#endif
