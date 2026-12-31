import XCTest
@testable import LmuxTranscript

final class CommandHandoffTests: XCTestCase {
    // @feature: session-command-dock.feature
    // @scenario: 從同一份助理回覆辨識正式交接與舊式候選
    func testMarkedFencesPreserveShellText() {
        let body = "printf '%s\\n' 'two words' |\n  sed 's/ /-/g'"
        let markdown = """
        1. 請在終端機執行以下指令：

        ```lmux-command
        \(body)
        ```

        ```lmux-command
        pwd
        ```
        """

        let handoffs = CommandHandoff.extract(from: markdown)
        XCTAssertEqual(handoffs.map(\.command), [body, "pwd"])
        XCTAssertEqual(handoffs.map(\.kind), [.marked, .marked])
        XCTAssertEqual(handoffs[0].sourceText, "```lmux-command\n\(body)\n```")
        XCTAssertEqual(handoffs[1].sourceText, "```lmux-command\npwd\n```")
    }

    // @feature: session-command-dock.feature
    // @scenario: 不把串流殘段、範例和執行回報當成待確認指令
    func testIncompleteFenceAndNestedExamplesAreIgnored() {
        let markdown = """
        Here is an example block in a 4-backtick fence:

        ````markdown
        ```lmux-command
        echo "nested example"
        ```
        ````

        Empty block:

        ```lmux-command
           
        ```

        Streaming incomplete block:

        ```lmux-command
        swift test --package-path Core
        """

        let handoffs = CommandHandoff.extract(from: markdown)
        XCTAssertTrue(handoffs.isEmpty)
    }

    // @feature: session-command-dock.feature
    // @scenario: 從同一份助理回覆辨識正式交接與舊式候選
    // @scenario: 不把串流殘段、範例和執行回報當成待確認指令
    func testLegacyHandoffsRequireAdjacentIntent() {
        let inlineLegacy = "完成後請你自己輸入 `git status --short` 確認工作區。"
        let fencedLegacy = """
        請在終端機執行以下指令：

        ```sh
        swift build --package-path Core
        ```
        """
        let plainLineLegacy = "接著請手動執行：ls -la"
        let ambiguousLine = "若還有問題請自己執行 cargo build，然後把輸出貼給我。"
        let englishLegacy = "Please run this command in your terminal: `swift test --filter CommandHandoffTests`"
        let ignoredMarkdown = """
        我已執行 `swift test`，目前測試皆通過。

        接下來我會執行 `git diff` 檢查變更。

        例如你可以這樣寫（教學範例）：

        ```sh
        export DEMO=1
        ```

        請在終端機執行以下指令：

        ``
        """

        let markdown = [
            inlineLegacy,
            fencedLegacy,
            plainLineLegacy,
            ambiguousLine,
            englishLegacy,
            ignoredMarkdown,
        ].joined(separator: "\n\n")

        let handoffs = CommandHandoff.extract(from: markdown)
        XCTAssertEqual(handoffs.count, 5)

        XCTAssertEqual(handoffs[0], CommandHandoff(
            command: "git status --short",
            sourceText: inlineLegacy,
            kind: .legacy
        ))
        XCTAssertEqual(handoffs[1], CommandHandoff(
            command: "swift build --package-path Core",
            sourceText: fencedLegacy,
            kind: .legacy
        ))
        XCTAssertEqual(handoffs[2], CommandHandoff(
            command: "ls -la",
            sourceText: plainLineLegacy,
            kind: .legacy
        ))
        XCTAssertEqual(handoffs[3].kind, .ambiguous)
        XCTAssertEqual(handoffs[3].sourceText, ambiguousLine)
        XCTAssertTrue(handoffs[3].command.contains("cargo build"))
        XCTAssertEqual(handoffs[4], CommandHandoff(
            command: "swift test --filter CommandHandoffTests",
            sourceText: englishLegacy,
            kind: .legacy
        ))
    }

    // @feature: session-command-dock.feature
    // @scenario: 從同一份助理回覆辨識正式交接與舊式候選
    func testExplicitHandoffWinsOverDuplicateLegacyCandidate() {
        let markedBeforeLegacy = """
        請在終端機執行以下指令：

        ```lmux-command
        swift test --package-path Core
        ```

        你也可以自己輸入 `swift test --package-path Core` 來驗證。
        """

        let first = CommandHandoff.extract(from: markedBeforeLegacy)
        XCTAssertEqual(first, [
            CommandHandoff(
                command: "swift test --package-path Core",
                sourceText: "```lmux-command\nswift test --package-path Core\n```",
                kind: .marked
            )
        ])

        let legacyBeforeMarked = """
        請你自己輸入 `swift test --package-path Core` 來驗證。

        ```lmux-command
        swift test --package-path Core
        ```

        另外請你自己輸入 `git status`
        """

        let second = CommandHandoff.extract(from: legacyBeforeMarked)
        XCTAssertEqual(second, [
            CommandHandoff(
                command: "swift test --package-path Core",
                sourceText: "```lmux-command\nswift test --package-path Core\n```",
                kind: .marked
            ),
            CommandHandoff(
                command: "git status",
                sourceText: "另外請你自己輸入 `git status`",
                kind: .legacy
            ),
        ])
    }

    // @feature: session-command-dock.feature
    // @scenario: 辨識 Beat Handoff 中的下一步指令
    // @scenario: 略過區塊外或內容有歧義的下一步欄位
    func testBeatHandoffNextPreservesArguments() {
        let expectedNext = "/beat:apply 2026-12-03-capacity-busy fix-from-verify"
        let headingSection = """
        ## Beat Handoff
        change: 2026-12-03-capacity-busy   phase: implement   preset: full
        next: \(expectedNext)
        blocked-on: none (open: F1, F2, F7); archive 要等 Task 13a/13b 完成
        """
        let headingMixed = """
        已完成驗證，請看以下結果。

        ```lmux-command
        swift test --package-path Core
        ```

        另外請你自己輸入 `git status --short`

        \(headingSection)

        ### 補充說明
        請注意以上項目。
        """

        let mixedResults = CommandHandoff.extract(from: headingMixed)
        XCTAssertEqual(mixedResults.map(\.kind), [.marked, .legacy, .beatNext])
        XCTAssertEqual(mixedResults[2].command, expectedNext)
        XCTAssertEqual(mixedResults[2].sourceText, headingSection)

        for fenceInfo in ["", "text", "plaintext"] {
            let fenced = """
            ```\(fenceInfo)
            ## Beat Handoff
            change: 2026-12-03-capacity-busy   phase: implement   preset: full
            next:   \(expectedNext)
            checks: swift test
            ```
            """
            let results = CommandHandoff.extract(from: fenced)
            XCTAssertEqual(results.count, 1, "Failed for fenceInfo: '\(fenceInfo)'")
            XCTAssertEqual(results.first?.kind, .beatNext)
            XCTAssertEqual(results.first?.command, expectedNext)
            XCTAssertTrue(results.first?.sourceText.contains("checks: swift test") == true)
        }
    }

    // @feature: session-command-dock.feature
    // @scenario: 略過區塊外或內容有歧義的下一步欄位
    func testBeatHandoffEdgeCasesAndExclusions() {
        // Empty, none, missing command name, /beat: <args>, duplicate next, outside block, unclosed fence, quoted, nested code, non-beat, Rhythm
        let outsideOnly = "next: /beat:apply 2026-12-03-capacity-busy"
        XCTAssertTrue(CommandHandoff.extract(from: outsideOnly).isEmpty)

        let emptyNext = """
        ## Beat Handoff
        next:   
        """
        XCTAssertTrue(CommandHandoff.extract(from: emptyNext).isEmpty)

        let noneNext = """
        ## Beat Handoff
        next: none
        """
        XCTAssertTrue(CommandHandoff.extract(from: noneNext).isEmpty)

        let bareBeat = """
        ## Beat Handoff
        next: /beat:
        """
        XCTAssertTrue(CommandHandoff.extract(from: bareBeat).isEmpty)

        let bareBeatWithArgs = """
        ## Beat Handoff
        next: /beat: foo bar
        """
        XCTAssertTrue(CommandHandoff.extract(from: bareBeatWithArgs).isEmpty)

        let duplicateNext = """
        ## Beat Handoff
        next: /beat:apply foo
        next: /beat:verify foo
        """
        XCTAssertTrue(CommandHandoff.extract(from: duplicateNext).isEmpty)

        let nonBeatCommand = """
        ## Beat Handoff
        next: /commit -m "fix"
        """
        XCTAssertTrue(CommandHandoff.extract(from: nonBeatCommand).isEmpty)

        let unclosedFence = """
        ```text
        ## Beat Handoff
        next: /beat:apply 2026-12-03-capacity-busy fix-from-verify
        """
        XCTAssertTrue(CommandHandoff.extract(from: unclosedFence).isEmpty)

        let withExtraContextAndQuoted = """
        ## Beat Handoff
        checks: swift test --package-path Core
        blocked-on: 請手動執行 `false-positive`
        next: /beat:archive   2026-12-03-capacity-busy  --force

        > next: /beat:verify quoted

        ```sh
        next: /beat:apply nested
        ```

        ### Next Step
        next: /beat:verify lower-heading

        ## Other Section
        next: /beat:verify outside-same-level
        """
        let extracted = CommandHandoff.extract(from: withExtraContextAndQuoted)
        XCTAssertEqual(extracted.count, 1)
        XCTAssertEqual(extracted[0].kind, .beatNext)
        XCTAssertEqual(extracted[0].command, "/beat:archive   2026-12-03-capacity-busy  --force")
        XCTAssertTrue(extracted[0].sourceText.contains("checks: swift test --package-path Core"))
        XCTAssertTrue(extracted[0].sourceText.contains("blocked-on: 請手動執行 `false-positive`"))
        XCTAssertFalse(extracted[0].sourceText.contains("Other Section"))

        // Rhythm-style `next=/beat:archive` is preserved as context, not parsed as duplicate or standalone handoff.
        let rhythm = """
        ## Beat Handoff
        next=/beat:archive
        next: /beat:verify my-change
        """
        let rhythmResults = CommandHandoff.extract(from: rhythm)
        XCTAssertEqual(rhythmResults.count, 1)
        XCTAssertEqual(rhythmResults[0].kind, .beatNext)
        XCTAssertEqual(rhythmResults[0].command, "/beat:verify my-change")

        // Duplicate between Beat Handoff and Shell block merges as .beatNext.
        let duplicateWithMarked = """
        ```lmux-command
        /beat:apply 2026-12-03-capacity-busy fix-from-verify
        ```

        ## Beat Handoff
        next: /beat:apply 2026-12-03-capacity-busy fix-from-verify
        """
        let merged = CommandHandoff.extract(from: duplicateWithMarked)
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].kind, .beatNext)
        XCTAssertEqual(merged[0].command, "/beat:apply 2026-12-03-capacity-busy fix-from-verify")
    }

    func testCRLFFencedAndBeatHandoffParsing() {
        let crlfMarkdown = [
            "Intro line",
            "```lmux-command",
            "swift test --package-path Core",
            "```",
            "",
            "## Beat Handoff",
            "next: /beat:verify 2026-12-03-capacity-busy",
            "",
            "## Next",
            "Please run:",
            "```sh",
            "echo ok",
            "```",
        ].joined(separator: "\r\n")

        let results = CommandHandoff.extract(from: crlfMarkdown)
        XCTAssertEqual(results.map(\.command), [
            "swift test --package-path Core",
            "/beat:verify 2026-12-03-capacity-busy",
            "echo ok",
        ])
        XCTAssertEqual(results.map(\.kind), [.marked, .beatNext, .legacy])
    }

    func testUnicodeCaseFoldingDoesNotCorruptPlainTailOrSeparatorIndices() {
        // 'ß' case-folds to "ss" (2 Characters) and 'İ' changes UTF-8/scalar length.
        let intentAfterSharpS = "Straße PLEASE RUN ./check-ß, then done"
        let sharpSResults = CommandHandoff.extract(from: intentAfterSharpS)
        XCTAssertEqual(sharpSResults.count, 1)
        XCTAssertEqual(sharpSResults[0].kind, .ambiguous)
        XCTAssertEqual(sharpSResults[0].command, "./check-ß")

        let turkishPrefix = "İSTANBUL PLEASE RUN ./bin/verify, then check"
        let turkishResults = CommandHandoff.extract(from: turkishPrefix)
        XCTAssertEqual(turkishResults.count, 1)
        XCTAssertEqual(turkishResults[0].kind, .ambiguous)
        XCTAssertEqual(turkishResults[0].command, "./bin/verify")

        let turkishShell = "İSTANBUL please run: ./bin/verify"
        let turkishShellResults = CommandHandoff.extract(from: turkishShell)
        XCTAssertEqual(turkishShellResults.count, 1)
        XCTAssertEqual(turkishShellResults[0].kind, .legacy)
        XCTAssertEqual(turkishShellResults[0].command, "./bin/verify")
    }

    func testFencedBeatHandoffAfterIntentProseIsNotLeakedAsLegacyShellCommand() {
        let markdown = """
        請執行以下指令：

        ```text
        ## Beat Handoff
        change: session-command-dock   phase: verify
        next: /beat:archive session-command-dock
        ```
        """
        let results = CommandHandoff.extract(from: markdown)
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results[0].kind, .beatNext)
        XCTAssertEqual(results[0].command, "/beat:archive session-command-dock")
    }

    func testIntroProseInlineBackticksBeforeMarkedFenceDoNotCreateSpuriousLegacyItem() {
        let markdown = """
        請在終端機執行以下 `Core` 測試指令：

        ```lmux-command
        swift test --package-path Core
        ```
        """
        let results = CommandHandoff.extract(from: markdown)
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results[0].kind, .marked)
        XCTAssertEqual(results[0].command, "swift test --package-path Core")
    }

    func testHeadingBoundaryAndPreIntentColonsOrBackticksAreHandledCleanly() {
        // Heading between intent prose and a shell fence resets adjacency.
        let acrossHeading = """
        請手動執行檢查

        ## Next Section
        ```sh
        echo unrelated
        ```
        """
        XCTAssertTrue(CommandHandoff.extract(from: acrossHeading).isEmpty)

        // Colon inside URL or before intent marker does not corrupt plain tail extraction.
        let urlCmd = CommandHandoff.extract(from: "Please run curl https://example.com")
        XCTAssertEqual(urlCmd.map(\.command), ["curl https://example.com"])
        XCTAssertEqual(urlCmd.map(\.kind), [.legacy])

        let prefixedStep = CommandHandoff.extract(from: "Step 1: Please run: ls -la")
        XCTAssertEqual(prefixedStep.map(\.command), ["ls -la"])
        XCTAssertEqual(prefixedStep.map(\.kind), [.legacy])

        // Backtick before intent marker is ignored in favor of the backtick after intent marker.
        let preIntentBacktick = CommandHandoff.extract(from: "在 `Core` 目錄下請你自己輸入 `swift test`")
        XCTAssertEqual(preIntentBacktick.map(\.command), ["swift test"])
        XCTAssertEqual(preIntentBacktick.map(\.kind), [.legacy])
    }

    func testFencedBeatHandoffIgnoresNestedCodeFenceNextField() {
        let markdown = """
        ````text
        ## Beat Handoff
        next: /beat:archive session-command-dock

        ```sh
        next: /beat:apply fake-nested
        ```
        ````
        """
        let results = CommandHandoff.extract(from: markdown)
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results[0].kind, .beatNext)
        XCTAssertEqual(results[0].command, "/beat:archive session-command-dock")
    }

    func testBeatHandoffIgnoresIndentedCodeAndLegacySkipsPlaceholders() {
        let indentedBeat = """
        ## Beat Handoff
            next: /beat:apply indented-example
        next: /beat:verify real-change
        """
        let beatRes = CommandHandoff.extract(from: indentedBeat)
        XCTAssertEqual(beatRes.map(\.command), ["/beat:verify real-change"])

        let placeholderInline = "請你自己輸入 `curl -H \"Authorization: Bearer <token>\" https://example.com`"
        XCTAssertTrue(CommandHandoff.extract(from: placeholderInline).isEmpty)

        let placeholderFence = """
        請執行以下指令：
        ```sh
        cd <project-path> && swift test
        ```
        """
        XCTAssertTrue(CommandHandoff.extract(from: placeholderFence).isEmpty)

        // Nested lmux-command inside a Beat Handoff section is reserved and not extracted as a pasteable marked command.
        let nestedMarkedInBeat = """
        ## Beat Handoff
        next: /beat:archive session-command-dock

        ```lmux-command
        echo nested-in-beat
        ```
        """
        let nestedBeatRes = CommandHandoff.extract(from: nestedMarkedInBeat)
        XCTAssertEqual(nestedBeatRes.count, 1)
        XCTAssertEqual(nestedBeatRes[0].kind, .beatNext)
        XCTAssertEqual(nestedBeatRes[0].command, "/beat:archive session-command-dock")

        // Setext heading stops Beat Handoff section, and punctuation-only /beat: command name is rejected.
        let setextTerminated = """
        ## Beat Handoff
        next: /beat:verify real-change

        Next Section
        ------------
        next: /beat:apply outside-setext
        """
        let setextRes = CommandHandoff.extract(from: setextTerminated)
        XCTAssertEqual(setextRes.map(\.command), ["/beat:verify real-change"])

        let punctuationBeat = """
        ## Beat Handoff
        next: /beat:--- foo
        """
        XCTAssertTrue(CommandHandoff.extract(from: punctuationBeat).isEmpty)
    }

    // @feature: session-command-dock.feature
    // @scenario: 平行工具呼叫造成對話鏈分岔時仍辨識最終回覆中的待確認指令
    func testParallelToolCallSiblingLastPromptStillExtractsFinalReplyCommand() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lmux-parallel-leaf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let url = dir.appendingPathComponent("session.jsonl")
        let part1 = [
            #"{"type":"user","uuid":"u1","parentUuid":null,"message":{"role":"user","content":"load model"}}"#,
            #"{"type":"assistant","uuid":"a1","parentUuid":"u1","message":{"role":"assistant","content":[{"type":"tool_use","id":"t1","name":"Bash","input":{}}]}}"#,
            #"{"type":"assistant","uuid":"a2","parentUuid":"a1","message":{"role":"assistant","content":[{"type":"tool_use","id":"t2","name":"Bash","input":{}}]}}"#,
            #"{"type":"user","uuid":"r1","parentUuid":"a1","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t1","content":"ok1"}]}}"#,
            #"{"type":"last-prompt","lastPrompt":"load model","leafUuid":"r1"}"#,
        ].joined(separator: "\n") + "\n"

        try Data(part1.utf8).write(to: url)

        // 1. Incremental update: write lines 1-5 first, call update(), then append lines 6-7 and call update() again.
        let incrementalIndex = TranscriptIndex(url: url)
        _ = try incrementalIndex.update()
        XCTAssertEqual(incrementalIndex.turns.count, 1)
        XCTAssertEqual(incrementalIndex.turns.last?.hasReply, false)

        let part2 = [
            #"{"type":"user","uuid":"r2","parentUuid":"a2","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t2","content":"ok2"}]}}"#,
            #"{"type":"assistant","uuid":"a3","parentUuid":"r2","message":{"role":"assistant","content":[{"type":"text","text":"請執行：\n\n```lmux-command\nlms load gemma-4-31b-mlx-mtp-bridge\n```"}]}}"#,
        ].joined(separator: "\n") + "\n"

        let fh = try FileHandle(forWritingTo: url)
        defer { try? fh.close() }
        try fh.seekToEnd()
        try fh.write(contentsOf: Data(part2.utf8))

        _ = try incrementalIndex.update()
        XCTAssertEqual(incrementalIndex.turns.count, 1)
        XCTAssertEqual(incrementalIndex.turns.last?.hasReply, true)
        let incrementalReply = try XCTUnwrap(try incrementalIndex.turns.last.flatMap { try incrementalIndex.reply($0) })
        XCTAssertEqual(
            CommandHandoff.extract(from: incrementalReply).map(\.command),
            ["lms load gemma-4-31b-mlx-mtp-bridge"]
        )

        // 2. Full-file parse on both TranscriptIndex and Transcript.load(_:).
        let freshIndex = TranscriptIndex(url: url)
        _ = try freshIndex.update()
        XCTAssertEqual(freshIndex.turns.count, 1)
        XCTAssertEqual(freshIndex.turns.last?.hasReply, true)
        let freshReply = try XCTUnwrap(try freshIndex.turns.last.flatMap { try freshIndex.reply($0) })
        XCTAssertEqual(
            CommandHandoff.extract(from: freshReply).map(\.command),
            ["lms load gemma-4-31b-mlx-mtp-bridge"]
        )

        let transcript = try Transcript.load(url)
        let turns = transcript.turns()
        XCTAssertEqual(turns.count, 1)
        let fullReply = try XCTUnwrap(turns.last?.assistantText)
        XCTAssertEqual(
            CommandHandoff.extract(from: fullReply).map(\.command),
            ["lms load gemma-4-31b-mlx-mtp-bridge"]
        )

        // 3. Negative control: non-explicit last-prompt pointing to Turn 1 when Turn 2 (sibling branch)
        // was written BEFORE the last-prompt must still stay on Turn 1 (rewind preserved).
        let rewindURL = dir.appendingPathComponent("rewind.jsonl")
        let rewindContent = [
            #"{"type":"user","uuid":"u1","parentUuid":null,"message":{"role":"user","content":"turn one"}}"#,
            #"{"type":"assistant","uuid":"a1","parentUuid":"u1","message":{"role":"assistant","content":[{"type":"text","text":"reply one"}]}}"#,
            #"{"type":"user","uuid":"u2","parentUuid":"u1","message":{"role":"user","content":"turn two"}}"#,
            #"{"type":"assistant","uuid":"a2","parentUuid":"u2","message":{"role":"assistant","content":[{"type":"text","text":"reply two"}]}}"#,
            #"{"type":"last-prompt","lastPrompt":"turn one","leafUuid":"a1"}"#,
        ].joined(separator: "\n") + "\n"
        try Data(rewindContent.utf8).write(to: rewindURL)

        let rewindIndex = TranscriptIndex(url: rewindURL)
        _ = try rewindIndex.update()
        XCTAssertEqual(rewindIndex.turns.count, 1)
        XCTAssertEqual(rewindIndex.turns.first?.prompt, "turn one")

        let rewindTranscript = try Transcript.load(rewindURL)
        XCTAssertEqual(rewindTranscript.turns().count, 1)
        XCTAssertEqual(rewindTranscript.turns().first?.prompt, "turn one")
    }

    // @feature: command-handoff-parsing.feature
    // @scenario: 忽略助理自述與系統動作，只保留同一回覆中的正式交接指令
    func testSelfActionAndSystemProseDoNotProduceSpuriousHandoffs() {
        let screenshotReply = """
        Step 1: 啟動 agent (等 log 出現 Application startup complete, 約 10 秒)。

        請在終端機執行以下指令：

        ```lmux-command
        cd ~/source_code/jkopay/jkopay-agents/.worktrees/mssql-concurrent-conn && WT=$PWD BD_MSSQL=dev BD_LLM=fake zsh ~/.claude/scripts/a2a-local-agent.sh
        ```

        **Step 2：** 回覆「agent 起了」。我會自己跑 N=2 (持續 60 秒，每題含 2 秒假 LLM × 4 次)。上次我跑壓測指令被權限擋下。如果這次也被擋，我給你一行指令，你貼輸出給我。

        Step 3: 我檢查三項：
        1. 每題都 completed，沒有 working 卡住 (修正前 N=2 會卡死)。
        """
        let screenshotResults = CommandHandoff.extract(from: screenshotReply)
        XCTAssertEqual(screenshotResults.count, 1)
        XCTAssertEqual(screenshotResults[0].kind, .marked)
        XCTAssertEqual(
            screenshotResults[0].command,
            "cd ~/source_code/jkopay/jkopay-agents/.worktrees/mssql-concurrent-conn && WT=$PWD BD_MSSQL=dev BD_LLM=fake zsh ~/.claude/scripts/a2a-local-agent.sh"
        )

        let selfAndSystemProse = [
            "我自己跑 cargo test，結果正常。",
            "系統會自己跑排程，不用管它。",
            "已手動執行 swift test，全部通過。",
            "不用手動執行 build，CI 會處理。",
            "不要手動執行 `rm -rf /`，這很危險。",
            "不需要自己跑 `swift build`。",
            "I'll run manually: ls -la",
            "I’ll run manually: ls -la",
            "We will run manually: ls -la",
            "Don't run manually: ls -la",
            "Let me run manually: ls -la",
        ]
        for prose in selfAndSystemProse {
            XCTAssertTrue(
                CommandHandoff.extract(from: prose).isEmpty,
                "Expected no handoff for self/system prose: \(prose)"
            )
        }
    }

    // @feature: command-handoff-parsing.feature
    // @scenario: 拒絕把非指令純文字、單一參數賦值與數字量詞列為歧義待查閱
    func testNonCommandProseAssignmentsCountersAndPlaceholdersAreRejected() {
        let nonCommands = [
            "若測試失敗，請手動執行一次，再回報結果。",
            "請手動執行 2 次，然後確認輸出。",
            "請手動執行 2次，然後確認輸出。",
            "Please run 2 times, then check.",
            "請在終端機執行以下指令，完成後告訴我。",
            "請自己跑 N=2 (持續 60 秒)。",
            "請自己執行 cd <dir>，然後確認。",
        ]
        for prose in nonCommands {
            XCTAssertTrue(
                CommandHandoff.extract(from: prose).isEmpty,
                "Expected no handoff for non-command prose: \(prose)"
            )
        }

        // Regression guard: multi-token env-var prefixed commands remain valid.
        let envPrefixed = "請手動執行：FOO=1 swift test"
        XCTAssertEqual(CommandHandoff.extract(from: envPrefixed), [
            CommandHandoff(command: "FOO=1 swift test", sourceText: envPrefixed, kind: .legacy)
        ])
    }

    // @feature: command-handoff-parsing.feature
    // @scenario: 同句前方有助理自述時仍保留後方真正的舊式指令候選
    func testSelfActionEarlierInLineDoesNotHideLaterGenuineHandoff() {
        let mixedLine = "我會自己跑壓測，完成後請你自己跑 `git status --short`。"
        XCTAssertEqual(CommandHandoff.extract(from: mixedLine), [
            CommandHandoff(
                command: "git status --short",
                sourceText: mixedLine,
                kind: .legacy
            )
        ])

        // Clause-ending punctuation before an English intent marker must not falsely exclude it.
        let englishClause = "If not, please run: ls -la"
        XCTAssertEqual(CommandHandoff.extract(from: englishClause), [
            CommandHandoff(
                command: "ls -la",
                sourceText: englishClause,
                kind: .legacy
            )
        ])
    }

    // @feature: command-handoff-parsing.feature
    // @scenario: 解析回覆時產生結構化解析軌跡說明採用與略過依據
    func testExtractWithTraceRecordsAcceptedSkippedAndTruncatedEvents() throws {
        let longBody = "echo " + String(repeating: "x", count: 260)
        let markdown = """
        請在終端機執行以下指令：

        ```lmux-command
        \(longBody)
        ```

        **Step 2：** 回覆「agent 起了」。我會自己跑 N=2 (持續 60 秒)。

        若測試失敗，請手動執行一次，再回報結果。
        """

        let extraction = CommandHandoff.extractWithTrace(from: markdown)
        XCTAssertEqual(extraction.handoffs.count, 1)
        XCTAssertEqual(extraction.handoffs[0].kind, .marked)

        let events = extraction.trace.events
        let markedEvent = try XCTUnwrap(events.first { $0.source == .marked && $0.outcome == .accepted })
        XCTAssertEqual(markedEvent.reason, "marked_fence")
        XCTAssertEqual(markedEvent.kind, .marked)
        XCTAssertLessThanOrEqual(markedEvent.commandPreview?.count ?? 0, 200)

        let prefixSkipped = try XCTUnwrap(events.first { $0.source == .legacy && $0.reason == "excluded_marker_prefix" })
        XCTAssertEqual(prefixSkipped.outcome, .skipped)
        XCTAssertEqual(prefixSkipped.marker, "自己跑")

        let nonShellSkipped = try XCTUnwrap(events.first { $0.source == .legacy && $0.reason == "ambiguous_not_shell_command" })
        XCTAssertEqual(nonShellSkipped.outcome, .skipped)
        XCTAssertEqual(nonShellSkipped.marker, "手動執行")

        let data = try JSONEncoder().encode(extraction.trace)
        let decoded = try JSONDecoder().decode(CommandHandoffTrace.self, from: data)
        XCTAssertEqual(decoded, extraction.trace)
    }

    func testIsNonHumanPromptTextMatchesSystemAndTaskNotificationPrefixes() {
        XCTAssertTrue(Transcript.isNonHumanPromptText("<task-notification>\n<task-id>a1</task-id>\n</task-notification>"))
        XCTAssertTrue(Transcript.isNonHumanPromptText("  \n<task-notification>done</task-notification>"))
        XCTAssertTrue(Transcript.isNonHumanPromptText("<local-command-caveat>cmd</local-command-caveat>"))
        XCTAssertTrue(Transcript.isNonHumanPromptText("[Request interrupted by user]"))
        XCTAssertFalse(Transcript.isNonHumanPromptText("你用一個 subagent 在 review 一次"))
        XCTAssertFalse(Transcript.isNonHumanPromptText("請處理 <task-notification> 的 bug"))
    }
}
