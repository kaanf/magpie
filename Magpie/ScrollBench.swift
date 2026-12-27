//
//  ScrollBench.swift
//  Magpie
//
//  Scroll benchmark harness — runs by itself only with `-D SCROLLBENCH`; the
//  full bench (DetailBench) borrows its flicks in DEBUG.
//  Feeds trackpad-like scroll-wheel events (gesture + momentum phases) into the
//  main window, and counts late frames with a display link while scrolling.
//

#if DEBUG || SCROLLBENCH
import AppKit
import QuartzCore

@MainActor
final class ScrollBench: NSObject {
    static let shared = ScrollBench()

    private var window: NSWindow?
    private var target: NSPoint?
    private var link: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0
    private var measuring = false
    private var intervals: [Double] = []
    private var expected: Double = 1.0 / 60

    static func start() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { shared.run() }
    }

    private func run() {
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
              let content = window.contentView else {
            print("BENCH no window"); exit(2)
        }
        self.window = window
        window.makeKeyAndOrderFront(nil)
        // Same window size on every run, so results are comparable.
        if window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
        window.setFrame(NSRect(x: 80, y: 80, width: 1400, height: 900), display: true)
        let link = content.displayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link

        Task { @MainActor in
            // Warm-up pass (fills caches like a user who already scrolled once).
            await passes(1)
            print("BENCH offset after warmup:", scrollOffset())
            measuring = true
            await passes(3)
            measuring = false
            report()
            exit(0)
        }
    }

    /// A few flicks down and back up in `window`, for the full bench.
    /// `point`: where the pointer would be, in the window; its middle otherwise.
    func flicks(_ count: Int, in window: NSWindow, at point: NSPoint? = nil, back: Bool = true) async {
        self.window = window
        target = point
        for _ in 0..<count { await flick(down: true) }
        guard back else { return }
        for _ in 0..<count { await flick(down: false) }
    }

    /// One pass = 10 flicks down, then 10 flicks up.
    private func passes(_ n: Int) async {
        for _ in 0..<n {
            for _ in 0..<10 { await flick(down: true) }
            print("BENCH offset bottom:", scrollOffset())
            for _ in 0..<10 { await flick(down: false) }
            print("BENCH offset top:", scrollOffset())
        }
    }

    /// A trackpad flick: 0.25 s of finger movement, then 0.8 s of decaying momentum.
    private func flick(down: Bool) async {
        let sign: Double = down ? -1 : 1
        send(delta: 0, phase: 1, momentum: 0)                      // began
        for _ in 0..<30 { send(delta: sign * 18, phase: 2, momentum: 0); await frame() }
        send(delta: 0, phase: 4, momentum: 0)                      // ended
        var v = 40.0
        send(delta: sign * v, phase: 0, momentum: 1)               // momentum begin
        for _ in 0..<96 {
            v *= 0.955
            send(delta: sign * v, phase: 0, momentum: 2)
            await frame()
        }
        send(delta: 0, phase: 0, momentum: 3)                      // momentum end
        await frame()
    }

    private func frame() async { try? await Task.sleep(for: .milliseconds(8)) }

    private func send(delta: Double, phase: Int64, momentum: Int64) {
        guard let window, let content = window.contentView else { return }
        let rectInWindow = content.convert(content.bounds, to: nil)
        let center = target ?? NSPoint(x: rectInWindow.midX, y: rectInWindow.midY - 40)
        // The event has no window, so what it says is taken as the place in the
        // window it is sent to: no conversion to the screen.
        let screenPoint = center
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                               wheel1: Int32(delta.rounded()), wheel2: 0, wheel3: 0) else { return }
        cg.location = CGPoint(x: screenPoint.x, y: primaryHeight - screenPoint.y)
        cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
        cg.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: delta)
        cg.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: delta)
        cg.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(window.windowNumber))
        cg.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(window.windowNumber))
        guard let ev = NSEvent(cgEvent: cg) else { return }
        window.sendEvent(ev)
    }

    @objc private func tick(_ link: CADisplayLink) {
        let ts = link.timestamp
        expected = max(link.targetTimestamp - link.timestamp, 1.0 / 240)
        if measuring && lastTimestamp > 0 { intervals.append(ts - lastTimestamp) }
        lastTimestamp = ts
    }

    private func scrollOffset() -> CGFloat {
        func find(_ v: NSView) -> NSScrollView? {
            if let s = v as? NSScrollView, s.documentView.map({ $0.frame.height > 2000 }) ?? false { return s }
            for sub in v.subviews { if let s = find(sub) { return s } }
            return nil
        }
        guard let root = window?.contentView, let sv = find(root) else { return -1 }
        return sv.contentView.bounds.origin.y
    }

    private func report() {
        let frameMs = expected * 1000
        let ms = intervals.map { $0 * 1000 }
        let total = ms.reduce(0, +)
        // A frame is "late" when it took longer than 1.5x the display's frame time.
        let late = ms.filter { $0 > frameMs * 1.5 }
        let missed = ms.reduce(0) { $0 + max(0, Int(($1 / frameMs).rounded()) - 1) }
        let sorted = ms.sorted()
        func pct(_ p: Double) -> Double { sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(Double(sorted.count) * p))] }
        let hitchRatio = total > 0 ? late.filter { $0 > frameMs * 1.5 }.reduce(0) { $0 + ($1 - frameMs) } / total * 1000 : 0
        print(String(format: "BENCH RESULT frameBudget=%.2fms frames=%d seconds=%.1f avgFPS=%.1f lateFrames=%d missedFrames=%d p50=%.2fms p95=%.2fms p99=%.2fms worst=%.1fms hitchTime=%.1fms/s",
                     frameMs, ms.count, total / 1000, Double(ms.count) / (total / 1000),
                     late.count, missed, pct(0.5), pct(0.95), pct(0.99), sorted.last ?? 0, hitchRatio))
    }
}
#endif
