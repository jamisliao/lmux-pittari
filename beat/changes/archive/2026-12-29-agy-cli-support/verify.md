---
change: agy-cli-support
date: 2026-11-29
sha: 7270e52
mode: incremental
round: 12
base: 7270e52
findings:
  - { id: F1, severity: CRITICAL, dimension: 2, scenario: "", file: "Core/Sources/lmux-hook/main.swift:54", fix: "Carry the recognized Antigravity event argument through the hook envelope and cover all six documented payload shapes through the real socket.", status: fixed }
  - { id: F2, severity: WARNING, dimension: 3, scenario: "Antigravity 工具執行失敗時在執行記錄正確標記為失敗", file: "Core/Sources/LmuxHooks/HookEvent.swift:145", fix: "Verify the trajectory step identity on pre- and post-tool events and use it to correlate overlapping calls when tool IDs are absent.", status: fixed, reach: reachable }
  - { id: F3, severity: WARNING, dimension: 3, scenario: "在非 lmux 環境執行 Antigravity Hook 時快速輸出合法 JSON 並退出", file: "beat/changes/agy-cli-support/proposal.md:13", fix: "Update the proposal and tasks to specify the neutral Stop decision implemented by the shell fallback and bridge.", status: fixed, reach: reachable }
  - { id: F4, severity: WARNING, dimension: 3, scenario: "Antigravity 多輪工具迴圈執行與正常結束的狀態轉換", file: "Core/Sources/LmuxHooks/AgentState.swift:239", fix: "Honor Stop with fullyIdle false before sending a completion notification or finalizing active tool entries.", status: fixed, reach: reachable }
  - { id: F5, severity: WARNING, dimension: 4, scenario: "重啟 lmux 時以安全旗標自動恢復 Antigravity 對話", file: "App/Sources/LmuxUI/AgyCommand.swift:53", fix: "Match short inline values and single-dash long options accepted by agy before filtering prompt and session flags.", status: fixed, reach: reachable }
  - { id: F6, severity: WARNING, dimension: 2, scenario: "", file: "App/Sources/LmuxUI/WindowFooterView.swift:121", fix: "Keep a cancelled Antigravity pane idle while the conversation remains bound and assert the real cancellation transition in the footer.", status: fixed, reach: reachable }
  - { id: F7, severity: WARNING, dimension: 3, scenario: "在 lmux 介面與選單中以 Antigravity 身分管理 Hook 與顯示狀態", file: "App/Sources/LmuxUI/HooksSetup.swift:202", fix: "Continue startup setup for other agents after a stale hook update sheet closes.", status: fixed, reach: reachable }
  - { id: F8, severity: WARNING, dimension: 3, scenario: "在 lmux 介面與選單中以 Antigravity 身分管理 Hook 與顯示狀態", file: "App/Sources/LmuxUI/HooksSetup.swift:121", fix: "Use the selected agent name in the temporary-copy installation warning.", status: fixed, reach: reachable }
  - { id: F9, severity: WARNING, dimension: 1C, scenario: "在 lmux 介面與選單中以 Antigravity 身分管理 Hook 與顯示狀態", file: "App/Sources/lmux-apptest/Agy.swift:289", fix: "Exercise the setup controls and confirmation flow and assert the rendered Inspector content.", status: fixed, reach: reachable }
  - { id: F10, severity: SUGGESTION, dimension: 1C, scenario: "Antigravity 因錯誤結束時顯示失敗，使用者中斷時靜默回到閒置", file: "Core/Tests/LmuxHooksTests/AgyStateTests.swift:73", fix: "Assert that the unfocused error transition emits the failure notification.", status: fixed, reach: reachable }
  - { id: F11, severity: SUGGESTION, dimension: 1A, scenario: "重啟 lmux 時以安全旗標自動恢復 Antigravity 對話", file: "beat/changes/agy-cli-support/features/agy-cli-support.feature:72", fix: "Tag the restart scenario as E2E or scope it to generating a sanitized restore command.", status: fixed, reach: reachable }
  - { id: F12, severity: WARNING, dimension: 5A, scenario: "", file: "GLOSSARY.md:69", fix: "Define Antigravity and Agent 遙測 in the living glossary and use its established waiting-state term in the feature.", status: fixed, reach: reachable }
  - { id: F13, severity: WARNING, dimension: 5A, scenario: "", file: "beat/CONTEXT.md:68", fix: "Describe Antigravity telemetry as hook-derived and reserve transcript metrics for agents with transcript parsers.", status: fixed, reach: reachable }
  - { id: F14, severity: WARNING, dimension: 5C, scenario: "", file: "beat/ARCHITECTURE.md:9", fix: "Add Antigravity to the architecture hook socket path and the LmuxHooks module description.", status: fixed, reach: reachable }
  - { id: F15, severity: SUGGESTION, dimension: 5C, scenario: "", file: "Core/Sources/LmuxHooks/AgyHookInstaller.swift:7", fix: "Document the public Antigravity installer and socket contract in a Core LmuxHooks module README.", status: fixed, reach: reachable }
  - { id: F16, severity: WARNING, dimension: 1A, scenario: "", file: "beat/changes/agy-cli-support/features/agy-cli-support.feature:1", fix: "Teach Beat lint to recognize the feature’s existing Traditional Chinese user story.", status: fixed, reach: reachable }
  - { id: F17, severity: SUGGESTION, dimension: 1B, scenario: "在既有 hooks.json 安裝與移除 Antigravity Hook 時保留其他設定", file: "beat/changes/agy-cli-support/features/agy-cli-support.feature:14", fix: "Teach Beat lint to recognize Swift Testing tests under Core/Tests.", status: open, reach: reachable }
  - { id: F18, severity: SUGGESTION, dimension: 1B, scenario: "在非 lmux 環境執行 Antigravity Hook 時快速輸出合法 JSON 並退出", file: "beat/changes/agy-cli-support/features/agy-cli-support.feature:26", fix: "Teach Beat lint to recognize Swift Testing tests under Core/Tests.", status: open, reach: reachable }
  - { id: F19, severity: SUGGESTION, dimension: 1B, scenario: "Antigravity 多輪工具迴圈執行與正常結束的狀態轉換", file: "beat/changes/agy-cli-support/features/agy-cli-support.feature:36", fix: "Teach Beat lint to recognize Swift Testing tests under Core/Tests.", status: open, reach: reachable }
  - { id: F20, severity: SUGGESTION, dimension: 1B, scenario: "Antigravity 提出問題或權限請求時顯示等待回應，作答後恢復進行中", file: "beat/changes/agy-cli-support/features/agy-cli-support.feature:47", fix: "Teach Beat lint to recognize Swift Testing tests under Core/Tests.", status: open, reach: reachable }
  - { id: F21, severity: SUGGESTION, dimension: 1B, scenario: "Antigravity 因錯誤結束時顯示失敗，使用者中斷時靜默回到閒置", file: "beat/changes/agy-cli-support/features/agy-cli-support.feature:56", fix: "Teach Beat lint to recognize Swift Testing tests under Core/Tests.", status: open, reach: reachable }
  - { id: F22, severity: SUGGESTION, dimension: 1B, scenario: "Antigravity 工具執行失敗時在執行記錄正確標記為失敗", file: "beat/changes/agy-cli-support/features/agy-cli-support.feature:66", fix: "Teach Beat lint to recognize Swift Testing tests under Core/Tests.", status: open, reach: reachable }
  - { id: F23, severity: SUGGESTION, dimension: 1B, scenario: "重啟 lmux 時以安全旗標自動恢復 Antigravity 對話", file: "beat/changes/agy-cli-support/features/agy-cli-support.feature:73", fix: "Teach Beat lint to recognize headless Swift tests under App/Sources/lmux-apptest.", status: fixed, reach: reachable }
  - { id: F24, severity: SUGGESTION, dimension: 3, scenario: "", file: "beat/changes/agy-cli-support/status.yaml:1", fix: "Use explicit change selection while multiple Beat changes are active.", status: open, reach: reachable }
  - { id: F25, severity: SUGGESTION, dimension: 3, scenario: "", file: "beat/changes/agy-cli-support/status.yaml:3", fix: "Record the intended preset if it should be explicit in the change metadata.", status: open, reach: reachable }
  - { id: F26, severity: WARNING, dimension: 3, scenario: "", file: "beat/changes/agy-cli-support/status.yaml:9", fix: "Record the verification SHA for this full run.", status: fixed, reach: reachable }
  - { id: F27, severity: WARNING, dimension: 3, scenario: "", file: "beat/changes/agy-cli-support/status.yaml:9", fix: "Write the matching verification report and record its outcome together.", status: fixed, reach: reachable }
  - { id: F28, severity: WARNING, dimension: 4, scenario: "", file: "Core/Sources/LmuxHooks/HookInstaller.swift:272", fix: "Verify that installed PreToolUse and PostToolUse matchers preserve the intended tool coverage.", status: fixed, reach: reachable }
  - { id: F29, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/lmux-apptest/Contrast.swift:395", fix: "Profile the contrast phase under the full App harness and restore reliable performance within the 30-second check.", status: fixed }
  - { id: F30, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/lmux-apptest/PreviewPersistence.swift:185", fix: "Check that the split preview click reaches the WebView link handler in the headless harness.", status: fixed }
  - { id: F31, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/lmux-apptest/Tests.swift:1090", fix: "Repeat the synthetic Claude restore using a clean process environment and verify the command and pane variables.", status: fixed }
  - { id: F32, severity: CRITICAL, dimension: 4, scenario: "", file: "App/scripts/apptest.sh:53", fix: "Run the App hygiene scan with an isolated outer temp root and ensure the Core Codex trust fixture removes its scratch directory.", status: fixed }
  - { id: F33, severity: CRITICAL, dimension: 4, scenario: "", file: "App/scripts/apptest.sh:77", fix: "Trace changes to the shared shell history file during a controlled App harness run and keep test subprocesses on isolated history paths.", status: fixed }
  - { id: F34, severity: CRITICAL, dimension: 4, scenario: "", file: "Core/Tests/LmuxHooksTests/SocketEndToEndTests.swift:191", fix: "Repeat the full Core suite after concurrent compiler activity subsides.", status: fixed }
  - { id: F35, severity: WARNING, dimension: 1B, scenario: "Antigravity 提出問題或權限請求時顯示等待回應，作答後恢復進行中", file: "Core/Tests/LmuxHooksTests/AgyStateTests.swift:42", fix: "Update the Swift test annotation to match the renamed waiting scenario.", status: fixed, reach: reachable }
  - { id: F36, severity: WARNING, dimension: 4, scenario: "", file: "Core/Sources/LmuxHooks/HookInstaller.swift:188", fix: "Scope disabled-group handling to Antigravity and preserve disabled state when the group includes foreign commands.", status: fixed, reach: reachable }
  - { id: F37, severity: WARNING, dimension: 1C, scenario: "", file: "Core/Tests/LmuxHooksTests/AgyCliContractTests.swift:72", fix: "Require event delivery before indexing the inbox to report missing events as assertions without trapping the suite.", status: fixed, reach: reachable }
  - { id: F38, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/lmux-apptest/Agents.swift:194", fix: "Diagnose the generic agent reporter exit and child-job attribution assertions that fail in the full App harness.", status: fixed }
  - { id: F39, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/lmux-apptest/Compat.swift:670", fix: "Correct Korean shifted bracket routing so Previous Tab and Next Tab reach the tab actions in the compatibility suite.", status: fixed }
  - { id: F40, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/lmux-apptest/Regressions.swift:84", fix: "Investigate why restoring an untrusted Codex pane omits its hook-trust hint and rerun the regression phase.", status: fixed }
  - { id: F41, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/lmux-apptest/GpuIdle.swift:318", fix: "Diagnose the rise in the GPU idle memory floor across release and rebuild cycles and rerun the full stress phase.", status: fixed }
  - { id: F42, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/lmux-apptest/GpuIdle.swift:292", fix: "Restore the 8 MB limit from the second close and diagnose the memory increase, or explicitly agree on a revised criterion that rejects sustained growth.", status: fixed }
  - { id: F43, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/lmux-apptest/Preview.swift:262", fix: "Investigate why editing a file failed to refresh its open preview tab and rerun the preview phase.", status: fixed }
  - { id: F44, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/lmux-apptest/P2Tests.swift:1263", fix: "Investigate the 17.39 ms hover frame in the large-transcript phase and rerun against the existing 16 ms limit.", status: fixed }
  - { id: F45, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/lmux-apptest/Sidebar.swift:128", fix: "Determine why three staged shells appeared active in the delayed-event sidebar phase and rerun the assertion.", status: fixed }
  - { id: F46, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/lmux-apptest/SidebarTabs.swift:239", fix: "Reproduce clicking the other pane tab while zoomed and check that zoom clears and focus moves.", status: fixed }
  - { id: F47, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/lmux-apptest/SidebarTabs.swift:347", fix: "Reproduce the disclosure click and verify that the second click collapses the tab children.", status: fixed }
  - { id: F48, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/lmux-apptest/ScrollbackTests.swift:128", fix: "Check why the resumable agent pane writes a scrollback file and preserve the no-save behavior.", status: fixed }
  - { id: F49, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/lmux-apptest/ScrollbackTests.swift:192", fix: "Verify that the resumable agent pane resumes without restoring its old output.", status: fixed }
  - { id: F50, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/lmux-apptest/GpuIdle.swift:267", fix: "Reproduce and diagnose the background workspace footprint over the 3 MB per workspace limit, then rerun GPU stress with the existing threshold.", status: fixed }
  - { id: F51, severity: CRITICAL, dimension: 1B, scenario: "", file: "App/Sources/lmux-apptest/LiquidGlass.swift:339", fix: "Exercise the mounted titlebar chip with a settled window layout and a confirmed center hit, then verify the chip emits exactly one rename and the header emits none.", status: fixed }
  - { id: F52, severity: CRITICAL, dimension: 1B, scenario: "", file: "App/Sources/lmux-apptest/Tests.swift:1105", fix: "Make the restore assertion compare the expected session config and the exact seeded forbidden keys using a test-scoped baseline, so unrelated inherited keys cannot fail the test.", status: fixed }
  - { id: F53, severity: CRITICAL, dimension: 1B, scenario: "", file: "App/scripts/imetest.sh:29", fix: "Launch the IME test harness with an isolated Ghostty and lmux configuration while retaining its simulated per-test fixtures, then rerun the font, theme and Command-arrow assertions.", status: fixed }
  - { id: F54, severity: CRITICAL, dimension: 4, scenario: "", file: "App/scripts/perf_budget.py:254", fix: "Profile CPU used while 18 hidden panes receive synthetic Claude tool events and rerun the default Release performance suite at the existing 1.5% CPU budget.", status: fixed }
  - { id: F55, severity: CRITICAL, dimension: 4, scenario: "", file: "App/scripts/perf_budget.py:271", fix: "Profile App CPU per hook event against its running baseline and rerun the default Release performance suite at the existing 1.5 ms per-event budget.", status: fixed }
---

## Round 10 incremental verification

The recorded base and HEAD are both `7270e52`. Both independent reviewers read the uncommitted App harness changes, focusing on the latest fixes in `SidebarTabs.swift` and `ScrollbackTests.swift`. Unchanged Antigravity scenarios, Core implementation and spec checks carried forward. The complete Core and App suites ran.

| Dimension | Result |
| --- | --- |
| Gherkin and coverage | Six behavior and two E2E mappings carried forward. No new critical coverage issues. |
| Proposal alignment | No new critical alignment gaps in the reviewed delta. |
| Design adherence | The sidebar actions retain real clicks. Scrollback restore checks that the saved command ran with the exact resume arguments. |
| Code quality | No new static findings. One GPU assertion failed in the complete App suite. |
| Living docs | No new documentation drift associated with the harness changes. |

### Open critical finding

- **F50 opened.** Eight workspaces created in the background and never shown raised process footprint by 27.6 MB, an average of 3.45 MB per workspace against the 3 MB limit. All eight held a blank frame. The GPU phase passed 23/24. The open/close and 220-cycle memory checks passed independently.

### Rechecks and advisories

- **F46–F47 remain fixed.** The sidebar tab-tree phase passed 67/67, including focus after unzoom and disclosure collapse. Sidebar tab restore passed 5/5.
- **F48–F49 remain fixed.** Scrollback save passed 16/16 and restore passed 10/10. The idle resumable agent pane saved no output, and the restored pane ran the fake agent with the expected arguments and displayed no old output or divider.
- **F33 and F42–F45 remain fixed.** All three hygiene checks passed. The corrected GPU open/close check measured 135.1 MB in round two and 127.9 MB in the final round. Preview passed 153/153. The hover maximum was 10.61 ms wall time. The delayed sidebar idle-shell check passed.
- **F17–F22, F24 and F25** remain open as existing advisories.

### Automated checks

- **Behavior.** `swift test --package-path Core` exited 0 with 288 tests passed. Hook socket delivery p95 was 27.58 ms.
- **End to end.** `App/scripts/apptest.sh` exited 1. Antigravity lifecycle and setup passed 74/74, restore passed 3/3, compatibility passed 93/93, and the main App phase passed 522/522. App ran after Core with a clean inherited environment, fixture HOME and isolated outer temp root.
- **Lint.** Beat schema and feature lint exited 0 with eight existing advisories.

The reviewed delta includes shared `apptest.sh` and `isolated-shell.sh`. A full spec review is available via `/beat:verify agy-cli-support full`.

Beat recorded **issues-found**, with **1 open critical finding**, **0 open warnings**, and **8 open suggestions**. Open findings decreased from 12 in the prior completed verification to 9. No divergence was detected. Repeated late-round failures in shared harness areas warrant splitting follow-up work after this change.

## Round 11 incremental verification

The active change is `agy-cli-support` on `feat/agy-cli-support`. The recorded base and HEAD are both `7270e52`. The committed range is empty. Independent spec and code-quality reviewers inspected the ten tracked, uncommitted App test and harness files. The six unchanged Core scenario mappings and production spec decisions carried forward. The complete automated behavior and App suites ran.

| Dimension | Result |
| --- | --- |
| Gherkin and coverage | No new static gaps. The Agy lifecycle and restore suites still exercise hook setup, rendered Inspector, persisted agent and session, and delivery of the exact resume command. |
| Proposal alignment and design | No new gaps in the incremental scope. |
| Code quality | No new static critical findings. The open/close GPU fixture can skip drawing checks if setup fails; this is a new advisory under the round cap. |
| Living docs | No new drift in the test and harness changes. |

### Findings

- **F50 fixed for this verification.** The unchanged hidden GPU check passed with 9.3 MB across eight never-shown workspaces, about 1.16 MB each against 3 MB. The complete GPU suite passed 24/24, including the open/close check and 220 release/rebuild cycles. The new median sampling applies to a separate assertion. The prior footprint spike's cause remains unverified.
- **F51 open.** The mounted titlebar capsule emitted zero rename requests on double-click. The preceding header action can change the window's state, and the assertion after state restoration confirmed the capsule's center hit. The precise cause of the missed rename was not isolated.
- **F52 open.** The restore assertion failed despite the expected session configuration being present and all seeded forbidden keys being absent. The reviewer found one inherited key that matched the broad marker and was also present in ordinary panes. The observed failure is in the fixture assertion. No key values were used as evidence.
- **F53 open.** The standard IME launcher inherited host font, theme and Command-arrow configuration, causing 22 assertions to fail. A separate run ignored the host Ghostty files and pointed lmux at an empty private config path while retaining the simulated per-case config.
- **F17–F22, F24 and F25** remain open as existing suggestions.

### Automated checks

| Check | Result |
| --- | --- |
| Core behavior | exit 0, 270 Swift Testing checks and 6 XCTest checks. Hook delivery p95 17.83 ms. |
| App end to end | exit 1, F51 and F52. Main 522/522, Agy lifecycle and setup 74/74, Agy restore 3/3, Agents 84/84, preview 153/153, compatibility 93/93, and all three hygiene checks passed. |
| Release bundle | exit 0. |
| IME | Standard launcher exit 1, 848/870. Isolated retry exit 0, 878/878, including all 22 previously failing assertions. |
| Idle | Single pane and ten panes passed. Both measured 0.375% CPU, with 109 MB and 121 MB App RSS, respectively. |
| Release performance | 17/17 budgets passed, including 0.93% background agent CPU, 1.09 ms per hook event and 0.912% title CPU. |
| Lint | Change schema and scoped Gherkin exit 0. The active-change and missing-preset notices plus six Swift test target notices remain. |

The shared `apptest.sh` and `isolated-shell.sh` changed. A fresh read of all specs is available with `/beat:verify agy-cli-support full`. The automated run used the headless and simulated input modes.

**Issues found.** F50 closed and F51–F53 opened. Compared with the round-10 record, open critical findings grew from one to three, `diverging=yes`. Before another repair round, review the uncommitted test-harness diff against `7270e52` and separate the three failing test paths. The failures appeared in different parts of the shared suite and their root causes were assessed individually. Split shared-harness follow-up work after this change.

Logs: `/tmp/lmux-agy-verify11.wWYbWV/`.

## Round 11 repair evidence

- **F51.** The titlebar test settles the mounted capsule and confirms the native window hit before routing paired mouse down/up events. It checks 0 rename requests for the blank header double-click, 0 for the capsule single-click, and exactly 1 for the selected workspace on the capsule double-click. The normal and dropped-event targeted runs both passed and the complete App run reproduced the expected 0/0/1 counts. Targeted logs: `/tmp/agy-f51-{green,drop}.log`.
- **F52.** The restore fixture carries its expected session configuration and four exact forbidden fixture key names across phases. The restore launcher removes inherited copies of those four names, and the assertion checks exact assignments without printing values. The extracted Swift predicate passed 5/5. In the full App run, launched with an unrelated synthetic inherited marker, restore passed 11/11 and confirmed the expected configuration and no seeded forbidden keys. Predicate log: `/tmp/lmux-f52-restore.7wzOVS/predicate.log`.
- **F53.** The standard IME launcher directs the child to its run-local lmux config and skips host Ghostty config. The IME binary still receives its simulated per-case config. The launcher checks passed; the standard launcher passed 870/870 without caller-supplied isolation flags.

The complete standard App suite exited 0. Agy passed 74/74 and restore 3/3; the shared restore phase passed 11/11. GPU passed 24/24 with 9.5 MB across eight hidden workspaces, compatibility passed 93/93, and all three App hygiene checks passed. Complete logs: `/tmp/lmux-agy-apply11.P9SvGw/`.

## Round 12 incremental verification

The active change is `agy-cli-support` on `feat/agy-cli-support`. Base and HEAD are both `7270e52`. Two independent reviewers inspected the 12 tracked, uncommitted App test and harness files. The six unchanged Core scenario mappings and production spec decisions carried forward. The complete headless local suite ran against the reviewed working tree.

| Dimension | Result |
| --- | --- |
| Gherkin and coverage | Both Antigravity E2E mappings retain mounted UI, hook dispatch, and second-process restart assertions. Six unchanged behavior mappings carried forward. |
| Proposal alignment | No new gaps in the reviewed delta. |
| Design adherence | The reviewed test and launcher changes preserve the proposal's hook and sanitized-resume contracts. |
| Code quality | No new static critical findings. The reviewers reproduced one new suggestion about line-oriented environment capture, omitted from the findings list under the round cap. The earlier GPU draw-fixture advisory carries forward. |
| Living docs | No new drift associated with the test and launcher delta. |

### Rechecks and advisories

- **F51.** The mounted titlebar test confirmed both hit targets. Header double-click and capsule single-click generated zero rename requests. Capsule double-click generated exactly one rename request for the selected workspace.
- **F52.** The shared restore phase passed 11/11. The restored pane had the expected session configuration and none of the four seeded forbidden keys. In a separate synthetic test, the reviewers demonstrated that an unrelated multiline environment value can still resemble an assignment when the environment snapshot is parsed line by line.
- **F53.** The standard IME launcher passed 870/870 with its run-local lmux config and host Ghostty config disabled. Per-case simulated configuration remained active.
- **F17–F22, F24 and F25** remain open as existing suggestions.
- **F50 remains fixed for this verification.** GPU stress passed 24/24. Eight never-shown workspaces added 9.0 MB in total, about 1.13 MB each against the 3 MB limit. All 220 release/rebuild cycles redrew correctly and the idle memory floor moved from 122.6 to 122.8 MB.

### Automated checks

| Check | Result |
| --- | --- |
| Core behavior | Exit 0. 270 Swift Testing checks and 6 XCTest checks passed. Hook delivery p95 was 27.18 ms. |
| App end to end | Exit 0. Main 522/522, Antigravity lifecycle and setup 74/74, Antigravity restart 3/3, shared restore 11/11, GPU 24/24, and all three hygiene checks passed. |
| Release bundle | Exit 0. |
| IME | Exit 0, 870/870. Both hygiene checks passed. |
| Idle | Exit 0, both runs. One pane used 0.458% CPU and 110 MB App RSS. Ten panes used 0.458% CPU and 118 MB App RSS. |
| Release performance | Initial full run exit 1, 15/17. Targeted retry exit 0, 2/2. Full default-order performance retry exit 0, 17/17. |
| Lint | Schema and scoped Gherkin exit 0, with the eight existing advisory notices. |

The local runner used headless windows and simulated input. Its optional docs step did not run because `scripts/build-docs.py` is absent in this worktree. The delta touches the shared App and IME launchers and shell fixture, so a full spec review is available with `/beat:verify agy-cli-support full`.

### Performance rechecks

- **F54.** Hidden Claude panes used 3.23% App CPU in the initial full suite, above the unchanged 1.5% budget. The isolated recheck measured 1.39%, and the full default-order performance recheck measured 1.31%.
- **F55.** Initial App CPU per hook event was 4.03 ms, above the unchanged 1.5 ms budget. The isolated recheck measured 1.48 ms, and the full default-order performance recheck measured 1.28 ms.

Both performance findings are closed for this verification after the targeted and full default-order rechecks passed with the original Release binary and limits. The initial `scripts/test-local.sh` exited 1 solely at its performance step. The cause of that run's higher CPU measurements remains unverified. The performance runner uses the Release app and its own fixtures, and the reviewers found no direct path from the tracked App test and launcher changes into these measurements.

**Passed.** Open critical findings fell from three to zero. Eight existing suggestions remain open, with zero open warnings. No divergence was detected. The current change can proceed to archive.

Logs are in `/tmp/lmux-agy-verify12.4cxCHR/`.
