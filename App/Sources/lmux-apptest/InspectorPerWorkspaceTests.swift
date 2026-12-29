import AppKit
import Foundation
import LmuxTerminal
@testable import LmuxUI

/// 每個 workspace 各自記住右側 Inspector 的開關。結束時還原選取的 workspace 與視窗大小。
@MainActor
func runInspectorPerWorkspaceTests(_ r: Report, _ c: LmuxController) {
    guard let original = c.model.selected else {
        r.check("右側 Inspector 開關測試需要一個選取的 workspace", false)
        return
    }
    let originalVisible = c.model.inspectorVisible
    let originalWidth = c.model.inspectorWidth
    let originalFrame = c.window.frame
    c.window.setFrame(NSRect(origin: originalFrame.origin, size: NSSize(width: 1200, height: originalFrame.height)), display: false)
    c.model.inspectorWidth = 320
    c.model.inspectorVisible = true

    func panelShown() -> Bool {
        c.root.needsLayout = true
        c.root.layoutSubtreeIfNeeded()
        return !c.root.rightInspectorHost.isHidden
    }

    // @feature: per-workspace-inspector.feature
    // @scenario: 收合只影響目前的 workspace
    let a = c.newWorkspace(cwd: "/tmp")
    let b = c.newWorkspace(cwd: "/tmp")
    c.select(a)
    let shownBefore = panelShown()
    c.toggleInspector()
    let hiddenInA = !panelShown()
    c.select(b)
    let shownInB = panelShown()
    c.select(a)
    let stillHiddenInA = !panelShown()
    r.check("在 A 收合右側 Inspector，B 仍然展開，回到 A 仍然收合",
            shownBefore && hiddenInA && shownInB && stillHiddenInA,
            "before=\(shownBefore) hiddenA=\(hiddenInA) shownB=\(shownInB) backA=\(stillHiddenInA)")

    // @feature: per-workspace-inspector.feature
    // @scenario: 新 workspace 沿用目前的開關
    let inherited = c.newWorkspace(cwd: "/tmp")
    let inheritedHidden = !panelShown()
    c.toggleInspector()
    let openedInNew = panelShown()
    c.select(a)
    r.check("從收合的 A 建立的 workspace 也是收合；在新 workspace 展開不影響 A",
            inheritedHidden && openedInNew && !panelShown(),
            "inherited=\(inheritedHidden) opened=\(openedInNew) a=\(String(describing: a.inspectorVisible))")

    let saved = c.snapshotLayout().workspaces
    func savedVisible(_ ws: Workspace) -> Bool? { saved.first { $0.id == ws.id }?.inspectorVisible }
    r.check("存檔記錄每個 workspace 自己的開關",
            savedVisible(a) == false && savedVisible(b) == true && savedVisible(inherited) == true)

    // @feature: per-workspace-inspector.feature
    // @scenario: 舊版面檔只有一個共用開關
    let legacyDir = FileManager.default.temporaryDirectory.appendingPathComponent("ipw-\(UUID().uuidString.prefix(8))")
    var legacyPaths = paths
    legacyPaths.stateDir = legacyDir
    defer { try? FileManager.default.removeItem(at: legacyDir) }
    let legacyJSON = """
    {"version":1,"inspectorVisible":false,"selected":"legacy-a","workspaces":[
      {"id":"legacy-a","accent":0,"root":{"pane":{"id":"legacy-pane-a","cwd":"/tmp"}}},
      {"id":"legacy-b","accent":1,"root":{"pane":{"id":"legacy-pane-b","cwd":"/tmp"}}}]}
    """
    do {
        try FileManager.default.createDirectory(at: legacyDir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try legacyJSON.write(to: legacyPaths.layoutFile, atomically: true, encoding: .utf8)
    } catch {
        r.check("寫入舊版面檔", false, error.localizedDescription)
    }
    if let runtime = GhosttyRuntime() {
        let legacy = LmuxController(runtime: runtime, paths: legacyPaths, headless: true)
        legacy.start()
        let visible = legacy.model.workspaces.map { ws -> Bool in
            legacy.select(ws)
            return legacy.model.inspectorVisible
        }
        r.check("舊版面檔只有共用的收合狀態時，還原後每個 workspace 都是收合",
                legacy.model.workspaces.map(\.id) == ["legacy-a", "legacy-b"] && visible == [false, false],
                "ids=\(legacy.model.workspaces.map(\.id)) visible=\(visible)")
        legacy.shutdown()
        legacy.window.orderOut(nil)
    } else {
        r.check("建立讀取舊版面檔的 controller", false)
    }

    for ws in [a, b, inherited] { c.closeWorkspace(ws) }
    c.select(original)
    c.model.inspectorVisible = originalVisible
    c.model.inspectorWidth = originalWidth
    c.window.setFrame(originalFrame, display: false)
    c.root.layoutSubtreeIfNeeded()
}
