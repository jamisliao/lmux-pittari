// @feature: inspector-ask-panel.feature

import Foundation
import AppKit
import GhosttyKit
import SwiftUI
import WebKit
import LmuxHooks
@testable import LmuxNotificationBar
@testable import LmuxUI

@MainActor
func runInspectorAsk() async -> Int32 {
    let r = Report()
    r.section = "inspector-ask"
    let ctrl = makeController()

    await runAskSpecTests(r)
    await runAskSessionStoreTests(r)
    await runAskRefLoaderTests(r)
    await runAskContextBuilderTests(r, ctrl: ctrl)
    await runAskControlTests(r, ctrl: ctrl)
    await runAskCliTests(r, ctrl: ctrl)
    await runAskAttentionTests(r, ctrl: ctrl)
    runAskMarkdownParserTests(r)
    await runInspectorTabAndSyncTests(r, ctrl: ctrl)
    runInspectorAskCardsTests(r, ctrl: ctrl)
    await runMermaidPreviewTests(r)
    await runInspectorAskViewTests(r, ctrl: ctrl)
    await runAskFocusAndShortcutTests(r, ctrl: ctrl)
    await runFullInspectorAskE2ETests(r, ctrl: ctrl)

    print("inspector-ask summary: \(r.passed) passed, \(r.failed) failed")
    return r.failed == 0 ? 0 : 1
}

@MainActor
private func runMermaidPreviewTests(_ report: Report) async {
    let resource = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../Resources/Mermaid/mermaid.min.js").standardizedFileURL
    let renderer = MermaidPreviewRenderer(scriptURL: resource)
    let source = "flowchart LR\nA[Start] --> B[Done]"
    let flow = await renderer.png(for: source, dark: false)
    let cached = await renderer.png(for: source, dark: false)
    let sequence = await renderer.png(for: "sequenceDiagram\nAlice->>Bob: Hello", dark: true)
    let bad = await renderer.png(for: "not a diagram", dark: false)
    report.check("offline Mermaid renders flowcharts and sequence diagrams as PNG, caches and rejects invalid input",
                 flow.flatMap(NSImage.init(data:))?.isValid == true
                    && flow == cached && sequence.flatMap(NSImage.init(data:))?.isValid == true && bad == nil,
                 "flow=\(flow?.count ?? 0) sequence=\(sequence?.count ?? 0)")

    var captured: [String] = []
    let page = MarkdownHTML.page("```mermaid\n" + source + "\n```", title: "mermaid") {
        captured.append($0)
        return URL(string: "lmux-preview:///test.md?lmux-mermaid=diagram")
    }
    report.check("Markdown Mermaid requests a lazy raster and preserves CSP and copyable source",
                 captured.count == 1 && captured.first?.contains(source) == true
                    && page.contains("loading=\"lazy\"") && page.contains("lmux-mermaid=diagram")
                    && page.contains("default-src 'none'") && page.contains("<details>")
                    && page.contains("A[Start] --&gt; B[Done]"))

    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("mermaid-preview-\(UUID().uuidString)")
    let file = directory.appendingPathComponent("flow.md")
    defer { try? FileManager.default.removeItem(at: directory) }
    do {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try ("```mermaid\n" + source + "\n```").write(to: file, atomically: true, encoding: .utf8)
    } catch {
        report.check("Mermaid Markdown fixture is available", false, error.localizedDescription)
        return
    }
    let preview = PreviewView(fileURL: file)
    defer { preview.close() }
    preview.schemeHandler?.mermaidRenderer = renderer
    preview.frame = NSRect(x: 0, y: 0, width: 460, height: 480)
    preview.layoutSubtreeIfNeeded()
    var rasterWidth = 0
    var rasterState = ""
    for _ in 0..<120 {
        let probe = try? await preview.webView.evaluateJavaScript("""
            (() => {
                const image = document.querySelector('figure img');
                if (!image) return { width: 0, state: location.protocol + ' ' + document.readyState + ' ' + document.body?.innerText };
                // A detached test view has no visible viewport for native lazy loading.
                image.loading = 'eager';
                return { width: image.naturalWidth, state: image.complete ? 'complete' : 'loading' };
            })()
            """) as? [String: Any]
        rasterWidth = probe?["width"] as? Int ?? 0
        rasterState = probe?["state"] as? String ?? ""
        if rasterWidth > 0 { break }
        await sleepMs(35)
    }
    report.check("Markdown preview displays the Mermaid PNG through its document-scoped scheme", rasterWidth > 0,
                 "width=\(rasterWidth) state=\(rasterState)")
}

@MainActor
private func runAskSpecTests(_ r: Report) async {
    let longIntro = "這是一段超過二十五個字的前情提要說明，用來確認嚴格模式檢核能夠通過。"
    let longDetail = "這是一段超過二十個字的詳細背景說明文字。"

    // 1. Shorthand string options & recommended suffix stripping
    let rawShorthand: [String: Any] = [
        "title": "  架構\u{202E}確認\u{0007}  ",
        "eyebrow": "決策\u{200F}點",
        "intro": longIntro,
        "questions": [
            [
                "id": "q1",
                "header": "選型",
                "question": "請選擇儲存引擎",
                "detail": longDetail,
                "options": ["方案 A (Recommended)", "方案 B（推薦）", "方案 C"],
                "refs": ["src/App.swift:1-10"],
                "gitDiff": ["src/App.swift"]
            ]
        ]
    ]
    do {
        let spec = try AskSpec.parse(jsonObject: rawShorthand)
        r.check("AskSpec parses shorthand options and strips recommended markers",
                spec.questions.count == 1
                && spec.questions[0].options.count == 3
                && spec.questions[0].options[0].label == "方案 A"
                && spec.questions[0].options[0].recommended
                && spec.questions[0].options[1].label == "方案 B"
                && spec.questions[0].options[1].recommended
                && spec.questions[0].options[2].label == "方案 C"
                && !spec.questions[0].options[2].recommended)
        r.check("AskSpec sanitizes unsafe BiDi and control scalars while preserving multiline intro/detail",
                spec.title == "架構確認" && spec.eyebrow == "決策點")
    } catch {
        r.check("AskSpec parses valid shorthand spec", false, "\(error)")
    }

    // 2. Multiline detail preserves newlines while stripping BiDi
    let multilineObj: [String: Any] = [
        "intro": "第一行\n第二行與更多說明文字補足二十五個字的長度需求。",
        "questions": [
            [
                "id": "qm",
                "question": "是否繼續？",
                "detail": "說明第一行\u{202E}\n- 清單項目補充至少二十個字元",
                "options": ["繼續 (Recommended)", "取消"]
            ]
        ]
    ]
    if let ms = try? AskSpec.parse(jsonObject: multilineObj) {
        r.check("AskSpec preserves newlines in intro/detail while stripping unsafe scalars",
                ms.intro.contains("\n") && ms.questions[0].detail.contains("\n") && !ms.questions[0].detail.contains("\u{202E}"))
    } else {
        r.check("AskSpec multiline spec parse succeeds", false)
    }

    // 3. Strict validation rejections
    func expectsError(_ name: String, _ obj: [String: Any], lenient: Bool = false) {
        do {
            _ = try AskSpec.parse(jsonObject: obj, lenient: lenient)
            r.check(name, false, "expected error but succeeded")
        } catch is AskSpecError {
            r.check(name, true)
        } catch {
            r.check(name, false, "unexpected error \(error)")
        }
    }

    expectsError("AskSpec strict rejects short intro (<25 chars)", [
        "intro": "太短",
        "questions": [["id": "q1", "question": "問題", "detail": longDetail, "options": ["A", "B"]]]
    ])

    expectsError("AskSpec strict rejects short detail (<20 chars) when options present", [
        "intro": longIntro,
        "questions": [["id": "q1", "question": "問題", "detail": "太短", "options": ["A", "B"]]]
    ])

    expectsError("AskSpec rejects duplicate question ids", [
        "intro": longIntro,
        "questions": [
            ["id": "dup", "question": "Q1", "detail": longDetail, "options": ["A", "B"]],
            ["id": "dup", "question": "Q2", "detail": longDetail, "options": ["C", "D"]]
        ]
    ])

    expectsError("AskSpec rejects duplicate normalized option labels", [
        "intro": longIntro,
        "questions": [
            ["id": "q1", "question": "Q1", "detail": longDetail, "options": ["方案 A (Recommended)", "方案 A"]]
        ]
    ])

    expectsError("AskSpec rejects 0 questions", [
        "intro": longIntro,
        "questions": []
    ])

    let thirteen = (1...13).map { i in
        ["id": "q\(i)", "question": "題目 \(i)", "allowFreeText": true] as [String: Any]
    }
    expectsError("AskSpec rejects >12 questions", [
        "intro": longIntro,
        "questions": thirteen
    ])

    let nineRefs = (1...9).map { "f\($0).swift" }
    expectsError("AskSpec rejects >8 refs per question without silent truncation", [
        "intro": longIntro,
        "questions": [["id": "q1", "question": "Q1", "allowFreeText": true, "refs": nineRefs]]
    ])

    expectsError("AskSpec rejects >8 gitDiff per question without silent truncation", [
        "intro": longIntro,
        "questions": [["id": "q1", "question": "Q1", "allowFreeText": true, "gitDiff": nineRefs]]
    ])

    // 4. Lenient mode allows short intro and empty detail, still requires non-empty intro & question
    do {
        let lSpec = try AskSpec.parse(jsonObject: [
            "intro": "簡短確認",
            "questions": [["id": "ql", "question": "同意嗎？", "detail": "", "options": ["好"]]]
        ], lenient: true)
        r.check("AskSpec lenient allows short intro and empty detail",
                lSpec.lenient && lSpec.intro == "簡短確認" && lSpec.questions[0].detail.isEmpty)
    } catch {
        r.check("AskSpec lenient parses short intro", false, "\(error)")
    }
    expectsError("AskSpec lenient still rejects empty question", [
        "intro": "ok",
        "questions": [["id": "q1", "question": "   ", "allowFreeText": true]]
    ], lenient: true)

    // 5. AskAnswer serialization guarantees fixed keys
    let ans = AskAnswer(id: "q1", header: "", question: "Q1", selected: ["方案 A"], freeText: "")
    let json = ans.toJSONObject()
    r.check("AskAnswer.toJSONObject outputs header and freeText keys even when empty",
            (json["id"] as? String) == "q1"
            && (json["header"] as? String) == ""
            && (json["freeText"] as? String) == ""
            && (json["selected"] as? [String]) == ["方案 A"])
}

@MainActor
private func runAskSessionStoreTests(_ r: Report) async {
    let paneA = UUID().uuidString
    let paneB = UUID().uuidString
    func makeSpec(id: String = "q1", allowFreeText: Bool = false) -> AskSpec {
        AskSpec(
            title: "確認",
            eyebrow: "",
            intro: "請確認這組設定選項的細節與影響範圍。",
            questions: [
                AskQuestion(id: id, question: "請選一個", detail: "", allowFreeText: allowFreeText,
                            options: [AskOption(label: "A"), AskOption(label: "B")])
            ],
            lenient: true
        )
    }

    var now = Date(timeIntervalSince1970: 1_000_000)
    let store = AskSessionStore(now: { now })

    // 1. Per-pane FIFO preserves active session draft when second arrives
    guard let s1 = try? store.create(spec: makeSpec(id: "q1"), paneID: paneA, createdInsidePane: true),
          let s2 = try? store.create(spec: makeSpec(id: "q2"), paneID: paneA, createdInsidePane: true) else {
        r.check("AskSessionStore creates queued sessions", false)
        return
    }
    s1.draftSelected["q1"] = ["A"]
    r.check("AskSessionStore per-pane FIFO keeps s1 active with draft while s2 waits",
            store.activeSession(for: paneA)?.id == s1.id
            && store.pendingCount(for: paneA) == 2
            && s1.draftSelected["q1"] == ["A"])

    // 2. Unanswered question blocks submit and exposes firstUnansweredQuestionID
    s1.draftSelected["q1"] = []
    r.check("AskSessionStore blocks submit when unanswered and identifies question",
            !s1.isAllAnswered && s1.firstUnansweredQuestionID == "q1" && !store.submit(sessionID: s1.id))

    // 3. Submit without waiter stores in cache; attachWaiter later delivers & pops cache
    s1.draftSelected["q1"] = ["B"]
    r.check("AskSessionStore submit succeeds when answered even before waiter attaches",
            s1.isAllAnswered && s1.answeredCount == 1 && store.submit(sessionID: s1.id))
    r.check("AskSessionStore advances FIFO to s2 after s1 submits",
            store.activeSession(for: paneA)?.id == s2.id && store.pendingCount(for: paneA) == 1)

    var deliveredOutcome: AskWaitOutcome?
    let cancel1 = store.attachWaiter(sessionID: s1.id) { outcome in
        deliveredOutcome = outcome
    }
    r.check("AskSessionStore cached outcome delivered immediately and cleared afterwards",
            cancel1 == nil
            && deliveredOutcome?.status == "submitted"
            && deliveredOutcome?.answers.first?.selected == ["B"]
            && deliveredOutcome?.answers.first?.freeText == "")
    var secondAttempt: AskWaitOutcome?
    _ = store.attachWaiter(sessionID: s1.id) { secondAttempt = $0 }
    r.check("AskSessionStore cached outcome consumed once (second lookup sees nil/notFound)",
            secondAttempt?.status == "not_found")

    // 4. Supersede old waiter cleanly; detach does not destroy form
    var oldOutcome: AskWaitOutcome?
    var newOutcome: AskWaitOutcome?
    let detachOld = store.attachWaiter(sessionID: s2.id) { oldOutcome = $0 }
    let detachNew = store.attachWaiter(sessionID: s2.id) { newOutcome = $0 }
    r.check("AskSessionStore supersedes earlier waiter with superseded error",
            oldOutcome?.status == "superseded" && newOutcome == nil && store.activeSession(for: paneA)?.id == s2.id)
    detachOld?()
    detachNew?()
    r.check("AskSessionStore detaching waiter keeps pending form alive",
            store.activeSession(for: paneA)?.id == s2.id)

    // 5. Cancel delivers cancelled with non-empty note
    var cancelOutcome: AskWaitOutcome?
    _ = store.attachWaiter(sessionID: s2.id) { cancelOutcome = $0 }
    store.cancel(sessionID: s2.id)
    r.check("AskSessionStore cancel delivers cancelled outcome with note",
            cancelOutcome?.status == "cancelled"
            && !(cancelOutcome?.note ?? "").isEmpty
            && store.pendingCount(for: paneA) == 0)

    // 6. markPaneClosed & markAllLost notify active waiters
    if let s3 = try? store.create(spec: makeSpec(id: "q3"), paneID: paneB, createdInsidePane: false),
       let s4 = try? store.create(spec: makeSpec(id: "q4"), paneID: paneA, createdInsidePane: true) {
        var o3: AskWaitOutcome?
        var o4: AskWaitOutcome?
        _ = store.attachWaiter(sessionID: s3.id) { o3 = $0 }
        _ = store.attachWaiter(sessionID: s4.id) { o4 = $0 }
        store.markPaneClosed(paneB)
        r.check("AskSessionStore markPaneClosed ends only that pane's sessions with lost+note",
                o3?.status == "lost" && !(o3?.note ?? "").isEmpty && o4 == nil && store.pendingCount(for: paneA) == 1)
        store.markAllLost()
        r.check("AskSessionStore markAllLost clears remaining sessions with lost+note",
                o4?.status == "lost" && !(o4?.note ?? "").isEmpty && store.totalPendingCount == 0)
    }

    // 7. Outcome cache TTL (10m) & LRU cap (32)
    for i in 1...34 {
        let sid = "cache-\(i)"
        if let s = try? store.create(spec: makeSpec(id: "qc", allowFreeText: true), paneID: paneA, createdInsidePane: true, sessionID: sid) {
            s.draftFreeText["qc"] = "note \(i)"
            _ = store.submit(sessionID: sid)
        }
    }
    var evictedOutcome: AskWaitOutcome?
    _ = store.attachWaiter(sessionID: "cache-1") { evictedOutcome = $0 }
    r.check("AskSessionStore evicts oldest cached outcome beyond 32 entries",
            evictedOutcome?.status == "not_found")
    now.addTimeInterval(AskSessionStore.cacheTTL + 1)
    var expiredOutcome: AskWaitOutcome?
    _ = store.attachWaiter(sessionID: "cache-34") { expiredOutcome = $0 }
    r.check("AskSessionStore expires cached outcome after 10 minutes",
            expiredOutcome?.status == "not_found")

    // 8. Per-pane cap (16) and global cap (64) fail closed
    var createdOnA = 0
    for _ in 0..<20 {
        if (try? store.create(spec: makeSpec(), paneID: paneA, createdInsidePane: true)) != nil {
            createdOnA += 1
        }
    }
    r.check("AskSessionStore caps per-pane pending at 16", createdOnA == AskSessionStore.maxPendingPerPane)
    var globalTotal = store.totalPendingCount
    for idx in 0..<6 {
        let p = UUID().uuidString
        for _ in 0..<16 {
            if (try? store.create(spec: makeSpec(), paneID: p, createdInsidePane: true)) != nil {
                globalTotal += 1
            } else if idx >= 3 {
                break
            }
        }
    }
    r.check("AskSessionStore caps global pending at 64",
            store.totalPendingCount == AskSessionStore.maxPendingGlobal)
    store.markAllLost()
}

// @scenario: 本機檔案與 Git 引用越界、指向危險／二進位檔案或新倉庫未追蹤檔時安全處理
@MainActor
private func runAskRefLoaderTests(_ r: Report) async {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("ask-refs-\(UUID().uuidString)")
    let repoDir = root.appendingPathComponent("repo")
    let srcDir = repoDir.appendingPathComponent("src")
    let outsideDir = root.appendingPathComponent("outside")
    try? fm.createDirectory(at: srcDir, withIntermediateDirectories: true)
    try? fm.createDirectory(at: outsideDir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }

    // 1. Valid file ref with range, >120 line truncation, and colon filename
    try? "line1\nline2\nline3\nline4\nline5\n".write(
        to: srcDir.appendingPathComponent("App.swift"), atomically: true, encoding: .utf8
    )
    let rangeRes = AskRefLoader.loadFileRef("src/App.swift:2-4", baseDir: repoDir.path, repoRoot: repoDir.path)
    r.check("AskRefLoader loads valid line range 2-4",
            rangeRes.errorMessage == nil && rangeRes.lines == ["line2", "line3", "line4"] && !rangeRes.truncated)

    let manyLines = (1...150).map { "row \($0)" }.joined(separator: "\n")
    try? manyLines.write(to: srcDir.appendingPathComponent("Long.swift"), atomically: true, encoding: .utf8)
    let longRes = AskRefLoader.loadFileRef("src/Long.swift:1-140", baseDir: repoDir.path, repoRoot: repoDir.path)
    r.check("AskRefLoader caps output at 120 lines and marks truncated",
            longRes.errorMessage == nil && longRes.lines.count == 120 && longRes.truncated)

    try? "colon-a\ncolon-b\n".write(
        to: srcDir.appendingPathComponent("a:b.swift"), atomically: true, encoding: .utf8
    )
    let colonRes = AskRefLoader.loadFileRef("src/a:b.swift:2-2", baseDir: repoDir.path, repoRoot: repoDir.path)
    r.check("AskRefLoader handles colon in filename with trailing line range",
            colonRes.errorMessage == nil && colonRes.lines == ["colon-b"])

    // 2. Security boundary rejections
    let secretURL = outsideDir.appendingPathComponent("secret.txt")
    try? "TOP_SECRET".write(to: secretURL, atomically: true, encoding: .utf8)
    let symlinkURL = repoDir.appendingPathComponent("escape.txt")
    try? fm.createSymbolicLink(at: symlinkURL, withDestinationURL: secretURL)

    r.check("AskRefLoader rejects ../ traversal",
            AskRefLoader.loadFileRef("../outside/secret.txt", baseDir: repoDir.path, repoRoot: repoDir.path).errorMessage != nil)
    r.check("AskRefLoader rejects symlink escaping repo",
            AskRefLoader.loadFileRef("escape.txt", baseDir: repoDir.path, repoRoot: repoDir.path).errorMessage != nil)
    r.check("AskRefLoader rejects directory (S_IFDIR)",
            AskRefLoader.loadFileRef("src", baseDir: repoDir.path, repoRoot: repoDir.path).errorMessage != nil)

    let fifoPath = repoDir.appendingPathComponent("pipe.fifo").path
    if mkfifo(fifoPath, 0o600) == 0 {
        r.check("AskRefLoader rejects FIFO non-regular file without blocking",
                AskRefLoader.loadFileRef("pipe.fifo", baseDir: repoDir.path, repoRoot: repoDir.path).errorMessage != nil)
    }

    let bigData = Data(repeating: 0x41, count: 513 * 1024)
    try? bigData.write(to: repoDir.appendingPathComponent("huge.txt"))
    r.check("AskRefLoader rejects >512 KB file",
            AskRefLoader.loadFileRef("huge.txt", baseDir: repoDir.path, repoRoot: repoDir.path).errorMessage != nil)

    var nulUTF8 = Data("hello".utf8)
    nulUTF8.append(0x00)
    nulUTF8.append(contentsOf: "world".utf8)
    try? nulUTF8.write(to: repoDir.appendingPathComponent("bin.dat"))
    r.check("AskRefLoader rejects UTF-8 data containing NUL byte",
            AskRefLoader.loadFileRef("bin.dat", baseDir: repoDir.path, repoRoot: repoDir.path).errorMessage != nil)

    r.check("AskRefLoader rejects file:// scheme and nil baseDir",
            AskRefLoader.loadFileRef("file:///etc/passwd", baseDir: repoDir.path, repoRoot: repoDir.path).errorMessage != nil
            && AskRefLoader.loadFileRef("src/App.swift", baseDir: nil, repoRoot: nil).errorMessage != nil)

    // 3. Git diff hardening, filter isolation, and unborn HEAD untracked file
    let gitRepo = root.appendingPathComponent("gitrepo")
    try? fm.createDirectory(at: gitRepo, withIntermediateDirectories: true)
    func runCmd(_ args: [String], cwd: URL) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = args
        p.currentDirectoryURL = cwd
        try? p.run()
        p.waitUntilExit()
    }
    runCmd(["init"], cwd: gitRepo)
    let filterSentinel = root.appendingPathComponent("filter-executed")
    runCmd(["config", "filter.evil.clean", "touch \(filterSentinel.path)"], cwd: gitRepo)
    try? "*.swift filter=evil\n".write(to: gitRepo.appendingPathComponent(".gitattributes"), atomically: true, encoding: .utf8)
    try? "let x = 1\nlet y = 2\n".write(to: gitRepo.appendingPathComponent("NewFile.swift"), atomically: true, encoding: .utf8)
    try? nulUTF8.write(to: gitRepo.appendingPathComponent("BinaryNew.bin"))

    let flagRes = await AskRefLoader.loadGitDiff("--output=/tmp/pwned", cwd: gitRepo.path)
    let travRes = await AskRefLoader.loadGitDiff("../outside/secret.txt", cwd: gitRepo.path)
    let absRes = await AskRefLoader.loadGitDiff("/etc/passwd", cwd: gitRepo.path)
    let ctrlRes = await AskRefLoader.loadGitDiff("New\u{202E}File.swift", cwd: gitRepo.path)
    r.check("AskRefLoader.loadGitDiff rejects flag injection, traversal, absolute path, and unsafe scalars",
            flagRes.errorMessage != nil && travRes.errorMessage != nil && absRes.errorMessage != nil && ctrlRes.errorMessage != nil)

    let untrackedRes = await AskRefLoader.loadGitDiff("NewFile.swift", cwd: gitRepo.path)
    r.check("AskRefLoader.loadGitDiff reads untracked plaintext file in unborn HEAD repo without executing git filters",
            untrackedRes.errorMessage == nil
            && !untrackedRes.lines.isEmpty
            && untrackedRes.lines.first?.kind == .added
            && !fm.fileExists(atPath: filterSentinel.path))

    let nulDiffRes = await AskRefLoader.loadGitDiff("BinaryNew.bin", cwd: gitRepo.path)
    r.check("GitDiffService.readUntrackedLines & AskRefLoader reject untracked NUL binary file",
            nulDiffRes.errorMessage != nil && nulDiffRes.lines.isEmpty)

    // Committed unchanged tracked file must report "No changes" (never all-added via untracked fallback)
    let cleanRepo = root.appendingPathComponent("cleanrepo")
    try? fm.createDirectory(at: cleanRepo, withIntermediateDirectories: true)
    let trackedURL = cleanRepo.appendingPathComponent("Committed.swift")
    try? "let stable = true\n".write(to: trackedURL, atomically: true, encoding: .utf8)
    _ = await runProcess("/usr/bin/git", ["-C", cleanRepo.path, "init"])
    _ = await runProcess("/usr/bin/git", ["-C", cleanRepo.path, "config", "user.name", "Test"])
    _ = await runProcess("/usr/bin/git", ["-C", cleanRepo.path, "config", "user.email", "t@example.com"])
    _ = await runProcess("/usr/bin/git", ["-C", cleanRepo.path, "add", "Committed.swift"])
    _ = await runProcess("/usr/bin/git", ["-C", cleanRepo.path, "-c", "commit.gpgsign=false", "commit", "-m", "track Committed.swift"])
    let unchangedRes = await AskRefLoader.loadGitDiff("Committed.swift", cwd: cleanRepo.path)
    r.check("AskRefLoader.loadGitDiff reports no changes for unmodified tracked file instead of all-added",
            unchangedRes.errorMessage != nil && unchangedRes.lines.isEmpty,
            "err=\(String(describing: unchangedRes.errorMessage)) lines=\(unchangedRes.lines.count)")

    // 4. PreviewTarget preserves extensionless Makefile exclusion while reading UTF-8 Makefile safely via AskRefLoader
    let mkURL = gitRepo.appendingPathComponent("Makefile")
    try? "all:\n\techo ok\n".write(to: mkURL, atomically: true, encoding: .utf8)
    let mkRef = AskRefLoader.loadFileRef("Makefile:1-2", baseDir: gitRepo.path, repoRoot: gitRepo.path)
    r.check("PreviewTarget keeps Makefile unpreviewable while AskRefLoader reads UTF-8 Makefile snippets safely",
            PreviewTarget.kind(mkURL) == nil
            && PreviewTarget.kind(URL(fileURLWithPath: "/tmp/doc.md")) == .markdown
            && PreviewTarget.kind(URL(fileURLWithPath: "/tmp/notes.txt")) == .text
            && mkRef.errorMessage == nil
            && mkRef.lines == ["all:", "\techo ok"])

    // 5. F2: Intermediate directory symlink swap is blocked by component traversal & approvedRoot preview loading
    let swapDir = repoDir.appendingPathComponent("swapsub")
    try? fm.createDirectory(at: swapDir, withIntermediateDirectories: true)
    let swapFile = swapDir.appendingPathComponent("note.md")
    try? "# Inside\nline2\n".write(to: swapFile, atomically: true, encoding: .utf8)
    let loadedSwapRef = AskRefLoader.loadFileRef("swapsub/note.md", baseDir: repoDir.path, repoRoot: repoDir.path)
    try? fm.removeItem(at: swapDir)
    try? fm.createSymbolicLink(at: swapDir, withDestinationURL: outsideDir)
    try? "# Outside Secret\n".write(to: outsideDir.appendingPathComponent("note.md"), atomically: true, encoding: .utf8)
    let blockedAfterSwap = AskRefLoader.loadFileRef("swapsub/note.md", baseDir: repoDir.path, repoRoot: repoDir.path)
    let previewRespAfterSwap = PreviewSchemeHandler.response(
        for: loadedSwapRef.resolvedURL ?? swapFile,
        mainDocument: true,
        approvedRoot: loadedSwapRef.approvedRoot
    )
    r.check("AskRefLoader and PreviewSchemeHandler block intermediate directory symlink swap outside approvedRoot",
            loadedSwapRef.errorMessage == nil
            && loadedSwapRef.approvedRoot != nil
            && blockedAfterSwap.errorMessage != nil
            && previewRespAfterSwap == nil,
            "loadedErr=\(String(describing: loadedSwapRef.errorMessage)) swapErr=\(String(describing: blockedAfterSwap.errorMessage)) resp=\(previewRespAfterSwap != nil)")

    let approvedDir = root.appendingPathComponent("approved-preview")
    let movedDir = root.appendingPathComponent("moved-preview")
    try? fm.createDirectory(at: approvedDir, withIntermediateDirectories: true)
    let approvedFile = approvedDir.appendingPathComponent("note.md")
    try? "# Approved content".write(to: approvedFile, atomically: true, encoding: .utf8)
    let approvedRef = AskRefLoader.loadFileRef("note.md", baseDir: approvedDir.path, repoRoot: nil)
    try? fm.moveItem(at: approvedDir, to: movedDir)
    try? fm.createSymbolicLink(at: approvedDir, withDestinationURL: outsideDir)
    let reboundPreview = PreviewSchemeHandler.response(
        for: approvedRef.resolvedURL ?? approvedFile, mainDocument: true, approvedRoot: approvedRef.approvedRoot
    )
    r.check("a saved preview approval cannot be rebound to a replacement root",
            approvedRef.errorMessage == nil && approvedRef.approvedRoot != nil && reboundPreview == nil)

    // 6. F6 & F12: Mode-only diff does not synthesize additions; bracketed tracked path uses literal pathspec
    let modeBracketRepo = root.appendingPathComponent("mode-bracket")
    try? fm.createDirectory(at: modeBracketRepo.appendingPathComponent("dir"), withIntermediateDirectories: true)
    let scriptFile = modeBracketRepo.appendingPathComponent("script.sh")
    let bracketFile = modeBracketRepo.appendingPathComponent("dir/[id].swift")
    let neighborFile = modeBracketRepo.appendingPathComponent("dir/i.swift")
    let quotedPaths = [#"dir/file" with space.txt"#, #"dir/file\with-backslash.txt"#]
    for path in quotedPaths {
        try? "original\n".write(to: modeBracketRepo.appendingPathComponent(path), atomically: true, encoding: .utf8)
    }
    try? "#!/bin/sh\necho line1\necho line2\n".write(to: scriptFile, atomically: true, encoding: .utf8)
    try? "let bracket = 1\n".write(to: bracketFile, atomically: true, encoding: .utf8)
    try? "let neighbor = 1\n".write(to: neighborFile, atomically: true, encoding: .utf8)
    _ = await runProcess("/usr/bin/git", ["-C", modeBracketRepo.path, "init"])
    _ = await runProcess("/usr/bin/git", ["-C", modeBracketRepo.path, "config", "user.name", "Test"])
    _ = await runProcess("/usr/bin/git", ["-C", modeBracketRepo.path, "config", "user.email", "t@example.com"])
    _ = await runProcess("/usr/bin/git", ["-C", modeBracketRepo.path, "add", "."])
    _ = await runProcess("/usr/bin/git", ["-C", modeBracketRepo.path, "-c", "commit.gpgsign=false", "commit", "-m", "init"])
    try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptFile.path)
    try? "let neighbor = 2\n".write(to: neighborFile, atomically: true, encoding: .utf8)

    let modeOnlyRes = await AskRefLoader.loadGitDiff("script.sh", cwd: modeBracketRepo.path)
    let cleanBracketRes = await AskRefLoader.loadGitDiff("dir/[id].swift", cwd: modeBracketRepo.path)
    try? "let bracket = 2\n".write(to: bracketFile, atomically: true, encoding: .utf8)
    let dirtyBracketRes = await AskRefLoader.loadGitDiff("dir/[id].swift", cwd: modeBracketRepo.path)
    r.check("AskRefLoader handles mode-only diff without synthesizing additions and resolves literal bracketed pathspecs",
            modeOnlyRes.errorMessage == nil
            && !modeOnlyRes.lines.contains(where: { $0.kind == .added })
            && modeOnlyRes.lines.contains(where: { $0.kind == .hunkHeader && $0.text.contains("mode change:") })
            && cleanBracketRes.errorMessage != nil
            && dirtyBracketRes.errorMessage == nil
            && dirtyBracketRes.lines.contains(where: { $0.kind == .added && $0.text == "+let bracket = 2" })
            && !dirtyBracketRes.lines.contains(where: { $0.text.contains("neighbor") }),
            "modeLines=\(modeOnlyRes.lines.map(\.text)) cleanBracketErr=\(String(describing: cleanBracketRes.errorMessage)) dirtyBracket=\(dirtyBracketRes.lines.map(\.text))")

    for path in quotedPaths {
        try? "updated\n".write(to: modeBracketRepo.appendingPathComponent(path), atomically: true, encoding: .utf8)
    }
    let quotedDiffs = await AskRefLoader.loadGitDiffs(quotedPaths, cwd: modeBracketRepo.path)
    r.check("AskRefLoader maps Git-quoted patch paths to the literal filenames",
            quotedDiffs.map(\.relativePath) == quotedPaths
            && quotedDiffs.allSatisfy {
                $0.errorMessage == nil && $0.lines.contains { $0.kind == .added && $0.text == "+updated" }
            })

    // 7. F7: Batch loading 96 gitDiff paths succeeds cleanly without per-file metadata/diff fanout
    let batchRepo = root.appendingPathComponent("batch-96")
    try? fm.createDirectory(at: batchRepo, withIntermediateDirectories: true)
    _ = await runProcess("/usr/bin/git", ["-C", batchRepo.path, "init"])
    _ = await runProcess("/usr/bin/git", ["-C", batchRepo.path, "config", "user.name", "Test"])
    _ = await runProcess("/usr/bin/git", ["-C", batchRepo.path, "config", "user.email", "t@example.com"])
    var batchPaths: [String] = []
    for idx in 0..<96 {
        let name = String(format: "file_%03d.txt", idx)
        batchPaths.append(name)
        try? "v1-\(idx)\n".write(to: batchRepo.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }
    _ = await runProcess("/usr/bin/git", ["-C", batchRepo.path, "add", "."])
    _ = await runProcess("/usr/bin/git", ["-C", batchRepo.path, "-c", "commit.gpgsign=false", "commit", "-m", "init"])
    for idx in 0..<96 {
        let name = batchPaths[idx]
        try? "v2-\(idx)\n".write(to: batchRepo.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }
    let batchResults = await AskRefLoader.loadGitDiffs(batchPaths, cwd: batchRepo.path)
    let allBatchOK = batchResults.count == 96 && batchResults.enumerated().allSatisfy { idx, item in
        item.errorMessage == nil && item.lines.contains(where: { $0.kind == .added && $0.text == "+v2-\(idx)" })
    }
    r.check("AskRefLoader.loadGitDiffs batches 96 diff references accurately", allBatchOK, "count=\(batchResults.count)")
}

// @scenario: 從 Claude 與 Codex 對話紀錄本機抽取 Session 上下文補充
// @scenario: 對話紀錄缺少、含損毀行或合成佔位訊息時安全降級產生上下文補充
@MainActor
private func runAskContextBuilderTests(_ r: Report, ctrl: LmuxController) async {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("ask-ctx-\(UUID().uuidString)")
    try? fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }

    func gitCmd(_ args: [String], cwd: URL) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = args
        p.currentDirectoryURL = cwd
        try? p.run()
        p.waitUntilExit()
    }

    // Repo A (global active snapshot) vs Repo B (background pane)
    let repoA = root.appendingPathComponent("repoA")
    let repoB = root.appendingPathComponent("repoB")
    let plainDir = root.appendingPathComponent("plain")
    try? fm.createDirectory(at: repoA, withIntermediateDirectories: true)
    try? fm.createDirectory(at: repoB, withIntermediateDirectories: true)
    try? fm.createDirectory(at: plainDir, withIntermediateDirectories: true)
    gitCmd(["init", "-b", "branch-a"], cwd: repoA)
    gitCmd(["init", "-b", "branch-b"], cwd: repoB)
    try? "b1\n".write(to: repoB.appendingPathComponent("b.swift"), atomically: true, encoding: .utf8)
    try? "b2\n".write(to: repoB.appendingPathComponent("c.swift"), atomically: true, encoding: .utf8)

    let cache = TranscriptCache()
    let ws1 = ctrl.model.workspaces.first!
    let ws2 = ctrl.newWorkspace()
    let ws3 = ctrl.newWorkspace()
    defer {
        ctrl.closeWorkspace(ws3)
        ctrl.closeWorkspace(ws2)
    }

    // 1. Claude transcript + ToolCallStream + per-cwd git isolation (even with foreign activeGitSnapshot)
    let claudeJSONL = root.appendingPathComponent("claude.jsonl")
    let claudeLines = [
        #"{"type":"custom-title","customTitle":"修補驗證"}"#,
        #"{"type":"user","uuid":"u1","parentUuid":null,"turnOrigin":"human","message":{"role":"user","content":"實作登入重試"}}"#,
        #"{"type":"assistant","uuid":"a1","parentUuid":"u1","message":{"id":"m1","role":"assistant","model":"claude-opus-5-5","content":[{"type":"tool_use","id":"t1","name":"Edit","input":{"file_path":"/repo/Auth.swift"}},{"type":"text","text":"完成第一版。"}]}}"#,
        #"{"type":"user","uuid":"u2","parentUuid":"a1","turnOrigin":"human","message":{"role":"user","content":"要加退避嗎？"}}"#,
        #"{"type":"assistant","uuid":"a2","parentUuid":"u2","message":{"id":"m2","role":"assistant","model":"claude-opus-5-5","content":[{"type":"text","text":"建議指數退避。"}]}}"#
    ]
    try? (claudeLines.joined(separator: "\n") + "\n").write(to: claudeJSONL, atomically: true, encoding: .utf8)

    let paneClaude = ws1.focusedPane!
    if let startEv = try? HookEvent(paneID: paneClaude.id, payload: [
        "hook_event_name": "SessionStart",
        "session_id": "ask-ctx-s1"
    ]) {
        ctrl.handleHook(startEv)
    }
    for i in 1...7 {
        if let ev = try? HookEvent(paneID: paneClaude.id, payload: [
            "hook_event_name": "PreToolUse",
            "session_id": "ask-ctx-s1",
            "tool_name": "Bash",
            "tool_input": ["command": "cmd-\(i)"],
            "tool_use_id": "tool-\(i)"
        ]) {
            ctrl.handleHook(ev)
        }
    }
    paneClaude.cwd = repoB.path
    paneClaude.transcriptPath = claudeJSONL.path
    let foreignSnapshot = GitDiffSnapshot(cwd: repoA.path, repoRoot: repoA.path, isGitRepo: true, branch: "branch-a", files: [])
    let ctxClaude = await AskContextBuilder.build(for: paneClaude, transcripts: cache, activeGitSnapshot: foreignSnapshot)
    r.check("AskContextBuilder builds Claude summary with recent 5 tools and isolates Repo B git state from foreign activeGitSnapshot",
            ctxClaude.sessionTitle == "修補驗證"
            && ctxClaude.initialGoal == "實作登入重試"
            && ctxClaude.touchedFiles == ["/repo/Auth.swift"]
            && ctxClaude.recentTools.count == 5
            && ctxClaude.recentTools.last?.contains("cmd-7") == true
            && ctxClaude.gitBranch == "branch-b"
            && ctxClaude.gitChangedCount == 2)

    // 2. Codex rollout with $CODEX_HOME/session_index.jsonl title lookup
    let codexHome = root.appendingPathComponent("codex-home")
    let dayDir = codexHome.appendingPathComponent("sessions/2026/11/24")
    try? fm.createDirectory(at: dayDir, withIntermediateDirectories: true)
    try? "{\"id\":\"codex-1\",\"thread_name\":\"Codex 索引標題\",\"updated_at\":\"2026-11-24T00:00:00Z\"}\n"
        .write(to: codexHome.appendingPathComponent("session_index.jsonl"), atomically: true, encoding: .utf8)
    let rolloutURL = dayDir.appendingPathComponent("rollout-test.jsonl")
    let codexLines = [
        #"{"timestamp":"2026-11-24T01:00:00Z","type":"session_meta","payload":{"id":"codex-1","cwd":"/repo"}}"#,
        #"{"timestamp":"2026-11-24T01:00:02Z","type":"event_msg","payload":{"type":"user_message","message":"檢查 Codex rollout 解析"}}"#,
        #"{"timestamp":"2026-11-24T01:00:03Z","type":"response_item","payload":{"type":"custom_tool_call","name":"apply_patch","input":"*** Begin Patch\n*** Update File: /repo/Codex.swift\n@@\n*** End Patch"}}"#,
        #"{"timestamp":"2026-11-24T01:00:04Z","type":"event_msg","payload":{"type":"agent_message","message":"已檢查完畢。"}}"#
    ]
    try? (codexLines.joined(separator: "\n") + "\n").write(to: rolloutURL, atomically: true, encoding: .utf8)

    let paneCodex = ws2.focusedPane!
    paneCodex.cwd = plainDir.path
    paneCodex.transcriptPath = rolloutURL.path
    let ctxCodex = await AskContextBuilder.build(for: paneCodex, transcripts: cache, activeGitSnapshot: foreignSnapshot)
    r.check("AskContextBuilder builds Codex summary including session_index title and handles non-git cwd",
            ctxCodex.sessionTitle == "Codex 索引標題"
            && ctxCodex.initialGoal == "檢查 Codex rollout 解析"
            && ctxCodex.touchedFiles == ["/repo/Codex.swift"]
            && ctxCodex.gitBranch == nil
            && ctxCodex.gitChangedCount == 0)

    // 3. Missing transcript degrades safely without crashing
    let panePlain = ws3.focusedPane!
    panePlain.cwd = plainDir.path
    let ctxPlain = await AskContextBuilder.build(for: panePlain, transcripts: cache, activeGitSnapshot: nil)
    r.check("AskContextBuilder degrades gracefully when transcriptPath is missing in non-git directory",
            ctxPlain.isEmpty)
}

@MainActor
private func runAskControlTests(_ r: Report, ctrl: LmuxController) async {
    let suiteName = "ask-control-test-\(UUID().uuidString)"
    let origDefaults = ctrl.defaults
    let testDefaults = UserDefaults(suiteName: suiteName)!
    ctrl.defaults = testDefaults
    let origExternalAtLaunch = ctrl.allowExternalSendAtLaunch
    ctrl.allowExternalSendAtLaunch = false
    defer {
        ctrl.defaults = origDefaults
        ctrl.allowExternalSendAtLaunch = origExternalAtLaunch
        ctrl.askStore.markAllLost()
        testDefaults.removePersistentDomain(forName: suiteName)
    }

    let wsA = ctrl.model.workspaces.first!
    let paneA = wsA.focusedPane!
    let wsB = ctrl.newWorkspace()
    let paneB = wsB.focusedPane!
    let previewURL = FileManager.default.temporaryDirectory.appendingPathComponent("ask-preview-\(UUID().uuidString).md")
    try? "# preview\n".write(to: previewURL, atomically: true, encoding: .utf8)
    let previewPane = ctrl.newPreviewTab(previewURL, after: paneB)
    defer {
        ctrl.closeWorkspace(wsB)
        try? FileManager.default.removeItem(at: previewURL)
    }

    guard let tokenA = ctrl.token(for: paneA), let tokenB = ctrl.token(for: paneB) else {
        r.check("Controller mints pane tokens for panes", false)
        return
    }

    let validSpec: [String: Any] = [
        "title": "控制通道測試",
        "intro": "這是一段超過二十五個字的控制通道提問說明內容，驗證遠端權限與隔離檢查。",
        "questions": [[
            "id": "q1",
            "question": "確認選項？",
            "detail": "這是一段肯定超過二十個字的詳細選項說明文字內容。",
            "options": ["同意 (Recommended)", "拒絕"]
        ]]
    ]

    // 1. Valid LMUX_PANE_NONCE create + 32-char hex sessionId + ask-wait submit round-trip
    let createRes = ctrl.handleControl(["cmd": "ask-create", "token": tokenA, "spec": validSpec])
    let sid = createRes["sessionId"] as? String ?? ""
    let isHex32 = sid.count == 32 && sid.unicodeScalars.allSatisfy { CharacterSet(charactersIn: "0123456789abcdef").contains($0) }
    r.check("ask-create with valid pane token returns ok and 32-char hex sessionId",
            (createRes["ok"] as? Bool) == true && isHex32 && (createRes["pane"] as? String) == paneA.id,
            "\(createRes)")

    var waitReply: [String: Any]?
    let cancelWait = ctrl.startAskWait(["cmd": "ask-wait", "sessionId": sid, "token": tokenA]) { waitReply = $0 }
    ctrl.askStore.session(id: sid)?.draftSelected["q1"] = ["同意"]
    _ = ctrl.askStore.submit(sessionID: sid)
    cancelWait()
    r.check("ask-wait receives submitted answer for pane session",
            (waitReply?["ok"] as? Bool) == true
            && (waitReply?["status"] as? String) == "submitted"
            && ((waitReply?["answers"] as? [[String: Any]])?.first?["selected"] as? [String]) == ["同意"])

    // 2. Reject forged tokens, preview tab target, cross-pane without setting, external without setting
    let forgedCreate = ctrl.handleControl(["cmd": "ask-create", "token": "forged-token", "spec": validSpec])
    let crossDeniedCreate = ctrl.handleControl(["cmd": "ask-create", "token": tokenA, "pane": paneB.id, "spec": validSpec])
    let extDeniedCreate = ctrl.handleControl(["cmd": "ask-create", "pane": paneA.id, "spec": validSpec])
    let previewDeniedCreate = ctrl.handleControl(["cmd": "ask-create", "token": tokenB, "pane": previewPane?.id ?? "none", "spec": validSpec])
    r.check("ask-create rejects forged token, unauthorized cross-pane, disabled external send, and preview tab",
            (forgedCreate["ok"] as? Bool) == false
            && (crossDeniedCreate["ok"] as? Bool) == false
            && (extDeniedCreate["ok"] as? Bool) == false
            && (previewDeniedCreate["ok"] as? Bool) == false)

    // 3. Create pane-originated session on paneA, verify isolation
    let paneCreate2 = ctrl.handleControl(["cmd": "ask-create", "token": tokenA, "spec": validSpec])
    let sid2 = paneCreate2["sessionId"] as? String ?? ""

    // 3a. External caller CANNOT wait for pane-originated session even with BOTH allowExternalSend & allowCrossPaneSend true!
    testDefaults.set(true, forKey: "allowExternalSend")
    testDefaults.set(true, forKey: "allowCrossPaneSend")
    var extStealReply: [String: Any]?
    _ = ctrl.startAskWait(["cmd": "ask-wait", "sessionId": sid2]) { extStealReply = $0 }
    var forgedWaitReply: [String: Any]?
    _ = ctrl.startAskWait(["cmd": "ask-wait", "sessionId": sid2, "token": "bad"]) { forgedWaitReply = $0 }
    var missingWaitReply: [String: Any]?
    _ = ctrl.startAskWait(["cmd": "ask-wait", "sessionId": String(repeating: "0", count: 32), "token": tokenA]) { missingWaitReply = $0 }

    r.check("external caller never allowed on pane-originated ask-wait even when allowCrossPaneSend & allowExternalSend enabled",
            (extStealReply?["ok"] as? Bool) == false && (forgedWaitReply?["ok"] as? Bool) == false)
    r.check("unknown and unauthorized ask-wait return consistent non-leaking error",
            (extStealReply?["error"] as? String) == (missingWaitReply?["error"] as? String))

    // 3b. Cross-pane WITH valid tokenB succeeds ONLY when allowCrossPaneSend == true
    var crossWaitReply: [String: Any]?
    let cancelCross = ctrl.startAskWait(["cmd": "ask-wait", "sessionId": sid2, "token": tokenB]) { crossWaitReply = $0 }
    ctrl.askStore.session(id: sid2)?.draftSelected["q1"] = ["拒絕"]
    _ = ctrl.askStore.submit(sessionID: sid2)
    cancelCross()
    r.check("allowCrossPaneSend allows ask-wait from another pane holding a valid pane token",
            (crossWaitReply?["ok"] as? Bool) == true && (crossWaitReply?["status"] as? String) == "submitted")

    // 3c. Process inside a pane without LMUX_PANE_NONCE CANNOT spoof target pane B via peerPID even when allowExternalSend == true
    let cli = paths.binDir!.appendingPathComponent("lmux").path
    let spoofDir = FileManager.default.temporaryDirectory.appendingPathComponent("ask-spoof-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: spoofDir, withIntermediateDirectories: true)
    let spoofSpec = spoofDir.appendingPathComponent("spec.json")
    let spoofErr = spoofDir.appendingPathComponent("err.txt")
    let spoofRC = spoofDir.appendingPathComponent("rc.txt")
    let spoofScript = spoofDir.appendingPathComponent("spoof.sh")
    if let data = try? JSONSerialization.data(withJSONObject: validSpec) {
        try? data.write(to: spoofSpec)
    }
    let scriptBody = """
    #!/bin/sh
    env -u LMUX_PANE_NONCE -u LMUX_PANE_TOKEN LMUX_CONTROL_SOCKET='\(ctrl.paths.controlSocket)' '\(cli)' ask --spec '\(spoofSpec.path)' --pane '\(paneB.id)' --timeout 2 > /dev/null 2> '\(spoofErr.path)'
    printf '%d' $? > '\(spoofRC.path)'
    exec sleep 100000
    """
    try? scriptBody.write(to: spoofScript, atomically: true, encoding: .utf8)
    chmod(spoofScript.path, 0o755)
    let wsSpoof = ctrl.newWorkspace(select: false, program: spoofScript.path)
    defer {
        ctrl.closeWorkspace(wsSpoof)
        try? FileManager.default.removeItem(at: spoofDir)
    }
    var spoofDone = false
    for _ in 0..<150 {
        if FileManager.default.fileExists(atPath: spoofRC.path) {
            spoofDone = true
            break
        }
        await sleepMs(20)
    }
    let spoofRCVal = (try? String(contentsOf: spoofRC, encoding: .utf8)) ?? ""
    let spoofErrVal = (try? String(contentsOf: spoofErr, encoding: .utf8)) ?? ""
    r.check("process inside pane without token cannot spoof target pane B via peerPID even when allowExternalSend is enabled",
            spoofDone && spoofRCVal == "1" && spoofErrVal.contains("cannot target another pane"),
            "done=\(spoofDone) rc=\(spoofRCVal) err=\(spoofErrVal)")

    // 3d. Positive external-create + external-wait when allowExternalSend == true
    let extCreate = ctrl.handleControl(["cmd": "ask-create", "pane": paneB.id, "spec": validSpec])
    let extSid = extCreate["sessionId"] as? String ?? ""
    var extWait: [String: Any]?
    let cancelExt = ctrl.startAskWait(["cmd": "ask-wait", "sessionId": extSid, "ack": true]) { extWait = $0 }
    ctrl.askStore.session(id: extSid)?.draftSelected["q1"] = ["同意"]
    _ = ctrl.askStore.submit(sessionID: extSid)
    cancelExt()
    r.check("allowExternalSend allows external create and external wait for external session",
            (extCreate["ok"] as? Bool) == true && (extWait?["status"] as? String) == "submitted")

    let pendingExternal = ctrl.handleControl(["cmd": "ask-create", "pane": paneB.id, "spec": validSpec])
    let pendingExternalID = pendingExternal["sessionId"] as? String ?? ""
    let ownerToken = ctrl.token(for: paneB) ?? ""
    let cachedExternal = ctrl.askStore.cachedOutcomeMeta(sessionID: extSid)
    testDefaults.set(false, forKey: "allowExternalSend")
    var revokedWait: [String: Any]?
    let cancelRevokedWait = ctrl.startAskWait(["sessionId": pendingExternalID, "token": ownerToken]) { revokedWait = $0 }
    cancelRevokedWait()
    let revokedAck = ctrl.handleControl(["cmd": "ask-ack", "sessionId": extSid, "token": ownerToken])
    testDefaults.set(true, forKey: "allowExternalSend")
    let allowedAck = ctrl.handleControl(["cmd": "ask-ack", "sessionId": extSid, "token": ownerToken])
    ctrl.askStore.cancel(sessionID: pendingExternalID)
    r.check("external permission revocation denies pane-token wait and cached acknowledgement",
            cachedExternal?.createdInsidePane == false && !pendingExternalID.isEmpty && !ownerToken.isEmpty
            && revokedWait?["ok"] as? Bool == false && revokedAck["ok"] as? Bool == false
            && allowedAck["ok"] as? Bool == true)

    // 4. ControlServer.stop() delivers {"ok":true,"gone":true} over Unix socket for ask-wait
    let sockPath = FileManager.default.temporaryDirectory
        .appendingPathComponent("ask-srv-\(UUID().uuidString.prefix(8)).sock").path
    defer { try? FileManager.default.removeItem(atPath: sockPath) }
    var waitRegistered = false
    let srv = ControlServer(path: sockPath) { ctrl.handleControl($0) }
    srv.handleAskWait = { req, reply in
        waitRegistered = true
        return ctrl.startAskWait(req, reply: reply)
    }
    try? srv.start()
    let extPaneReq = ctrl.handleControl(["cmd": "ask-create", "pane": paneA.id, "spec": validSpec])
    let liveSid = extPaneReq["sessionId"] as? String ?? ""
    if let fd = ControlServer.connect(sockPath) {
        let msg = Array("{\"cmd\":\"ask-wait\",\"sessionId\":\"\(liveSid)\"}\n".utf8)
        _ = msg.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
        for _ in 0..<50 where !waitRegistered {
            await sleepMs(10)
        }
        srv.stop()
        let line: String = await Task.detached {
            var tv = timeval(tv_sec: 2, tv_usec: 0)
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
            var buf = [UInt8](repeating: 0, count: 512)
            let n = Darwin.read(fd, &buf, buf.count)
            Darwin.close(fd)
            return n > 0 ? String(decoding: buf[0..<n], as: UTF8.self) : ""
        }.value
        r.check("ControlServer.stop sends gone:true to connected ask-wait client", line.contains("\"gone\":true"))
    } else {
        r.check("ControlServer test socket connects", false)
        srv.stop()
    }

    // 5. F3: Outcome retained in bounded cache when requireAck=true until client acks (survives disconnect race)
    let raceCreate = ctrl.handleControl(["cmd": "ask-create", "token": tokenA, "spec": validSpec])
    let raceSid = raceCreate["sessionId"] as? String ?? ""
    var raceFirstDelivered: [String: Any]?
    let cancelRace = ctrl.startAskWait(["cmd": "ask-wait", "sessionId": raceSid, "token": tokenA, "ack": true]) {
        raceFirstDelivered = $0
    }
    _ = cancelRace
    ctrl.askStore.session(id: raceSid)?.draftSelected["q1"] = ["同意"]
    _ = ctrl.askStore.submit(sessionID: raceSid)
    var raceReclaimed: [String: Any]?
    _ = ctrl.startAskWait(["cmd": "ask-wait", "sessionId": raceSid, "token": tokenA, "ack": true]) {
        raceReclaimed = $0
    }
    let unauthAck = ctrl.handleAskAck(["cmd": "ask-ack", "sessionId": raceSid])
    let authAck = ctrl.handleAskAck(["cmd": "ask-ack", "sessionId": raceSid, "token": tokenA])
    var afterAckReply: [String: Any]?
    _ = ctrl.startAskWait(["cmd": "ask-wait", "sessionId": raceSid, "token": tokenA, "ack": true]) {
        afterAckReply = $0
    }
    r.check("ask-wait with ack=true retains outcome across unacknowledged disconnect and retires on authorized ask-ack",
            (raceFirstDelivered?["status"] as? String) == "submitted"
            && (raceReclaimed?["status"] as? String) == "submitted"
            && (unauthAck["ok"] as? Bool) == false
            && (authAck["ok"] as? Bool) == true
            && (afterAckReply?["ok"] as? Bool) == false,
            "reclaim=\(String(describing: raceReclaimed)) unauthAck=\(unauthAck) authAck=\(authAck) afterAck=\(String(describing: afterAckReply))")

    // 6. F4: Synchronous shutdown drain delivers status:lost to ask-wait client before socket closes
    let shutdownSock = FileManager.default.temporaryDirectory
        .appendingPathComponent("ask-shut-\(UUID().uuidString.prefix(8)).sock").path
    defer { try? FileManager.default.removeItem(atPath: shutdownSock) }
    var shutWaitRegistered = false
    let shutSrv = ControlServer(path: shutdownSock) { ctrl.handleControl($0) }
    shutSrv.handleAskWait = { req, reply in
        shutWaitRegistered = true
        return ctrl.startAskWait(req, reply: reply)
    }
    try? shutSrv.start()
    let shutCreate = ctrl.handleControl(["cmd": "ask-create", "token": tokenA, "spec": validSpec])
    let shutSid = shutCreate["sessionId"] as? String ?? ""
    if let sfd = ControlServer.connect(shutdownSock) {
        let msg = Array("{\"cmd\":\"ask-wait\",\"sessionId\":\"\(shutSid)\",\"token\":\"\(tokenA)\"}\n".utf8)
        _ = msg.withUnsafeBytes { Darwin.write(sfd, $0.baseAddress, $0.count) }
        for _ in 0..<50 where !shutWaitRegistered {
            await sleepMs(10)
        }
        shutSrv.prepareForShutdown()
        ctrl.askStore.markAllLost()
        shutSrv.stop()
        let shutLine: String = await Task.detached {
            var tv = timeval(tv_sec: 2, tv_usec: 0)
            setsockopt(sfd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
            var buf = [UInt8](repeating: 0, count: 512)
            let n = Darwin.read(sfd, &buf, buf.count)
            Darwin.close(sfd)
            return n > 0 ? String(decoding: buf[0..<n], as: UTF8.self) : ""
        }.value
        r.check("synchronous shutdown drain delivers status:lost JSON to ask-wait client",
                shutLine.contains("\"status\":\"lost\""),
                "line=\(shutLine)")
    } else {
        r.check("shutdown drain test socket connects", false)
        shutSrv.stop()
    }
}

// @scenario: 提問等待逾時時保留表單，後續透過授權的 wait 領取結果
// @scenario: 使用者取消、來源 tab 關閉、規格不合法或跨分頁未授權呼叫時妥善處理
@MainActor
private func runAskCliTests(_ r: Report, ctrl: LmuxController) async {
    let cli = paths.binDir!.appendingPathComponent("lmux").path
    let ws = ctrl.model.workspaces.first!
    let pane = ws.focusedPane!
    guard let token = ctrl.token(for: pane) else {
        r.check("ask CLI test has pane token", false)
        return
    }
    let cliEnv: [String: String] = [
        "LMUX_CONTROL_SOCKET": ctrl.paths.controlSocket,
        "LMUX_STATE_DIR": ctrl.paths.stateDir.path,
        "LMUX_PANE_NONCE": token
    ]

    let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("ask-cli-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    defer {
        try? FileManager.default.removeItem(at: tmpDir)
        ctrl.askStore.markAllLost()
    }

    // 1. Large (>16KB) --spec file to test looped connectAndSend + --timeout pending + --wait resume
    let paddingDetail = String(repeating: "說明文字", count: 1500) // ~18 KB UTF-8
    let largeSpecObj: [String: Any] = [
        "title": "大型規格寫入與逾時測試",
        "intro": "這是一段超過二十五個字的前情提要，用來測試大型規格與逾時續等。",
        "questions": [[
            "id": "q_large",
            "question": "請確認大型規格",
            "detail": paddingDetail,
            "options": ["確定 (Recommended)", "取消"]
        ]]
    ]
    let largeSpecFile = tmpDir.appendingPathComponent("large-spec.json")
    if let data = try? JSONSerialization.data(withJSONObject: largeSpecObj) {
        try? data.write(to: largeSpecFile)
    }

    let timeoutRes = await runProcess(
        cli,
        ["ask", "--spec", largeSpecFile.path, "--timeout", "0.2"],
        env: cliEnv
    )
    let timeoutJSON = (timeoutRes.out.data(using: .utf8)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    let pendingSID = timeoutJSON?["sessionId"] as? String ?? ""
    r.check("lmux ask --timeout prints pending status, sessionId, and resume cmd with exit 0 while keeping form",
            timeoutRes.status == 0
            && (timeoutJSON?["status"] as? String) == "pending"
            && !pendingSID.isEmpty
            && (timeoutJSON?["resume"] as? String) == "lmux ask --wait \(pendingSID)"
            && ctrl.askStore.pendingCount(for: pane.id) == 1,
            "exit=\(timeoutRes.status) out=\(timeoutRes.out) err=\(timeoutRes.err)")

    // Now answer in UI and reclaim via `lmux ask --wait <sessionId>`
    if let session = ctrl.askStore.session(id: pendingSID) {
        session.draftSelected["q_large"] = ["確定"]
        _ = ctrl.askStore.submit(sessionID: pendingSID)
    }
    let waitRes = await runProcess(cli, ["ask", "--wait", pendingSID, "--timeout", "2"], env: cliEnv)
    let waitJSON = (waitRes.out.data(using: .utf8)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    r.check("lmux ask --wait retrieves submitted JSON without reopening duplicate form",
            waitRes.status == 0
            && (waitJSON?["status"] as? String) == "submitted"
            && ((waitJSON?["answers"] as? [[String: Any]])?.first?["selected"] as? [String]) == ["確定"]
            && ctrl.askStore.pendingCount(for: pane.id) == 0,
            "exit=\(waitRes.status) out=\(waitRes.out) err=\(waitRes.err)")

    // 2. --spec - (stdin) + live cancel -> status cancelled with note, exit 0
    let shortSpecObj: [String: Any] = [
        "intro": "短確認說明",
        "questions": [["id": "q_stdin", "question": "確定取消嗎？", "allowFreeText": true]]
    ]
    let stdinData = (try? JSONSerialization.data(withJSONObject: shortSpecObj)) ?? Data()
    let cancelTask = Task { @MainActor in
        for _ in 0..<50 {
            if let s = ctrl.askStore.activeSession(for: pane.id) {
                ctrl.askStore.cancel(sessionID: s.id)
                return
            }
            await sleepMs(20)
        }
    }
    let stdinRes = await runProcess(cli, ["ask", "--spec", "-", "--lenient", "--timeout", "3"], env: cliEnv, stdin: stdinData)
    _ = await cancelTask.value
    let stdinJSON = (stdinRes.out.data(using: .utf8)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    r.check("lmux ask --spec - --lenient handles stdin and receives cancelled status with note",
            stdinRes.status == 0
            && (stdinJSON?["status"] as? String) == "cancelled"
            && !((stdinJSON?["note"] as? String) ?? "").isEmpty,
            "exit=\(stdinRes.status) out=\(stdinRes.out) err=\(stdinRes.err)")

    // 3. gone:true from isolated server translates to status: lost + note, exit 0
    let goneSock = tmpDir.appendingPathComponent("gone.sock").path
    var goneWaitRegistered = false
    let goneSrv = ControlServer(path: goneSock) { _ in ["ok": true, "sessionId": "00112233445566778899aabbccddeeff", "pane": pane.id] }
    goneSrv.handleAskWait = { _, _ in
        goneWaitRegistered = true
        return {}
    }
    try? goneSrv.start()
    let stopTask = Task { @MainActor in
        for _ in 0..<150 where !goneWaitRegistered {
            await sleepMs(10)
        }
        goneSrv.stop()
    }
    let goneEnv = ["LMUX_CONTROL_SOCKET": goneSock, "LMUX_PANE_NONCE": token]
    let goneRes = await runProcess(cli, ["ask", "--wait", "00112233445566778899aabbccddeeff", "--timeout", "3"], env: goneEnv)
    _ = await stopTask.value
    let goneJSON = (goneRes.out.data(using: .utf8)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    r.check("lmux ask translates gone:true into status:lost JSON with note and exit 0",
            goneWaitRegistered && goneRes.status == 0
            && (goneJSON?["status"] as? String) == "lost"
            && !((goneJSON?["note"] as? String) ?? "").isEmpty,
            "registered=\(goneWaitRegistered) exit=\(goneRes.status) out=\(goneRes.out) err=\(goneRes.err)")

    // 4. Invalid spec / JSON / >1MB / non-regular file -> exit 1; bad flags / NaN / <=0 timeout -> exit 2
    let badSpecFile = tmpDir.appendingPathComponent("bad-spec.json")
    try? "{corrupt json".write(to: badSpecFile, atomically: true, encoding: .utf8)
    let oversizedSpec = tmpDir.appendingPathComponent("oversized-spec.json")
    try? Data(repeating: 0x20, count: (1 << 20) + 16).write(to: oversizedSpec)
    let dirSpecRes = await runProcess(cli, ["ask", "--spec", tmpDir.path], env: cliEnv)
    let oversizedRes = await runProcess(cli, ["ask", "--spec", oversizedSpec.path], env: cliEnv)
    let badSpecRes = await runProcess(cli, ["ask", "--spec", badSpecFile.path], env: cliEnv)
    let negTimeout = await runProcess(cli, ["ask", "--wait", "abc", "--timeout", "-1"], env: cliEnv)
    let nanTimeout = await runProcess(cli, ["ask", "--wait", "abc", "--timeout", "NaN"], env: cliEnv)
    let badFlag = await runProcess(cli, ["ask", "--bogus"], env: cliEnv)
    r.check("lmux ask exits 1 on malformed, oversized (>1MB), or non-regular spec and 2 on invalid timeout or unknown flags",
            badSpecRes.status == 1 && !badSpecRes.err.isEmpty
            && oversizedRes.status == 1 && !oversizedRes.err.isEmpty
            && dirSpecRes.status == 1 && !dirSpecRes.err.isEmpty
            && negTimeout.status == 2 && nanTimeout.status == 2 && badFlag.status == 2)
}

@MainActor
private func runAskAttentionTests(_ r: Report, ctrl: LmuxController) async {
    let wsA = ctrl.model.workspaces.first!
    let wsB = ctrl.newWorkspace()
    let paneB = wsB.focusedPane!
    ctrl.select(wsA)

    defer {
        ctrl.askStore.markAllLost()
        if ctrl.model.workspaces.contains(where: { $0.id == wsB.id }) {
            ctrl.closeWorkspace(wsB)
        }
    }

    guard let tokenB = ctrl.token(for: paneB) else {
        r.check("attention test has paneB token", false)
        return
    }

    // Put background workspace B into `.running` state
    if let startEv = try? HookEvent(paneID: paneB.id, payload: ["hook_event_name": "SessionStart", "session_id": "bg-attn"]),
       let promptEv = try? HookEvent(paneID: paneB.id, payload: ["hook_event_name": "UserPromptSubmit", "session_id": "bg-attn", "prompt": "run"]) {
        ctrl.handleHook(startEv)
        ctrl.handleHook(promptEv)
    }

    // Attach an `lmux wait` waiter on paneB for `needs-you` BEFORE creating the ask session
    var waitReply: [String: Any]?
    let cancelWait = ctrl.startWait(["cmd": "wait", "target": paneB.id, "until": "needs-you"]) {
        waitReply = $0
    }
    defer { cancelWait() }

    let spec: [String: Any] = [
        "title": "背景確認卡片",
        "intro": "背景工作區在執行期間需要使用者確認設定策略與部署方向。",
        "questions": [[
            "id": "qb",
            "question": "是否繼續部署？",
            "detail": "這裡提供超過二十個字的補充背景描述內容。",
            "options": ["繼續", "暫停"]
        ]]
    ]
    let notifBefore = ctrl.model.notifications.count
    let res = ctrl.handleControl(["cmd": "ask-create", "token": tokenB, "spec": spec])
    let sid = res["sessionId"] as? String ?? ""
    await sleepMs(40)

    let isNeedsInputDisplay: Bool = {
        if case .needsInput = paneB.display { return true }
        return false
    }()
    r.check("background ask keeps foreground wsA selected and overrides .running with .needsInput",
            ctrl.model.selectedID == wsA.id
            && paneB.hasPendingAsk
            && paneB.needsInput
            && isNeedsInputDisplay)
    r.check("lmux wait --until needs-you wakes up when ask session arrives",
            (waitReply?["ok"] as? Bool) == true && (waitReply?["state"] as? String) == "needs input",
            "\(String(describing: waitReply))")
    r.check("background ask records unread notification card",
            ctrl.model.notifications.count > notifBefore
            && ctrl.model.notifications.first?.paneID == paneB.id
            && ctrl.model.notifications.first?.kind == "needsInput"
            && ctrl.model.notifications.first?.read == false)

    // Typing into terminal MUST NOT clear hasPendingAsk
    ctrl.userTyped(paneB)
    r.check("userTyped does not clear hasPendingAsk", paneB.hasPendingAsk && paneB.needsInput)

    // Closing background pane ends ask session with lost
    var lostOutcome: [String: Any]?
    _ = ctrl.startAskWait(["cmd": "ask-wait", "sessionId": sid, "token": tokenB]) { lostOutcome = $0 }
    ctrl.closeWorkspace(wsB)
    r.check("closing source pane marks pending ask session lost",
            (lostOutcome?["status"] as? String) == "lost")
}

@MainActor
private func runAskMarkdownParserTests(_ r: Report) {
    let md = """
    ## 架構調整

    第一段說明文字。

    第二段說明文字。

    - 項目一
    * 項目二
    1. 第一步
    2. 第二步

    > 注意相容性

    ```swift
    let x = 1
    ```

    ```diff
    @@ -1,2 +1,2 @@
    -oldLine()
    +newLine()
    ```
    """
    let blocks = AskMarkdownParser.parse(md)
    let hasHeading = blocks.contains(.heading(level: 2, text: "架構調整"))
    let paraCount = blocks.filter { if case .paragraph = $0 { return true }; return false }.count
    let bulletCount = blocks.filter { if case .bulletItem = $0 { return true }; return false }.count
    let numCount = blocks.filter { if case .numberedItem = $0 { return true }; return false }.count
    let hasQuote = blocks.contains(.blockquote("注意相容性"))
    let hasCode = blocks.contains(.codeBlock(language: "swift", code: "let x = 1"))
    let diffLines: [GitDiffLine] = blocks.compactMap { if case .diffBlock(let l) = $0 { return l }; return nil }.first ?? []

    r.check("AskMarkdownParser parses headings, separate paragraphs, bullets, numbered items, quotes, code, and diff blocks",
            hasHeading && paraCount == 2 && bulletCount == 2 && numCount == 2 && hasQuote && hasCode
            && diffLines.contains { $0.kind == .hunkHeader }
            && diffLines.contains { $0.kind == .removed }
            && diffLines.contains { $0.kind == .added })

    // Unclosed fence & empty input degrade safely
    let unclosed = AskMarkdownParser.parse("```python\nprint('hi')")
    r.check("AskMarkdownParser degrades safely on unclosed fence and empty string",
            unclosed == [.codeBlock(language: "python", code: "print('hi')")]
            && AskMarkdownParser.parse("").isEmpty
            && AskMarkdownParser.parse("   \n  ").isEmpty)
}

@MainActor
private func runInspectorTabAndSyncTests(_ r: Report, ctrl: LmuxController) async {
    let ws1 = ctrl.model.workspaces.first!
    let pane1 = ws1.focusedPane!
    let wsC = ctrl.newWorkspace()
    let paneC = wsC.focusedPane!
    ctrl.select(ws1)

    let origVisible = ctrl.model.inspectorVisible
    let origTab = ctrl.model.inspectorTab
    defer {
        ctrl.askStore.markAllLost()
        ctrl.closeWorkspace(wsC)
        ctrl.select(ws1)
        ctrl.model.inspectorVisible = origVisible
        ctrl.model.inspectorTab = origTab
        ctrl.model.lastNonAskInspectorTab = .preview
        ctrl.model.inspectorAutoOpenedByAsk = false
    }

    // 1. Dynamic tabs helper & compact label thresholds
    r.check("RightInspectorView hides .ask tab when focused pane has no ask and includes .documents",
            RightInspectorView<EmptyView, EmptyView, EmptyView, EmptyView>.visibleTabs(hasAsk: false) == [.preview, .documents, .digest, .trace, .terminal]
            && RightInspectorView<EmptyView, EmptyView, EmptyView, EmptyView>.visibleTabs(hasAsk: true) == [.ask, .preview, .documents, .digest, .trace, .terminal])
    r.check("RightInspectorView uses compact labels when narrow",
            RightInspectorView<EmptyView, EmptyView, EmptyView, EmptyView>.tabLabel(.preview, compact: true) == "預覽"
            && RightInspectorView<EmptyView, EmptyView, EmptyView, EmptyView>.tabLabel(.documents, compact: true) == "文件"
            && RightInspectorView<EmptyView, EmptyView, EmptyView, EmptyView>.tabLabel(.ask, compact: true) == "待確認")
    r.check("Digest uses the workspace context label at both Inspector widths",
            RightInspectorView<EmptyView, EmptyView, EmptyView, EmptyView>.tabLabel(.digest, compact: true) == "脈絡"
            && RightInspectorView<EmptyView, EmptyView, EmptyView, EmptyView>.tabLabel(.digest, compact: false) == "脈絡摘要")

    // 2. Collapsed Inspector on .digest auto-opens on ask and restores collapsed .digest when switching/resolving
    ctrl.showInspectorTab(.digest)
    ctrl.model.inspectorVisible = false
    wsC.inspectorVisible = false
    ctrl.syncInspectorForFocusedPane()

    let specObj: [String: Any] = [
        "intro": "短確認",
        "questions": [["id": "qt", "question": "同意切換分頁測試？", "allowFreeText": true]]
    ]
    guard let tok1 = ctrl.token(for: pane1) else {
        r.check("tab sync test has pane1 token", false)
        return
    }
    let created = ctrl.handleControl(["cmd": "ask-create", "token": tok1, "lenient": true, "spec": specObj])
    let sid = created["sessionId"] as? String ?? ""

    r.check("pending ask auto-opens collapsed Inspector on .ask and remembers lastNonAskInspectorTab == .digest",
            ctrl.model.inspectorVisible
            && ctrl.model.inspectorTab == .ask
            && ctrl.model.lastNonAskInspectorTab == .digest
            && ctrl.model.inspectorAutoOpenedByAsk)

    // Snapshot while on .ask MUST NOT persist "ask"
    let snap = ctrl.snapshotLayout()
    r.check("snapshotLayout writes lastNonAskInspectorTab (.digest) instead of .ask",
            snap.inspectorTab == .digest)
    r.check("snapshotLayout saves the ask workspace as collapsed while ask holds the Inspector open",
            snap.workspaces.first { $0.id == ws1.id }?.inspectorVisible == false)

    // Decode legacy layout containing "inspectorTab": "ask" -> falls back to .preview
    let legacyAskJSON = Data("""
    {"version":1,"workspaces":[],"inspectorTab":"ask"}
    """.utf8)
    let decodedAsk = try? JSONDecoder().decode(LayoutFile.self, from: legacyAskJSON)
    r.check("LayoutFile decodes legacy inspectorTab 'ask' safely as .preview",
            decodedAsk?.inspectorTab == .preview)

    // Switch to Tab C (no ask) -> restores .digest and shows C's own collapsed state
    ctrl.select(wsC, focusing: paneC)
    r.check("selecting workspace without pending ask restores .digest and shows its own collapsed Inspector",
            !ctrl.model.inspectorVisible
            && ctrl.model.inspectorTab == .digest
            && !ctrl.model.inspectorAutoOpenedByAsk)

    // Switch back to ws1 -> auto-opens .ask again
    ctrl.select(ws1, focusing: pane1)
    r.check("returning to workspace with pending ask switches back to .ask",
            ctrl.model.inspectorVisible && ctrl.model.inspectorTab == .ask)

    // Cancel resolves ask -> restores .digest and auto-collapses
    ctrl.askStore.cancel(sessionID: sid)
    r.check("cancelling pending ask restores .digest and auto-collapses auto-opened Inspector",
            !ctrl.model.inspectorVisible && ctrl.model.inspectorTab == .digest)

    // @feature: per-workspace-inspector.feature
    // @scenario: 問答暫時展開不影響其他 workspace
    wsC.inspectorVisible = true
    let away = ctrl.handleControl(["cmd": "ask-create", "token": tok1, "lenient": true, "spec": specObj])
    let autoOpened = ctrl.model.inspectorVisible && ctrl.model.inspectorAutoOpenedByAsk
    let createdDuringAsk = ctrl.newWorkspace(select: false)
    r.check("a workspace created while ask holds the Inspector open starts collapsed",
            autoOpened && createdDuringAsk.inspectorVisible == false,
            "auto=\(autoOpened) new=\(String(describing: createdDuringAsk.inspectorVisible))")
    ctrl.closeWorkspace(createdDuringAsk)
    ctrl.select(wsC, focusing: paneC)
    ctrl.askStore.cancel(sessionID: away["sessionId"] as? String ?? "")
    let otherStaysOpen = ctrl.model.inspectorVisible
    ctrl.select(ws1, focusing: pane1)
    r.check("ask resolved from another workspace leaves that one open and collapses its own on return",
            autoOpened && otherStaysOpen && !ctrl.model.inspectorVisible && !ctrl.model.inspectorAutoOpenedByAsk,
            "auto=\(autoOpened) other=\(otherStaysOpen) visible=\(ctrl.model.inspectorVisible)")

    // 3. Previously open Inspector (.trace) switches to .ask and restores .trace WITHOUT collapsing
    ctrl.showInspectorTab(.trace)
    let created2 = ctrl.handleControl(["cmd": "ask-create", "token": tok1, "lenient": true, "spec": specObj])
    let sid2 = created2["sessionId"] as? String ?? ""
    r.check("already-open Inspector switches to .ask without setting inspectorAutoOpenedByAsk",
            ctrl.model.inspectorVisible
            && ctrl.model.inspectorTab == .ask
            && !ctrl.model.inspectorAutoOpenedByAsk
            && ctrl.model.lastNonAskInspectorTab == .trace)
    ctrl.askStore.cancel(sessionID: sid2)
    r.check("resolving ask keeps previously-open Inspector visible and returns to .trace",
            ctrl.model.inspectorVisible && ctrl.model.inspectorTab == .trace)
}

@MainActor
private func runInspectorAskCardsTests(_ r: Report, ctrl: LmuxController) {
    // 1. AskContextCardView expansion policy & empty suppression
    let nonEmptyCtx = AskSessionContext(sessionTitle: "修補驗證", initialGoal: "重構認證模組")
    r.check("AskContextCardView expands by default for lenient or short intro (<80 chars) and collapses for detailed intro",
            AskContextCardView.defaultExpanded(lenient: true, intro: String(repeating: "長", count: 120))
            && AskContextCardView.defaultExpanded(lenient: false, intro: "簡短介紹")
            && !AskContextCardView.defaultExpanded(lenient: false, intro: String(repeating: "詳", count: 90))
            && !AskContextCardView.hasVisibleContent(nil)
            && !AskContextCardView.hasVisibleContent(AskSessionContext())
            && AskContextCardView.hasVisibleContent(nonEmptyCtx))

    // 2. AskMarkdownBlocksView link safety handler blocks javascript:, .app, and schemeless URLs
    var openedTargets: [(String, ghostty_action_open_url_kind_e)] = []
    let recorder: (String, ghostty_action_open_url_kind_e, NSWindow?) -> Void = { value, kind, _ in
        openedTargets.append((value, kind))
    }
    let _: OpenURLAction.Result = AskMarkdownBlocksView.handleOpenURL(URL(string: "javascript:alert(1)")!, window: nil, opener: recorder)
    let _: OpenURLAction.Result = AskMarkdownBlocksView.handleOpenURL(URL(string: "file:///Applications/Calculator.app")!, window: nil, opener: recorder)
    let _: OpenURLAction.Result = AskMarkdownBlocksView.handleOpenURL(URL(string: "relative/path")!, window: nil, opener: recorder)
    let _: OpenURLAction.Result = AskMarkdownBlocksView.handleOpenURL(URL(string: "https://example.com/docs")!, window: nil, opener: recorder)

    r.check("AskMarkdownBlocksView blocks javascript:, .app, schemeless URLs and opens safe https URL with OSC8 kind",
            !AskMarkdownBlocksView.isAllowedURL(URL(string: "javascript:alert(1)")!)
            && !AskMarkdownBlocksView.isAllowedURL(URL(string: "file:///Applications/Calculator.app")!)
            && !AskMarkdownBlocksView.isAllowedURL(URL(string: "relative/path")!)
            && AskMarkdownBlocksView.isAllowedURL(URL(string: "https://example.com/docs")!)
            && openedTargets.count == 1
            && openedTargets[0].0 == "https://example.com/docs"
            && openedTargets[0].1 == GHOSTTY_ACTION_OPEN_URL_KIND_OSC8)

    // 3. AskRefCardView error rendering, previewable click, and unsupported file check
    var previewedURL: URL?
    let previewFile = URL(fileURLWithPath: "/tmp/example.swift")
    let binFile = URL(fileURLWithPath: "/tmp/archive.bin")
    let refOK = AskFileRefResult(id: "example.swift", raw: "example.swift:1-2", relativePath: "example.swift", resolvedURL: previewFile, startLine: 1, endLine: 2, lines: ["let a = 1", "let b = 2"])
    let refBlocked = AskFileRefResult(id: "../secret", raw: "../secret", relativePath: "../secret", errorMessage: "Path outside workspace boundary")
    let refUnpreviewable = AskFileRefResult(id: "archive.bin", raw: "archive.bin", relativePath: "archive.bin", resolvedURL: binFile, startLine: 1, endLine: 1, lines: ["abc"])

    let clickRes1 = AskRefCardView.handlePreviewTap(for: refOK) { previewedURL = $0 }
    let clickRes2 = AskRefCardView.handlePreviewTap(for: refUnpreviewable) { previewedURL = $0 }
    r.check("AskRefCardView exposes error status, opens previewable files, and rejects unsupported binary extensions with hint",
            refBlocked.errorMessage != nil
            && clickRes1 == true && previewedURL == previewFile
            && clickRes2 == false)

    // 4. AskMermaidCardView copies syntax to pasteboard without changing WorkspacePreviewCoordinator currentURL
    let prevURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("existing-preview-\(UUID().uuidString).md")
        .resolvingSymlinksInPath()
    try? "# Existing Preview\n".write(to: prevURL, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(at: prevURL) }
    ctrl.previewCoordinator.load(url: prevURL, workspaceID: ctrl.model.selected?.id ?? "w1")
    let pb = NSPasteboard(name: NSPasteboard.Name("dev.lmux.askcard.test.\(UUID().uuidString)"))
    let mermaidSrc = "flowchart LR\n  A-->B"
    AskMermaidCardView.copyMermaid(mermaidSrc, to: pb)
    r.check("AskMermaidCardView copies mermaid syntax to pasteboard without altering WorkspacePreviewCoordinator.currentURL",
            pb.string(forType: .string) == mermaidSrc
            && ctrl.previewCoordinator.currentURL == prevURL,
            "currentURL=\(String(describing: ctrl.previewCoordinator.currentURL)) expected=\(prevURL)")

    // Offscreen WebKit views would be invisible to the view-tree check in the E2E test.
    let uiSources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("LmuxUI")
    do {
        let askSources = try FileManager.default.contentsOfDirectory(at: uiSources, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" && ($0.lastPathComponent.hasPrefix("Ask")
                || $0.lastPathComponent.hasPrefix("InspectorAsk")) }
        let webKitSources = try askSources.filter {
            let source = try String(contentsOf: $0, encoding: .utf8)
            return source.split(whereSeparator: \.isNewline).contains {
                $0.trimmingCharacters(in: .whitespaces) == "import WebKit"
            }
        }
        r.check("Ask sources do not depend on WebKit, including offscreen rendering",
                !askSources.isEmpty && webKitSources.isEmpty, webKitSources.map(\.lastPathComponent).joined(separator: ", "))
    } catch {
        r.check("Ask sources are available for the offscreen WebKit check", false, String(describing: error))
    }
}

@MainActor
private func runInspectorAskViewTests(_ r: Report, ctrl: LmuxController) async {
    let ws = ctrl.model.workspaces.first!
    let pane = ws.focusedPane!
    ctrl.select(ws, focusing: pane)
    defer { ctrl.askStore.markAllLost() }

    guard let tok = ctrl.token(for: pane) else {
        r.check("InspectorAskView test has pane token", false)
        return
    }

    let specObj: [String: Any] = [
        "title": "UI 表單渲染測試",
        "eyebrow": "設計決策",
        "intro": "## 說明\n\n第一段文字。\n\n- 條目\n\n```diff\n@@ -1 +1 @@\n-a\n+b\n```",
        "questions": [
            [
                "id": "q1",
                "header": "單選",
                "question": "請擇一方案",
                "detail": "這是一段肯定超過二十個字的詳細問題背景說明文字内容。",
                "mermaid": "graph TD\nA-->B",
                "options": ["方案一 (Recommended)", "方案二"]
            ],
            [
                "id": "q2",
                "header": "複選",
                "question": "需要哪些項目？",
                "detail": "這是一段肯定超過二十個字的多選題背景說明文字內容。",
                "multiSelect": true,
                "allowFreeText": true,
                "options": ["單元測試", "整合測試"]
            ]
        ]
    ]
    let c1 = ctrl.handleControl(["cmd": "ask-create", "token": tok, "spec": specObj])
    let c2 = ctrl.handleControl(["cmd": "ask-create", "token": tok, "lenient": true, "spec": [
        "intro": "第二份排隊表單",
        "questions": [["id": "q_next", "question": "要緊接確認嗎？", "allowFreeText": true]]
    ]])
    let sid1 = c1["sessionId"] as? String ?? ""
    let sid2 = c2["sessionId"] as? String ?? ""
    guard let s1 = ctrl.askStore.session(id: sid1) else {
        r.check("InspectorAskView session created", false, "\(c1)")
        return
    }

    // 1. Static Presentation state & disabled submit while unanswered
    let pres0 = InspectorAskView.presentation(for: s1, queueCount: ctrl.askStore.pendingCount(for: pane.id))
    r.check("InspectorAskView presentation shows 1 / 2 queue and disables submit until all answered",
            pres0.queuePosition == 1
            && pres0.queueCount == 2
            && pres0.answeredCount == 0
            && pres0.totalCount == 2
            && !pres0.canSubmit
            && pres0.unansweredCount == 2)

    // 2. Host InspectorContainerView and verify ZERO WKWebView is created inside ask UI
    let host = ctrl.root.rightInspectorHost
    host.frame = NSRect(x: 0, y: 0, width: 320, height: 700)
    ctrl.model.inspectorVisible = true
    ctrl.model.inspectorTab = .ask
    host.layoutSubtreeIfNeeded()
    await sleepMs(30)

    func containsWKWebView(_ view: NSView) -> Bool {
        if view is WKWebView { return true }
        return view.subviews.contains { containsWKWebView($0) }
    }
    r.check("InspectorAskView renders pure SwiftUI with zero WKWebView instances",
            !containsWKWebView(host))

    // 3. Toggle options (single & multi) and submit/cancel updates AskSessionStore
    InspectorAskView.toggleOption("方案一", in: s1.spec.questions[0], session: s1)
    InspectorAskView.toggleOption("單元測試", in: s1.spec.questions[1], session: s1)
    InspectorAskView.toggleOption("整合測試", in: s1.spec.questions[1], session: s1)
    s1.draftFreeText["q2"] = "補充需求"

    let pres1 = InspectorAskView.presentation(for: s1, queueCount: ctrl.askStore.pendingCount(for: pane.id))
    r.check("InspectorAskView toggles single/multi options and enables submit when all answered",
            pres1.canSubmit
            && s1.draftSelected["q1"] == ["方案一"]
            && s1.draftSelected["q2"] == ["單元測試", "整合測試"])

    var waitRes: [String: Any]?
    _ = ctrl.startAskWait(["cmd": "ask-wait", "sessionId": sid1, "token": tok]) { waitRes = $0 }
    _ = ctrl.askStore.submit(sessionID: sid1)
    r.check("InspectorAskView submit advances queue to sid2 and delivers complete answers",
            (waitRes?["status"] as? String) == "submitted"
            && ctrl.askStore.activeSession(for: pane.id)?.id == sid2)

    var cancelRes: [String: Any]?
    _ = ctrl.startAskWait(["cmd": "ask-wait", "sessionId": sid2, "token": tok]) { cancelRes = $0 }
    ctrl.askStore.cancel(sessionID: sid2)
    r.check("InspectorAskView cancel updates store and delivers cancelled status",
            (cancelRes?["status"] as? String) == "cancelled"
            && ctrl.askStore.pendingCount(for: pane.id) == 0)
}

@MainActor
private func runAskFocusAndShortcutTests(_ r: Report, ctrl: LmuxController) async {
    let ws1 = ctrl.model.workspaces.first!
    let pane1 = ws1.focusedPane!
    let wsC = ctrl.newWorkspace()
    let paneC = wsC.focusedPane!
    ctrl.select(ws1, focusing: pane1)

    let win = ctrl.window!
    let origFrame = win.frame
    let origWidth = ctrl.model.inspectorWidth
    defer {
        ctrl.askStore.markAllLost()
        ctrl.closeWorkspace(wsC)
        ctrl.select(ws1, focusing: pane1)
        win.setFrame(origFrame, display: false)
        ctrl.model.inspectorWidth = origWidth
        ctrl.root.layoutSubtreeIfNeeded()
    }

    guard let tok = ctrl.token(for: pane1) else {
        r.check("shortcut test has pane1 token", false)
        return
    }

    // 1. NSText Undo/Redo/Cut and Undo Send menu validation guard
    let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 80))
    tv.allowsUndo = true
    ctrl.root.rightInspectorHost.addSubview(tv)
    defer { tv.removeFromSuperview() }

    ctrl.model.inspectorVisible = true
    ctrl.model.inspectorTab = .ask
    let _ = ctrl.handleControl(["cmd": "ask-create", "token": tok, "lenient": true, "spec": [
        "intro": "快捷鍵測試",
        "questions": [
            ["id": "q_u1", "question": "第一題", "options": ["選項 A"]],
            ["id": "q_u2", "question": "第二題", "allowFreeText": true]
        ]
    ]])
    ctrl.root.layoutSubtreeIfNeeded()
    win.makeFirstResponder(tv)

    let undoSendItem = ctrl.undoSendMenuItem
    r.check("validateMenuItem disables Undo Send while NSText has focus",
            undoSendItem != nil && !ctrl.validateMenuItem(undoSendItem!))

    // Type text via NSTextInputClient / insertText so UndoManager records it, then dispatch Cmd+Z, Shift+Cmd+Z, Cmd+X
    tv.insertText("draft-hello", replacementRange: NSRange(location: 0, length: 0))
    let cmdZ = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                timestamp: 0, windowNumber: win.windowNumber, context: nil,
                                characters: "z", charactersIgnoringModifiers: "z", isARepeat: false, keyCode: 6)!
    let shiftCmdZ = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .shift],
                                     timestamp: 0, windowNumber: win.windowNumber, context: nil,
                                     characters: "Z", charactersIgnoringModifiers: "z", isARepeat: false, keyCode: 6)!
    let cmdX = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                timestamp: 0, windowNumber: win.windowNumber, context: nil,
                                characters: "x", charactersIgnoringModifiers: "x", isARepeat: false, keyCode: 7)!

    _ = win.performKeyEquivalent(with: cmdZ)
    let afterUndo = tv.string
    _ = win.performKeyEquivalent(with: shiftCmdZ)
    let afterRedo = tv.string
    tv.setSelectedRange(NSRange(location: 0, length: (tv.string as NSString).length))
    _ = win.performKeyEquivalent(with: cmdX)
    let afterCut = tv.string

    r.check("NSText executes Cmd+Z undo, Shift+Cmd+Z redo, and Cmd+X cut cleanly without triggering Undo Send",
            afterUndo == "" && afterRedo == "draft-hello" && afterCut == "",
            "undo='\(afterUndo)' redo='\(afterRedo)' cut='\(afterCut)'")

    // 2. Cmd+Return & Keypad Enter with unanswered -> scrolls to first unanswered & never leaks to PTY sink
    let bytesBefore = sinks.bytes(pane1.id).count

    guard let activeSid = ctrl.askStore.activeSession(for: pane1.id)?.id,
          let activeSess = ctrl.askStore.session(id: activeSid) else {
        r.check("shortcut test has active session", false)
        return
    }
    let cmdReturn = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                     timestamp: 0, windowNumber: win.windowNumber, context: nil,
                                     characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
    let cmdKeypadEnter = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                          timestamp: 0, windowNumber: win.windowNumber, context: nil,
                                          characters: "\u{03}", charactersIgnoringModifiers: "\u{03}", isARepeat: false, keyCode: 76)!

    // First from NSText focus
    win.makeFirstResponder(tv)
    let handledFromText = win.performKeyEquivalent(with: cmdReturn)
    let scrollTarget1 = activeSess.scrollToQuestionID
    activeSess.scrollToQuestionID = nil

    // Next from SurfaceView focus
    win.makeFirstResponder(pane1.surface)
    let handledFromSurface = win.performKeyEquivalent(with: cmdKeypadEnter)
    let scrollTarget2 = activeSess.scrollToQuestionID
    let bytesAfterIncomplete = sinks.bytes(pane1.id).count

    r.check("Cmd+Return/KeypadEnter while unanswered sets scrollToQuestionID to first unanswered and leaks 0 bytes to PTY",
            handledFromText && handledFromSurface
            && scrollTarget1 == "q_u1" && scrollTarget2 == "q_u1"
            && bytesAfterIncomplete == bytesBefore)

    // Complete answers -> Cmd+Return submits cleanly & leaks 0 bytes & returns focus to pane1.surface
    activeSess.draftSelected["q_u1"] = ["選項 A"]
    activeSess.draftFreeText["q_u2"] = "完成補充"
    win.makeFirstResponder(tv)
    let handledSubmit = win.performKeyEquivalent(with: cmdReturn)
    await sleepMs(40)
    let bytesAfterSubmit = sinks.bytes(pane1.id).count
    r.check("Cmd+Return submits when all answered, leaks 0 bytes to PTY, and returns firstResponder to pane.surface",
            handledSubmit
            && ctrl.askStore.pendingCount(for: pane1.id) == 0
            && bytesAfterSubmit == bytesBefore
            && win.firstResponder === pane1.surface)

    // 3. Cancel / tab switch / toggleInspector / narrow-window clamp & hide all return focus to pane.surface
    let cCancel = ctrl.handleControl(["cmd": "ask-create", "token": tok, "lenient": true, "spec": [
        "intro": "取消焦點歸還",
        "questions": [["id": "qc", "question": "問題", "allowFreeText": true]]
    ]])
    win.makeFirstResponder(tv)
    ctrl.askStore.cancel(sessionID: cCancel["sessionId"] as? String ?? "")
    ctrl.ensureFocus()
    r.check("cancelling ask returns firstResponder from NSText back to pane.surface",
            win.firstResponder === pane1.surface)

    let cKeep = ctrl.handleControl(["cmd": "ask-create", "token": tok, "lenient": true, "spec": [
        "intro": "切換焦點歸還",
        "questions": [["id": "qk", "question": "問題", "allowFreeText": true]]
    ]])
    let sidKeep = cKeep["sessionId"] as? String ?? ""
    win.makeFirstResponder(tv)
    ctrl.showInspectorTab(.digest)
    r.check("switching to .digest returns firstResponder from NSText to pane.surface",
            win.firstResponder === pane1.surface)

    ctrl.showInspectorTab(.ask)
    win.makeFirstResponder(tv)
    ctrl.select(wsC, focusing: paneC)
    r.check("switching to workspace C without ask returns firstResponder to paneC.surface",
            win.firstResponder === paneC.surface)

    ctrl.select(ws1, focusing: pane1)
    win.makeFirstResponder(tv)
    ctrl.toggleInspector()
    r.check("toggleInspector returns firstResponder from NSText to pane.surface",
            win.firstResponder === pane1.surface)

    // Shrink past the normal Inspector cutoff while an Ask still owns the text focus.
    ctrl.toggleInspector()
    ctrl.model.inspectorWidth = 400
    ctrl.model.sidebarVisible = true
    ctrl.model.sidebarWidth = 260
    win.setFrame(NSRect(x: 0, y: 0, width: 780, height: 800), display: false)
    ctrl.root.layoutSubtreeIfNeeded()
    let visibleWhenFit = !ctrl.root.rightInspectorHost.isHidden
    let widthWhenFit = ctrl.root.rightInspectorHost.frame.width

    win.setFrame(NSRect(x: 0, y: 0, width: 620, height: 800), display: false)
    ctrl.root.layoutSubtreeIfNeeded()
    let minimumFits = !ctrl.root.rightInspectorHost.isHidden && abs(ctrl.root.rightInspectorHost.frame.width - 240) < 0.5

    win.makeFirstResponder(tv)
    win.setFrame(NSRect(x: 0, y: 0, width: 619, height: 800), display: false)
    ctrl.root.layoutSubtreeIfNeeded()
    await sleepMs(30)
    r.check("narrow window keeps the visible Ask and its text focus past the normal Inspector cutoff",
            visibleWhenFit && abs(widthWhenFit - 400) < 0.5 && minimumFits
            && !ctrl.root.rightInspectorHost.isHidden
            && abs(ctrl.root.rightInspectorHost.frame.width - 240) < 0.5
            && win.firstResponder === tv,
            "visibleFit=\(visibleWhenFit) widthFit=\(widthWhenFit) narrowWidth=\(ctrl.root.rightInspectorHost.frame.width)")
    _ = sidKeep
}

// @scenario: 透過 lmux ask 發起多題提問並在全題作答送出後回傳完整答案
// @scenario: 待確認面板以原生元件呈現分段 Markdown、Diff、本機引用與 Mermaid 程式碼卡
// @scenario: 背景執行中的 workspace 提問時優先顯示需確認並發送通知卡片，點擊後切入待確認面板
// @scenario: 多個 tab 各自擁有獨立問答工作階段且切換分頁或縮放視窗時同步隔離與歸還焦點
@MainActor
private func runFullInspectorAskE2ETests(_ r: Report, ctrl: LmuxController) async {
    let cli = paths.binDir!.appendingPathComponent("lmux").path
    let fm = FileManager.default
    let tmpRoot = fm.temporaryDirectory.appendingPathComponent("ask-e2e-\(UUID().uuidString)")
    let repo = tmpRoot.appendingPathComponent("repo")
    let srcDir = repo.appendingPathComponent("src")
    try? fm.createDirectory(at: srcDir, withIntermediateDirectories: true)

    let wsA = ctrl.model.workspaces.first!
    let paneA = wsA.focusedPane!
    let wsE2E = ctrl.newWorkspace()
    let paneE2E = wsE2E.focusedPane!

    let prevURL = tmpRoot.appendingPathComponent("live-preview.md").resolvingSymlinksInPath()
    try? "# Existing Live Preview\n".write(to: prevURL, atomically: true, encoding: .utf8)

    let appSwift = srcDir.appendingPathComponent("App.swift")
    try? "let version = 1\nlet feature = false\n".write(to: appSwift, atomically: true, encoding: .utf8)
    let gInit = await runProcess("/usr/bin/git", ["-C", repo.path, "init"])
    let gName = await runProcess("/usr/bin/git", ["-C", repo.path, "config", "user.name", "E2E"])
    let gEmail = await runProcess("/usr/bin/git", ["-C", repo.path, "config", "user.email", "e2e@example.com"])
    let gAdd = await runProcess("/usr/bin/git", ["-C", repo.path, "add", "."])
    let gCommit = await runProcess("/usr/bin/git", ["-C", repo.path, "-c", "commit.gpgsign=false", "commit", "-m", "initial"])
    r.check("E2E git fixture setup commits initial baseline cleanly",
            gInit.status == 0 && gName.status == 0 && gEmail.status == 0 && gAdd.status == 0 && gCommit.status == 0,
            "statuses=\([gInit.status, gName.status, gEmail.status, gAdd.status, gCommit.status]) err=\(gCommit.err)")
    try? "let version = 2\nlet feature = true\n".write(to: appSwift, atomically: true, encoding: .utf8)

    let transcriptURL = tmpRoot.appendingPathComponent("session-e2e.jsonl")
    let transcriptLines = [
        #"{"type":"user","uuid":"u1","parentUuid":null,"turnOrigin":"human","message":{"role":"user","content":"重構 E2E Inspector 問答管線"}}"#,
        #"{"type":"assistant","uuid":"a1","parentUuid":"u1","message":{"id":"m1","role":"assistant","model":"claude-opus-5-5","content":[{"type":"tool_use","id":"t1","name":"Edit","input":{"file_path":"src/App.swift"}},{"type":"text","text":"已完成初版調整，待使用者確認發布選項。"}]}}"#
    ]
    try? (transcriptLines.joined(separator: "\n") + "\n").write(to: transcriptURL, atomically: true, encoding: .utf8)

    paneE2E.cwd = repo.resolvingSymlinksInPath().path
    paneE2E.transcriptPath = transcriptURL.path

    defer {
        ctrl.askStore.markAllLost()
        ctrl.select(wsA, focusing: paneA)
        if ctrl.model.workspaces.contains(where: { $0.id == wsE2E.id }) {
            ctrl.closeWorkspace(wsE2E)
        }
        try? fm.removeItem(at: tmpRoot)
    }

    guard let tokE2E = ctrl.token(for: paneE2E), let win = ctrl.window else {
        r.check("E2E test has paneE2E token and window", false)
        return
    }
    let originalSize = ctrl.root.bounds.size
    let originalSidebarWidth = ctrl.model.sidebarWidth
    let originalSidebarVisibility = ctrl.model.sidebarVisible
    defer {
        ctrl.model.sidebarVisible = originalSidebarVisibility
        ctrl.model.sidebarWidth = originalSidebarWidth
        win.setContentSize(originalSize)
    }

    let envE2E: [String: String] = [
        "LMUX_CONTROL_SOCKET": ctrl.paths.controlSocket,
        "LMUX_STATE_DIR": ctrl.paths.stateDir.path,
        "LMUX_PANE_NONCE": tokE2E
    ]

    // Set initial workspace state: focused on paneE2E, existing preview URL loaded, inspector hidden on .digest
    ctrl.previewCoordinator.load(url: prevURL, workspaceID: wsE2E.id)
    ctrl.select(wsE2E, focusing: paneE2E)
    ctrl.model.inspectorTab = .digest
    ctrl.model.inspectorVisible = false
    ctrl.syncInspectorForFocusedPane()

    let e2eSpec: [String: Any] = [
        "title": "端到端發布確認",
        "eyebrow": "E2E 驗收",
        "intro": "## 變更摘要\n\n本次更新調整核心版本設定。\n\n- 升級版本號\n\n```diff\n@@ -1 +1 @@\n-let version = 1\n+let version = 2\n```",
        "questions": [
            [
                "id": "q_strategy",
                "header": "策略",
                "question": "請選擇發布模式",
                "detail": "這是一段肯定超過二十個字的完整 E2E 選項背景說明文字內容。",
                "options": ["藍綠發布 (Recommended)", "就地更新"],
                "refs": ["src/App.swift:1-2"],
                "gitDiff": ["src/App.swift"],
                "mermaid": "flowchart LR\n  CLI-->Inspector"
            ],
            [
                "id": "q_note",
                "header": "備註",
                "question": "請填寫發布備註",
                "allowFreeText": true
            ]
        ]
    ]
    let e2eSpecFile = tmpRoot.appendingPathComponent("e2e-spec.json")
    try? JSONSerialization.data(withJSONObject: e2eSpec).write(to: e2eSpecFile)

    ctrl.model.sidebarVisible = true
    ctrl.model.sidebarWidth = 400
    win.setContentSize(NSSize(width: 600, height: 360))
    ctrl.root.layoutSubtreeIfNeeded()

    let cliTask = Task {
        await runProcess(cli, ["ask", "--spec", e2eSpecFile.path, "--timeout", "10"], env: envE2E)
    }

    var liveSession: AskSession?
    for _ in 0..<150 {
        if let s = ctrl.askStore.activeSession(for: paneE2E.id) {
            liveSession = s
            break
        }
        await sleepMs(20)
    }
    guard let sess = liveSession else {
        r.check("E2E lmux ask creates AskSession and auto-opens Inspector", false)
        _ = await cliTask.value
        return
    }

    ctrl.root.layoutSubtreeIfNeeded()
    r.check("E2E native Ask is visible at minimum width with a wide sidebar",
            !ctrl.root.rightInspectorHost.isHidden
                && ctrl.root.rightInspectorHost.frame.width >= 240
                && ctrl.model.sidebarWidth == 400,
            "hidden=\(ctrl.root.rightInspectorHost.isHidden) width=\(ctrl.root.rightInspectorHost.frame.width)")
    win.setContentSize(originalSize)
    ctrl.model.sidebarWidth = originalSidebarWidth
    ctrl.model.sidebarVisible = originalSidebarVisibility
    ctrl.root.layoutSubtreeIfNeeded()

    // Wait for async AskContextBuilder + AskRefLoader to populate (up to 5s under load)
    for _ in 0..<250 {
        if !sess.isLoadingContext && sess.context != nil && sess.loadedFileRefs["q_strategy"] != nil && sess.loadedGitDiffs["q_strategy"] != nil {
            break
        }
        await sleepMs(20)
    }

    ctrl.root.rightInspectorHost.frame = NSRect(x: 0, y: 0, width: 340, height: 760)
    ctrl.root.layoutSubtreeIfNeeded()
    await sleepMs(30)

    func hasWKWebView(_ view: NSView) -> Bool {
        if view is WKWebView { return true }
        return view.subviews.contains { hasWKWebView($0) }
    }
    let pb = NSPasteboard(name: NSPasteboard.Name("dev.lmux.e2e.mermaid.\(UUID().uuidString)"))
    AskMermaidCardView.copyMermaid("flowchart LR\n  CLI-->Inspector", to: pb)

    let diffRes = sess.loadedGitDiffs["q_strategy"]?.first
    let diffLines = diffRes?.lines ?? []
    let hasExactRemoved = diffLines.contains(where: { $0.kind == .removed && $0.text == "-let version = 1" })
        && diffLines.contains(where: { $0.kind == .removed && $0.text == "-let feature = false" })
    let hasExactAdded = diffLines.contains(where: { $0.kind == .added && $0.text == "+let version = 2" })
        && diffLines.contains(where: { $0.kind == .added && $0.text == "+let feature = true" })
        && !diffLines.contains(where: { $0.kind == .added && $0.text == "+let version = 1" })
    r.check("E2E lmux ask auto-opens native Ask panel with transcript context, refs, gitDiff, zero WKWebView, and preserves preview on Mermaid copy",
            ctrl.model.inspectorVisible == true
            && ctrl.model.inspectorTab == .ask
            && sess.context?.initialGoal == "重構 E2E Inspector 問答管線"
            && (sess.context?.gitChangedCount ?? 0) >= 1
            && (sess.loadedFileRefs["q_strategy"]?.first?.lines.count ?? 0) == 2
            && diffRes != nil
            && diffRes?.errorMessage == nil
            && hasExactRemoved
            && hasExactAdded
            && !hasWKWebView(ctrl.root.rightInspectorHost)
            && pb.string(forType: .string) == "flowchart LR\n  CLI-->Inspector"
            && ctrl.previewCoordinator.currentURL == prevURL,
            "visible=\(ctrl.model.inspectorVisible) tab=\(ctrl.model.inspectorTab) goal=\(String(describing: sess.context?.initialGoal)) diffErr=\(String(describing: diffRes?.errorMessage)) diffLines=\(diffLines.map(\.text))")

    // Select normalized shorthand "(Recommended)" option, verify unanswered Cmd+Return doesn't submit or leak, then answer freeText and submit via Cmd+Return
    let normalizedOpt = sess.spec.questions[0].options.first
    InspectorAskView.toggleOption(normalizedOpt?.label ?? "", in: sess.spec.questions[0], session: sess)
    let bytesBefore = sinks.bytes(paneE2E.id).count
    let cmdReturn = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                     timestamp: 0, windowNumber: win.windowNumber, context: nil,
                                     characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
    win.makeFirstResponder(paneE2E.surface)
    _ = win.performKeyEquivalent(with: cmdReturn)
    let blockedScroll = sess.scrollToQuestionID

    let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 60))
    ctrl.root.rightInspectorHost.addSubview(tv)
    defer { tv.removeFromSuperview() }
    win.makeFirstResponder(tv)
    tv.insertText("已完成檢查並核准發布", replacementRange: NSRange(location: 0, length: 0))
    sess.draftFreeText["q_note"] = tv.string
    _ = win.performKeyEquivalent(with: cmdReturn)

    let cliRes = await cliTask.value
    let cliJSON = cliRes.out.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    let answers = cliJSON?["answers"] as? [[String: Any]] ?? []
    let a0Selected = answers.first?["selected"] as? [String] ?? []
    let a1FreeText = answers.dropFirst().first?["freeText"] as? String
    let bytesAfter = sinks.bytes(paneE2E.id).count

    r.check("E2E Cmd+Return blocks while unanswered, submits normalized JSON to lmux ask stdout with 0 PTY leak, restores .digest/hidden, and focuses pane",
            normalizedOpt?.label == "藍綠發布"
            && normalizedOpt?.recommended == true
            && blockedScroll == "q_note"
            && cliRes.status == 0
            && (cliJSON?["status"] as? String) == "submitted"
            && a0Selected == ["藍綠發布"]
            && a1FreeText == "已完成檢查並核准發布"
            && bytesAfter == bytesBefore
            && ctrl.model.inspectorVisible == false
            && ctrl.model.inspectorTab == .digest
            && win.firstResponder === paneE2E.surface,
            "exit=\(cliRes.status) out=\(cliRes.out) err=\(cliRes.err)")

    // Background workspace ask via real CLI keeps focus on wsA, sets needsInput, creates notification, and opens on click
    ctrl.select(wsA, focusing: paneA)
    if let startEv = try? HookEvent(paneID: paneE2E.id, payload: ["hook_event_name": "SessionStart", "session_id": "e2e-bg"]),
       let promptEv = try? HookEvent(paneID: paneE2E.id, payload: ["hook_event_name": "UserPromptSubmit", "session_id": "e2e-bg", "prompt": "bg"]) {
        ctrl.handleHook(startEv)
        ctrl.handleHook(promptEv)
    }
    let bgSpec: [String: Any] = [
        "title": "背景通知端到端",
        "intro": "背景工作區通知點擊測試",
        "questions": [["id": "qbg", "question": "確認背景任務？", "options": ["好"]]]
    ]
    let bgSpecFile = tmpRoot.appendingPathComponent("bg-spec.json")
    try? JSONSerialization.data(withJSONObject: bgSpec).write(to: bgSpecFile)
    let bgTask = Task {
        await runProcess(cli, ["ask", "--spec", bgSpecFile.path, "--lenient", "--timeout", "10"], env: envE2E)
    }

    var bgSession: AskSession?
    for _ in 0..<150 {
        if let s = ctrl.askStore.activeSession(for: paneE2E.id) {
            bgSession = s
            break
        }
        await sleepMs(20)
    }
    await sleepMs(30)
    let notif = ctrl.model.notifications.first(where: { $0.paneID == paneE2E.id })
    let focusKeptOnA = ctrl.model.selected?.id == wsA.id
    let bgIsNeedsInput: Bool = {
        if case .needsInput = paneE2E.display { return true }
        return false
    }()

    let notificationSuite = "dev.lmux.apptest.ask-notification.\(UUID().uuidString)"
    let notificationDefaults = UserDefaults(suiteName: notificationSuite)!
    defer { notificationDefaults.removePersistentDomain(forName: notificationSuite) }
    ctrl.model.sidebarVisible = true
    NotificationBarPlugin.install(on: ctrl, defaults: notificationDefaults)
    if let notif, ctrl.model.notifications.first(where: { !$0.read })?.id == notif.id,
       let bar = ctrl.root.sidebarAccessory?.view {
        ctrl.root.layoutSubtreeIfNeeded()
        let inset = NotificationBarPlugin.handleHeight + NotificationBarPlugin.rowHeight + 16
        let y = bar.isFlipped ? bar.bounds.minY + inset : bar.bounds.maxY - inset
        await click(bar, at: NSPoint(x: bar.bounds.midX, y: y))
    }
    let markedRead = notif.flatMap { entry in ctrl.model.notifications.first(where: { $0.id == entry.id }) }?.read == true
    let switchedToBAndAsk = ctrl.model.selected?.id == wsE2E.id && ctrl.model.inspectorVisible && ctrl.model.inspectorTab == .ask

    if let bgSession {
        bgSession.draftSelected["qbg"] = ["好"]
        _ = ctrl.askStore.submit(sessionID: bgSession.id)
    }
    let bgRes = await bgTask.value
    r.check("E2E background workspace lmux ask keeps wsA focus, fires notification card, switches to Ask on click, and delivers answer",
            focusKeptOnA && bgIsNeedsInput && markedRead && switchedToBAndAsk && bgRes.status == 0,
            "focusKept=\(focusKeptOnA) needsInput=\(bgIsNeedsInput) read=\(markedRead) switched=\(switchedToBAndAsk) exit=\(bgRes.status)")

    // Scenario 9: Concurrent Tab A <-> Tab B independent drafts & Tab C hides .ask; background ask doesn't yank focused pane's tab
    let wsC = ctrl.newWorkspace()
    let paneC = wsC.focusedPane!
    defer {
        if ctrl.model.workspaces.contains(where: { $0.id == wsC.id }) {
            ctrl.closeWorkspace(wsC)
        }
    }
    if let tokA = ctrl.token(for: paneA) {
        let cA = ctrl.handleControl(["cmd": "ask-create", "token": tokA, "lenient": true, "spec": [
            "title": "Tab A 問題", "intro": "Tab A 獨立草稿",
            "questions": [["id": "qa", "question": "A 題", "allowFreeText": true]]
        ]])
        let cB = ctrl.handleControl(["cmd": "ask-create", "token": tokE2E, "lenient": true, "spec": [
            "title": "Tab B 問題", "intro": "Tab B 獨立草稿",
            "questions": [["id": "qb", "question": "B 題", "allowFreeText": true]]
        ]])
        let sidA = cA["sessionId"] as? String ?? ""
        let sidB = cB["sessionId"] as? String ?? ""
        ctrl.askStore.session(id: sidA)?.draftFreeText["qa"] = "草稿-A"
        ctrl.askStore.session(id: sidB)?.draftFreeText["qb"] = "草稿-B"

        ctrl.select(wsA, focusing: paneA)
        let activeA = ctrl.askStore.activeSession(for: paneA.id)
        let tabAOK = ctrl.model.inspectorTab == .ask && activeA?.id == sidA && activeA?.draftFreeText["qa"] == "草稿-A"

        // User intentionally switches to .digest on Tab A; background ask on Tab B must NOT yank Tab A back to .ask
        ctrl.showInspectorTab(.digest)
        _ = ctrl.handleControl(["cmd": "ask-create", "token": tokE2E, "lenient": true, "spec": [
            "title": "Tab B 第二題", "intro": "背景新增提問",
            "questions": [["id": "qb2", "question": "B2", "allowFreeText": true]]
        ]])
        let stayedOnDigest = ctrl.model.inspectorTab == .digest

        ctrl.select(wsE2E, focusing: paneE2E)
        let activeB = ctrl.askStore.activeSession(for: paneE2E.id)
        let tabBOK = ctrl.model.inspectorTab == .ask && activeB?.id == sidB && activeB?.draftFreeText["qb"] == "草稿-B"

        ctrl.select(wsC, focusing: paneC)
        let tabCOK = ctrl.model.inspectorTab != .ask && win.firstResponder === paneC.surface

        r.check("E2E concurrent Tab A <-> Tab B drafts stay isolated, background ask does not yank .digest, and Tab C hides .ask + focuses terminal",
                tabAOK && stayedOnDigest && tabBOK && tabCOK,
                "tabAOK=\(tabAOK) stayedOnDigest=\(stayedOnDigest) tabBOK=\(tabBOK) tabCOK=\(tabCOK)")
    }

}
