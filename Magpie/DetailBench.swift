//
//  DetailBench.swift
//  Magpie
//
//  DEBUG only. Scripted run of the asset viewer for profiling:
//  `-debugOpenMenu detailBench` opens the viewer, pages → / ←, toggles the
//  inspector, closes and reopens it, and counts late frames per phase
//  (display-link gaps on the main thread). Summary goes to the console and
//  ~/Library/Logs/Magpie/detail.log. Phases are also os_signpost intervals
//  ("DetailBench") so they line up in Instruments.
//

#if DEBUG
import AppKit
import QuartzCore
import os

extension Notification.Name {
    /// object: "next" | "prev" | "inspector"
    static let magpieDetailBench = Notification.Name("magpieDetailBench")
}

@MainActor
final class DetailBench: NSObject {
    static let shared = DetailBench()

    private let signposter = OSSignposter(subsystem: "com.manath.magpie", category: .pointsOfInterest)
    private var signpostState: OSSignpostIntervalState?
    private var link: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0
    private var phase = "idle"
    private var phaseStart: CFTimeInterval = 0
    private var lateLog: [String] = []
    /// The full bench lists every late frame.
    private var logsAll = false

    private struct Tally {
        var frames = 0
        var hitches = 0
        var hitchMs: Double = 0
        var worstMs: Double = 0
    }
    private var tallies: [(String, Tally)] = []

    func start(in view: NSView) {
        let link = view.displayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func begin(_ name: String) {
        end()
        phase = name
        phaseStart = CACurrentMediaTime()
        tallies.append((name, Tally()))
        signpostState = signposter.beginInterval("DetailBench", id: signposter.makeSignpostID(), "\(name, privacy: .public)")
    }

    func end() {
        if let state = signpostState { signposter.endInterval("DetailBench", state) }
        signpostState = nil
        phase = "idle"
    }

    func finish() {
        end()
        link?.invalidate()
        link = nil
        var lines = ["DETAIL BENCH  (frames · late frames · late ms total · worst frame ms)"]
        for (name, t) in tallies {
            lines.append(String(format: "  %-22@ %4d fr · %3d late · %7.1f ms · worst %6.1f ms",
                                name as NSString, t.frames, t.hitches, t.hitchMs, t.worstMs))
        }
        lines.append(contentsOf: lateLog)
        lateLog = []
        let text = lines.joined(separator: "\n")
        print(text)
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Magpie")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? (text + "\n").write(to: folder.appendingPathComponent("detail.log"), atomically: true, encoding: .utf8)
        tallies = []
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = link.timestamp
        defer { lastTimestamp = now }
        guard lastTimestamp > 0, phase != "idle", !tallies.isEmpty else { return }
        let expected = max(link.targetTimestamp - link.timestamp, 1.0 / 120.0)
        let gap = now - lastTimestamp
        var t = tallies[tallies.count - 1].1
        t.frames += 1
        if gap > expected * 1.5 {
            t.hitches += 1
            t.hitchMs += (gap - expected) * 1000
            if logsAll || phase.hasPrefix("close") || phase.hasPrefix("open") || phase.hasPrefix("insp") {
                lateLog.append(String(format: "%@ +%.0fms gap %.0fms", phase, (now - phaseStart) * 1000, gap * 1000))
            }
        }
        t.worstMs = max(t.worstMs, gap * 1000)
        tallies[tallies.count - 1].1 = t
    }

    /// Inspector-only run (`-debugOpenMenu inspectorBench`): opens the viewer,
    /// then hides/shows the inspector 8 times each, 1.2 s apart.
    func runInspector(open: @escaping () -> Void, close: @escaping () -> Void) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            if let view = NSApp.mainWindow?.contentView ?? NSApp.windows.first?.contentView {
                start(in: view)
            }
            begin("open")
            open()
            try? await Task.sleep(for: .seconds(2))
            for i in 1...8 {
                for name in ["insp hide \(i)", "insp show \(i)"] {
                    begin(name)
                    NotificationCenter.default.post(name: .magpieDetailBench, object: "inspector")
                    try? await Task.sleep(for: .seconds(1.2))
                }
            }
            begin("close")
            close()
            try? await Task.sleep(for: .seconds(1))
            finish()
        }
    }

    /// Any scenario by name (`-debugOpenMenu fullBench`, GalleryGridView).
    func beginRun() async {
        try? await Task.sleep(for: .seconds(4))
        logsAll = true
        if let view = NSApp.mainWindow?.contentView ?? NSApp.windows.first?.contentView { start(in: view) }
    }

    func step(_ name: String, _ seconds: Double = 0.9, _ action: () async -> Void) async {
        begin(name)
        await action()
        try? await Task.sleep(for: .seconds(seconds))
        end()
    }

    /// The scripted run. `open` / `close` drive the gallery's selection.
    func run(open: @escaping () -> Void, close: @escaping () -> Void) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            if let view = NSApp.mainWindow?.contentView ?? NSApp.windows.first?.contentView {
                start(in: view)
            }
            @MainActor func step(_ name: String, _ seconds: Double = 0.9, _ action: () -> Void) async {
                begin(name)
                action()
                try? await Task.sleep(for: .seconds(seconds))
            }
            @MainActor func post(_ what: String) {
                NotificationCenter.default.post(name: .magpieDetailBench, object: what)
            }
            for round in 1...2 {
                await step("open #\(round)", 1.2) { open() }
                for i in 1...6 { await step("next \(i)") { post("next") } }
                for i in 1...3 { await step("prev \(i)") { post("prev") } }
                await step("inspector hide") { post("inspector") }
                await step("next (no insp)") { post("next") }
                await step("inspector show") { post("inspector") }
                await step("close #\(round)", 1.2) { close() }
            }
            finish()
        }
    }
}
#endif
