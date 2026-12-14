import AppKit
import GhosttyKit
import IOSurface
@testable import LmuxUI

// `lmux-apptest --gpu-idle`: scripts/ghostty.patch lets an unfocused surface that hasn't drawn for
// 3 s release its swap chain and Metal queue (the layer keeps the frame on screen), and rebuild
// both on its next frame. Stressed here the ways a day of use reaches it: output into a released
// pane (visible or in another workspace), resize, zoom, split / close, occlusion, an appearance
// change, workspace switching, and hundreds of release / rebuild cycles. Every frame is read back
// from the layer's IOSurface: it must be the pane's size and show what was printed (red bands),
// never blank, black or stale. Memory must come back to the same level, and idle CPU stay ~0.

private let idleRelease = 3600  // ms: the patch's 3 s, plus a margin

/// Pane program: whatever is appended to `<LMUX_SINK_DIR>/<pane>.out` is printed in the pane.
private func tailProgram(_ dir: URL) -> String {
    let f = dir.appendingPathComponent("tail-pane.sh")
    try? """
    #!/bin/sh
    f="$LMUX_SINK_DIR/$LMUX_PANE_ID.out"
    : > "$f"
    stty -echo
    touch "$LMUX_SINK_DIR/$LMUX_PANE_ID.ready"
    exec tail -f "$f"
    """.write(to: f, atomically: true, encoding: .utf8)
    chmod(f.path, 0o755)
    return f.path
}

@MainActor
private func emit(_ p: Pane, _ text: String) {
    let f = sinks.dir.appendingPathComponent("\(p.id).out")
    if let h = try? FileHandle(forWritingTo: f) { h.seekToEndOfFile(); h.write(Data(text.utf8)); try? h.close() }
}

/// One red band: 400 cells of spaces on a pure red background (wraps; the same area at any width).
@MainActor
private func band(_ p: Pane) { emit(p, "\u{1b}[48;2;255;0;0m" + String(repeating: " ", count: 400) + "\u{1b}[0m\r\n") }

/// The frame on screen: the layer's IOSurface (nil when the layer has none).
@MainActor
private func frame(_ p: Pane) -> IOSurfaceRef? {
    guard let contents = p.surface!.layer?.contents else { return nil }
    return unsafeBitCast(contents as AnyObject, to: IOSurfaceRef.self)
}

/// The frame's pixels were discarded (`kIOSurfacePurgeableEmpty`: libghostty empties the render
/// targets it frees), so the layer shows nothing.
@MainActor
private func frameEmptied(_ p: Pane) -> Bool {
    guard let s = frame(p) else { return true }
    var state: UInt32 = 0
    IOSurfaceSetPurgeable(s, 3 /* kIOSurfacePurgeableKeepCurrent: only asks */, &state)
    return state == 2 /* kIOSurfacePurgeableEmpty */
}

/// The frame is the pane's size in pixels (a stale frame from before a resize isn't).
@MainActor
private func frameFits(_ p: Pane) -> Bool {
    guard let s = frame(p) else { return false }
    let px = p.surface!.convertToBacking(p.surface!.bounds).size
    return abs(CGFloat(IOSurfaceGetWidth(s)) - px.width) <= 2 && abs(CGFloat(IOSurfaceGetHeight(s)) - px.height) <= 2
}

private struct FrameStats { var red = 0, black = 0, total = 0; var distinct = 0 }

/// Count red-band pixels and pure-black pixels of the pane's frame, read from its IOSurface
/// (BGRA, as Ghostty's Metal renderer draws it).
@MainActor
private func stats(_ p: Pane) -> FrameStats? {
    guard let s = frame(p), IOSurfaceGetPixelFormat(s) == 0x42475241 /* 'BGRA' */ else { return nil }
    IOSurfaceLock(s, .readOnly, nil)
    defer { IOSurfaceUnlock(s, .readOnly, nil) }
    let w = IOSurfaceGetWidth(s), h = IOSurfaceGetHeight(s), row = IOSurfaceGetBytesPerRow(s)
    let base = IOSurfaceGetBaseAddress(s).assumingMemoryBound(to: UInt8.self)
    var st = FrameStats(total: w * h)
    var seen = Set<UInt32>()
    for y in 0..<h {
        let line = base + y * row
        for x in 0..<w {
            let b = line[x * 4], g = line[x * 4 + 1], r = line[x * 4 + 2]
            if r > 200 && g < 60 && b < 60 { st.red += 1 }
            if r < 4 && g < 4 && b < 4 { st.black += 1 }
            if seen.count < 64 { seen.insert(UInt32(r) << 16 | UInt32(g) << 8 | UInt32(b)) }
        }
    }
    st.distinct = seen.count
    return st
}

/// Red band rows (each band is one cell tall, full width): red pixels over one band's worth.
@MainActor
private func bands(_ p: Pane, perBand: Int) -> Double {
    guard perBand > 0, let s = stats(p) else { return -1 }
    return Double(s.red) / Double(perBand)
}

private func mb(_ b: UInt64) -> Double { Double(b) / 1_048_576 }

private let swapChainBit: UInt8 = 1 << 0
private let commandQueueBit: UInt8 = 1 << 1

@MainActor
private func resourceState(_ pane: Pane) -> UInt8? {
    guard let surface = pane.surface?.surface else { return nil }
    return ghostty_surface_gpu_resource_state(surface)
}

// Read the two counters back to back. Live malloc bytes exclude freed blocks
// retained by the allocator and do not measure graphics or other VM mappings.
private struct ProcessMemory {
    let vm: task_vm_info_data_t
    let liveBytes: UInt64
    var footprint: Double { mb(vm.phys_footprint) }
    var liveMiB: Double { mb(liveBytes) }

    init?() {
        guard let info = taskVMInfo() else { return nil }
        var stats = malloc_statistics_t()
        malloc_zone_statistics(nil, &stats)
        vm = info
        liveBytes = UInt64(stats.size_in_use)
    }

    func change(from baseline: ProcessMemory) -> String {
        String(format: "footprint %+.3f MiB, live malloc %+.3f MiB",
               footprint - baseline.footprint, liveMiB - baseline.liveMiB)
    }
}

private struct IdleSample {
    let memory: ProcessMemory
    var footprint: Double { memory.footprint }
    var internalBytes: UInt64 { memory.vm.internal }
    var compressedBytes: UInt64 { memory.vm.compressed }
    var graphicsBytes: Int64 { memory.vm.ledger_tag_graphics_footprint }
    var mediaBytes: Int64 { memory.vm.ledger_tag_media_footprint }
    let frameCount: Int
    let frameBytes: Int
    let swapChains: Int
    let commandQueues: Int
    let missingStates: Int

    @MainActor
    init?(panes: [Pane]) {
        guard let snapshot = ProcessMemory() else { return nil }
        memory = snapshot
        var count = 0
        var bytes = 0
        var chains = 0
        var queues = 0
        var missing = 0
        for pane in panes {
            if let state = resourceState(pane) {
                if state & swapChainBit != 0 { chains += 1 }
                if state & commandQueueBit != 0 { queues += 1 }
            } else {
                missing += 1
            }
            if let surface = frame(pane) {
                count += 1
                bytes += IOSurfaceGetAllocSize(surface)
            }
        }
        frameCount = count
        frameBytes = bytes
        swapChains = chains
        commandQueues = queues
        missingStates = missing
    }
}

private func cpuSeconds() -> Double {
    var u = rusage(); getrusage(RUSAGE_SELF, &u)
    return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
}

private enum CloseProbe: String {
    case wait, hidden, shown, draw, readback

    var opensWorkspace: Bool { self != .wait }
    var showsWorkspace: Bool { self != .wait && self != .hidden }
    var readsPixels: Bool { self == .readback }
}

@MainActor
private func pauseForMemorySnapshot(in directory: String, stage: String) async {
    let base = URL(fileURLWithPath: directory)
    let marker = base.appendingPathComponent("\(stage).pid")
    let acknowledged = base.appendingPathComponent("\(stage).done")
    try? String(getpid()).write(to: marker, atomically: true, encoding: .utf8)
    _ = await waitFor(15) { FileManager.default.fileExists(atPath: acknowledged.path) }
}

@MainActor
private func diagnoseOpenClose(_ mode: CloseProbe, controller c: LmuxController, report r: Report,
                               home: Workspace, visible: [Pane], program: String) async -> Int32 {
    r.section = "gpu idle: close probe"
    let clock = ContinuousClock()
    func snapshot(_ round: Int, _ stage: String) -> UInt64? {
        guard let info = taskVMInfo() else { return nil }
        print("      close probe mode=\(mode.rawValue) round=\(round) stage=\(stage) "
            + "footprint=\(info.phys_footprint) resident=\(info.resident_size) internal=\(info.internal) "
            + "compressed=\(info.compressed) external=\(info.external) reusable=\(info.reusable) "
            + "graphics=\(info.ledger_tag_graphics_footprint) graphicsCompressed=\(info.ledger_tag_graphics_footprint_compressed) "
            + "graphicsOutsideFootprint=\(info.ledger_tag_graphics_nofootprint) regions=\(info.region_count)")
        return info.phys_footprint
    }
    await sleepMs(idleRelease)
    var floors: [UInt64] = []
    var fixturesReady = true
    var surfacesReleased = true
    for round in 1...6 {
        let deadline = clock.now + .milliseconds(1600)
        if mode.opensWorkspace {
            let workspace = c.newWorkspace(select: mode.showsWorkspace, program: program)
            let first = workspace.panes[0]
            let panes = [first] + [c.split(first, .right, program: program),
                                   c.split(first, .down, program: program)].compactMap { $0 }
            for pane in panes {
                if await sinks.waitReady(pane.id) {
                    if mode != .shown { band(pane) }
                } else {
                    fixturesReady = false
                }
                pane.surface?.focusDidChange(false)
            }
            if mode.readsPixels {
                let drew = await waitFor(1) { panes.allSatisfy { (stats($0)?.red ?? 0) > 0 } }
                fixturesReady = fixturesReady && drew
            }
            try? await clock.sleep(until: deadline)
            let presented = panes.count { frame($0) != nil }
            print("      close probe mode=\(mode.rawValue) round=\(round) presented=\(presented)")
            fixturesReady = fixturesReady && panes.count == 3 && (mode.showsWorkspace ? presented == 3 : presented == 0)
            c.closeWorkspace(workspace)
            surfacesReleased = surfacesReleased && panes.allSatisfy { $0.surface?.surface == nil }
        } else {
            try? await clock.sleep(until: deadline)
        }
        c.select(home)
        await sleepMs(300)
        for pane in visible { pane.surface?.focusDidChange(false) }
        await sleepMs(idleRelease)
        _ = snapshot(round, "beforeRelief")
        malloc_zone_pressure_relief(nil, 0)
        let first = snapshot(round, "first")
        await sleepMs(2000)
        malloc_zone_pressure_relief(nil, 0)
        let second = snapshot(round, "second")
        if let first, let second { floors.append(min(first, second)) }
        if let dir = env["LMUX_GPU_CLOSE_SNAPSHOT_DIR"], round == 3 || round == 4 {
            await pauseForMemorySnapshot(in: dir, stage: "round-\(round)")
        }
    }
    if floors.count == 6 {
        print("      close probe mode=\(mode.rawValue) changeMiB=\(Double(Int64(floors[5]) - Int64(floors[1])) / 1_048_576)"
            + " floors=\(floors.map { String(format: "%.2f", mb($0)) }.joined(separator: ","))")
    }
    r.check("six post-close comparisons have both memory samples", floors.count == 6)
    r.check("the requested workload ran with the expected visible frames", fixturesReady)
    r.check("temporary panes released their native surfaces", surfacesReleased)
    return finish(r, c)
}

@MainActor
func runGpuIdle(control: Bool = false) async -> Int32 {
    let r = Report()
    let c = makeController()
    c.model.inspectorVisible = false
    c.root.layoutSubtreeIfNeeded()
    let state = URL(fileURLWithPath: env["LMUX_STATE_DIR"]!)
    let prog = tailProgram(state)
    if let value = env["LMUX_BACKGROUND_PANE_COUNT"], let count = Int(value), [0, 1, 2, 4, 8].contains(count) {
        r.section = "background pane cost"
        let eager = env["LMUX_BACKGROUND_PANE_EAGER"] == "1"
        await sleepMs(idleRelease)
        guard let before = IdleSample(panes: []) else {
            r.check("memory baseline is available", false)
            return finish(r, c)
        }
        let panes = (0..<count).map { _ in
            let pane = c.newWorkspace(select: false, program: prog).panes[0]
            if eager { _ = pane.view }
            return pane
        }
        let afterCreate = IdleSample(panes: panes)
        var ready = 0
        for pane in panes where await sinks.waitReady(pane.id) {
            ready += 1
            emit(pane, "background-payload\r\n")
        }
        let received = await waitFor(3) { panes.allSatisfy { $0.surface?.activeText()?.contains("background-payload") == true } }
        let afterOutput = IdleSample(panes: panes)
        await sleepMs(idleRelease)
        let paneViews = panes.count { $0.existingView != nil }
        guard let created = afterCreate, let output = afterOutput, let idle = IdleSample(panes: panes) else {
            r.check("create, output and idle memory samples are available", false)
            return finish(r, c)
        }
        print(String(format: "      background sample count=%d eager=%d views=%d baseline=%.2f create=%.2f output=%.2f idle=%.2f MiB",
                     count, eager ? 1 : 0, paneViews, before.footprint, created.footprint, output.footprint, idle.footprint))
        r.check("all background programs start and their output reaches the terminal", ready == count && received)
        r.check("pane views match the requested construction strategy", paneViews == (eager ? count : 0))
        return finish(r, c)
    }
    // Nothing is focused (the window isn't key in headless runs, and the patch keeps the focused
    // surface's resources): every pane may release.
    func unfocusAll() { for p in c.model.workspaces.flatMap(\.panes) { p.surface!.focusDidChange(false) } }

    // ------------------------------------------------------------ setup: two workspaces of 4 panes
    r.section = "gpu idle: setup"
    for w in c.model.workspaces { c.closeWorkspace(w) }  // (makes a fresh one; replaced below)
    let wsA = c.newWorkspace(program: prog)
    for w in c.model.workspaces where w !== wsA { c.closeWorkspace(w) }
    let a0 = wsA.panes[0]
    guard let a1 = c.split(a0, .right, program: prog), let a2 = c.split(a0, .down, program: prog),
          let a3 = c.split(a1, .down, program: prog) else { r.check("split", false); return finish(r, c) }
    let wsB = c.newWorkspace(select: false, program: prog)
    let b0 = wsB.panes[0]
    let visible = [a0, a1, a2, a3]
    var ready = true
    for p in visible + [b0] { ready = await sinks.waitReady(p.id) && ready }
    r.check("(setup) 5 panes running the output program", ready)
    unfocusAll()
    for p in visible { band(p) }
    _ = await waitFor(3) { visible.allSatisfy { (stats($0)?.red ?? 0) > 0 } }
    let perBand = visible.compactMap { stats($0)?.red }.min() ?? 0
    r.check("(setup) every visible pane drew its red band", perBand > 100 && visible.allSatisfy(frameFits), "\(perBand) px per band")
    if let name = env["LMUX_GPU_CLOSE_PROBE"], let mode = CloseProbe(rawValue: name) {
        return await diagnoseOpenClose(mode, controller: c, report: r, home: wsA, visible: visible, program: prog)
    }

    // ------------------------------------------------------------ release really frees memory
    r.section = "gpu idle: release"
    await sleepMs(idleRelease)
    let kept = visible.map { stats($0)?.red ?? -1 }
    let idleMB = mb(footprint())
    r.check("idle 3 s: every visible pane keeps its frame on screen (the band, the right size)",
            kept.allSatisfy { $0 == perBand } && visible.allSatisfy(frameFits), "\(kept)")
    for p in visible { band(p) }
    let redrawn = await waitFor(3) { visible.allSatisfy { bands($0, perBand: perBand) >= 1.9 } }
    let activeMB = mb(footprint())
    r.check("output into an idle pane: drawn at once, in full (2 bands, the right size)", redrawn && visible.allSatisfy(frameFits),
            "\(visible.map { bands($0, perBand: perBand) })")
    await sleepMs(idleRelease)
    let idle2MB = mb(footprint())
    print(String(format: "      footprint: idle %.0fMB, drawing %.0fMB, idle again %.0fMB", idleMB, activeMB, idle2MB))
    r.check("released again after drawing: memory back near the idle level (within 15MB)", idle2MB < idleMB + 15,
            String(format: "idle %.0f -> %.0f MB", idleMB, idle2MB))

    // ------------------------------------------------------------ a background (hidden) pane
    r.section = "gpu idle: background"
    band(b0); band(b0); band(b0)
    await sleepMs(500)
    r.check("a pane in another workspace draws nothing while hidden (no frame, stale or new)",
            frame(b0) == nil || stats(b0)?.red == 0, "\(frame(b0).map { "\(IOSurfaceGetWidth($0))x\(IOSurfaceGetHeight($0)) red \(stats(b0)?.red ?? -1)" } ?? "none")")
    c.select(wsB); unfocusAll()
    r.check("shown: its frame has everything printed while hidden (3 bands), the right size",
            await waitFor(3) { bands(b0, perBand: perBand) >= 2.9 && frameFits(b0) }, "\(bands(b0, perBand: perBand))")
    await sleepMs(idleRelease)
    band(b0)
    r.check("…then idle-released while shown, and output after that: 4 bands",
            await waitFor(3) { bands(b0, perBand: perBand) >= 3.9 }, "\(bands(b0, perBand: perBand))")
    c.select(wsA); unfocusAll()
    r.check("back to the first workspace: its 4 panes show their 2 bands again",
            await waitFor(3) { visible.allSatisfy { bands($0, perBand: perBand) >= 1.9 && frameFits($0) } },
            "\(visible.map { bands($0, perBand: perBand) })")

    // ------------------------------------------------------------ resize while released
    r.section = "gpu idle: resize"
    await sleepMs(idleRelease)
    let f0 = c.window.frame
    c.window.setFrame(NSRect(x: f0.minX, y: f0.minY, width: f0.width - 240, height: f0.height - 160), display: true)
    c.window.contentView?.layoutSubtreeIfNeeded()
    r.check("window resized while every pane is released: each frame is redrawn at the new size, bands kept",
            // Account for the bottom command dock inset (~1 terminal row fewer per vertical split half at -160pt).
            await waitFor(3) { visible.allSatisfy { frameFits($0) && bands($0, perBand: perBand) >= 1.4 } },
            "\(visible.map { "\(frameFits($0)) \(bands($0, perBand: perBand))" })")
    await sleepMs(idleRelease)
    c.window.setFrame(f0, display: true)
    c.window.contentView?.layoutSubtreeIfNeeded()
    r.check("…and back", await waitFor(3) { visible.allSatisfy { frameFits($0) && bands($0, perBand: perBand) >= 1.5 } })

    // ------------------------------------------------------------ zoom / unzoom while released
    r.section = "gpu idle: zoom"
    await sleepMs(idleRelease)
    wsA.focusedPane = a3
    c.toggleSplitZoom(wsA); unfocusAll()
    r.check("zoom a released pane: its frame fills the zoomed size, bands kept",
            await waitFor(3) { wsA.zoomedPane === a3 && frameFits(a3) && bands(a3, perBand: perBand) >= 1.5 },
            "fits \(frameFits(a3)) bands \(bands(a3, perBand: perBand))")
    await sleepMs(idleRelease)
    band(a3)
    r.check("…idle while zoomed, then output: drawn", await waitFor(3) { bands(a3, perBand: perBand) >= 2.5 })
    c.toggleSplitZoom(wsA); unfocusAll()
    r.check("unzoom: all 4 panes back at their size, none blank",
            await waitFor(3) { !wsA.isZoomed && visible.allSatisfy { frameFits($0) && bands($0, perBand: perBand) >= 1.5 } },
            "\(visible.map { "\(frameFits($0)) \(bands($0, perBand: perBand))" })")

    // ------------------------------------------------------------ split / close while released
    r.section = "gpu idle: split"
    await sleepMs(idleRelease)
    guard let extra = c.split(a2, .right, program: prog) else { r.check("split", false); return finish(r, c) }
    unfocusAll()
    r.check("split a released pane: it is redrawn at its new size", await waitFor(3) { frameFits(a2) && bands(a2, perBand: perBand) >= 1.0 },
            "fits \(frameFits(a2))")
    await sleepMs(idleRelease)
    c.closePane(extra)
    unfocusAll()
    r.check("close the new pane while both are released: the old one fills its place again",
            await waitFor(3) { frameFits(a2) && bands(a2, perBand: perBand) >= 1.5 }, "fits \(frameFits(a2))")

    // ------------------------------------------------------------ occlusion (minimize, sleep, covered)
    r.section = "gpu idle: occlusion"
    await sleepMs(idleRelease)
    for round in 0..<5 {
        c.windowShownOverride = false
        c.windowDidChangeOcclusionState(Notification(name: NSWindow.didChangeOcclusionStateNotification, object: c.window))
        if round == 2 { for p in visible { band(p) } }  // output while occluded
        await sleepMs(300)
        c.windowShownOverride = true
        c.windowDidChangeOcclusionState(Notification(name: NSWindow.didChangeOcclusionStateNotification, object: c.window))
        unfocusAll()
        await sleepMs(round == 4 ? 0 : 300)
    }
    c.windowShownOverride = nil
    r.check("occluded / shown 5 times (output in between): every frame back, the right size, 3 bands",
            await waitFor(3) { visible.allSatisfy { frameFits($0) && bands($0, perBand: perBand) >= 2.5 } },
            "\(visible.map { "\(frameFits($0)) \(bands($0, perBand: perBand))" })")

    // A window that can't be seen (minimized, another Stage Manager stage) is still drawn, as a
    // thumbnail in Mission Control and Stage Manager, from its layers: its panes keep the frame
    // they showed. Hidden right after a frame (libghostty frees a live swap chain) and after the
    // idle release (it lets go of the one target it kept).
    func occlude(_ hidden: Bool) {
        c.windowShownOverride = hidden ? false : nil
        c.windowDidChangeOcclusionState(Notification(name: NSWindow.didChangeOcclusionStateNotification, object: c.window))
    }
    func heldFrames() -> String { "\(visible.map { frameEmptied($0) ? "emptied" : "\(frameFits($0)) kept \(bands($0, perBand: perBand))" })" }
    for p in visible { emit(p, "\r\n") }  // a frame now: the swap chain is live
    await sleepMs(300)
    occlude(true)
    await sleepMs(600)
    r.check("window hidden right after a frame: every pane keeps it (3 bands), not emptied",
            visible.allSatisfy { !frameEmptied($0) && frameFits($0) && bands($0, perBand: perBand) >= 2.5 }, heldFrames())
    occlude(false); unfocusAll()
    _ = await waitFor(3) { visible.allSatisfy(frameFits) }
    await sleepMs(idleRelease)
    occlude(true)
    await sleepMs(600)
    r.check("…and hidden after the idle release",
            visible.allSatisfy { !frameEmptied($0) && frameFits($0) && bands($0, perBand: perBand) >= 2.5 }, heldFrames())
    // Closed with the red button, the window is drawn nowhere: nothing to keep a frame for.
    c.windowKeepsFramesOverride = false
    occlude(true)
    r.check("…but a closed window's panes let go of theirs", visible.allSatisfy { frame($0) == nil })
    c.windowKeepsFramesOverride = nil
    // Out of the window is different: a tab behind another holds no frame, hidden window or not,
    // and the window coming back doesn't start it rendering.
    let behind = c.newTab(a0, program: prog, select: false)
    if let behind { _ = await sinks.waitReady(behind.id) }
    occlude(false); unfocusAll()
    await sleepMs(600)
    r.check("a tab behind another: still occluded when the window is seen again, no frame held",
            behind.map { $0.surface?.occlusionVisible == false && frame($0) == nil } == true && visible.allSatisfy(frameFits),
            "visible \(String(describing: behind?.surface?.occlusionVisible)) frame \(behind.map { frame($0) != nil } ?? false)")
    if let behind { c.closePane(behind) }
    unfocusAll()
    _ = await waitFor(3) { visible.allSatisfy(frameFits) }

    // ------------------------------------------------------------ appearance change while released
    r.section = "gpu idle: theme"
    await sleepMs(idleRelease)
    let darkBG = panePixels(c, a0)?.last
    NSApp.appearance = NSAppearance(named: NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .aqua : .darkAqua)
    let changed = await waitFor(4) { panePixels(c, a0)?.last != darkBG && visible.allSatisfy { frameFits($0) && bands($0, perBand: perBand) >= 2.5 } }
    r.check("appearance flipped while released: every pane redraws in the other theme, bands kept", changed,
            "bg \(String(format: "%08x", darkBG ?? 0)) -> \(String(format: "%08x", panePixels(c, a0)?.last ?? 0))")
    NSApp.appearance = nil
    await sleepMs(1500)

    // ------------------------------------------------------------ workspace switching, output in between
    r.section = "gpu idle: switching"
    for i in 0..<60 {
        c.select(i % 2 == 0 ? wsB : wsA)
        if i % 7 == 0 { band(b0); band(a1) }
        await sleepMs(i % 10 == 9 ? idleRelease : 40)
    }
    // 12+ bands printed into a1 and b0: their screens are all red by now (the bands scroll).
    func redShare(_ p: Pane) -> Double { stats(p).map { Double($0.red) / Double(max(1, $0.total)) } ?? -1 }
    c.select(wsB); unfocusAll()
    let bFull = await waitFor(3) { frameFits(b0) && redShare(b0) > 0.6 }
    let bShare = redShare(b0)
    c.select(wsA); unfocusAll()
    r.check("60 switches (some after a release, output on the way): no crash, frames current (screens full of bands)",
            await waitFor(3) { visible.allSatisfy(frameFits) && redShare(a1) > 0.6 } && bFull,
            String(format: "a1 %.2f b0 %.2f red", redShare(a1), bShare))

    // Exercise the production IOSurfaceLayer display callback after the idle timer has stopped.
    r.section = "gpu idle: sync-redraw"
    let resourceMask = swapChainBit | commandQueueBit
    await sleepMs(idleRelease)
    let releasedBeforeDisplay = await waitFor(2) {
        resourceState(a0).map { $0 & resourceMask == 0 } ?? false
    }
    a0.surface?.layer?.display()
    let rebuiltState = resourceState(a0)
    await sleepMs(idleRelease)
    let releasedAfterDisplay = await waitFor(2) {
        resourceState(a0).map { $0 & resourceMask == 0 } ?? false
    }
    r.check("F56: CALayer display rebuilds and releases both GPU resources without output",
            releasedBeforeDisplay && rebuiltState == resourceMask && releasedAfterDisplay,
            "before=\(releasedBeforeDisplay) rebuilt=\(String(describing: rebuiltState)) after=\(String(describing: resourceState(a0)))")
    if env["LMUX_GPU_IDLE_SYNC_ONLY"] == "1" { return finish(r, c) }

    // ------------------------------------------------------------ never-shown workspaces (a restore at launch)
    r.section = "gpu idle: hidden"
    if env["LMUX_GPU_IDLE_SKIP_HIDDEN"] == nil {
        await sleepMs(idleRelease)
        let baselineReleased = await waitFor(2) {
            visible.allSatisfy { pane in
                guard let state = resourceState(pane) else { return false }
                return state & (swapChainBit | commandQueueBit) == 0
            }
        }
        let controlStart = IdleSample(panes: visible)
        await sleepMs(idleRelease)
        let beforeSample = IdleSample(panes: visible)
        if let dir = env["LMUX_GPU_HIDDEN_SNAPSHOT_DIR"] {
            await pauseForMemorySnapshot(in: dir, stage: "before-hidden")
        }
        let validBaseline = baselineReleased
            && beforeSample.map { $0.swapChains == 0 && $0.commandQueues == 0 && $0.missingStates == 0 } == true
        r.check("visible baseline has released its GPU resources", validBaseline)
        var hidden: [Workspace] = []
        for _ in 0..<8 { hidden.append(c.newWorkspace(select: false, program: prog)) }
        let panes = hidden.flatMap(\.panes)
        let afterCreate = IdleSample(panes: panes)
        var ready = 0
        for pane in panes {
            if await sinks.waitReady(pane.id) { ready += 1 }
            band(pane)
        }
        let afterReady = IdleSample(panes: panes)
        r.check("all eight unseen pane programs started", ready == 8, "\(ready)/8")
        r.check("unseen panes do not allocate swap chains or command queues at startup",
                [afterCreate, afterReady].allSatisfy { sample in
                    sample.map { $0.swapChains == 0 && $0.commandQueues == 0 && $0.missingStates == 0 } == true
                }, "command queues: \(afterCreate?.commandQueues ?? -1) at creation, \(afterReady?.commandQueues ?? -1) after output")
        await sleepMs(idleRelease)
        _ = await waitFor(2) {
            panes.allSatisfy { pane in
                guard let state = resourceState(pane) else { return false }
                return state & (swapChainBit | commandQueueBit) == 0
            }
        }
        let sample = IdleSample(panes: panes)
        if let dir = env["LMUX_GPU_HIDDEN_SNAPSHOT_DIR"] {
            await pauseForMemorySnapshot(in: dir, stage: "hidden-idle")
        }
        r.check("all eight unseen panes release their GPU resources",
                panes.count == 8 && sample.map { $0.swapChains == 0 && $0.commandQueues == 0 && $0.missingStates == 0 } == true,
                "\(sample?.swapChains ?? -1) swap chains, \(sample?.commandQueues ?? -1) Metal queues, \(sample?.missingStates ?? -1) missing")
        r.check("unseen panes do not keep a presented frame",
                sample?.frameCount == 0, "\(sample?.frameCount ?? -1) hidden layers with \(sample?.frameBytes ?? -1) frame bytes")
        let held = sample?.footprint ?? .infinity
        for pane in panes { pane.surface?.layer?.contents = nil }
        await sleepMs(500)
        let afterClear = ProcessMemory()
        let cleared = afterClear?.footprint ?? 0
        if let beforeSample, let sample, let afterClear {
            print("      hidden vs baseline: \(sample.memory.change(from: beforeSample.memory))")
            print("      after clearing vs hidden: \(afterClear.change(from: sample.memory))")
        }
        let delta = held - (beforeSample?.footprint ?? 0)
        let hiddenUnderBudget = validBaseline && delta / 8 < 3 && cleared > held - 4
        if !hiddenUnderBudget || env["LMUX_GPU_IDLE_DEBUG"] != nil {
            func fmt(_ label: String, _ s: IdleSample?) -> String {
                guard let s else { return "\(label): nil" }
                return String(format: "%@: %.2f MiB (live malloc %.2f MiB, internal %llu, compressed %llu, graphics %lld, media %lld, swaps %d, queues %d)",
                              label, s.footprint, s.memory.liveMiB, s.internalBytes, s.compressedBytes, s.graphicsBytes, s.mediaBytes, s.swapChains, s.commandQueues)
            }
            print("      F55 hidden staged footprint:")
            print("        " + fmt("controlStart", controlStart))
            print("        " + fmt("before", beforeSample))
            print("        " + fmt("afterCreate", afterCreate))
            print("        " + fmt("afterReady", afterReady))
            print("        " + fmt("afterIdle", sample))
        }
        if env["LMUX_GPU_IDLE_DEBUG"] != nil {
            let beforeRelief = mb(footprint())
            malloc_zone_pressure_relief(nil, 0)
            print(String(format: "        allocator relief diagnostic: %.2f -> %.2f MiB", beforeRelief, mb(footprint())))
        }
        r.check("8 workspaces opened in the background, never shown, released: under 3MB each",
                hiddenUnderBudget,
                String(format: "%+.1f MiB for 8 (%.1f MiB before defensive layer clearing, %.1f MiB after)",
                       delta, held, cleared))
        if let pane = panes.first {
            pane.surface?.layer?.display()
            r.check("synchronous display cannot initialize an unseen pane's GPU resources",
                    resourceState(pane).map { $0 & resourceMask == 0 } == true && frame(pane) == nil)
        }
        for w in hidden { c.closeWorkspace(w) }
        c.select(wsA); unfocusAll()
    }

    // ------------------------------------------------------------ open / close: no leak
    r.section = "gpu idle: open-close"
    var openClose: [ProcessMemory] = []
    var drawnRounds = 0
    var closedDrawnFrames = 0
    var retainedWorkspaces = 0
    var retainedPanes = 0
    var retainedFrameLayers = 0
    var closeDiagnostics: [String] = []
    let trackClosedObjects = env["LMUX_GPU_IDLE_TRACK_CLOSED"] == "1"
    @MainActor class ClosedPane {
        weak var pane: Pane?
        weak var layer: CALayer?

        init(_ pane: Pane) {
            self.pane = pane
            layer = pane.surface?.layer
        }
    }
    @MainActor class ClosedWorkspace {
        weak var workspace: Workspace?
        let panes: [ClosedPane]
        let paneIDs: [String]

        init(_ workspace: Workspace, panes: [Pane]) {
            self.workspace = workspace
            self.panes = panes.map(ClosedPane.init)
            paneIDs = panes.map(\.id)
        }
    }
    var closedObjects: [ClosedWorkspace] = []
    let snapshotRounds = Set((env["LMUX_GPU_CLOSE_SNAPSHOT_ROUNDS"] ?? "3,4")
        .split(separator: ",").compactMap { Int($0) })
    for round in 1...6 {
        let beforeClose: ProcessMemory?
        weak var closedWorkspace: Workspace?
        let closedPanes: [ClosedPane]
        // Drop the harness's references to the closed panes and their layers before measuring.
        do {
            let w = c.newWorkspace(program: prog)
            closedWorkspace = w
            let q0 = w.panes[0]
            let qs = [q0] + [c.split(q0, .right, program: prog), c.split(q0, .down, program: prog)].compactMap { $0 }
            closedPanes = qs.map(ClosedPane.init)
            if trackClosedObjects { closedObjects.append(ClosedWorkspace(w, panes: qs)) }
            for q in qs { _ = await sinks.waitReady(q.id); band(q) }
            unfocusAll()
            let drew = await waitFor(3) { qs.allSatisfy { (stats($0)?.red ?? 0) > 0 } }
            if qs.count == 3 && drew { drawnRounds += 1 }
            beforeClose = ProcessMemory()
            c.closeWorkspace(w)
            closedDrawnFrames += qs.filter { $0.surface?.layer?.contents != nil }.count
        }
        let afterClose = ProcessMemory()
        c.select(wsA)
        await sleepMs(300); unfocusAll()  // (focus can come back on the next turn)
        await sleepMs(idleRelease)
        malloc_zone_pressure_relief(nil, 0)
        let first = IdleSample(panes: visible)
        await sleepMs(2000)
        malloc_zone_pressure_relief(nil, 0)
        let second = IdleSample(panes: visible)
        if let first, let second {
            let sample = first.footprint <= second.footprint ? first : second
            openClose.append(sample.memory)
            // Capture both samples. The lower one drives the budget, but a step
            // between the two can otherwise be mistaken for the next close.
            for (stage, reading) in [("before", beforeClose), ("closed", afterClose),
                                     ("first", first.memory), ("second", second.memory)] {
                guard let reading else { continue }
                let info = reading.vm
                closeDiagnostics.append("      close VM \(round) \(stage): footprint=\(info.phys_footprint) "
                    + "liveMalloc=\(reading.liveBytes) internal=\(info.internal) compressed=\(info.compressed) reusable=\(info.reusable) "
                    + "nonvolatile=\(info.ledger_purgeable_nonvolatile) nonvolatileCompressed=\(info.ledger_purgeable_novolatile_compressed) "
                    + "graphics=\(info.ledger_tag_graphics_footprint) device=\(info.device) regions=\(info.region_count)")
            }
            closeDiagnostics.append(String(format: "      close %ld: %.3f MiB, internal %llu, compressed %llu, graphics %lld, media %lld, visible frame bytes %ld, live swap chains %ld, command queues %ld, missing states %ld",
                                           round, sample.footprint, sample.internalBytes, sample.compressedBytes,
                                           sample.graphicsBytes, sample.mediaBytes, sample.frameBytes,
                                           sample.swapChains, sample.commandQueues, sample.missingStates))
        }
        if closedWorkspace != nil { retainedWorkspaces += 1 }
        retainedPanes += closedPanes.filter { $0.pane != nil }.count
        retainedFrameLayers += closedPanes.filter { $0.layer?.contents != nil }.count
        if trackClosedObjects {
            let probes = closedObjects.flatMap(\.panes)
            let live = probes.compactMap(\.pane)
            let indexed = closedObjects.flatMap(\.paneIDs).count { c.pane(id: $0) != nil }
            let surfaces = live.count { $0.surface?.surface != nil }
            let workspaces = closedObjects.compactMap(\.workspace)
            print("      closed-object sample \(round): \(workspaces.count) workspaces, \(live.count) panes, \(indexed) indexed, \(surfaces) native surfaces")
            for workspace in workspaces {
                print("        workspace \(workspace.id) \(Unmanaged.passUnretained(workspace).toOpaque())")
            }
        }
        if let dir = env["LMUX_GPU_CLOSE_SNAPSHOT_DIR"], snapshotRounds.contains(round) {
            await pauseForMemorySnapshot(in: dir, stage: "round-\(round)")
        }
    }
    // Keep each live reading paired with the lower-footprint sample. Never
    // minimize the two series independently or subtract one from the other.
    let completeCloseSamples = openClose.count == 6
    var flat = completeCloseSamples && openClose[5].footprint - openClose[1].footprint < 8
    if completeCloseSamples {
        print("      close 6 vs 2: \(openClose[5].change(from: openClose[1]))")
        print("      live malloc MiB: " + openClose.map { String(format: "%.3f", $0.liveMiB) }.joined(separator: " "))
    }
    var settled: [Double?] = []
    if completeCloseSamples && !flat && closedDrawnFrames == 0 && retainedFrameLayers == 0 {
        // Process footprint can stay elevated after rendering resources have cleared.
        // Keep the original baseline and require three consecutive readings below budget
        // in the same process, without opening or closing any more workspaces.
        let limit = openClose[1].footprint + 8
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(20)
        while clock.now < deadline {
            do { try await clock.sleep(until: min(clock.now + .seconds(1), deadline)) }
            catch { break }
            guard clock.now < deadline else { break }
            malloc_zone_pressure_relief(nil, 0)
            let footprint = IdleSample(panes: visible)?.footprint
            guard clock.now <= deadline else { break }
            settled.append(footprint)
            if settled.count >= 3 && settled.suffix(3).allSatisfy({ $0.map { $0 < limit } ?? false }) {
                flat = true
                break
            }
        }
        print("      open/close settling samples: " + settled.map { $0.map { String(format: "%.1f", $0) } ?? "missing" }.joined(separator: " ") + " MiB")
    }
    r.check("all six temporary workspaces drew three panes before closing", drawnRounds == 6, "\(drawnRounds)/6")
    r.check("closing clears the temporary frame layers", closedDrawnFrames == 0 && retainedFrameLayers == 0,
            "\(closedDrawnFrames) frame layers still populated at close, \(retainedFrameLayers) after idle; \(retainedWorkspaces) workspace and \(retainedPanes) pane observations across all rounds")
    r.check("all six close rounds produced a footprint sample", completeCloseSamples, "\(openClose.count)/6")
    r.check("a workspace of 3 drawing panes opened and closed 6 times: memory flat after the 2nd (within 8MB)",
            flat, openClose.map { String(format: "%.1f", $0.footprint) }.joined(separator: " ") + " MiB"
                + (settled.isEmpty ? "" : " before settling"))
    if !flat || !settled.isEmpty || closedDrawnFrames != 0 || retainedFrameLayers != 0 || env["LMUX_GPU_IDLE_DEBUG"] != nil
        || env["LMUX_GPU_CLOSE_SNAPSHOT_DIR"] != nil || env["LMUX_GPU_IDLE_TRACK_CLOSED"] == "1" {
        for line in closeDiagnostics { print(line) }
    }

    // ------------------------------------------------------------ hundreds of cycles: no leak
    r.section = control ? "gpu idle: control" : "gpu idle: cycles"
    for p in visible { emit(p, "\u{1b}[2J\u{1b}[H") }  // clear: the bands no longer scroll
    await sleepMs(idleRelease)
    let rounds = Int(env["LMUX_GPU_IDLE_ROUNDS"] ?? "") ?? 55
    var samples: [(round: Int, memory: IdleSample)] = []
    samples.reserveCapacity(rounds)
    let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    var wrong = 0
    var deferredReleases = 0
    func visibleResourcesReleased() -> Bool {
        visible.allSatisfy { pane in
            guard let state = resourceState(pane) else { return false }
            return state & (swapChainBit | commandQueueBit) == 0
        }
    }
    for i in 0..<rounds {
        if !control {
            for p in visible { emit(p, "\u{1b}[H" + (i % 2 == 0 ? "\u{1b}[48;2;255;0;0m" : "\u{1b}[48;2;0;0;255m") + String(repeating: " ", count: 400) + "\u{1b}[0m") }
            let drew = await waitFor(2) { visible.allSatisfy { (stats($0)?.red ?? 0) > 0 ? i % 2 == 0 : i % 2 == 1 } }
            if !drew || !visible.allSatisfy(frameFits) { wrong += 1 }
        }
        await sleepMs(idleRelease)
        // The release timer can run a tick late under load. Sample once it has fired,
        // with a bounded wait so a surface retaining resources still fails the round.
        if !visibleResourcesReleased() {
            deferredReleases += 1
            let released = await waitFor(2) { visibleResourcesReleased() }
            if !released {
                let details = visible.map { p -> String in
                    let st = resourceState(p).map(String.init) ?? "nil"
                    let sz = p.surface?.bounds.size ?? .zero
                    let focused = (p.surface?.window?.firstResponder === p.surface)
                    return "\(p.id.prefix(6))(state=\(st),focused=\(focused),size=\(Int(sz.width))x\(Int(sz.height)))"
                }.joined(separator: " ")
                print("      F56 timeout round \(i + 1): \(details)")
            }
        }
        if let memory = IdleSample(panes: visible) { samples.append((i + 1, memory)) }
    }
    let cycles = rounds * visible.count
    let complete = samples.count == rounds
    let retained = samples.count {
        $0.memory.swapChains != 0 || $0.memory.commandQueues != 0 || $0.memory.missingStates != 0
    }
    let footprints = samples.map { $0.memory.footprint }
    let early = footprints.dropFirst(2).prefix(10).min() ?? 0
    let late = footprints.suffix(10).min() ?? 0
    let label = control ? "\(rounds) idle control rounds" : "\(cycles) release / rebuild cycles"
    print(String(format: "      %@: idle footprint floor %.1fMB (rounds 3-12) -> %.1fMB (last 10), min %.1f max %.1f",
                 label, early, late, footprints.min() ?? 0, footprints.max() ?? 0))
    if control || env["LMUX_GPU_IDLE_DEBUG"] != nil || !complete || wrong != 0 || retained != 0 || late - early >= 6 {
        let elapsed = Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start) / 1e9
        let scales = NSScreen.screens.map { String(Double($0.backingScaleFactor)) }.joined(separator: ",")
        print(String(format: "      GPU samples (%@, %.1fs, display scales [%@])", label, elapsed, scales))
        print("      round,footprint_MiB,internal_bytes,compressed_bytes,graphics_footprint_bytes,media_footprint_bytes,attached_frames,attached_frame_bytes,swap_chains,command_queues,missing_resource_states")
        for (round, sample) in samples {
            let footprint = String(format: "%.3f", sample.footprint)
            print("      \(round),\(footprint),\(sample.internalBytes),\(sample.compressedBytes),\(sample.graphicsBytes),\(sample.mediaBytes),\(sample.frameCount),\(sample.frameBytes),\(sample.swapChains),\(sample.commandQueues),\(sample.missingStates)")
        }
    }
    r.check("one memory sample per round", complete, "\(samples.count)/\(rounds)")
    r.check("every sampled idle pane releases its swap chain and Metal command queue",
            complete && retained == 0,
            "\(retained) rounds retained resources or could not be read, \(deferredReleases) needed the release wait")
    if !control {
        r.check("\(cycles) release / rebuild cycles: every frame drawn right (a band of the new color each time)", wrong == 0,
                "\(wrong) rounds wrong")
        r.check("…and idle memory flat across them (no leak: the last 10 rounds' floor within 6MB of rounds 3-12)", complete && late - early < 6,
                String(format: "%.1f -> %.1f MB", early, late))
    }

    // ------------------------------------------------------------ idle CPU
    r.section = "gpu idle: cpu"
    await sleepMs(idleRelease)
    let t0 = cpuSeconds(), w0 = Date()
    await sleepMs(5000)
    let pct = (cpuSeconds() - t0) / Date().timeIntervalSince(w0) * 100
    r.check("all released, nothing printing: idle CPU under 1%", pct < 1, String(format: "%.2f%%", pct))
    return finish(r, c)
}
