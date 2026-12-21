# Titlebar Center Chip Full Path Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Show the full home-relative working directory path (`~/...`) or full external absolute path in `TitlebarCenterChip` without collapsing intermediate directories into `…`.

**Architecture:** `TitlebarCenterChip` currently passes `abbreviateHome(cwd)` through `compactPath(...)` before rendering, which collapses paths deeper than three components into `~/…/<last>`. We will expose `TitlebarCenterChip.displayPath(for:)` returning `abbreviateHome(cwd)` directly, render it in `TitlebarCenterChip.body`, and verify both path formatting (`@behavior`) and wide-window mounted capsule layout (`@e2e`) in `App/Sources/lmux-apptest/LiquidGlass.swift`.

**Tech Stack:** Swift 6 / SwiftUI / AppKit (`LmuxUI`, `lmux-apptest`)

## Quality Principles

**Testing:** Tests verify behavior (return values, state changes, responses), not wiring.
If the main assertion is `toHaveBeenCalledWith`, rewrite to assert on the function's output.

**Code:** No single new file exceeds ~300 lines. If it grows past that, split into focused sub-modules.

## Global Constraints

- Preserve `~` home-directory abbreviation (`abbreviateHome(cwd)`) for paths under the user's home directory, and preserve full absolute paths for paths outside the user's home directory.
- Do not collapse intermediate path components into `…` before SwiftUI layout.
- Preserve existing narrow-window protection (`.lineLimit(1)`, `.truncationMode(.head)`, and `computeChipLayout` thresholds).
- Keep all scenario traceability annotations (`@feature`, `@scenario`, `@covered-by`) valid under `lint-features.mjs --require-covered-by`.

---

### Task 1: Expose and render full path in `TitlebarCenterChip` (`@behavior` + `@e2e`)

**Files:**
- Modify: `App/Sources/LmuxUI/TitlebarView.swift:54-146`
- Test: `App/Sources/lmux-apptest/LiquidGlass.swift:370-405`
- Modify: `beat/changes/archive/2026-12-21-titlebar-chip-full-path/features/titlebar-chip-full-path.feature` (add `# @covered-by:` annotations)

**Interfaces:**
- Consumes: `abbreviateHome(_ path: String) -> String` in `App/Sources/LmuxUI/GitBranch.swift`
- Produces: `public static func displayPath(for cwd: String) -> String` on `TitlebarCenterChip`

- [x] **Step 1: Write the failing tests with `@feature` / `@scenario` annotations in `App/Sources/lmux-apptest/LiquidGlass.swift`**

Add the `@e2e` annotations above the existing wide-titlebar expansion check (`LiquidGlass.swift:371`) and add the two `@behavior` checks immediately after it:

```swift
        // @feature: titlebar-chip-full-path.feature
        // @scenario: 視窗寬度充足時標題列資訊膠囊自然展開容納完整路徑
        // Wide titlebar lets the capsule expand beyond 400pt and render the full deep path
        // (noticeably wider than a shallow path with the same leaf) without overlapping buttons.
        let savedBranchForChip = wsTitle.focusedPane?.branch
        let savedCwdForChip = wsTitle.focusedPane?.cwd
        let savedWinFrame = w.frame
        w.setFrame(NSRect(x: savedWinFrame.origin.x, y: savedWinFrame.origin.y, width: 1200, height: savedWinFrame.height), display: false)
        wsTitle.customTitle = "jkopay-agents"
        wsTitle.focusedPane?.branch = "beat/a2a-client-to-api-common"
        wsTitle.focusedPane?.cwd = NSHomeDirectory() + "/a2a-client-to-api-common"
        c.root.updateHeader()
        c.root.layoutSubtreeIfNeeded()
        c.root.centerChipHost.displayIfNeeded()
        _ = await waitFor(2) {
            c.root.layoutSubtreeIfNeeded()
            CATransaction.flush()
            return c.root.chipState.renderedPillWidth > 300
        }
        let shallowPillWidth = c.root.chipState.renderedPillWidth

        wsTitle.focusedPane?.cwd = NSHomeDirectory() + "/work/jkopay-agents/.worktrees/a2a-client-to-api-common"
        c.root.updateHeader()
        c.root.layoutSubtreeIfNeeded()
        c.root.centerChipHost.displayIfNeeded()
        let expandedForFullPath = await waitFor(2) {
            c.root.layoutSubtreeIfNeeded()
            CATransaction.flush()
            return c.root.centerChipHost.frame.width > 400
                && c.root.chipState.renderedPillWidth > shallowPillWidth + 100
        }
        let chipDoesNotOverlapButtons = c.root.centerChipHost.frame.minX >= c.root.cluster.frame.maxX
            && c.root.centerChipHost.frame.maxX <= c.root.rightClusterHost.frame.minX
        r.check("TitlebarCenterChip sizes to content beyond 400pt and expands for full deep path without overlapping buttons",
                expandedForFullPath && chipDoesNotOverlapButtons,
                "frameW=\(c.root.centerChipHost.frame.width) shallowW=\(shallowPillWidth) deepW=\(c.root.chipState.renderedPillWidth) noOverlap=\(chipDoesNotOverlapButtons)")
```

And add the two `@behavior` checks:

```swift
    // @feature: titlebar-chip-full-path.feature
    // @scenario: 深層家目錄路徑在標題列資訊膠囊中完整顯示不省略中間層級
    let deepHomeCwd = NSHomeDirectory() + "/work/jkopay-agents/.worktrees/done-reply-no-respin"
    let shownDeepHomePath = TitlebarCenterChip.displayPath(for: deepHomeCwd)
    let shownHomeOnly = TitlebarCenterChip.displayPath(for: NSHomeDirectory())
    r.check("TitlebarCenterChip.displayPath keeps full home-relative path without middle ellipsis",
            shownDeepHomePath == "~/work/jkopay-agents/.worktrees/done-reply-no-respin"
                && !shownDeepHomePath.contains("…")
                && shownHomeOnly == "~",
            "got=\(shownDeepHomePath) home=\(shownHomeOnly)")

    // @feature: titlebar-chip-full-path.feature
    // @scenario: 家目錄以外的絕對路徑在標題列資訊膠囊中完整顯示
    let deepExternalCwd = "/opt/projects/jkopay-agents/.worktrees/done-reply-no-respin"
    let shownDeepExternalPath = TitlebarCenterChip.displayPath(for: deepExternalCwd)
    let homePrefixSibling = NSHomeDirectory() + "-other/work/repo/sub"
    let shownSiblingPath = TitlebarCenterChip.displayPath(for: homePrefixSibling)
    r.check("TitlebarCenterChip.displayPath keeps full external absolute path without middle ellipsis",
            shownDeepExternalPath == deepExternalCwd
                && !shownDeepExternalPath.contains("…")
                && shownSiblingPath == homePrefixSibling,
            "got=\(shownDeepExternalPath) sibling=\(shownSiblingPath)")
```

- [x] **Step 2: Run build to verify RED (fails before implementation)**

Run: `swift build --package-path App --product lmux-apptest`
Expected: FAIL with `type 'TitlebarCenterChip' has no member 'displayPath'`

- [x] **Step 3: Implement `TitlebarCenterChip.displayPath(for:)` and use it in `TitlebarCenterChip.body`**

In `App/Sources/LmuxUI/TitlebarView.swift`:

```swift
    public static func displayPath(for cwd: String) -> String {
        abbreviateHome(cwd)
    }
```

And replace `Text(compactPath(abbreviateHome(cwd)))` in `body`:

```swift
                Text(Self.displayPath(for: cwd))
                    .font(.system(size: 12, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.head)
                    .foregroundStyle(T.Colors.textSecondary.color)
```

- [x] **Step 4: Add `# @covered-by:` annotations to `beat/changes/archive/2026-12-21-titlebar-chip-full-path/features/titlebar-chip-full-path.feature` and lint**

Add `# @covered-by: App/Sources/lmux-apptest/LiquidGlass.swift` between the tag line and `場景:` line for all three scenarios.

Run: `node /Users/jamis.liao/.agents/skills/upbeat-design/scripts/lint-features.mjs --require-covered-by beat/changes/archive/2026-12-21-titlebar-chip-full-path/features/titlebar-chip-full-path.feature`
Expected: `1 feature file(s), 0 error(s), 0 warning(s)`

- [x] **Step 5: Run `App/scripts/apptest.sh --liquid-glass` and `App/scripts/apptest.sh --titlebar` to verify GREEN**

Run: `App/scripts/apptest.sh --liquid-glass && App/scripts/apptest.sh --titlebar`
Expected: `RESULT: PASS` in both suites with all `TitlebarCenterChip` checks passing.

- [x] **Step 6: Commit implementation and tests**

```bash
git add App/Sources/LmuxUI/TitlebarView.swift App/Sources/lmux-apptest/LiquidGlass.swift beat/changes/archive/2026-12-21-titlebar-chip-full-path/features/titlebar-chip-full-path.feature
git commit -m "fix(titlebar-chip-full-path): show full working directory path in titlebar chip"
```
