import AppKit
import LmuxTerminal
@testable import LmuxUI

/// 在父 tab 打開搜尋列、打三個字、把游標放在中間。回傳正在編輯的 field editor。
@MainActor
func openFindBar(_ b: WorkerBench) -> NSText? {
    b.c.select(b.ws)
    b.c.selectTab(b.parent)
    b.c.searchStarted(b.parent, needle: "abc")
    let editor = b.parent.view.overlay.findBar?.field.currentEditor()
    editor?.selectedRange = NSRange(location: 1, length: 0)
    return editor
}

/// 待確認問答的自由填答欄（InspectorAskView 的 SwiftUI TextEditor，底下是 NSTextView）的替身，
/// 有焦點，游標在中間。
@MainActor
func addAnswerField(_ b: WorkerBench) -> NSTextView {
    let field = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 80))
    field.string = "abc"
    b.c.root.addSubview(field)
    b.c.window.makeFirstResponder(field)
    field.selectedRange = NSRange(location: 1, length: 0)
    return field
}

// @feature: worker-tab.feature
// @scenario: 父 tab 以背景方式開啟具指定目錄與標題的 Worker tab 且不搶走鍵盤焦點
// @scenario: 已完成的互動式 Agent Worker tab 與已回到閒置 shell 的 Worker tab 可免強制安全關閉並回傳 session 資訊
@MainActor
func checkWorkerFocus(_ b: WorkerBench) async {
    let c = b.c, r = b.r, w = c.window!
    r.section = "worker tabs: focus"
    func typing(_ editor: NSText?) -> Bool {
        editor != nil && w.firstResponder === editor && editor?.selectedRange == NSRange(location: 1, length: 0)
    }
    let editor = openFindBar(b)
    r.check("佈置：游標在父 tab 的搜尋列中間", typing(editor))
    let tab = c.newTab(b.parent, after: b.parent, select: false)!
    r.check("背景開 tab：搜尋列還在編輯，游標沒動", typing(editor), String(describing: w.firstResponder))
    r.check("…父 tab 仍顯示，新 tab 藏著", isShown(b.parent) && isHidden(tab))
    r.check("…tab 列馬上多一個", b.ws.root.find(b.parent)?.strip.items.map(\.id) == [b.parent.id, tab.id])
    c.closePane(tab)
    r.check("關掉藏著的 tab：搜尋列還在編輯，游標沒動", typing(editor), String(describing: w.firstResponder))
    r.check("…tab 列馬上少一個", b.ws.root.find(b.parent)?.strip.items.map(\.id) == [b.parent.id])
    c.searchEnded(b.parent)

    c.focusCurrent()
    let second = c.newTab(b.parent, after: b.parent, select: false)!
    r.check("焦點在終端機時，背景開 tab 不換第一回應者", w.firstResponder === b.parent.surface)
    c.closePane(second)
    r.check("…背景關 tab 也不換", w.firstResponder === b.parent.surface)

    let answer = addAnswerField(b)
    let fourth = c.newTab(b.parent, after: b.parent, select: false)!
    let typed = w.firstResponder === answer
    c.closePane(fourth)
    r.check("正在回答待確認問答時，背景開關 tab 都不搶走，游標沒動", typed && w.firstResponder === answer
            && answer.selectedRange == NSRange(location: 1, length: 0))
    answer.removeFromSuperview()

    c.openInspectorTerminal(in: b.ws, command: "/bin/sh")
    if let inspector = b.ws.inspectorTerminal {
        c.model.inspectorVisible = true
        c.showInspectorTab(.terminal)
        c.root.layoutSubtreeIfNeeded()
        w.makeFirstResponder(inspector)
        let third = c.newTab(b.parent, after: b.parent, select: false)!
        let kept = w.firstResponder === inspector
        c.closePane(third)
        r.check("焦點在 Inspector 終端機時，背景開關 tab 都不搶走", kept && w.firstResponder === inspector)
        c.closeInspectorTerminal(inspector, restoringFocus: true)
    } else {
        r.check("佈置：Inspector 終端機開得起來", false)
    }

    c.setTabBarWithOneTab(false)
    let bare = b.parent.view.tabStrip == nil
    let fifth = c.newTab(b.parent, after: b.parent, select: false)!
    let added = b.parent.view.tabStrip != nil
    c.closePane(fifth)
    r.check("設定成單一 tab 不顯示 tab 列：背景開第二個 tab 時出現，關掉時消失", bare && added && b.parent.view.tabStrip == nil,
            "\(bare) \(added)")
    c.setTabBarWithOneTab(true)

    let away = c.newWorkspace(cwd: "/tmp"), there = away.panes[0]
    c.select(away)
    c.focusCurrent()
    let placed = w.firstResponder === there.surface
    let made = b.ask(.tab(b.parent), "new-tab", ["background": true])
    let behind = c.pane(id: made["pane"] as? String ?? "")
    r.check("使用者在別的 workspace 時，父 tab 背景開 tab：選取與焦點都不變", placed && behind.map(isHidden) == true
            && behind?.workspace === b.ws && c.model.selected === away && w.firstResponder === there.surface, "\(made)")
    c.select(away)
    c.focusCurrent()
    let gone = b.ask(.tab(b.parent), "close", ["pane": behind?.id ?? "", "force": true])
    r.check("…關 tab 也不變", gone["closed"] as? Bool == true && c.model.selected === away && w.firstResponder === there.surface, "\(gone)")
    c.select(b.ws)
    r.check("…切回來：父 tab 顯示，tab 列只剩它", isShown(b.parent) && b.ws.root.find(b.parent)?.strip.items.map(\.id) == [b.parent.id])
    c.closeWorkspace(away)
    c.focusCurrent()

    let shown = c.newTab(b.parent, after: b.parent, select: true)!
    c.closePane(shown)
    r.check("關掉顯示中的 tab 維持原行為：換鄰居顯示並取得焦點", isShown(b.parent) && w.firstResponder === b.parent.surface)
}

// @feature: worker-tab.feature
// @scenario: 已完成的互動式 Agent Worker tab 與已回到閒置 shell 的 Worker tab 可免強制安全關閉並回傳 session 資訊
@MainActor
func checkWorkerSplitClose(_ b: WorkerBench) async {
    let c = b.c, r = b.r, w = c.window!
    r.section = "worker tabs: close a split"
    func splitWorker() async -> Pane {
        let p = await b.adopt()
        c.moveTab(p, splitting: b.parent, .right)
        c.focus(b.parent)
        return p
    }
    var worker = await splitWorker()
    r.check("佈置：Worker tab 自成一格，仍屬於父 tab", b.ws.isSplit && worker.isWorker)
    _ = openFindBar(b)
    let closed = b.ask(.tab(b.parent), "close", ["pane": worker.id, "force": true])
    let editor = b.parent.view.overlay.findBar?.field.currentEditor()
    r.check("搜尋列還在編輯，游標位置不變", closed["closed"] as? Bool == true && editor != nil && w.firstResponder === editor
            && editor?.selectedRange == NSRange(location: 1, length: 0), String(describing: w.firstResponder))
    c.searchEnded(b.parent)

    worker = await splitWorker()
    let neighbor = c.newTab(worker, after: worker, select: false)!
    _ = openFindBar(b)
    let shownClosed = b.ask(.tab(b.parent), "close", ["pane": worker.id, "force": true])
    let kept = b.parent.view.overlay.findBar?.field.currentEditor()
    r.check("那一格還有別的 tab：換它顯示，搜尋列還在編輯，游標位置不變", shownClosed["closed"] as? Bool == true && isShown(neighbor)
            && kept != nil && w.firstResponder === kept && kept?.selectedRange == NSRange(location: 1, length: 0), String(describing: w.firstResponder))
    c.searchEnded(b.parent)
    c.closePane(neighbor)

    worker = await splitWorker()
    c.openInspectorTerminal(in: b.ws, command: "/bin/sh")
    c.model.inspectorVisible = true
    c.showInspectorTab(.terminal)
    c.root.layoutSubtreeIfNeeded()
    if let inspector = b.ws.inspectorTerminal {
        w.makeFirstResponder(inspector)
        _ = b.ask(.tab(b.parent), "close", ["pane": worker.id, "force": true])
        r.check("Inspector 終端機保有焦點", w.firstResponder === inspector)
        c.closeInspectorTerminal(inspector, restoringFocus: true)
    } else {
        r.check("佈置：Inspector 終端機開得起來", false)
    }

    worker = await splitWorker()
    let answer = addAnswerField(b)
    _ = b.ask(.tab(b.parent), "close", ["pane": worker.id, "force": true])
    r.check("正在回答待確認問答：保有焦點，游標位置不變", w.firstResponder === answer && answer.selectedRange == NSRange(location: 1, length: 0))
    answer.removeFromSuperview()

    worker = await splitWorker()
    c.focus(worker)
    c.closePane(worker)
    r.check("關掉自己正在用的那一格：維持原行為，焦點到鄰格", w.firstResponder === b.parent.surface)
}
