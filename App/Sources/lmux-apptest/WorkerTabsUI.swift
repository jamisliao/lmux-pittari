import AppKit
import LmuxTerminal
import LmuxTokens
@testable import LmuxUI

/// 設了 LMUX_TABTREE_SHOTS 時，把 view 存成 name-light.png 與 name-dark.png 給人看。
@MainActor
func saveViewShot(_ view: NSView, _ name: String) {
    guard let dir = env["LMUX_TABTREE_SHOTS"], !dir.isEmpty else { return }
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let own = view.appearance
    defer { view.appearance = own }
    for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
        view.appearance = NSAppearance(named: appearance)
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?
            .write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name)-\(suffix).png"))
    }
}

// @feature: worker-tab.feature
// @scenario: Pane Tab Strip 與 Tab 子列為 Worker tab 顯示輕量圖示並在歸屬解除後回復一般終端機外觀
@MainActor
func checkWorkerStrip(_ b: WorkerBench) async {
    let c = b.c, r = b.r
    r.section = "worker tabs: strip"
    let ws = c.newWorkspace(cwd: "/tmp"), parent = ws.panes[0]
    let w = c.newTab(parent, after: parent, title: "review-auth", spawnedBy: parent, select: false)!
    let plain = c.newTab(parent, after: w, title: "review-auth", select: false)!
    let strip = ws.root.find(parent)!.strip
    c.root.layoutSubtreeIfNeeded()
    func item(_ p: Pane) -> TabStripView.Item? { strip.items.first { $0.id == p.id } }
    func pixels(_ p: Pane) -> Data? {
        guard let i = strip.items.firstIndex(where: { $0.id == p.id }),
              let rep = strip.bitmapImageRepForCachingDisplay(in: strip.tabRect(i)) else { return nil }
        strip.cacheDisplay(in: strip.tabRect(i), to: rep)
        return rep.bitmapData.map { Data(bytes: $0, count: rep.bytesPerRow * rep.pixelsHigh) }
    }
    r.check("Worker tab 有標記，一般 tab 沒有", item(w)?.worker == true && item(plain)?.worker == false && item(parent)?.worker == false)
    // 同名的 tab 會加上「· 2」之類的區分，所以只比開頭。
    r.check("標題不變，圖示的寬度另外加上去", item(w)?.title.hasPrefix("review-auth") == true && item(plain)?.title.hasPrefix("review-auth") == true
            && item(w).map(\.width) == item(plain).map { $0.width + TabStripView.workerIconSpace }, "\(strip.items)")
    let marked = pixels(w)
    w.titleState.setManualTitle(String(repeating: "long title ", count: 11))
    c.refreshHeaders(ws)
    r.check("長標題：寬度停在上限", item(w)?.width == TabStripView.maxTabWidth)
    saveViewShot(strip, "worker-strip-long")
    w.titleState.setManualTitle("review-auth")
    c.refreshHeaders(ws)
    saveViewShot(strip, "worker-strip")
    r.check("畫出來與一般 tab 不同", marked != nil && marked != pixels(plain))

    let away = c.newWorkspace(cwd: "/tmp", select: false)
    c.moveTab(parent, into: away.panes[0])
    // 不先切回來：切換 workspace 會重建畫面，看不出 tab 列有沒有自己更新。
    r.check("父 tab 移走：圖示與多出的寬度立刻消失", item(w)?.worker == false && item(w)?.width == item(plain)?.width, "\(strip.items)")
    c.select(ws)
    let child = c.newTab(w, after: w, title: "child", spawnedBy: w, select: false)!
    c.selectTab(plain)
    let marked2 = item(child)?.worker == true
    c.closePane(w)
    r.check("父 tab 關閉：圖示立刻消失", marked2 && item(child)?.worker == false, "\(strip.items)")
    saveViewShot(strip, "worker-strip-released")
    c.closeWorkspace(ws)
    c.closeWorkspace(away)
    c.select(b.ws)
}
