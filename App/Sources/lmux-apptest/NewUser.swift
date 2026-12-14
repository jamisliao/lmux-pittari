// `lmux-apptest --newuser`: what a stranger hits in the first days, headless.
//
//   - every row of the README's shortcut table, typed with a real (isolated) zsh focused
//   - a `keybind` in the user's Ghostty config: picked up after a config reload, in the menu too
//   - closing the last workspace, 100 workspaces, a very long title, a Korean path with spaces,
//     a narrow window
//   - cmux leftovers that hold nothing to import, and a cmux window frame on a display that's gone
//
// apptest.sh runs it with panes on the isolated zsh (idle shells close without a confirmation),
// XDG_CONFIG_HOME on a temp dir (the "user's" Ghostty config) and a temp LMUX_STATE_DIR.

import AppKit
import GhosttyKit
import LmuxHooks
import LmuxTerminal
import SwiftUI
@testable import LmuxUI

private let moreKeys: [Character: UInt16] = ["5": 23, "6": 22, "7": 26, "8": 28, "9": 25, ",": 43]

/// Any shortcut (⌃⌘S needs control, which `cmd` doesn't take).
@MainActor
func press(_ c: Character, _ mods: NSEvent.ModifierFlags, window: NSWindow) async {
    let ts = ProcessInfo.processInfo.systemUptime
    let s = String(c)
    let chars = mods.contains(.shift) ? s.uppercased() : s
    for t in [NSEvent.EventType.keyDown, .keyUp] {
        let e = NSEvent.keyEvent(with: t, location: .zero, modifierFlags: mods, timestamp: ts,
                                 windowNumber: window.windowNumber, context: nil, characters: chars,
                                 charactersIgnoringModifiers: chars, isARepeat: false, keyCode: KC.map[c] ?? moreKeys[c]!)!
        dispatchKey(e, window: window)
    }
    await sleepMs(150)
}

@MainActor
private func shellReady(_ p: Pane) async -> Bool {
    await waitFor(8) { p.surface!.readText().contains("%") }
}

@MainActor
private func runSessionHooks(_ mode: String, env: [String: String]) async -> Int32 {
    if mode == "real-claude" { return await runScopedClaudeE2E(env) }
    let r = Report()
    r.section = "session hooks"
    let paths = LmuxPaths(environment: env)
    let settings = paths.stateDir.appendingPathComponent("claude-hooks.json")

    if mode == "handoff" {
        guard let runtime = GhosttyRuntime(fontProfile: .korean) else { return 2 }
        let c = LmuxController(runtime: runtime, paths: paths, headless: true)
        c.start()
        r.check("a second launch on the same state dir hands off before opening tabs",
                c.alreadyRunning && c.model.workspaces.isEmpty)
        return r.failed == 0 ? 0 : 1
    }

    // @feature: session-scoped-hooks.feature
    // @scenario: hook 設定檔永遠指向這次啟動的 lmux
    // @scenario: 從終端機 tab 裡啟動另一個 lmux，不沿用外層 lmux 的 hook 設定檔
    // @scenario: 在終端機 tab 啟動 claude，sidebar 顯示 agent 狀態
    // @scenario: hook 設定檔讀不到時，claude 照常啟動
    if mode == "startup" {
        let fixture = paths.stateDir.deletingLastPathComponent()
        let home = fixture.appendingPathComponent("shell/zdot", isDirectory: true)
        let rc = home.appendingPathComponent(".zshrc")
        let fixtureRoot = fixture.resolvingSymlinksInPath()
        let runRoot = env["TMPDIR"].map {
            URL(fileURLWithPath: $0, isDirectory: true).deletingLastPathComponent().resolvingSymlinksInPath().path
        }
        guard fixtureRoot.deletingLastPathComponent().path == runRoot,
              FileManager.default.fileExists(atPath: rc.path),
              rc.resolvingSymlinksInPath().path == fixtureRoot.path + "/shell/zdot/.zshrc" else {
            r.check("the shell startup fixture is inside the test directory", false)
            return 2
        }
        do {
            for change in try ShellStartupInstaller.planInstall(home: home, loginShell: "/bin/zsh") {
                try HookInstaller.apply(change, pristineDirectory: nil)
            }
        } catch {
            r.check("install the startup block in the test shell's .zshrc", false, "\(error)")
            return 1
        }
    }
    let c = makeController()
    if mode == "startup" {
        await checkClaudeHooksPreview(r, c, env: env)
        checkClaudeMigrationState(r, c)
        await checkClaudeHooksOnboarding(r, c)
        r.section = "session hooks"
    }
    guard let p = c.model.workspaces.first?.panes.first, let surface = p.surface else {
        r.check("the first terminal tab opens", false)
        return 1
    }
    r.check("the first terminal tab starts a real shell", await shellReady(p))
    let fm = FileManager.default
    guard let capturePath = env["LMUX_APPTEST_SESSION_CAPTURE"] else {
        r.check("the harness supplies an argv capture path", false)
        return 2
    }
    let capture = URL(fileURLWithPath: capturePath)
    func capturedArguments() -> [String] {
        (try? String(contentsOf: capture, encoding: .utf8))?.split(separator: "\n", omittingEmptySubsequences: false)
            .dropLast().map(String.init) ?? []
    }

    if mode == "write-failure" {
        r.check("a blocked settings path is logged without failing startup",
                c.actionLog.contains { $0.contains(settings.path) })
        surface.sendText("claude 'blocked arg'\r")
        r.check("the tab runs Claude without exporting a settings path after a write failure",
                await waitFor(5) { !capturedArguments().isEmpty } && capturedArguments() == ["", "blocked arg"],
                "argv capture: \(capturedArguments())")
        return r.failed == 0 ? 0 : 1
    }

    guard let hookBinary = paths.hookBinary, let executable = Bundle.main.executableURL else {
        r.check("the harness supplies a hook binary and can relaunch itself", false)
        return 2
    }
    let actual = try? String(contentsOf: settings, encoding: .utf8)
    let modeBits = (try? fm.attributesOfItem(atPath: settings.path))?[.posixPermissions] as? Int
    r.check("startup replaces the stale settings with private settings for this lmux",
            actual == SessionHooks.settingsJSON(hookPath: hookBinary) && modeBits == 0o600)
    r.check("the nested lmux clears the outer settings variable from its own environment",
            env["LMUX_CLAUDE_SETTINGS"] == nil)
    surface.sendText("claude 'first arg'\r")
    r.check("the tab's Claude process inherits and receives only this lmux's settings path",
            await waitFor(5) { !capturedArguments().isEmpty }
                && capturedArguments() == [settings.path, "--settings", settings.path, "first arg"],
            "argv capture: \(capturedArguments())")

    do {
        try fm.removeItem(at: settings)
        try fm.removeItem(at: capture)
    } catch {
        r.check("remove the first command's capture and session settings", false, "\(error)")
        return 1
    }
    surface.sendText("claude 'fallback arg'\r")
    r.check("the same tab still runs Claude without --settings after the file is deleted",
            await waitFor(5) { !capturedArguments().isEmpty } && capturedArguments() == [settings.path, "fallback arg"],
            "argv capture: \(capturedArguments())")
    r.check("the fallback leaves the tab without agent state", !p.hooksHeard && p.claudeSessionID == nil && p.agent.state == .idle)

    let sentinel = "{\"handoff\":true}\n"
    do { try sentinel.write(to: settings, atomically: true, encoding: .utf8) }
    catch { r.check("seed settings for the handoff check", false, "\(error)"); return 1 }
    let second = await runProcess(executable.path, ["--newuser"], env: ["LMUX_APPTEST_SESSION_HOOKS": "handoff"])
    r.check("a second launch on the same state dir leaves the running instance's settings intact",
            second.status == 0 && (try? String(contentsOf: settings, encoding: .utf8)) == sentinel,
            second.status == 0 ? "" : second.out + second.err)
    await checkClaudeHooksHint(r, c)
    return r.failed == 0 ? 0 : 1
}

// @feature: session-scoped-hooks.feature
// @scenario: 在終端機 tab 啟動 claude，sidebar 顯示 agent 狀態
@MainActor
private func runScopedClaudeE2E(_ env: [String: String]) async -> Int32 {
    let r = Report()
    r.section = "session hooks e2e"
    guard let path = env["LMUX_E2E_FIXTURE"], let cwd = env["LMUX_E2E_CWD"] else { return 2 }
    let fixture = URL(fileURLWithPath: path, isDirectory: true)
    func count(_ file: String) -> Int {
        let text = (try? String(contentsOf: fixture.appendingPathComponent(file), encoding: .utf8)) ?? ""
        return text.split(separator: "\n").count
    }
    func launches(_ paneID: String) -> [[String]] {
        let dir = fixture.appendingPathComponent("argv")
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix(paneID + ".") }.compactMap { file in
            try? String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init)
        }
    }
    let c = makeController(openingDirectories: [cwd])
    let originalWorkspace = c.model.workspaces.first
    let legacy = URL(fileURLWithPath: HooksSetup.settingsPath())
    guard legacy.resolvingSymlinksInPath().path == fixture.resolvingSymlinksInPath().path + "/home/.claude/settings.json" else {
        r.check("migration only edits the isolated Claude settings", false)
        return finish(r, c)
    }
    do {
        let before = try Data(contentsOf: legacy)
        c.beginClaudeHooksPreview(try c.planClaudeHooksPreview(install: true, settingsPath: legacy.path))
        guard let sheet = c.window.childWindows?.last as? HooksSheetWindow else {
            r.check("the real Claude migration opens a preview", false)
            return finish(r, c)
        }
        sheet.choose?(true)
        r.check("the legacy settings survive until real Claude runs in the verification pane",
                try Data(contentsOf: legacy) == before)
        guard let pending = c.pendingClaudeMigration, let probe = c.pane(id: pending.paneID),
              let workspace = probe.workspace, await shellReady(probe) else {
            r.check("open a real verification pane", false)
            return finish(r, c)
        }
        probe.surface?.sendText("claude --model claude-e2e-mock --permission-mode acceptEdits\n")
        let migrated = await waitFor(40) {
            let text = try? HookInstaller.read(legacy.path)
            return c.pendingClaudeMigration == nil && (try? HookInstaller.status(of: text))?.installedEvents.isEmpty == true
                && count("personal.log") == 1 && count("legacy.log") == 1
        }
        r.check("real Claude delivers scoped verification before the legacy hook is removed",
                migrated, "personal=\(count("personal.log")) legacy=\(count("legacy.log")) screen=\(rows(probe).suffix(12))")
        guard migrated else { return finish(r, c) }
        c.closeWorkspace(workspace)
        try FileManager.default.removeItem(at: fixture.appendingPathComponent("personal.log"))
        try FileManager.default.removeItem(at: fixture.appendingPathComponent("legacy.log"))
    } catch {
        r.check("exercise migration with real Claude", false, "\(error)")
        return finish(r, c)
    }

    let outside = await runProcess("/bin/zsh", ["-ic", "cd " + ClaudeCommand.shellQuote(cwd)
        + " && claude -p 'outside lmux' --model claude-e2e-mock"], env: [
            "ZDOTDIR": fixture.appendingPathComponent("shell/zdot").path,
            "PATH": fixture.appendingPathComponent("bin").path + ":" + (env["PATH"] ?? "/usr/bin:/bin"),
            "LMUX_CLAUDE_SETTINGS": "", "LMUX_PANE_ID": "", "LMUX_PANE_NONCE": "", "LMUX_PANE_TOKEN": "", "LMUX_SOCKET": ""
        ])
    let external = launches("external")
    r.check("outside lmux, the personal hook ran once and no lmux hook ran",
            outside.status == 0 && count("personal.log") == 1 && count("legacy.log") == 0 && external.count == 1
                && external[0].contains("-p") && !external[0].contains { $0 == "--settings" || $0.hasPrefix("--settings=") },
            outside.status == 0 ? "" : outside.err)
    let ws = c.newWorkspace(cwd: cwd)
    if let originalWorkspace { c.closeWorkspace(originalWorkspace) }
    var sessionStarts = 0
    c.hookTap = { event in
        if event.kind == .sessionStart { sessionStarts += 1 }
    }
    guard let pane = ws.panes.first, let surface = pane.surface else {
        r.check("a real terminal tab opened", false)
        return finish(r, c)
    }
    guard await shellReady(pane) else {
        r.check("the isolated login shell is ready", false)
        return finish(r, c)
    }
    surface.sendText("claude --model claude-e2e-mock --permission-mode acceptEdits\n")
    let ready = await waitFor(40) { pane.claudeSessionID != nil && inputText(pane) != nil && count("personal.log") == 2 }
    r.check("the tab delivered one scoped SessionStart and the personal hook still ran",
            ready && sessionStarts == 1 && count("legacy.log") == 0,
            "session=\(pane.claudeSessionID ?? "none") scoped=\(sessionStarts) personal=\(count("personal.log")) "
                + "heard=\(pane.hooksHeard) notes=\(c.actionLog.suffix(6)) screen=\(rows(pane).suffix(12))")
    guard ready else { return finish(r, c) }
    let resume = pane.resumeCommand ?? ""
    r.check("restore and fork replay through the shell without persisting the lmux settings path",
            resume.hasPrefix("claude ") && resume.contains("--model claude-e2e-mock")
                && !resume.contains(c.paths.claudeHooksSettings.path), resume)
    await submit(c, pane, "STREAM session scoped hooks")
    let running = await waitFor(12) {
        guard case .running = ws.rowState else { return false }
        return apiRequest(with: "STREAM session scoped hooks") != nil
    }
    r.check("the sidebar row shows the Claude tab running during the local API request", running, "\(ws.rowState)")
    _ = await waitReply(r, c, pane, turn: 1, "the streamed response completed", timeout: 30)

    let scoped = c.paths.claudeHooksSettings
    let user = fixture.appendingPathComponent("user settings.json")
    let userLog = fixture.appendingPathComponent("user-settings.log")
    do {
        // Claude reads the last --settings. Keep signal delivery possible in this
        // fixture by including the normal hooks alongside a user-only marker.
        let data = try Data(contentsOf: scoped)
        guard var settings = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              var hooks = settings["hooks"] as? [String: [[String: Any]]] else { throw CocoaError(.fileReadCorruptFile) }
        hooks["SessionStart", default: []].append(["hooks": [["type": "command",
            "command": "echo user-settings >> " + ClaudeCommand.shellQuote(userLog.path)]]])
        settings["hooks"] = hooks
        try JSONSerialization.data(withJSONObject: settings).write(to: user)
    } catch {
        r.check("create a separate user settings fixture", false, "\(error)")
        return finish(r, c)
    }

    func settingsArguments(_ argv: [String]) -> [String] {
        argv.indices.dropLast().filter { argv[$0] == "--settings" }.map { argv[$0 + 1] }
    }
    let command = "claude --model claude-e2e-mock --permission-mode acceptEdits --settings " + ClaudeCommand.shellQuote(user.path)
    let customWindow = c.newWorkspace(cwd: cwd)
    guard let custom = customWindow.panes.first, await shellReady(custom) else {
        r.check("open a second real shell with explicit user settings", false)
        return finish(r, c)
    }
    custom.surface?.sendText(command + "\n")
    let customReady = await waitFor(40) { custom.claudeSessionID != nil && inputText(custom) != nil && count("user-settings.log") == 1 }
    let expectedSettings = [scoped.path, user.path]
    let captured = custom.resumeCommand ?? ""
    r.check("the user settings run last and are retained exactly once in the saved command",
            customReady && launches(custom.id).map(settingsArguments) == [expectedSettings]
                && ClaudeCommand.shellWords(captured).map(settingsArguments) == [user.path], captured)
    guard customReady, let originalSession = custom.claudeSessionID else { return finish(r, c) }
    await submit(c, custom, "Remember MANGO for the settings replay")
    _ = await waitReply(r, c, custom, turn: 1, "the session with user settings recorded a turn", timeout: 30)
    let customID = custom.id
    c.shutdown()

    let restored = makeController()
    guard let resumed = restored.pane(id: customID) else {
        r.check("the startup restore reopens the tab with user settings", false)
        return finish(r, restored)
    }
    let resumeReady = await waitFor(40) {
        resumed.claudeSessionID == originalSession && inputText(resumed) != nil && count("user-settings.log") == 2
    }
    let restoredArgs = launches(customID).filter { $0.contains("--resume") }
    r.check("Restore delivers both settings in order and reopens the original session",
            resumeReady && restoredArgs.map(settingsArguments) == [expectedSettings], "\(restoredArgs)")
    guard resumeReady, let fork = restored.forkSession(resumed) else {
        r.check("the restored Claude session can be forked", false)
        return finish(r, restored)
    }
    let forkReady = await waitFor(40) {
        fork.claudeSessionID != nil && inputText(fork) != nil && count("user-settings.log") == 3
    }
    let forkArgs = launches(fork.id)
    r.check("Fork delivers both settings in order and starts a distinct session",
            forkReady && fork.claudeSessionID != originalSession && forkArgs.map(settingsArguments) == [expectedSettings]
                && forkArgs.first?.contains("--fork-session") == true, "\(forkArgs)")
    return finish(r, restored)
}

@MainActor
private func checkClaudeMigrationState(_ r: Report, _ c: LmuxController) {
    r.section = "Claude hooks in Settings"
    let settings = c.paths.stateDir.appendingPathComponent("migration-status.json")
    let first = "/Applications/lmux.app/lmux-hook"
    do {
        let shell = try HooksSetup.claudeShellContext()
        let rc = shell.home.appendingPathComponent(".zshrc")
        let before = try Data(contentsOf: rc)
        defer { try? before.write(to: rc, options: .atomic) }
        let legacy = try HookInstaller.install(into: "{}", hookPath: first)
        try legacy.write(to: settings, atomically: true, encoding: .utf8)
        let settingsModel = SettingsModel(controller: c)
        settingsModel.refreshHooks(claudeSettingsPath: settings.path)
        r.check("Settings offers migration when only legacy hooks are installed",
                !settingsModel.hooksInstalled && settingsModel.claudeHooksDetail.contains("Migrate"))
        let changes = try ShellStartupInstaller.planMigration(home: shell.home, loginShell: "/bin/zsh",
                                                              settingsPath: settings.path, pristineDirectory: nil,
                                                              environment: shell.environment)
        if let change = changes.first, change.path == rc.path {
            try HookInstaller.apply(change, pristineDirectory: nil)
        }
        settingsModel.refreshHooks(claudeSettingsPath: settings.path)
        r.check("Settings shows a partial migration as not installed while legacy hooks remain",
                !settingsModel.hooksInstalled && settingsModel.claudeHooksDetail.contains("Migrate"))
        for change in changes where change.path == settings.path {
            try HookInstaller.apply(change, pristineDirectory: nil)
        }
        settingsModel.refreshHooks(claudeSettingsPath: settings.path)
        r.check("Settings recognizes an installed startup block after legacy hook removal",
                settingsModel.hooksInstalled && settingsModel.claudeHooksDetail.contains("new terminal tab"))
    } catch {
        r.check("make migration status fixture", false, "\(error)")
    }
}

// @feature: session-scoped-hooks.feature
// @scenario: 升級後發現全域 settings 還有舊的 Claude hook，提議改成新的安裝方式
@MainActor
private func checkClaudeHooksOnboarding(_ r: Report, _ fixture: LmuxController) async {
    r.section = "Claude hooks onboarding"
    let suite = "dev.lmux.apptest.hooks.\(UUID().uuidString)"
    let settings = URL(fileURLWithPath: HooksSetup.settingsPath())
    guard let defaults = UserDefaults(suiteName: suite), let bin = fixture.paths.binDir,
          let shell = try? HooksSetup.claudeShellContext(), let testRoot = shell.testRunRoot,
          settings.resolvingSymlinksInPath().path.hasPrefix(testRoot.path + "/") else {
        r.check("onboarding uses isolated preferences and settings", false)
        return
    }
    defer { defaults.removePersistentDomain(forName: suite) }
    let fm = FileManager.default
    let rc = shell.home.appendingPathComponent(".zshrc")
    let otherBin = fixture.paths.stateDir.appendingPathComponent("other-bin", isDirectory: true)
    let originalSettings = try? Data(contentsOf: settings)
    var launch = 0

    func start(_ binDir: URL) -> LmuxController? {
        guard let runtime = GhosttyRuntime(fontProfile: .korean), let prefs = UserDefaults(suiteName: suite) else { return nil }
        launch += 1
        var paths = fixture.paths
        paths.stateDir = fixture.paths.stateDir.appendingPathComponent("onboarding-\(launch)", isDirectory: true)
        paths.binDir = binDir
        let c = LmuxController(runtime: runtime, paths: paths, headless: true)
        c.defaults = prefs
        c.start()
        return c
    }

    func notifyKeyWindow(_ c: LmuxController) {
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: c.window)
    }

    func currentSheet(_ c: LmuxController) -> HooksSheetWindow? {
        c.window.childWindows?.last as? HooksSheetWindow
    }

    func checkMigration(_ binDir: URL, _ expected: Bool, _ label: String, _ legacy: Data) async {
        guard let c = start(binDir) else { r.check(label, false); return }
        defer { c.shutdown(); c.window.orderOut(nil) }
        var codexOffers = 0
        c.offerClaudeHooksOnboarding { _ in codexOffers += 1 }
        let deferred = currentSheet(c) == nil
        notifyKeyWindow(c)
        let sheet = currentSheet(c)
        let view = (sheet?.contentViewController as? NSHostingController<HooksSheetView>)?.rootView
        if expected {
            r.check(label, deferred && view?.update == true && view?.cancelTitle == "Not Now" && codexOffers == 0)
            sheet?.choose?(false)
            r.check("Not Now dismisses the migration without editing legacy settings",
                    currentSheet(c) == nil && (try? Data(contentsOf: settings)) == legacy)
            r.check("Not Now continues to Codex without recording a fresh Claude install offer",
                    await waitFor(1) { codexOffers == 1 } && !c.defaults.bool(forKey: HooksSetup.onboardingDoneKey))
        } else {
            r.check(label, sheet == nil)
            sheet?.choose?(false)
        }
    }

    do {
        let originalRC = try Data(contentsOf: rc)
        defer {
            try? originalRC.write(to: rc, options: .atomic)
            if let originalSettings { try? originalSettings.write(to: settings, options: .atomic) }
            else { try? fm.removeItem(at: settings) }
        }
        try fm.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: otherBin, withIntermediateDirectories: true)
        try fm.copyItem(at: bin.appendingPathComponent("lmux-hook"), to: otherBin.appendingPathComponent("lmux-hook"))
        let legacy = Data(try HookInstaller.install(into: "{}", hookPath: "/old/lmux-hook").utf8)
        try legacy.write(to: settings, options: .atomic)
        defaults.set(bin.appendingPathComponent("lmux-hook").path, forKey: HooksSetup.updateOfferedKey)
        await checkMigration(bin, true, "a CLI legacy install offers migration at startup even after an old update was declined", legacy)
        await checkMigration(bin, false, "relaunch at the same installation remembers Not Now", legacy)
        await checkMigration(otherBin, true, "launching a different installation offers migration once", legacy)
        await checkMigration(bin, false, "returning to the original installation still remembers Not Now", legacy)
        await checkMigration(otherBin, false, "relaunch at the second installation also remembers Not Now", legacy)

        try Data("{}".utf8).write(to: settings, options: .atomic)
        guard let c = start(bin) else { r.check("start first-run onboarding", false); return }
        defer { c.shutdown(); c.window.orderOut(nil) }
        var codexOffers = 0
        c.offerClaudeHooksOnboarding { _ in codexOffers += 1 }
        notifyKeyWindow(c)
        guard let sheet = currentSheet(c) else { r.check("first launch opens the install sheet", false); return }
        let firstRun = (sheet.contentViewController as? NSHostingController<HooksSheetView>)?.rootView
        r.check("a launch without legacy hooks opens first-run installation", firstRun?.update == false)
        let edit = originalRC + Data("# edited while first-run preview was open\n".utf8)
        try edit.write(to: rc, options: .atomic)
        sheet.choose?(true)
        let showedAlert = await waitFor(2) { c.headlessClaudeHooksAlert != nil }
        let alert = c.headlessClaudeHooksAlert?.window
        r.check("headless Claude write failure never orders its native alert as a child window",
                alert != nil && alert?.parent == nil && alert?.isVisible == false,
                alert.map { "window \($0.windowNumber), frame \($0.frame)" } ?? "no alert")
        r.check("a first-run write failure opens the error alert and preserves the edit before offering Codex",
                showedAlert && codexOffers == 0 && (try? Data(contentsOf: rc)) == edit)
        let ok = c.headlessClaudeHooksAlert?.buttons.first
        ok?.performClick(nil)
        r.check("dismissing the first-run error continues to Codex onboarding once",
                await waitFor(2) { codexOffers == 1 } && ok != nil
                && c.headlessClaudeHooksAlert == nil
                && c.defaults.bool(forKey: HooksSetup.onboardingDoneKey))

        defaults.removeObject(forKey: HooksSetup.onboardingDoneKey)
        let malformed = Data("# >>> lmux: Claude Code hooks in lmux tabs >>>\n".utf8)
        try malformed.write(to: rc, options: .atomic)
        guard let fresh = start(bin) else { r.check("start with malformed shell startup", false); return }
        defer { fresh.shutdown(); fresh.window.orderOut(nil) }
        var offersAfterMalformedStartup = 0
        fresh.offerClaudeHooksOnboarding { _ in offersAfterMalformedStartup += 1 }
        notifyKeyWindow(fresh)
        let errorAlert = fresh.headlessClaudeHooksAlert
        r.check("malformed startup opens a preparation alert before offering Codex",
                errorAlert != nil && offersAfterMalformedStartup == 0 && currentSheet(fresh) == nil)
        let dismiss = errorAlert?.buttons.first
        dismiss?.performClick(nil)
        r.check("dismissing the preparation alert continues to Codex and preserves malformed startup bytes",
                await waitFor(2) { offersAfterMalformedStartup == 1 } && dismiss != nil
                && !fresh.defaults.bool(forKey: HooksSetup.onboardingDoneKey) && (try? Data(contentsOf: rc)) == malformed)
        try originalRC.write(to: rc, options: .atomic)
        guard let repaired = start(bin) else { r.check("start after fixing malformed startup", false); return }
        defer { repaired.shutdown(); repaired.window.orderOut(nil) }
        repaired.offerClaudeHooksOnboarding { _ in }
        notifyKeyWindow(repaired)
        r.check("repairing the startup file allows Claude to offer installation on the next launch",
                currentSheet(repaired) != nil)
        currentSheet(repaired)?.choose?(false)
    } catch {
        r.check("exercise hook onboarding with isolated fixtures", false, "\(error)")
    }
}

// @feature: session-scoped-hooks.feature
// @scenario: 安裝時一次列出兩邊的變更，同意後才寫入
// @scenario: 在安裝畫面取消，不改任何檔案
@MainActor
private func checkClaudeHooksPreview(_ r: Report, _ c: LmuxController, env: [String: String]) async {
    r.section = "Claude hooks preview"
    guard let homePath = env["LMUX_APPTEST_HOOKS_HOME"], let tmp = env["TMPDIR"] else {
        r.check("the harness supplies a test home for the hook installer", false)
        return
    }
    let home = URL(fileURLWithPath: homePath, isDirectory: true)
    let runRoot = URL(fileURLWithPath: tmp, isDirectory: true).deletingLastPathComponent().resolvingSymlinksInPath()
    let rc = home.appendingPathComponent(".zshrc")
    let bashrc = home.appendingPathComponent(".bashrc")
    let settings = URL(fileURLWithPath: HooksSetup.settingsPath())
    guard home.resolvingSymlinksInPath().path == runRoot.path + "/hooks-home",
          [rc, bashrc, settings].allSatisfy({ $0.resolvingSymlinksInPath().path.hasPrefix(runRoot.path + "/") }) else {
        r.check("the preview operates on files inside this test run", false)
        return
    }

    let personalSettings = #"{"model":"opus","hooks":{"Stop":[{"hooks":[{"type":"command","command":"say done"}]}]}}"#
    let startMarker = "# >>> lmux: Claude Code hooks in lmux tabs >>>"
    func data(_ file: URL) -> Data? { try? Data(contentsOf: file) }
    func blockCount(_ file: URL) -> Int {
        ((try? String(contentsOf: file, encoding: .utf8)) ?? "").components(separatedBy: startMarker).count - 1
    }
    func alertText(_ view: NSView) -> [String] {
        if let field = view as? NSTextField { return [field.stringValue] }
        return view.subviews.flatMap(alertText)
    }
    func verifyPendingMigration() async -> Bool {
        guard let pending = c.pendingClaudeMigration, let pane = c.pane(id: pending.paneID),
              await shellReady(pane) else { return false }
        pane.surface?.sendText("claude\r")
        return await waitFor(6) { c.pendingClaudeMigration == nil }
    }

    do {
        let originalSettings = data(settings)
        try FileManager.default.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer {
            if let pending = c.pendingClaudeMigration { c.clearClaudeMigration(pending) }
            if let originalSettings { try? originalSettings.write(to: settings) }
            else { try? FileManager.default.removeItem(at: settings) }
            if let original = c.model.workspaces.first { c.select(original) }
        }
        let originalRC = try Data(contentsOf: rc)
        let originalBashRC = data(bashrc)
        defer {
            try? originalRC.write(to: rc)
            if let originalBashRC { try? originalBashRC.write(to: bashrc) }
            else { try? FileManager.default.removeItem(at: bashrc) }
        }
        try Data(personalSettings.utf8).write(to: settings)
        try HookInstaller.apply(try HookInstaller.planInstall(settingsPath: settings.path, hookPath: "/old/lmux-hook"),
                                pristineDirectory: nil)
        let legacy = try Data(contentsOf: settings)
        let bashProfile = home.appendingPathComponent(".bash_profile")
        let originalProfile = data(bashProfile)
        defer {
            if let originalProfile { try? originalProfile.write(to: bashProfile) }
            else { try? FileManager.default.removeItem(at: bashProfile) }
        }
        try Data("# Bash login fixture\n".utf8).write(to: bashProfile)
        let loadedBash = c.runtime.reloadConfig(overrides: ["command = /bin/bash"])
        let bashPreview = try? c.planClaudeHooksPreview(install: true, settingsPath: settings.path)
        r.check("the migration checks the actual Bash login file from Ghostty command",
                loadedBash && bashPreview?.legacyRemoval?.startup == bashProfile.path)
        let loadedCustom = c.runtime.reloadConfig(overrides: ["command = /bin/bash --noprofile"])
        r.check("a command with unverified startup behavior does not offer legacy removal",
                loadedCustom && (try? c.planClaudeHooksPreview(install: true, settingsPath: settings.path)) == nil
                && data(settings) == legacy)
        let config = LmuxConfig.configFile
        guard config.resolvingSymlinksInPath().path == runRoot.path + "/session-hooks/lmux-config" else {
            r.check("the Ghostty command fixture is inside this test run", false)
            return
        }
        let baselineConfig = try Data(contentsOf: config)
        let lightTheme = home.appendingPathComponent("hooks-light")
        let darkTheme = home.appendingPathComponent("hooks-dark")
        try Data("command = /bin/zsh\n".utf8).write(to: lightTheme)
        try Data("command = /bin/bash\n".utf8).write(to: darkTheme)
        do {
            let originalAppearance = c.settings.appearance
            defer {
                try? baselineConfig.write(to: config, options: .atomic)
                c.setAppearance(originalAppearance)
            }
            func checkTheme(_ appearance: String, command expectedCommand: String, startup expectedStartup: URL) {
                let command = c.runtime.app.flatMap { ghostty_app_lmux_shell_command($0) }
                    .flatMap { String(validatingCString: $0) }
                let label = "the \(appearance) Ghostty theme selects \(expectedStartup.lastPathComponent) for migration"
                do {
                    let preview = try c.planClaudeHooksPreview(install: true, settingsPath: settings.path)
                    let startup = preview.legacyRemoval?.startup
                    r.check(label, command == expectedCommand && startup == expectedStartup.path,
                            "command: \(command ?? "none"), startup: \(startup ?? "none")")
                } catch {
                    r.check(label, false, "command: \(command ?? "none"), preview failed: \(error)")
                }
            }
            let fixture = "theme = light:\(lightTheme.path),dark:\(darkTheme.path)\n"
            try Data(fixture.utf8).write(to: config, options: .atomic)
            // A config reload takes its color scheme from the app's effective appearance.
            c.setAppearance(.light)
            if c.runtime.reloadConfig() {
                checkTheme("light", command: "/bin/zsh", startup: rc)
                c.setAppearance(.dark)
                checkTheme("dark", command: "/bin/bash", startup: bashProfile)
            } else {
                r.check("load the light and dark Ghostty theme fixture", false)
            }
        }
        guard c.runtime.reloadConfig(overrides: ["command = /bin/zsh"]) else {
            r.check("restore the zsh migration fixture", false)
            return
        }
        try FileManager.default.removeItem(at: bashProfile)
        let preview = try c.planClaudeHooksPreview(install: true, settingsPath: settings.path)
        c.beginClaudeHooksPreview(preview)
        guard let cancelled = c.window.childWindows?.last as? HooksSheetWindow else {
            r.check("the Claude preview opens the app's hook sheet", false)
            return
        }
        r.check("opening the sheet leaves the startup file and legacy settings byte for byte",
                data(rc) == originalRC && data(settings) == legacy)
        cancelled.choose?(false)
        r.check("cancelling the sheet leaves both files byte for byte",
                c.window.childWindows?.contains(cancelled) != true && data(rc) == originalRC && data(settings) == legacy)

        c.beginClaudeHooksPreview(try c.planClaudeHooksPreview(install: true, settingsPath: settings.path))
        guard let confirmed = c.window.childWindows?.last as? HooksSheetWindow else {
            r.check("open the install preview again", false)
            return
        }
        guard let sheetContent = confirmed.contentView else {
            r.check("the install sheet mounts its content", false)
            return
        }
        func diffDocument() -> NSTextView? {
            sheetContent.layoutSubtreeIfNeeded()
            return descendants(NSScrollView.self, in: sheetContent)
                .compactMap { $0.documentView as? NSTextView }
                .first
        }
        func diffRows() -> [String] { diffDocument()?.string.components(separatedBy: "\n") ?? [] }
        var viewportDetails: [String] = []
        func reveal(_ text: String, in document: NSTextView) -> Bool {
            let range = (document.string as NSString).range(of: text)
            guard range.location != NSNotFound, let scroll = document.enclosingScrollView,
                  let layout = document.layoutManager, let container = document.textContainer else { return false }
            let marker = NSRange(location: range.location, length: 3)
            document.scrollRangeToVisible(marker)
            let glyphs = layout.glyphRange(forCharacterRange: marker, actualCharacterRange: nil)
            let origin = document.textContainerOrigin
            let rect = layout.boundingRect(forGlyphRange: glyphs, in: container).offsetBy(dx: origin.x, dy: origin.y)
            viewportDetails.append("text \(rect), scroll viewport \(scroll.documentVisibleRect)")
            return scroll.documentVisibleRect.intersects(rect)
        }
        let rcHeader = "--- \(rc.path)"
        let settingsHeader = "--- \(settings.path)"
        r.check("the file diffs are initially collapsed", !diffRows().contains(rcHeader) && !diffRows().contains(settingsHeader))
        let disclosure = descendants(NSButton.self, in: sheetContent).first { $0.title == "Show file changes" }
        disclosure?.performClick(nil)
        let diffsVisible = await waitFor(2) {
            let rows = diffRows()
            guard let rcIndex = rows.firstIndex(of: rcHeader),
                  let settingsIndex = rows.firstIndex(of: settingsHeader), rcIndex < settingsIndex else { return false }
            return rows[rcIndex..<settingsIndex].contains("+\(startMarker)")
                && rows[settingsIndex...].contains { $0.hasPrefix("-") && $0.contains(HookInstaller.marker) }
        }
        let canScrollToBothFiles = diffDocument().map {
            reveal(rcHeader, in: $0) && reveal(settingsHeader, in: $0) && reveal(HookInstaller.marker, in: $0)
        } == true
        let verifiedPreview = diffsVisible && disclosure?.title == "Hide file changes" && canScrollToBothFiles
        r.check("expanding the actual sheet shows the startup addition and legacy removal in order",
                verifiedPreview, verifiedPreview ? "" : viewportDetails.joined(separator: "\n"))
        r.check("expanding the diff leaves both files unchanged", data(rc) == originalRC && data(settings) == legacy)
        guard verifiedPreview else {
            confirmed.choose?(false)
            return
        }
        confirmed.choose?(true)
        r.check("confirmation leaves legacy settings intact until a new pane proves scoped delivery",
                blockCount(rc) == 1 && data(settings) == legacy)
        if let pending = c.pendingClaudeMigration, let pane = c.pane(id: pending.paneID), await shellReady(pane) {
            pane.surface?.sendText("claude legacy-only\r")
            r.check("receiving only the legacy hook does not complete migration",
                    await waitFor(5) { pane.hooksHeard } && data(settings) == legacy && c.pendingClaudeMigration != nil)
        } else {
            r.check("a separate pane checks real shell startup", false)
        }
        r.check("confirm installs one startup block and preserves the personal Stop handler",
                await verifyPendingMigration() && blockCount(rc) == 1 && data(settings) == Data(personalSettings.utf8))

        // Two startup files precede legacy removal so a stale second file also checks
        // that the unattempted settings change is left alone.
        try originalRC.write(to: rc)
        try legacy.write(to: settings)
        let originalBash = "# Bash fixture\n"
        let editedBash = originalBash + "# edited while the preview was open\n"
        try Data(originalBash.utf8).write(to: bashrc)
        c.beginClaudeHooksPreview(try c.planClaudeHooksPreview(install: true, settingsPath: settings.path))
        guard let partial = c.window.childWindows?.last as? HooksSheetWindow else {
            r.check("open the preview for three files", false)
            return
        }
        try Data(editedBash.utf8).write(to: bashrc)
        partial.choose?(true)
        let showedFailure = await waitFor(2) { c.headlessClaudeHooksAlert != nil }
        let failure = c.headlessClaudeHooksAlert?.window
        let message = failure?.contentView.map(alertText)?.joined(separator: "\n") ?? ""
        r.check("the stale-file alert names the failed path, the completed path, and how to retry",
                showedFailure && message.contains(bashrc.path) && message.contains(rc.path)
                && message.contains("changed since") && message.contains("Install Claude Code Hooks"), message)
        r.check("the first write succeeded, the stale file is intact, and legacy removal was skipped",
                blockCount(rc) == 1 && data(bashrc) == Data(editedBash.utf8) && data(settings) == legacy)

        c.headlessClaudeHooksAlert?.buttons.first?.performClick(nil)
        let retry = try c.planClaudeHooksPreview(install: true, settingsPath: settings.path)
        r.check("reopening the preview only shows the remaining files", retry.paths == [bashrc.path, settings.path])
        c.beginClaudeHooksPreview(retry)
        guard let retried = c.window.childWindows?.last as? HooksSheetWindow else {
            r.check("open the updated preview", false)
            return
        }
        retried.choose?(true)
        r.check("confirming the updated preview completes the migration and preserves the edit",
                await verifyPendingMigration() && blockCount(rc) == 1 && blockCount(bashrc) == 1
                && data(settings) == Data(personalSettings.utf8)
                && data(bashrc)?.starts(with: Data(editedBash.utf8)) == true)

        try legacy.write(to: settings)
        let scoped = c.paths.stateDir.appendingPathComponent("claude-hooks.json")
        let savedScoped = scoped.appendingPathExtension("saved")
        c.beginClaudeHooksPreview(try c.planClaudeHooksPreview(install: true, settingsPath: settings.path))
        guard let blocked = c.window.childWindows?.last as? HooksSheetWindow else {
            r.check("open the migration preview before blocking scoped settings", false)
            return
        }
        try FileManager.default.moveItem(at: scoped, to: savedScoped)
        defer {
            try? FileManager.default.removeItem(at: scoped)
            try? FileManager.default.moveItem(at: savedScoped, to: scoped)
        }
        try FileManager.default.createDirectory(at: scoped, withIntermediateDirectories: false)
        try Data("occupied".utf8).write(to: scoped.appendingPathComponent("keep"))
        blocked.choose?(true)
        let scopedFailure = await waitFor(2) { c.headlessClaudeHooksAlert != nil }
        let scopedMessage = c.headlessClaudeHooksAlert?.window.contentView.map(alertText)?.joined(separator: "\n") ?? ""
        r.check("confirmation preserves legacy hooks if scoped settings cannot be written",
                scopedFailure && data(settings) == legacy && scopedMessage.contains(scoped.path), scopedMessage)
        c.headlessClaudeHooksAlert?.buttons.first?.performClick(nil)

        try FileManager.default.removeItem(at: scoped)
        try legacy.write(to: settings)
        c.beginClaudeHooksPreview(try c.planClaudeHooksPreview(install: true, settingsPath: settings.path))
        guard let recovered = c.window.childWindows?.last as? HooksSheetWindow, let hook = c.paths.hookBinary else {
            r.check("reopen the migration after unblocking scoped settings", false)
            return
        }
        recovered.choose?(true)
        let scopedMode = (try? FileManager.default.attributesOfItem(atPath: scoped.path))?[.posixPermissions] as? Int
        r.check("retry creates private scoped settings before removing legacy hooks",
                data(scoped) == Data(SessionHooks.settingsJSON(hookPath: hook).utf8) && scopedMode == 0o600
                && data(settings) == legacy)
        let preparedRC = try Data(contentsOf: rc)
        try (preparedRC + Data("\n# changed during verification\n".utf8)).write(to: rc)
        r.check("a startup edit invalidates scoped delivery evidence",
                await verifyPendingMigration() && data(settings) == legacy)
    } catch {
        r.check("exercise the Claude install preview", false, "\(error)")
    }
}

// @feature: session-scoped-hooks.feature
// @scenario: 終端機 tab 收不到 Claude hook 時，提議安裝 lmux 啟動區塊
@MainActor
private func checkClaudeHooksHint(_ r: Report, _ c: LmuxController) async {
    r.section = "hooks hint"
    c.hooksHintDelay = 1.5
    let fakeDir = c.paths.stateDir.appendingPathComponent("fake bin", isDirectory: true)
    try? FileManager.default.createDirectory(at: fakeDir, withIntermediateDirectories: true)
    let fake = fakeDir.appendingPathComponent("claude")
    // A claude that titles the terminal and waits, sending no hook.
    try? "#!/bin/sh\nprintf '\\033]0;✳ Claude Code\\007'\nread x\n".write(to: fake, atomically: true, encoding: .utf8)
    chmod(fake.path, 0o755)
    let hw = c.newWorkspace()
    let hp = hw.panes[0]
    _ = await shellReady(hp)
    hp.surface!.sendText("'\(fake.path)'\r")
    r.check("a claude with no hook event for a while gets one hint card", await waitFor(8) { c.cardShown(hp) })
    let text = (hp.view.overlay.card?.message.stringValue ?? "") + " " + (hp.view.overlay.card?.detail.stringValue ?? "")
    r.check("the hint offers the lmux shell startup block",
            text.contains("isn’t receiving Claude Code hooks") && text.contains("shell startup")
                && hp.view.overlay.card?.confirm.title == "Install Hooks…"
                && !text.contains("CLAUDE_CONFIG_DIR"), text)
    r.check("…and no check is left pending (nothing runs while the pane is idle)", hp.hooksHintCheck == nil)
    // Calm: it never takes the keyboard. ⏎ goes on to claude (the fake reads a line and exits).
    r.check("…with Dismiss and no key hints (⏎ / esc stay Claude's)",
            hp.view.overlay.card?.cancel.title == "Dismiss" && hp.view.overlay.card?.confirm.shortcut == nil
                && hp.surface!.keyInterceptor == nil)
    c.window.makeFirstResponder(hp.surface)
    await type("\r", window: c.window)
    func claudeRuns() -> Bool {
        let fg = hp.surface!.foregroundPID
        return fg > 0 && ClaudeProcess.isClaude(ClaudeProcess.representative(ofGroup: fg) ?? fg)
    }
    r.check("…⏎ goes to the terminal (claude read it and exited), the card stays",
            await waitFor(3) { !claudeRuns() } && c.cardShown(hp))
    hp.view.overlay.card?.cancel.performClick()
    c.considerHooksHint(hp)
    await sleepMs(2500)
    r.check("dismissed: never again for that pane", !c.cardShown(hp) && hp.hooksHintCheck == nil)
    // A pane whose claude sends hooks: no hint.
    let okw = c.newWorkspace()
    let okp = okw.panes[0]
    _ = await shellReady(okp)
    _ = sendHook(pane: okp.id, hook("SessionStart", session: "hint-ok"))
    _ = await waitFor(3) { okp.hooksHeard }
    okp.surface!.sendText("'\(fake.path)'\r")
    await sleepMs(3500)
    r.check("a pane that sent a hook event never gets the hint (and arms no check)", !c.cardShown(okp) && okp.hooksHintCheck == nil)
    // Codex is not Claude Code: a codex sending no hooks gets no Claude hooks hint (it has its own notice).
    let codexFake = fakeDir.appendingPathComponent("codex")
    try? "#!/bin/sh\nprintf '\\033]0;codex\\007'\nread x\n".write(to: codexFake, atomically: true, encoding: .utf8)
    chmod(codexFake.path, 0o755)
    let cw = c.newWorkspace()
    let cp = cw.panes[0]
    _ = await shellReady(cp)
    cp.surface!.sendText("'\(codexFake.path)'\r")
    await sleepMs(3500)
    r.check("a codex pane never gets the Claude hooks hint", !cp.hooksHinted && cp.hooksHintCheck == nil
            && !(cp.view.overlay.card?.message.stringValue ?? "").contains("Claude Code hooks"))
    c.closeWorkspace(cw)
    c.closeWorkspace(hw)
    c.closeWorkspace(okw)
}

@MainActor
func runNewUser() async -> Int32 {
    let r = Report()
    let env = ProcessInfo.processInfo.environment
    if let mode = env["LMUX_APPTEST_SESSION_HOOKS"] {
        return await runSessionHooks(mode, env: env)
    }
    let xdg = URL(fileURLWithPath: env["XDG_CONFIG_HOME"] ?? "", isDirectory: true)
    guard !xdg.path.isEmpty, xdg.path != NSHomeDirectory() + "/.config" else {
        print("lmux-apptest --newuser: set XDG_CONFIG_HOME to a temp dir (apptest.sh does)")
        return 2
    }
    let c = makeController()
    let w = c.window!
    c.assumeAppActive = true

    // ---------------------------------------------------------- README shortcut table
    r.section = "readme shortcuts"
    let ws1 = c.model.workspaces[0]
    _ = await shellReady(ws1.panes[0])
    r.check("a fresh start has one workspace, its shell focused", c.model.workspaces.count == 1 && firstResponderPane(c) === ws1.panes[0])
    await press("n", .command, window: w)
    r.check("⌘N: new workspace", c.model.workspaces.count == 2 && c.model.selected !== ws1)
    let ws2 = c.model.selected!
    _ = await shellReady(ws2.panes[0])
    await press("d", .command, window: w)
    r.check("⌘D: split right", ws2.panes.count == 2)
    _ = await shellReady(ws2.focusedPane!)
    await press("d", [.command, .shift], window: w)
    r.check("⇧⌘D: split down", ws2.panes.count == 3)
    let last = ws2.focusedPane!
    _ = await shellReady(last)
    await press("[", .command, window: w)
    r.check("⌘[: previous pane", ws2.focusedPane !== last && firstResponderPane(c) === ws2.focusedPane)
    await press("]", .command, window: w)
    r.check("⌘]: next pane", ws2.focusedPane === last)
    await press("w", .command, window: w)
    r.check("⌘W: closes the pane (idle shell: no question asked)", await waitFor(3) { ws2.panes.count == 2 }, "\(ws2.panes.count)")
    r.check("…and focus lands on a remaining pane of the workspace", firstResponderPane(c).map { p in ws2.panes.contains { $0 === p } } ?? false)
    await press("w", [.command, .shift], window: w)
    r.check("⇧⌘W: closes the workspace", await waitFor(3) { c.model.workspaces.count == 1 && c.model.selected === ws1 },
            "\(c.model.workspaces.count)")

    for _ in 0..<9 { c.newWorkspace() }
    _ = await shellReady(c.model.workspaces.last!.panes[0])
    c.select(ws1)
    for i in 1...8 {
        await press(Character("\(i)"), .command, window: w)
        if c.model.selected !== c.model.workspaces[i - 1] { r.check("⌘\(i) selects workspace \(i)", false); break }
        if i == 8 { r.check("⌘1–⌘8 select workspaces 1–8", true) }
    }
    await press("9", .command, window: w)
    r.check("⌘9: the last workspace (10th)", c.model.selected === c.model.workspaces.last)
    await press("]", [.command, .control], window: w)
    r.check("⌃⌘]: next workspace wraps to the first", c.model.selected === c.model.workspaces.first)
    await press("[", [.command, .control], window: w)
    r.check("⌃⌘[: previous workspace wraps to the last", c.model.selected === c.model.workspaces.last)
    await press("]", [.command, .shift], window: w)
    r.check("⇧⌘] is the pane's next tab (cmux), not a workspace: one tab here, nothing moves",
            c.model.selected === c.model.workspaces.last)

    let target = c.model.workspaces[3]
    let tp = target.panes[0]
    _ = sendHook(pane: tp.id, hook("UserPromptSubmit", session: "nu-1"))
    _ = sendHook(pane: tp.id, hook("PermissionRequest", session: "nu-1", #""tool_name":"Bash""#))
    _ = await waitFor(3) { tp.needsInput }
    await press("j", [.command, .shift], window: w)
    r.check("⇧⌘J: jumps to the agent that needs you", c.model.selected === target, c.model.selected?.title ?? "nil")
    let doneWS = c.model.workspaces[6]
    let dp = doneWS.panes[0]
    _ = sendHook(pane: dp.id, hook("UserPromptSubmit", session: "nu-2"))
    _ = sendHook(pane: dp.id, hook("Stop", session: "nu-2", #""last_assistant_message":"Done.""#))
    _ = await waitFor(3) { dp.unread > 0 }
    await press("u", [.command, .shift], window: w)
    r.check("⇧⌘U: jumps to the latest unread", c.model.selected === doneWS && dp.unread == 0, "unread=\(dp.unread)")
    await press("s", [.command, .control], window: w)
    r.check("⌃⌘S: hides the sidebar", !c.model.sidebarVisible)
    await press("s", [.command, .control], window: w)
    r.check("⌃⌘S again: shows it", c.model.sidebarVisible)
    await press("s", [.command, .control], window: w)
    let req = c.history.focusRequest
    await press("h", [.command, .shift], window: w)
    r.check("⇧⌘H: History search (brings a hidden sidebar back)", c.model.sidebarVisible && c.history.focusRequest == req + 1)
    c.focusCurrent()
    await press("f", .command, window: w)
    r.check("⌘F: find in scrollback", c.model.selected?.focusedPane?.view.overlay.findBar != nil)
    c.model.selected?.focusedPane?.view.overlay.findBar?.onClose?()
    c.focusCurrent()
    await press(",", .command, window: w)
    r.check("⌘,: Settings", c.settingsWindow != nil)

    // ---------------------------------------------------- a keybind in the user's Ghostty config
    r.section = "user keybind"
    let ghosttyDir = xdg.appendingPathComponent("ghostty", isDirectory: true)
    try? FileManager.default.createDirectory(at: ghosttyDir, withIntermediateDirectories: true)
    try? "keybind = super+t=new_window\nkeybind = super+shift+d=unbind\n"
        .write(to: ghosttyDir.appendingPathComponent("config"), atomically: true, encoding: .utf8)
    c.reloadTerminalConfig()
    await sleepMs(300)
    c.focusCurrent()
    let n0 = c.model.workspaces.count
    await press("t", .command, window: w)
    r.check("after a config reload, the user's ⌘T = new_window opens a workspace", c.model.workspaces.count == n0 + 1)
    let menuNew = NSApp.mainMenu?.items.compactMap(\.submenu).flatMap(\.items).first { $0.title == "New Workspace" }
    r.check("…and the menu shows the user's key for New Workspace", menuNew?.keyEquivalent == "t",
            "menu: \(menuNew?.keyEquivalent ?? "nil")")
    let menuDown = NSApp.mainMenu?.items.compactMap(\.submenu).flatMap(\.items).first { $0.title == "Split Down" }
    r.check("…an unbound ⇧⌘D loses its menu key", menuDown?.keyEquivalent == "", "menu: \(menuDown?.keyEquivalent ?? "nil")")
    let wsK = c.model.selected!
    _ = await shellReady(wsK.panes[0])
    await press("d", [.command, .shift], window: w)
    r.check("…and ⇧⌘D no longer splits", wsK.panes.count == 1, "\(wsK.panes.count)")
    await press("j", [.command, .shift], window: w)
    r.check("lmux's own shortcuts still work with a user config (⇧⌘J)", c.model.selected === target)
    try? FileManager.default.removeItem(at: ghosttyDir)
    c.reloadTerminalConfig()
    await sleepMs(300)

    // ---------------------------------------------------------------- edge cases
    r.section = "edge cases"
    for ws in c.model.workspaces.dropFirst() { c.closeWorkspace(ws) }
    let lone = c.model.workspaces[0]
    c.closeWorkspace(lone)
    r.check("closing the last workspace leaves one fresh workspace, selected and focused",
            c.model.workspaces.count == 1 && c.model.selected === c.model.workspaces[0] && c.model.workspaces[0] !== lone
            && firstResponderPane(c) === c.model.workspaces[0].panes[0])

    let base = URL(fileURLWithPath: c.paths.stateDir.path).appendingPathComponent("새 폴더 (1) — ünï", isDirectory: true)
    try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    let wsK2 = c.newWorkspace(cwd: base.path)
    let kp = wsK2.panes[0]
    _ = await shellReady(kp)
    kp.surface!.sendText("echo \"PWD=$PWD\"\r")
    r.check("a Korean path with spaces opens as the shell's directory", await waitFor(3) { kp.surface!.readText().contains("PWD=" + base.path) },
            String(kp.surface!.readText().suffix(200)))
    let long = String(repeating: "아주 긴 워크스페이스 이름 very long title 🚀 ", count: 12)
    c.renameWorkspace(wsK2, to: long)
    let sidebarW = c.root.sidebarHost.frame.width
    c.root.layoutSubtreeIfNeeded()
    r.check("a 400-character title doesn't widen the sidebar", c.root.sidebarHost.frame.width == sidebarW,
            "\(sidebarW) -> \(c.root.sidebarHost.frame.width)")
    c.saveNow()
    let saved = (try? String(contentsOf: c.paths.layoutFile, encoding: .utf8)) ?? ""
    r.check("…and both round-trip through layout.json", saved.contains("새 폴더 (1)") && saved.contains("very long title"))

    w.setFrame(NSRect(x: 0, y: 0, width: 420, height: 260), display: false)
    c.root.layoutSubtreeIfNeeded()
    let pv = kp.view
    r.check("a narrow window still leaves the terminal a usable width", pv.frame.width >= 120 && pv.frame.height > 50,
            "\(pv.frame)")
    w.setFrame(NSRect(x: 0, y: 0, width: 1280, height: 800), display: false)

    let t0 = Date()
    while c.model.workspaces.count < 100 { c.newWorkspace(select: false) }
    r.check("100 workspaces open", c.model.workspaces.count == 100, "\(Date().timeIntervalSince(t0))s")
    await press("9", .command, window: w)
    r.check("…⌘9 reaches the 100th", c.model.selected === c.model.workspaces.last)
    c.saveNow()
    let file = try? JSONDecoder().decode(LayoutFile.self, from: Data(contentsOf: c.paths.layoutFile))
    r.check("…and all 100 are saved for the next launch", file?.workspaces.count == 100, "\(file?.workspaces.count ?? -1)")
    for ws in c.model.workspaces.dropFirst() { c.closeWorkspace(ws) }

    await checkClaudeHooksHint(r, c)

    // ------------------------------------------------------- run straight from Downloads
    r.section = "first launch"
    let translocated = "/private/var/folders/x7/abc/T/AppTranslocation/0D2F-11AA/d/lmux.app/Contents/Resources/bin/lmux-hook"
    r.check("lmux opened where it was unzipped (App Translocation) doesn't install hooks into that temporary path",
            HooksSetup.runsFromTemporaryCopy(translocated))
    r.check("…from Applications (or a build dir) it does",
            !HooksSetup.runsFromTemporaryCopy("/Applications/lmux.app/Contents/Resources/bin/lmux-hook")
            && !HooksSetup.runsFromTemporaryCopy(c.paths.hookBinary ?? ""))

    // ------------------------------------------------------------------- cmux leftovers
    r.section = "cmux leftovers"
    let fm = FileManager.default
    let home = c.paths.stateDir.appendingPathComponent("cmux-broken", isDirectory: true)
    let src = CmuxSources(home: home)
    for u in src.allFiles { try? fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true) }
    try? "{ \"app\": { \"appearance\": ".write(to: src.settingsFiles[0], atomically: true, encoding: .utf8)  // truncated
    try? "{\"windows\": [{\"tabManager\": {\"workspaces\": [".write(to: src.session, atomically: true, encoding: .utf8)
    try? "".write(to: src.ghosttyConfig, atomically: true, encoding: .utf8)
    try? Data("not a plist".utf8).write(to: src.defaultsPlist)
    let plan = CmuxImport.plan(src)
    r.check("broken / empty cmux files: nothing to import", CmuxImportPlan.Section.allCases.allSatisfy { !plan.has($0) })
    r.check("…so the first launch doesn't offer an import sheet with nothing in it", !c.shouldOfferCmuxImport(src))

    // A session whose only workspace is a browser, and one whose window sat on a display that's gone.
    let session = """
    {"windows": [{"frame": {"x": 9000, "y": 9000, "width": 1200, "height": 800},
      "tabManager": {"workspaces": [
        {"workspaceId": "web", "layout": {"pane": {"panelIds": ["b1"]}}, "panels": [{"id": "b1", "type": "browser"}]},
        {"workspaceId": "term", "currentDirectory": "/tmp", "layout": {"pane": {"panelIds": ["t1"]}},
         "panels": [{"id": "t1", "type": "terminal"}]}]}}]}
    """
    try? fm.removeItem(at: src.settingsFiles[0])
    try? session.write(to: src.session, atomically: true, encoding: .utf8)
    let plan2 = CmuxImport.plan(src)
    r.check("a browser-only cmux workspace is skipped, the terminal one comes along",
            plan2.workspaces.map(\.id) == ["cmux-term"], "\(plan2.workspaces.map(\.id))")
    r.check("cmux's window frame off every screen isn't applied (the window would vanish)",
            plan2.windowFrame.map { f in NSScreen.screens.contains { $0.frame.intersects(f) } } ?? true,
            "\(plan2.windowFrame.map { "\($0)" } ?? "nil") screens: \(NSScreen.screens.map(\.frame))")

    print("INFO  [harness] \(MouseQueue.environment)")
    print("\nRESULT: \(r.failed == 0 ? "PASS" : "FAIL") (\(r.passed)/\(r.passed + r.failed) checks passed)")
    return r.failed == 0 ? 0 : 1
}
