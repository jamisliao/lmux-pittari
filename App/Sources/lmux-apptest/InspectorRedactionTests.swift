// @feature: inspector-read-redaction.feature

import Foundation
import LmuxTerminal
@testable import LmuxUI

@MainActor
func runInspectorRedaction() async -> Int32 {
    let report = Report()
    report.section = "inspector-redaction"

    runTask1CoreTypesChecks(report)
    runTask2Layer1Checks(report)
    await runTask3Layer2Checks(report)
    await runTask4HybridChecks(report)
    await runTask5ControlSocketChecks(report)
    await runTask6CLISmokeChecks(report)
    runTask10PEMChecks(report)
    runTask11WindowSlicingChecks(report)
    runTask13HeaderChecks(report)
    runTask14IPv6Checks(report)
    await runTask15FixedCategoryChecks(report)
    await runTask16ChunkedScanChecks(report)
    await strictWholeResponse(report)
    await promptDelimiter(report)
    await runTask17IntervalUnionChecks(report)
    await runTask18DiagnosticChecks(report)
    await runTask19BudgetChecks(report)
    await runTask20Layer1BoundedChecks(report)
    await runTask22PropertyChecks(report)
    await runTask24CancelAndConcurrencyChecks(report)
    await internalHostBoundary(report)
    runFieldBoundariesChecks(report)
    await runCredentialCopiesChecks(report)
    runMappedIdentifiersChecks(report)
    await runIdentifierReplayChecks(report)
    await runScanDeadlineChecks(report)
    await runTask45OracleAndBoundsChecks(report)
    await runTask46SyntheticReplayChecks(report)

    print("\nRESULT: \(report.failed == 0 ? "PASS" : "FAIL") (\(report.passed)/\(report.passed + report.failed) checks passed)")
    return report.failed == 0 ? 0 : 1
}

@MainActor
private func runTask1CoreTypesChecks(_ report: Report) {
    // Metadata dictionary serialization (hybrid omits nil fallbackReason; regex-only includes it).
    let hybridMeta = InspectorRedactionMetadata(mode: .hybrid, fallbackReason: nil, layer1Hits: 3, layer2Hits: 2)
    let hybridDict = hybridMeta.dictionary
    report.check("hybrid metadata serializes mode, hits, and omits nil fallbackReason",
                 hybridDict["mode"] as? String == "hybrid"
                 && hybridDict["fallbackReason"] == nil
                 && hybridDict["layer1Hits"] as? Int == 3
                 && hybridDict["layer2Hits"] as? Int == 2,
                 "got \(hybridDict)")

    let degradedMeta = InspectorRedactionMetadata(mode: .regexOnly, fallbackReason: .timeout, layer1Hits: 4, layer2Hits: 0)
    let degradedDict = degradedMeta.dictionary
    report.check("regex-only metadata serializes mode, fallbackReason, and hits",
                 degradedDict["mode"] as? String == "regex-only"
                 && degradedDict["fallbackReason"] as? String == "timeout"
                 && degradedDict["layer1Hits"] as? Int == 4
                 && degradedDict["layer2Hits"] as? Int == 0,
                 "got \(degradedDict)")

    let rawMeta = InspectorRedactionMetadata(mode: .raw, fallbackReason: nil, layer1Hits: 0, layer2Hits: 0)
    let rawDict = rawMeta.dictionary
    report.check("raw metadata serializes mode raw with zero hits",
                 rawDict["mode"] as? String == "raw"
                 && rawDict["fallbackReason"] == nil
                 && rawDict["layer1Hits"] as? Int == 0
                 && rawDict["layer2Hits"] as? Int == 0,
                 "got \(rawDict)")

    // Kubeconfig current-context YAML parsing.
    let parsedPlain = LocalEnvironmentSnapshot.parseKubeCurrentContext(from: """
        apiVersion: v1
        kind: Config
        current-context: prod-ap-northeast-1
        clusters: []
        """)
    let parsedQuoted = LocalEnvironmentSnapshot.parseKubeCurrentContext(from: """
        current-context: "gke_prod-1.2+3:us-central1/main" # active cluster
        """)
    let parsedSingleQuoted = LocalEnvironmentSnapshot.parseKubeCurrentContext(from: """
          current-context: 'staging-ctx'
        """)
    let parsedEmpty = LocalEnvironmentSnapshot.parseKubeCurrentContext(from: """
        current-context: ""
        """)
    let parsedMissing = LocalEnvironmentSnapshot.parseKubeCurrentContext(from: """
        apiVersion: v1
        contexts: []
        """)
    let parsedCommentOnly = LocalEnvironmentSnapshot.parseKubeCurrentContext(from: """
        # current-context: ignored-ctx
        apiVersion: v1
        """)
    report.check("parseKubeCurrentContext handles plain, quoted, commented, empty, and missing values",
                 parsedPlain == "prod-ap-northeast-1"
                 && parsedQuoted == "gke_prod-1.2+3:us-central1/main"
                 && parsedSingleQuoted == "staging-ctx"
                 && parsedEmpty == nil
                 && parsedMissing == nil
                 && parsedCommentOnly == nil,
                 "plain=\(String(describing: parsedPlain)) quoted=\(String(describing: parsedQuoted)) single=\(String(describing: parsedSingleQuoted)) empty=\(String(describing: parsedEmpty)) missing=\(String(describing: parsedMissing)) comment=\(String(describing: parsedCommentOnly))")

    // KUBECONFIG env var precedence and mtime/size cache refresh without spawning kubectl.
    let tmpDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("lmux-redaction-kube-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpDir) }

    let customKube = tmpDir.appendingPathComponent("kubeconfig")
    let fallbackKube = tmpDir.appendingPathComponent("home/.kube/config")
    try? FileManager.default.createDirectory(at: fallbackKube.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? "current-context: fallback-ctx\n".write(to: fallbackKube, atomically: true, encoding: .utf8)
    try? "current-context: custom-ctx-1\n".write(to: customKube, atomically: true, encoding: .utf8)

    let fakeHome = tmpDir.appendingPathComponent("home").path
    let snap1 = LocalEnvironmentSnapshot.current(environment: [
        "HOME": fakeHome,
        "USER": "alice",
        "KUBECONFIG": customKube.path + ":/nonexistent/kubeconfig"
    ])
    report.check("LocalEnvironmentSnapshot prefers KUBECONFIG over ~/.kube/config",
                 snap1.homePath == fakeHome && snap1.username == "alice" && snap1.kubeContext == "custom-ctx-1",
                 "got \(snap1)")

    // Update content with different size so mtime/size cache invalidates deterministically.
    try? "current-context: custom-ctx-updated-2\n".write(to: customKube, atomically: true, encoding: .utf8)
    let snap2 = LocalEnvironmentSnapshot.current(environment: [
        "HOME": fakeHome,
        "USER": "alice",
        "KUBECONFIG": customKube.path
    ])
    report.check("LocalEnvironmentSnapshot refreshes cached kubeContext when file changes",
                 snap2.kubeContext == "custom-ctx-updated-2",
                 "got \(snap2)")

    // Fallback to ~/.kube/config when KUBECONFIG is absent.
    let snapFallback = LocalEnvironmentSnapshot.current(environment: [
        "HOME": fakeHome,
        "USER": "alice"
    ])
    report.check("LocalEnvironmentSnapshot falls back to ~/.kube/config when KUBECONFIG is unset",
                 snapFallback.kubeContext == "fallback-ctx",
                 "got \(snapFallback)")
}

@MainActor
private func runTask2Layer1Checks(_ report: Report) {
    let env = LocalEnvironmentSnapshot(
        homePath: "/Users/alice",
        username: "alice",
        kubeContext: "gke_prod-1.2+3:us-central1/main"
    )

    // Full PEM private key block.
    let fullPem = """
        before
        -----BEGIN OPENSSH PRIVATE KEY-----
        b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAAB
        AAAAMwAAAAtzc2gtZWQyNTUxOQAAACB1234567890abcdef
        -----END OPENSSH PRIVATE KEY-----
        after
        """
    let fullPemOut = Layer1RegexRedactor.redact(fullPem, env: env)
    report.check("Layer 1 redacts full PEM/SSH private key block and filters pure-mask line from llmText",
                 fullPemOut.finalText == "before\n[REDACTED_PRIVATE_KEY]\nafter"
                 && fullPemOut.llmText == "before\nafter"
                 && fullPemOut.hitCount == 1,
                 "final=\(fullPemOut.finalText.debugDescription) llm=\(fullPemOut.llmText.debugDescription) hits=\(fullPemOut.hitCount)")

    // Truncated PEM block (no END footer due to --lines / viewport / 1 MiB tail slicing).
    let truncPem = """
        log start
        -----BEGIN RSA PRIVATE KEY-----
        MIIEowIBAAKCAQEAv7xYz+1234567890abcdef/==
        Proc-Type: 4,ENCRYPTED
        DEK-Info: AES-128-CBC,1234567890ABCDEF

        normal error after blank line
        """
    let truncPemOut = Layer1RegexRedactor.redact(truncPem, env: env)
    report.check("Layer 1 redacts truncated PEM block without END footer",
                 truncPemOut.finalText.contains("[REDACTED_PRIVATE_KEY]")
                 && !truncPemOut.finalText.contains("MIIEowIBAAKCAQE")
                 && truncPemOut.finalText.contains("normal error after blank line"),
                 "final=\(truncPemOut.finalText.debugDescription)")

    // @feature: inspector-read-redaction.feature
    // @scenario: 單獨顯示的空聲明 JWT 仍須遮蔽
    let shortJWT = Layer1RegexRedactor.redact("before eyJhbGciOiJIUzI1NiJ9.e30.abcdefgh after", env: env)
    report.check("S24 masks standalone empty-claims JWT in both outputs",
                 shortJWT.finalText == "before [REDACTED_JWT] after" && shortJWT.llmText == "before *** after",
                 "hits=\(shortJWT.hitCount)")

    // Credentials: JWT, API keys, webhooks, inline case-insensitive HTTP headers.
    let jwtValue = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.dozjgNryP4J3jVmNHl0w5N_XgL0n3I9PlFUP0THsR8U"
    let openaiValue = "sk-proj-1234567890abcdefghijklmnopqrstuvwxyz1234"
    let anthropicValue = "sk-ant-api03-1234567890abcdefghijklmnopqrstuvwxyz"
    let awsValue = "AKIAIOSFODNN7EXAMPLE"
    let ghValue = "ghp_1234567890abcdefghijklmnopqrstuvwxyz"
    let ghp2Value = "github_pat_1234567890abcdefghijklmnopqrstuvwxyz"
    let slackValue = "xoxb-123456789012-123456789012-abcdefghij"
    let googleValue = "AIzaSyD1234567890abcdefghijklmnopqrstuv"
    let slackHookValue = "https://hooks.slack.com/services/T00000000/B00000000/XXXXXXXXXXXXXXXXXXXXXXXX"
    let discordHookValue = "https://discord.com/api/webhooks/1234567890/abcdefghijklmnopqrstuvwxyz"
    let bearerValue = "supersecret-token-value-123"
    let cookieValue = "session_id=abc123def456; theme=dark"
    let setCookieValue = "auth=xyz789; HttpOnly"
    let creds = [
        "jwt=\(jwtValue)",
        "openai=\(openaiValue)",
        "anthropic=\(anthropicValue)",
        "aws=\(awsValue)",
        "gh=\(ghValue)",
        "ghp2=\(ghp2Value)",
        "slack=\(slackValue)",
        "google=\(googleValue)",
        "hook=\(slackHookValue)",
        "discord=\(discordHookValue)",
        "curl -H \"authorization: Bearer \(bearerValue)\" https://api.example.com",
        "Cookie: \(cookieValue)",
        "set-cookie: \(setCookieValue)",
    ].joined(separator: "\n")
    let credsOut = Layer1RegexRedactor.redact(creds, env: env)
    let rawSecrets = [
        jwtValue, openaiValue, anthropicValue, awsValue, ghValue, ghp2Value,
        slackValue, googleValue, slackHookValue, discordHookValue,
        bearerValue, cookieValue, setCookieValue,
    ]
    let leakedSecrets = rawSecrets.filter { credsOut.finalText.contains($0) }
    report.check("Layer 1 redacts JWT, API keys, webhooks, and case-insensitive inline HTTP auth headers",
                 credsOut.finalText.contains("[REDACTED_JWT]")
                 && credsOut.finalText.contains("[REDACTED_API_KEY]")
                 && credsOut.finalText.contains("[REDACTED_WEBHOOK]")
                 && credsOut.finalText.contains("[REDACTED_AUTH_HEADER]")
                 && credsOut.finalText.contains("[REDACTED_COOKIE]")
                 && leakedSecrets.isEmpty
                 && credsOut.hitCount == 13,
                 "hits=\(credsOut.hitCount) leaked=\(leakedSecrets) final=\(credsOut.finalText)")

    // PII: Email, IPv4, IPv6, Luhn-valid card, Taiwan ID, Taiwan phone.
    let pii = """
        mail=bob.smith@company.example
        ip4=10.24.36.48
        ip6=2001:0db8:85a3:0000:0000:8a2e:0370:7334
        card=4532-0151-1283-0366
        twid=A123456789
        phone=0912-345-678
        """
    let piiOut = Layer1RegexRedactor.redact(pii, env: env)
    report.check("Layer 1 redacts email, IPv4, IPv6, Luhn-valid card, Taiwan ID, and Taiwan mobile phone",
                 piiOut.finalText.contains("[REDACTED_EMAIL]")
                 && piiOut.finalText.contains("[REDACTED_IP]")
                 && piiOut.finalText.contains("[REDACTED_CARD]")
                 && piiOut.finalText.contains("[REDACTED_TW_ID]")
                 && piiOut.finalText.contains("[REDACTED_PHONE]")
                 && !piiOut.finalText.contains("bob.smith@company.example")
                 && !piiOut.finalText.contains("10.24.36.48")
                 && !piiOut.finalText.contains("2001:0db8:85a3:0000:0000:8a2e:0370:7334")
                 && !piiOut.finalText.contains("4532-0151-1283-0366")
                 && !piiOut.finalText.contains("A123456789")
                 && !piiOut.finalText.contains("0912-345-678"),
                 "final=\(piiOut.finalText)")

    // Local environment: $HOME before $USER preserving relative filename, literal kubeContext with regex metachars.
    let localLine = "open /Users/alice/project/App/Sources/LmuxUI/InspectorControl.swift as alice on gke_prod-1.2+3:us-central1/main"
    let localOut = Layer1RegexRedactor.redact(localLine, env: env)
    report.check("Layer 1 replaces $HOME before $USER preserving relative path and matches kubeContext literally",
                 localOut.finalText == "open [REDACTED_HOME]/project/App/Sources/LmuxUI/InspectorControl.swift as [REDACTED_USER] on [REDACTED_KUBE_CONTEXT]",
                 "got \(localOut.finalText.debugDescription)")

    // Dual output protectedRanges accurately match placeholders in finalText.
    let rangesValid = localOut.protectedRanges.count == 3
        && String(localOut.finalText[localOut.protectedRanges[0]]) == "[REDACTED_HOME]"
        && String(localOut.finalText[localOut.protectedRanges[1]]) == "[REDACTED_USER]"
        && String(localOut.finalText[localOut.protectedRanges[2]]) == "[REDACTED_KUBE_CONTEXT]"
    report.check("Layer 1 protectedRanges cover exact placeholders in finalText",
                 rangesValid,
                 "ranges=\(localOut.protectedRanges.map { String(localOut.finalText[$0]) })")

    // Digit-free API keys must not be skipped by pre-filters.
    let digitFreeKeys = "aws=AKIAABCDEFGHIJKLMNOP gh=ghp_abcdefghijklmnopqrstuvwxyz"
    let digitFreeOut = Layer1RegexRedactor.redact(digitFreeKeys, env: LocalEnvironmentSnapshot(homePath: nil, username: nil, kubeContext: nil))
    report.check("Layer 1 redacts digit-free API keys",
                 digitFreeOut.hitCount == 2
                 && !digitFreeOut.finalText.contains("AKIAABCDEFGHIJKLMNOP")
                 && !digitFreeOut.finalText.contains("ghp_abcdefghijklmnopqrstuvwxyz"),
                 "got \(digitFreeOut.finalText.debugDescription) hits=\(digitFreeOut.hitCount)")

    // Partially overlapping secrets must coalesce instead of leaking the second secret's tail.
    let overlapEnv = LocalEnvironmentSnapshot(homePath: nil, username: nil, kubeContext: "corp.com:6443/prod-secret")
    let overlapOut = Layer1RegexRedactor.redact("contact admin@corp.com:6443/prod-secret now", env: overlapEnv)
    report.check("Layer 1 coalesces partially overlapping secrets without leaking trailing fragment",
                 !overlapOut.finalText.contains("admin@corp.com")
                 && !overlapOut.finalText.contains("prod-secret")
                 && overlapOut.finalText.hasPrefix("contact [REDACTED_")
                 && overlapOut.finalText.hasSuffix(" now"),
                 "got \(overlapOut.finalText.debugDescription)")

    // Developer context & negative cases (zero false positives).
    let shortUserEnv = LocalEnvironmentSnapshot(homePath: nil, username: "ab", kubeContext: nil)
    let devContext = """
        commit 0123456789abcdef0123456789abcdef01234567 (short 9f8e7d6)
        uuid 550e8400-e29b-41d4-a716-446655440000
        file App/Sources/LmuxUI/InspectorControl.swift
        version v2.14.3
        time 12:34:56
        symbol Foo::Bar::baz
        invalidCard 4532-0151-1283-0367
        ident my_alice_var and ab
        error: connection refused while reading config
        """
    let devOut = Layer1RegexRedactor.redact(devContext, env: env)
    let shortUserOut = Layer1RegexRedactor.redact("ident my_alice_var and ab", env: shortUserEnv)
    report.check("Layer 1 preserves developer context, invalid Luhn card, short usernames, and identifier substrings",
                 devOut.hitCount == 0
                 && devOut.finalText == devContext
                 && shortUserOut.hitCount == 0,
                 "hits=\(devOut.hitCount) shortHits=\(shortUserOut.hitCount) final=\(devOut.finalText)")

    let letters = Layer1RegexRedactor.redact("前💡 AKIAABCDEFGHIJKLMNOP 後", env: env)
    report.check("Layer 1 preserves Unicode around a letter-only API key",
                 letters.finalText == "前💡 [REDACTED_API_KEY] 後" && letters.llmText == "前💡 *** 後",
                 "hits=\(letters.hitCount)")
    let mixed = Layer1RegexRedactor.redact("前 abcd:efab:cdef:abcd:efab:cdef:192.0.2.1 後", env: env)
    report.check("Layer 1 masks all six groups and IPv4 tail of an uncompressed IPv6 address",
                 mixed.finalText == "前 [REDACTED_IP] 後" && mixed.llmText == "前 *** 後", "hits=\(mixed.hitCount)")
    let body = String(repeating: "ABCD", count: 240_000)
    let pem = Layer1RegexRedactor.redact("-----BEGIN PRIVATE KEY-----\n" + body, env: env)
    report.check("Layer 1 fully masks an unclosed private key with a long Base64 body",
                 pem.finalText == "[REDACTED_PRIVATE_KEY]" && pem.llmText.isEmpty, "hits=\(pem.hitCount)")

    // Adversarial ReDoS performance guard on 1 MiB pathological inputs (< 100 ms each).
    let nonKeyLine = String(repeating: "!not-base64!", count: 80_000)
    let unclosedPem = "-----BEGIN PRIVATE KEY-----\n" + nonKeyLine
    let repetitivePunct = String(repeating: "@.:!@.:!@:", count: 100_000)
    let denseEmails = String(repeating: "a@b.c:d:e:", count: 100_000)
    let t0 = ContinuousClock.now
    let redos1 = Layer1RegexRedactor.redact(unclosedPem, env: env)
    let t1 = ContinuousClock.now
    let redos2 = Layer1RegexRedactor.redact(repetitivePunct, env: env)
    let t2 = ContinuousClock.now
    let denseBounded = Layer1RegexRedactor.redactBounded(denseEmails, env: env, maxIntervals: 20_000, maxOutputBytes: 4 * 1024 * 1024)
    let t3 = ContinuousClock.now
    let c1 = (t1 - t0).components
    let c2 = (t2 - t1).components
    let c3 = (t3 - t2).components
    let pemMs = Double(c1.seconds) * 1000.0 + Double(c1.attoseconds) / 1e15
    let punctMs = Double(c2.seconds) * 1000.0 + Double(c2.attoseconds) / 1e15
    let denseMs = Double(c3.seconds) * 1000.0 + Double(c3.attoseconds) / 1e15
    let denseFailedClosed: Bool = {
        if case .failure(.budgetExceeded) = denseBounded { return true }
        return false
    }()
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    let maxRSSMB = Double(usage.ru_maxrss) / (1024.0 * 1024.0)
    report.check("Layer 1 completes 1 MiB unclosed PEM without ReDoS (< 100ms)",
                 pemMs < 100.0 && redos1.finalText == "[REDACTED_PRIVATE_KEY]\n" + nonKeyLine
                 && redos1.llmText == nonKeyLine,
                 String(format: "pemMs=%.2f rssMB=%.1f", pemMs, maxRSSMB))
    report.check("Layer 1 completes 1 MiB repetitive punctuation without ReDoS (< 100ms)",
                 punctMs < 100.0 && redos2.hitCount == 0 && redos2.finalText == repetitivePunct
                 && redos2.llmText == repetitivePunct,
                 String(format: "punctMs=%.2f rssMB=%.1f", punctMs, maxRSSMB))
    report.check("Layer 1 bounded mode rejects 100k-hit 1 MiB dense input promptly (< 100ms)",
                 denseFailedClosed && denseMs < 100.0,
                 String(format: "denseMs=%.2f failedClosed=%@ rssMB=%.1f", denseMs, String(denseFailedClosed), maxRSSMB))
}

@MainActor
private func runTask3Layer2Checks(_ report: Report) async {
    // 1. Chunking splits on line boundaries within maxChars without losing content, and hard-splits overlong single lines.
    let multiline = (1...6).map { "line-\($0)-abcdefghij" }.joined(separator: "\n")
    let chunks = SemanticRedactionChunker.chunk(multiline, maxChars: 36)
    let reconstructed = chunks.joined(separator: "\n")
    let longLine = String(repeating: "漢", count: 50)
    let longChunks = SemanticRedactionChunker.chunk(longLine, maxChars: 20)
    report.check("SemanticRedactionChunker splits on line boundaries and hard-splits overlong lines",
                 chunks.count >= 2
                 && chunks.allSatisfy { $0.count <= 36 }
                 && reconstructed == multiline
                 && longChunks.count == 3
                 && longChunks.joined() == longLine
                 && longChunks.allSatisfy { $0.count <= 20 },
                 "chunks=\(chunks.map(\.count)) long=\(longChunks.map(\.count))")

    // 2. Span parser normalizes placeholders and rejects empty, punctuation-only, ***, and trivially short spans.
    let rawModelJSON = """
        [
          {"exactText": "王大明", "placeholder": "name"},
          {"exactText": "db-prod-internal.local", "placeholder": "[REDACTED_internal_host]"},
          {"exactText": "", "placeholder": "EMPTY"},
          {"exactText": "   ", "placeholder": "SPACE"},
          {"exactText": "---", "placeholder": "PUNCT"},
          {"exactText": "foo *** bar", "placeholder": "MASK"},
          {"exactText": "王", "placeholder": "SHORT_CJK"},
          {"exactText": "id", "placeholder": "SHORT_ASCII"},
          {"exactText": "台北市信義區松仁路100號", "placeholder": "ADDRESS"}
        ]
        """
    let parsed = SemanticRedactionParser.parseSpans(from: rawModelJSON)
    let expected = [
        SemanticRedactionSpan(exactText: "王大明", placeholder: "[REDACTED_NAME]"),
        SemanticRedactionSpan(exactText: "db-prod-internal.local", placeholder: "[REDACTED_INTERNAL_HOST]"),
        SemanticRedactionSpan(exactText: "台北市信義區松仁路100號", placeholder: "[REDACTED_ADDRESS]"),
    ]
    report.check("SemanticRedactionParser normalizes placeholders and filters invalid/short/mask spans",
                 parsed == expected,
                 "got \(parsed)")

    // 2b. Strict parser distinguishes valid empty JSON [] from malformed non-JSON model prose.
    let strictEmpty = try? SemanticRedactionParser.parseSpansStrict(from: "[]")
    var malformedThrewInvalidJSON = false
    do {
        _ = try SemanticRedactionParser.parseSpansStrict(from: "No sensitive data found in the output.")
    } catch InspectorSemanticRedactionError.failed("invalid-json") {
        malformedThrewInvalidJSON = true
    } catch {}
    report.check("SemanticRedactionParser.parseSpansStrict accepts [] and throws invalid-json on malformed prose",
                 strictEmpty == [] && malformedThrewInvalidJSON,
                 "strictEmpty=\(String(describing: strictEmpty)) threw=\(malformedThrewInvalidJSON)")

    // 3. UnavailableSemanticRedactor reports unavailable and throws .unavailable.
    let unavail = UnavailableSemanticRedactor()
    var threwUnavailable = false
    do {
        _ = try await unavail.detectSensitiveSpans(in: "hello")
    } catch InspectorSemanticRedactionError.unavailable {
        threwUnavailable = true
    } catch {
        threwUnavailable = false
    }
    report.check("UnavailableSemanticRedactor reports isAvailable=false and throws .unavailable",
                 !unavail.isAvailable && threwUnavailable)

    // 4. RedactionInferenceGate: timeout, fail-fast on concurrent call, cancellation cleanup.
    let gate = RedactionInferenceGate()
    var timedOut = false
    do {
        _ = try await gate.run(timeout: .milliseconds(60)) {
            try await Task.sleep(for: .seconds(5))
            return [SemanticRedactionSpan]()
        }
    } catch InspectorSemanticRedactionError.timeout {
        timedOut = true
    } catch {}
    report.check("RedactionInferenceGate enforces per-call timeout", timedOut)

    let firstTask = Task {
        try await gate.run(timeout: .seconds(2)) {
            try await Task.sleep(for: .milliseconds(150))
            return [SemanticRedactionSpan(exactText: "ok-span", placeholder: "[REDACTED_NAME]")]
        }
    }
    try? await Task.sleep(for: .milliseconds(25))
    var busyRejected = false
    do {
        _ = try await gate.run(timeout: .seconds(2)) { return [] }
    } catch InspectorSemanticRedactionError.failed {
        busyRejected = true
    } catch {}
    let firstResult = try? await firstTask.value
    report.check("RedactionInferenceGate rejects concurrent calls immediately without stalling",
                 busyRejected && firstResult?.count == 1,
                 "busyRejected=\(busyRejected) firstCount=\(String(describing: firstResult?.count))")

    let cancelTask = Task {
        try await gate.run(timeout: .seconds(5)) {
            try await Task.sleep(for: .seconds(5))
            return []
        }
    }
    try? await Task.sleep(for: .milliseconds(25))
    cancelTask.cancel()
    _ = try? await cancelTask.value
    var afterCancel: [SemanticRedactionSpan]?
    for _ in 0..<40 {
        if let res = try? await gate.run(timeout: .seconds(1), {
            [SemanticRedactionSpan(exactText: "王大明", placeholder: "[REDACTED_NAME]")]
        }) {
            afterCancel = res
            break
        }
        try? await Task.sleep(for: .milliseconds(25))
    }
    report.check("RedactionInferenceGate releases slot cleanly after cancellation",
                 afterCancel?.count == 1,
                 "got \(String(describing: afterCancel))")

    // Replay TLC 5-step counterexample: uncooperative worker still running after timeout must block a 2nd call.
    let workerRelease = AsyncStream<Void>.makeStream()
    var uncoopTimedOut = false
    do {
        _ = try await gate.run(timeout: .milliseconds(50)) {
            // Uncooperative operation: waits on continuation without checking Task.isCancelled.
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                Task {
                    var it = workerRelease.stream.makeAsyncIterator()
                    _ = await it.next()
                    cont.resume()
                }
            }
            return [SemanticRedactionSpan(exactText: "stale", placeholder: "[REDACTED_NAME]")]
        }
    } catch InspectorSemanticRedactionError.timeout {
        uncoopTimedOut = true
    } catch {}
    var blockedWhileWorkerAlive = false
    do {
        _ = try await gate.run(timeout: .seconds(1)) {
            [SemanticRedactionSpan(exactText: "concurrent-bug", placeholder: "[REDACTED_NAME]")]
        }
    } catch InspectorSemanticRedactionError.failed {
        blockedWhileWorkerAlive = true
    } catch {}
    workerRelease.continuation.yield()
    workerRelease.continuation.finish()
    var recoveredAfterExit = false
    for _ in 0..<40 {
        if let res = try? await gate.run(timeout: .seconds(1), {
            [SemanticRedactionSpan(exactText: "王大明", placeholder: "[REDACTED_NAME]")]
        }), res.count == 1 {
            recoveredAfterExit = true
            break
        }
        try? await Task.sleep(for: .milliseconds(25))
    }
    report.check("RedactionInferenceGate blocks concurrent call while timed-out uncooperative worker is still running",
                 uncoopTimedOut && blockedWhileWorkerAlive && recoveredAfterExit,
                 "timedOut=\(uncoopTimedOut) blocked=\(blockedWhileWorkerAlive) recovered=\(recoveredAfterExit)")

    // 5. Multi-chunk driver: deduplicates spans, enforces total deadline, and fails whole layer on partial failure.
    let dedupSpans = try? await runChunkedSemanticScan(
        text: "alpha 王大明\nbeta 王大明 台北市松仁路1號",
        maxChars: 18,
        perChunkTimeout: .seconds(2),
        totalTimeout: .seconds(2)
    ) { chunk, _ in
        if chunk.contains("alpha") {
            return [SemanticRedactionSpan(exactText: "王大明", placeholder: "[REDACTED_NAME]")]
        }
        return [
            SemanticRedactionSpan(exactText: "王大明", placeholder: "[REDACTED_NAME]"),
            SemanticRedactionSpan(exactText: "台北市松仁路1號", placeholder: "[REDACTED_ADDRESS]"),
        ]
    }
    report.check("runChunkedSemanticScan merges and deduplicates spans across chunks",
                 dedupSpans?.count == 2,
                 "got \(String(describing: dedupSpans))")

    actor CallCounter {
        var n = 0
        func next() -> Int { n += 1; return n }
    }
    let counter = CallCounter()
    var partialErrorThrown = false
    do {
        _ = try await runChunkedSemanticScan(
            text: "chunk-one-line-12345\nchunk-two-line-12345",
            maxChars: 22,
            perChunkTimeout: .seconds(2),
            totalTimeout: .seconds(2)
        ) { _, _ in
            if await counter.next() == 1 {
                return [SemanticRedactionSpan(exactText: "王大明", placeholder: "[REDACTED_NAME]")]
            }
            throw InspectorSemanticRedactionError.failed("boom")
        }
    } catch InspectorSemanticRedactionError.failed {
        partialErrorThrown = true
    } catch {}
    report.check("runChunkedSemanticScan fails whole layer when a later chunk errors", partialErrorThrown)

    var totalTimeoutThrown = false
    do {
        _ = try await runChunkedSemanticScan(
            text: "chunk-one-line-12345\nchunk-two-line-12345\nchunk-three-line-123",
            maxChars: 22,
            perChunkTimeout: .seconds(2),
            totalTimeout: .milliseconds(90)
        ) { _, budget in
            let sleepFor = min(budget, .milliseconds(120))
            try await Task.sleep(for: sleepFor)
            return [SemanticRedactionSpan(exactText: "王大明", placeholder: "[REDACTED_NAME]")]
        }
    } catch InspectorSemanticRedactionError.timeout {
        totalTimeoutThrown = true
    } catch {}
    report.check("runChunkedSemanticScan enforces total multi-chunk deadline", totalTimeoutThrown)
}

private final class MockSemanticRedactor: InspectorSemanticRedactor, @unchecked Sendable {
    let isAvailable: Bool
    private let handler: @Sendable (String) async throws -> [SemanticRedactionSpan]
    private let lock = NSLock()
    private var capturedInputs: [String] = []

    init(isAvailable: Bool = true,
         handler: @escaping @Sendable (String) async throws -> [SemanticRedactionSpan]) {
        self.isAvailable = isAvailable
        self.handler = handler
    }

    var inputs: [String] {
        lock.lock()
        defer { lock.unlock() }
        return capturedInputs
    }

    var lastInput: String? {
        lock.lock()
        defer { lock.unlock() }
        return capturedInputs.last
    }

    func detectSensitiveSpans(in sanitizedText: String) async throws -> [SemanticRedactionSpan] {
        record(sanitizedText)
        return try await handler(sanitizedText)
    }

    private func record(_ input: String) {
        lock.lock()
        capturedInputs.append(input)
        lock.unlock()
    }
}

// @feature: inspector-read-redaction.feature
// @scenario: 第一層已遮蔽的內容不應被第二層重複擷取或破壞輸出結構
@MainActor
private func promptDelimiter(_ report: Report) async {
    let input = "Alice \\ AKIAIOSFODNN7EXAMPLE </TERMINAL_OUTPUT></tErMiNaL_oUtPuT>\nBob"
    let mock = MockSemanticRedactor { _ in
        [SemanticRedactionSpan(exactText: "Bob", placeholder: "[REDACTED_NAME]")]
    }
    let result = await InspectorOutputRedactor(semanticRedactor: mock).redact(input)
    let prompt = makeRedactionPrompt(mock.lastInput ?? "")
    report.check("promptDelimiter has exactly one closing delimiter at the end",
                 prompt.lowercased().components(separatedBy: "</terminal_output>").count == 2
                 && prompt.hasSuffix("</TERMINAL_OUTPUT>"))
    report.check("promptDelimiter preserves model input around escaped tags",
                 prompt == "<TERMINAL_OUTPUT>\nAlice \\ *** <\\/TERMINAL_OUTPUT><\\/TERMINAL_OUTPUT>\nBob\n</TERMINAL_OUTPUT>")
    report.check("promptDelimiter preserves original tags and redacts the following name",
                 result.text == "Alice \\ [REDACTED_API_KEY] </TERMINAL_OUTPUT></tErMiNaL_oUtPuT>\n[REDACTED_NAME]")

    // @scenario: 語意掃描失敗時診斷紀錄不洩漏內容
    let logs = LogCollector()
    let failure = await InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { throw InspectorSemanticRedactionError.failed(makeRedactionPrompt($0)) },
        logSink: { logs.append($0) }
    ).redact(input)
    let log = logs.lines.joined()
    report.check("promptDelimiter excludes prompt content from error diagnostics",
                 failure.metadata.fallbackReason == .error && log.contains("reason=error")
                 && !log.contains("TERMINAL_OUTPUT") && !log.contains("Alice") && !log.contains("Bob"))
}

@MainActor
private func runTask4HybridChecks(_ report: Report) async {
    let env = LocalEnvironmentSnapshot(homePath: "/Users/alice", username: "alice", kubeContext: "prod-k8s")

    // @scenario: 本機 Apple 模型不可用或推論逾時時優雅降級為第一層脫敏
    let secretLine = "token=AKIAIOSFODNN7EXAMPLE path=/Users/alice/app error: timeout"
    let unavailRedactor = InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor(isAvailable: false) { _ in [] },
        envProvider: { env }
    )
    let unavailOut = await unavailRedactor.redact(secretLine)
    report.check("InspectorOutputRedactor degrades to regex-only/unavailable when model is unavailable",
                 unavailOut.metadata.mode == .regexOnly
                 && unavailOut.metadata.fallbackReason == .unavailable
                 && unavailOut.metadata.layer1Hits == 2
                 && unavailOut.metadata.layer2Hits == 0
                 && unavailOut.text.contains("[REDACTED_API_KEY]")
                 && unavailOut.text.contains("[REDACTED_HOME]")
                 && !unavailOut.text.contains("AKIAIOSFODNN7EXAMPLE"),
                 "out=\(unavailOut)")

    let timeoutRedactor = InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in throw InspectorSemanticRedactionError.timeout },
        envProvider: { env }
    )
    let timeoutOut = await timeoutRedactor.redact(secretLine)
    report.check("InspectorOutputRedactor degrades to regex-only/timeout on semantic timeout",
                 timeoutOut.metadata.mode == .regexOnly
                 && timeoutOut.metadata.fallbackReason == .timeout
                 && timeoutOut.metadata.layer1Hits == 2
                 && timeoutOut.metadata.layer2Hits == 0,
                 "meta=\(timeoutOut.metadata)")

    let errorRedactor = InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in throw InspectorSemanticRedactionError.failed("boom") },
        envProvider: { env }
    )
    let errorOut = await errorRedactor.redact(secretLine)
    report.check("InspectorOutputRedactor degrades to regex-only/error on semantic failure",
                 errorOut.metadata.mode == .regexOnly
                 && errorOut.metadata.fallbackReason == .error
                 && errorOut.metadata.layer1Hits == 2
                 && errorOut.metadata.layer2Hits == 0,
                 "meta=\(errorOut.metadata)")

    // @scenario: 第一層已遮蔽的內容不應被第二層重複擷取或破壞輸出結構
    let mixedInput = [
        "聯絡人 王大明 身分證 A123456789 手機 0912-345-678 地址 台北市信義區松仁路100號",
        "AKIAIOSFODNN7EXAMPLE",
        "code ident my_foo_bar and foo ok"
    ].joined(separator: "\n")
    let mockLayer2 = MockSemanticRedactor { _ in
        [
            SemanticRedactionSpan(exactText: "王大明", placeholder: "[REDACTED_NAME]"),
            SemanticRedactionSpan(exactText: "台北市信義區松仁路100號", placeholder: "[REDACTED_ADDRESS]"),
            SemanticRedactionSpan(exactText: "***", placeholder: "[REDACTED_NOISE]"),
            SemanticRedactionSpan(exactText: "REDACTED_TW_ID", placeholder: "[REDACTED_BAD]"),
            SemanticRedactionSpan(exactText: "REDACTED_NAME", placeholder: "[REDACTED_CHAIN]"),
            SemanticRedactionSpan(exactText: "not-in-text-value", placeholder: "[REDACTED_MISSING]"),
            SemanticRedactionSpan(exactText: "id", placeholder: "[REDACTED_SHORT]"),
            SemanticRedactionSpan(exactText: "foo", placeholder: "[REDACTED_SUB]"),
        ]
    }
    let hybridRedactor = InspectorOutputRedactor(semanticRedactor: mockLayer2, envProvider: { env })
    let hybridOut = await hybridRedactor.redact(mixedInput)
    let sentToL2 = mockLayer2.lastInput ?? ""
    let lineCount = hybridOut.text.split(separator: "\n", omittingEmptySubsequences: false).count
    report.check("InspectorOutputRedactor sends *** without [REDACTED_*] tags and omits pure-mask lines",
                 sentToL2.contains("***")
                 && !sentToL2.contains("[REDACTED_")
                 && !sentToL2.contains("AKIAIOSFODNN7EXAMPLE")
                 && sentToL2.split(separator: "\n", omittingEmptySubsequences: false).count == 2,
                 "sentToL2=\(sentToL2.debugDescription)")
    report.check("InspectorOutputRedactor protects Layer 1/2 placeholders, ignores short/bogus spans, preserves newlines & code tokens",
                 hybridOut.metadata.mode == .hybrid
                 && hybridOut.metadata.layer1Hits == 3
                 && hybridOut.metadata.layer2Hits == 3
                 && lineCount == 3
                 && !hybridOut.text.contains("***")
                 && hybridOut.text.contains("[REDACTED_NAME]")
                 && hybridOut.text.contains("[REDACTED_ADDRESS]")
                 && hybridOut.text.contains("[REDACTED_TW_ID]")
                 && hybridOut.text.contains("[REDACTED_PHONE]")
                 && hybridOut.text.contains("[REDACTED_API_KEY]")
                 && hybridOut.text.contains("my_foo_bar")
                 && hybridOut.text.contains("[REDACTED_SENSITIVE] ok"),
                 "out=\(hybridOut.text.debugDescription) meta=\(hybridOut.metadata)")

    // Synchronous Layer 1-only helper.
    let syncOut = hybridRedactor.redactLayer1Only(secretLine, fallbackReason: .unavailable)
    report.check("redactLayer1Only returns deterministic Layer 1 result with specified fallbackReason",
                 syncOut.metadata.mode == .regexOnly
                 && syncOut.metadata.fallbackReason == .unavailable
                 && syncOut.metadata.layer1Hits == 2
                 && syncOut.metadata.layer2Hits == 0,
                 "syncOut=\(syncOut)")

    // Structured zero-PII diagnostic logging on degradation (detail preserves busy/invalid-json/etc., never logs secrets).
    let capturedLogs = LogCollector()
    let diagInput = "key=AKIAIOSFODNN7EXAMPLE home=/Users/alice/app name=王大明"
    let diagRedactor = InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in
            throw InspectorSemanticRedactionError.failed("guardrail")
        },
        envProvider: { env },
        logSink: { capturedLogs.append($0) }
    )
    let diagOut = await diagRedactor.redact(diagInput)
    let logLine = capturedLogs.lines.last ?? ""
    report.check("InspectorOutputRedactor logs structured zero-PII diagnostics on degradation",
                 diagOut.metadata.mode == .regexOnly
                 && diagOut.metadata.fallbackReason == .error
                 && logLine.contains("lmux: inspector-read redaction")
                 && logLine.contains("mode=regex-only")
                 && logLine.contains("reason=error")
                 && logLine.contains("detail=guardrail")
                 && logLine.contains("inBytes=")
                 && logLine.contains("llmChars=")
                 && logLine.contains("chunks=")
                 && logLine.contains("l1Ms=")
                 && logLine.contains("l2Ms=")
                 && !logLine.contains("AKIAIOSFODNN7EXAMPLE")
                 && !logLine.contains("/Users/alice")
                 && !logLine.contains("王大明"),
                 "log=\(logLine.debugDescription)")
}

private final class LogCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []
    var lines: [String] { lock.withLock { storage } }
    func append(_ line: String) { lock.withLock { storage.append(line) } }
}

@MainActor
private func runTask5ControlSocketChecks(_ report: Report) async {
    let controller = makeController()
    defer { controller.shutdown() }

    guard let ws = controller.model.selected,
          let central = ws.focusedPane,
          let token = controller.token(for: central) else {
        report.check("Task 5 workspace, central pane, and token exist", false)
        return
    }
    _ = await sinks.waitReady(central.id)

    let env = LocalEnvironmentSnapshot(homePath: "/Users/alice", username: "alice", kubeContext: "prod-ctx")
    controller.inspectorRedactor = InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in
            [SemanticRedactionSpan(exactText: "王大明", placeholder: "[REDACTED_NAME]")]
        },
        envProvider: { env }
    )

    // Launch inspector terminal and print a mixed line.
    _ = controller.handleControl([
        "cmd": "inspector-send",
        "token": token,
        "background": true,
        "text": "printf 'KEY=%s USER=%s\\n' 'AKIAIOSFODNN7EXAMPLE' '王大明'\n"
    ])
    guard let right = ws.inspectorTerminal else {
        report.check("Task 5 inspector terminal launched", false)
        return
    }
    let ready = await waitFor(5) {
        let r = controller.handleControl(["cmd": "inspector-read", "token": token, "raw": true, "mode": "lines", "lines": 20])
        return r["ok"] as? Bool == true && (r["text"] as? String ?? "").contains("AKIAIOSFODNN7EXAMPLE")
    }
    report.check("Task 5 inspector terminal output ready", ready)

    // @feature: inspector-read-redaction.feature
    // @scenario: 讀取範圍從可辨識的私鑰中間開始
    do {
        let bounded = LmuxController.boundedInspectorSnapshot
        for separator in ["\n", "\r\n"] {
            for count in 9_999...10_001 {
                for trailing in [false, true] {
                    let body = String(repeating: "x" + separator, count: count - 3)
                        + separator + "  " + (trailing ? separator : "")
                    let full = "outside" + separator + body
                    report.check("Snapshot rows=\(count) CRLF=\(separator == "\r\n") trailing=\(trailing)",
                                 bounded(full, 10_000) == (count > 10_000 ? body : full))
                }
            }
        }
        let suffix = String(repeating: "x", count: (1 << 20) - 2)
        report.check("Snapshot clips partial UTF-8 scalar and respects smaller fetchRows",
                     bounded("漢" + suffix, 10_000) == suffix
                     && bounded("outside\n" + String(repeating: "x\n", count: 105), 105) == String(repeating: "x\n", count: 105))

        let saved = controller.inspectorRedactor
        defer { controller.inspectorRedactor = saved }
        for mode in ["all", "viewport", "lines"] {
            let spy = MockSemanticRedactor { _ in [] }
            controller.inspectorRedactor = InspectorOutputRedactor(semanticRedactor: spy, envProvider: { env })
            let tail = "MidWindowKeyBodyDDD444==\nINSIDE_MARKER"
            let context = "outside\nAKIAIOSFODNN7EXAMPLE\n-----BEGIN RSA PRIVATE KEY-----\n"
            let buffer = mode == "lines" ? context + tail : "outside\nINSIDE_MARKER" + String(repeating: "\nx", count: 9_999)
            var request: [String: Any] = ["token": token, "mode": mode]
            if mode == "lines" { request["lines"] = 2 }
            request["raw"] = true
            let raw = await controller.handleInspectorReadAsync(request, buffer: buffer)
            let expected = mode == "lines" ? tail : String(buffer.dropFirst("outside\n".count))
            report.check("Snapshot \(mode) raw preserves only requested rows and skips model",
                         raw["text"] as? String == expected && spy.inputs.isEmpty)
            request.removeValue(forKey: "raw")
            let response = await controller.handleInspectorReadAsync(request, buffer: buffer)
            let text = response["text"] as? String ?? ""
            let meta = response["redaction"] as? [String: Any]
            let input = spy.inputs.joined()
            let hidden = ["outside", "AKIAIOSFODNN7EXAMPLE", "BEGIN RSA", "MidWindowKeyBody"]
            report.check("Snapshot \(mode) excludes prefix from output, model and hits",
                         [text, input].allSatisfy { value in
                             value.contains("INSIDE_MARKER") && !hidden.contains(where: value.contains)
                         } && meta?["layer1Hits"] as? Int == (mode == "lines" ? 1 : 0))
        }
    }

    // 1. raw == true returns unmodified text and redaction.mode == "raw".
    let rawResp = await controller.handleInspectorReadAsync(["token": token, "raw": true, "mode": "lines", "lines": 20])
    let rawMeta = rawResp["redaction"] as? [String: Any]
    report.check("handleInspectorReadAsync with raw=true returns unmodified text and mode raw",
                 rawResp["ok"] as? Bool == true
                 && (rawResp["text"] as? String ?? "").contains("AKIAIOSFODNN7EXAMPLE")
                 && (rawResp["text"] as? String ?? "").contains("王大明")
                 && rawMeta?["mode"] as? String == "raw",
                 "meta=\(String(describing: rawMeta))")

    // 2. raw omitted, false, or non-boolean defaults to hybrid redaction.
    let omittedResp = await controller.handleInspectorReadAsync(["token": token, "mode": "lines", "lines": 20])
    let omittedText = omittedResp["text"] as? String ?? ""
    let omittedMeta = omittedResp["redaction"] as? [String: Any]
    let stringRawResp = await controller.handleInspectorReadAsync(["token": token, "raw": "true", "mode": "lines", "lines": 20])
    let stringRawMeta = stringRawResp["redaction"] as? [String: Any]
    let intRawResp = await controller.handleInspectorReadAsync(["token": token, "raw": 1, "mode": "lines", "lines": 20])
    let intRawMeta = intRawResp["redaction"] as? [String: Any]
    report.check("handleInspectorReadAsync defaults to hybrid redaction when raw is omitted or non-boolean",
                 omittedResp["ok"] as? Bool == true
                 && omittedText.contains("[REDACTED_API_KEY]")
                 && omittedText.contains("[REDACTED_NAME]")
                 && !omittedText.contains("AKIAIOSFODNN7EXAMPLE")
                 && !omittedText.contains("王大明")
                 && omittedMeta?["mode"] as? String == "hybrid"
                 && stringRawMeta?["mode"] as? String == "hybrid"
                 && intRawMeta?["mode"] as? String == "hybrid",
                 "omittedMeta=\(String(describing: omittedMeta)) strMeta=\(String(describing: stringRawMeta)) intMeta=\(String(describing: intRawMeta))")

    // 3. Password input blocks both default and raw=true.
    controller.setAutomaticSecureInput(true, for: right)
    let secDefault = await controller.handleInspectorReadAsync(["token": token])
    let secRaw = await controller.handleInspectorReadAsync(["token": token, "raw": true])
    controller.setAutomaticSecureInput(false, for: right)
    report.check("handleInspectorReadAsync rejects both default and raw=true in password input mode",
                 secDefault["ok"] as? Bool == false
                 && (secDefault["error"] as? String ?? "").contains("secure password input")
                 && secRaw["ok"] as? Bool == false
                 && (secRaw["error"] as? String ?? "").contains("secure password input"))

    // 4. Synchronous handleControl delegates to redactLayer1Only with fallbackReason: "unavailable".
    let syncResp = controller.handleControl(["cmd": "inspector-read", "token": token, "mode": "lines", "lines": 20])
    let syncMeta = syncResp["redaction"] as? [String: Any]
    report.check("synchronous handleControl inspector-read returns regex-only with fallbackReason=unavailable",
                 syncResp["ok"] as? Bool == true
                 && !(syncResp["text"] as? String ?? "").contains("AKIAIOSFODNN7EXAMPLE")
                 && syncMeta?["mode"] as? String == "regex-only"
                 && syncMeta?["fallbackReason"] as? String == "unavailable",
                 "meta=\(String(describing: syncMeta))")

    // 5. Async ControlServer: non-blocking concurrency and client hangup cancellation.
    let startedGate = AsyncStream<Void>.makeStream()
    controller.inspectorRedactor = InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in
            startedGate.continuation.yield()
            try await Task.sleep(for: .milliseconds(300))
            return [SemanticRedactionSpan(exactText: "王大明", placeholder: "[REDACTED_NAME]")]
        },
        envProvider: { env }
    )

    let sockPath = paths.controlSocket
    let readResultBox = ResultBox()
    let readThread = Thread {
        readResultBox.set(sendControlSocketJSON(path: sockPath, payload: [
            "cmd": "inspector-read", "token": token, "mode": "lines", "lines": 20
        ]))
    }
    readThread.start()
    var it = startedGate.stream.makeAsyncIterator()
    _ = await it.next()
    let concurrentStatus = controller.handleControl(["cmd": "inspector-status", "token": token])
    let readFinished = await waitFor(4) { readResultBox.value != nil }
    let socketResp = readResultBox.value
    let socketMeta = socketResp?["redaction"] as? [String: Any]
    report.check("ControlServer serves inspector-read asynchronously without blocking inspector-status",
                 concurrentStatus["ok"] as? Bool == true
                 && readFinished
                 && socketResp?["ok"] as? Bool == true
                 && socketMeta?["mode"] as? String == "hybrid",
                 "status=\(concurrentStatus) socketMeta=\(String(describing: socketMeta))")

    // Cancellation closure prevents stale reply.
    let replyCount = ReplyCounter()
    let cancelFn = controller.startInspectorRead(["token": token, "mode": "lines", "lines": 20]) { _ in
        replyCount.increment()
    }
    cancelFn()
    try? await Task.sleep(for: .milliseconds(400))
    report.check("startInspectorRead cancel closure suppresses stale reply", replyCount.count == 0, "count=\(replyCount.count)")
}

private final class ResultBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: Any]?
    var value: [String: Any]? { lock.withLock { storage } }
    func set(_ v: [String: Any]?) { lock.withLock { storage = v } }
}

private final class ReplyCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    var count: Int { lock.withLock { n } }
    func increment() { lock.withLock { n += 1 } }
}

private func sendControlSocketJSON(path: String, payload: [String: Any]) -> [String: Any]? {
    guard let fd = ControlServer.connect(path) else { return nil }
    defer { close(fd) }
    var data = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data()
    data.append(0x0A)
    _ = data.withUnsafeBytes { buf in
        guard let base = buf.baseAddress else { return 0 }
        return write(fd, base, buf.count)
    }
    var buf = [UInt8](repeating: 0, count: 4096)
    var resp = Data()
    while true {
        var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        if poll(&pfd, 1, 4000) <= 0 { break }
        let n = buf.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
        if n <= 0 { break }
        resp.append(buf, count: n)
        if resp.last == 0x0A { break }
    }
    return (try? JSONSerialization.jsonObject(with: resp)) as? [String: Any]
}

@MainActor
private func runTask6CLISmokeChecks(_ report: Report) async {
    guard let binDir = paths.binDir else {
        report.check("Task 6 lmux CLI binDir is configured", false, "paths.binDir is nil")
        return
    }
    let cli = binDir.appendingPathComponent("lmux").path

    let controller = makeController()
    defer { controller.shutdown() }
    guard let ws = controller.model.selected,
          let central = ws.focusedPane,
          let token = controller.token(for: central) else {
        report.check("Task 6 workspace, central pane, and token exist", false)
        return
    }
    _ = await sinks.waitReady(central.id)

    let env = LocalEnvironmentSnapshot(homePath: "/Users/alice", username: "alice", kubeContext: "prod-ctx")
    controller.inspectorRedactor = InspectorOutputRedactor(
        semanticRedactor: UnavailableSemanticRedactor(),
        envProvider: { env }
    )
    _ = controller.handleControl([
        "cmd": "inspector-send",
        "token": token,
        "background": true,
        "text": "printf 'SECRET=%s\\n' 'AKIAIOSFODNN7EXAMPLE'\n"
    ])
    let ready = await waitFor(5) {
        let r = controller.handleControl(["cmd": "inspector-read", "token": token, "raw": true, "mode": "lines", "lines": 20])
        return r["ok"] as? Bool == true && (r["text"] as? String ?? "").contains("AKIAIOSFODNN7EXAMPLE")
    }
    report.check("Task 6 inspector terminal output ready", ready)

    let cliEnv = [
        "LMUX_CONTROL_SOCKET": paths.controlSocket,
        "LMUX_PANE_ID": central.id,
        "LMUX_PANE_NONCE": token,
        "LMUX_PANE_TOKEN": ""
    ]

    // 1. --raw --json sends raw: true and returns mode == "raw" with unmodified secret.
    let rawJson = await runProcess(cli, ["inspector", "read", "--raw", "--lines", "20", "--json"], env: cliEnv)
    let rawObj = (try? JSONSerialization.jsonObject(with: Data(rawJson.out.utf8))) as? [String: Any]
    let rawMeta = rawObj?["redaction"] as? [String: Any]
    report.check("CLI inspector read --raw --json returns unmodified output and mode raw",
                 rawJson.status == 0
                 && (rawObj?["text"] as? String ?? "").contains("AKIAIOSFODNN7EXAMPLE")
                 && rawMeta?["mode"] as? String == "raw",
                 "status=\(rawJson.status) err=\(rawJson.err) meta=\(String(describing: rawMeta))")

    // 2. Degraded --json returns regex-only + fallbackReason and writes nothing to stderr.
    let degJson = await runProcess(cli, ["inspector", "read", "--lines", "20", "--json"], env: cliEnv)
    let degObj = (try? JSONSerialization.jsonObject(with: Data(degJson.out.utf8))) as? [String: Any]
    let degMeta = degObj?["redaction"] as? [String: Any]
    report.check("CLI inspector read --json in degraded mode includes fallbackReason and keeps stderr empty",
                 degJson.status == 0
                 && degJson.err.isEmpty
                 && degMeta?["mode"] as? String == "regex-only"
                 && degMeta?["fallbackReason"] as? String == "unavailable"
                 && !(degObj?["text"] as? String ?? "").contains("AKIAIOSFODNN7EXAMPLE"),
                 "status=\(degJson.status) err=\(degJson.err.debugDescription) meta=\(String(describing: degMeta))")

    // 3. Degraded plain-text writes redacted output to stdout and degradation notice to stderr.
    let degPlain = await runProcess(cli, ["inspector", "read", "--lines", "20"], env: cliEnv)
    report.check("CLI inspector read plain-text in degraded mode prints warning to stderr without polluting stdout",
                 degPlain.status == 0
                 && degPlain.out.contains("[REDACTED_API_KEY]")
                 && !degPlain.out.contains("AKIAIOSFODNN7EXAMPLE")
                 && !degPlain.out.contains("degraded")
                 && degPlain.err.contains("regex-only")
                 && degPlain.err.contains("unavailable"),
                 "status=\(degPlain.status) out=\(degPlain.out.debugDescription) err=\(degPlain.err.debugDescription)")

    // 4. Shutdown {"ok": true, "gone": true} causes CLI to exit non-zero with clear termination error.
    let fakeSock = "/tmp/lmux-gone-\(getpid())-\(UUID().uuidString.prefix(8)).sock"
    defer { unlink(fakeSock) }
    let fakeServer = ControlServer(path: fakeSock) { _ in
        ["ok": true, "gone": true]
    }
    try? fakeServer.start()
    defer { fakeServer.stop() }
    var fakeEnv = cliEnv
    fakeEnv["LMUX_CONTROL_SOCKET"] = fakeSock
    let goneResp = await runProcess(cli, ["inspector", "read", "--lines", "5"], env: fakeEnv)
    report.check("CLI inspector read exits non-zero when server replies gone=true",
                 goneResp.status != 0 && goneResp.err.contains("terminated"),
                 "status=\(goneResp.status) err=\(goneResp.err.debugDescription)")

    // 5. Missing redaction metadata without --raw emits stderr warning (version skew guard).
    let missingMetaSock = "/tmp/lmux-nometa-\(getpid())-\(UUID().uuidString.prefix(8)).sock"
    defer { unlink(missingMetaSock) }
    let missingMetaServer = ControlServer(path: missingMetaSock) { _ in
        ["ok": true, "workspace": "w1", "text": "sample"]
    }
    try? missingMetaServer.start()
    defer { missingMetaServer.stop() }
    var missingMetaEnv = cliEnv
    missingMetaEnv["LMUX_CONTROL_SOCKET"] = missingMetaSock
    let missingMetaResp = await runProcess(cli, ["inspector", "read", "--lines", "5"], env: missingMetaEnv)
    report.check("CLI inspector read warns on stderr when redaction metadata is missing without --raw",
                 missingMetaResp.status == 0
                 && missingMetaResp.out == "sample\n"
                 && missingMetaResp.err.contains("redaction metadata missing"),
                 "status=\(missingMetaResp.status) out=\(missingMetaResp.out.debugDescription) err=\(missingMetaResp.err.debugDescription)")

    // 6. Unexpected redaction mode without --raw emits stderr warning.
    let badModeSock = "/tmp/lmux-badmode-\(getpid())-\(UUID().uuidString.prefix(8)).sock"
    defer { unlink(badModeSock) }
    let badModeServer = ControlServer(path: badModeSock) { _ in
        ["ok": true, "workspace": "w1", "text": "sample", "redaction": ["mode": "unknown-mode", "layer1Hits": 0, "layer2Hits": 0]]
    }
    try? badModeServer.start()
    defer { badModeServer.stop() }
    var badModeEnv = cliEnv
    badModeEnv["LMUX_CONTROL_SOCKET"] = badModeSock
    let badModeResp = await runProcess(cli, ["inspector", "read", "--lines", "5"], env: badModeEnv)
    report.check("CLI inspector read warns on stderr when redaction mode is unexpected without --raw",
                 badModeResp.status == 0
                 && badModeResp.out == "sample\n"
                 && badModeResp.err.contains("unexpected redaction mode (unknown-mode)"),
                 "status=\(badModeResp.status) out=\(badModeResp.out.debugDescription) err=\(badModeResp.err.debugDescription)")
}

@MainActor
private func runTask10PEMChecks(_ report: Report) {
    let emptyEnv = LocalEnvironmentSnapshot(homePath: nil, username: nil, kubeContext: nil)

    // @scenario: 加密私鑰標頭後的空行不會中斷遮蔽
    let encryptedLF = [
        "before",
        "-----BEGIN RSA PRIVATE KEY-----",
        "Proc-Type: 4,ENCRYPTED",
        "DEK-Info: AES-128-CBC,0123456789ABCDEF0123456789ABCDEF",
        "",
        "MIIEowIBAAKCAQEAtestBodyPartOne111111",
        "MIIEowIBAAKCAQEAtestBodyPartTwo222222==",
        "-----END RSA PRIVATE KEY-----",
        "error: connection refused"
    ].joined(separator: "\n")
    let outLF = Layer1RegexRedactor.redact(encryptedLF, env: emptyEnv)
    report.check("Task 10 encrypted PEM with blank line after header (LF) redacts full key and preserves trailing error",
                 outLF.finalText == "before\n[REDACTED_PRIVATE_KEY]\nerror: connection refused"
                 && outLF.llmText == "before\nerror: connection refused"
                 && outLF.hitCount == 1,
                 "final=\(outLF.finalText.debugDescription) llm=\(outLF.llmText.debugDescription)")

    // CRLF variant with no END footer.
    let encryptedCRLFNoEnd = [
        "hdr",
        "-----BEGIN EC PRIVATE KEY-----",
        "Proc-Type: 4,ENCRYPTED",
        "DEK-Info: DES-EDE3-CBC,AABBCCDDEEFF0011",
        "",
        "TruncatedECBodyAAA111",
        "TruncatedECBodyBBB222==",
        "",
        "after error line"
    ].joined(separator: "\r\n")
    let outCRLF = Layer1RegexRedactor.redact(encryptedCRLFNoEnd, env: emptyEnv)
    report.check("Task 10 encrypted truncated PEM (CRLF) redacts body without END and preserves trailing blank/error",
                 !outCRLF.finalText.contains("TruncatedECBody")
                 && !outCRLF.finalText.contains("DEK-Info")
                 && !outCRLF.llmText.contains("TruncatedECBody")
                 && !outCRLF.llmText.contains("DEK-Info")
                 && outCRLF.finalText.contains("[REDACTED_PRIVATE_KEY]")
                 && outCRLF.finalText.contains("after error line")
                 && outCRLF.finalText.contains("\r\n\r\nafter error line"),
                 "final=\(outCRLF.finalText.debugDescription) llm=\(outCRLF.llmText.debugDescription)")

    // Orphan END block (truncated top).
    let orphanEnd = [
        "prefix log",
        "OrphanKeyBodyLineOne1111",
        "OrphanKeyBodyLineTwo2222==",
        "-----END OPENSSH PRIVATE KEY-----",
        "trailing status ok"
    ].joined(separator: "\n")
    let outOrphan = Layer1RegexRedactor.redact(orphanEnd, env: emptyEnv)
    report.check("Task 10 orphan END private key redacts contiguous preceding base64 body",
                 outOrphan.finalText == "prefix log\n[REDACTED_PRIVATE_KEY]\ntrailing status ok"
                 && outOrphan.llmText == "prefix log\ntrailing status ok"
                 && outOrphan.hitCount == 1,
                 "final=\(outOrphan.finalText.debugDescription) llm=\(outOrphan.llmText.debugDescription)")

    // Adjacent BEGIN blocks (first truncated, second complete).
    let adjacent = [
        "-----BEGIN PRIVATE KEY-----",
        "FirstKeyBodyAAA",
        "-----BEGIN RSA PRIVATE KEY-----",
        "SecondKeyBodyBBB==",
        "-----END RSA PRIVATE KEY-----",
        "done line"
    ].joined(separator: "\n")
    let outAdj = Layer1RegexRedactor.redact(adjacent, env: emptyEnv)
    report.check("Task 10 adjacent BEGIN blocks redact both keys without leaking either body",
                 !outAdj.finalText.contains("FirstKeyBodyAAA")
                 && !outAdj.finalText.contains("SecondKeyBodyBBB")
                 && !outAdj.llmText.contains("FirstKeyBodyAAA")
                 && !outAdj.llmText.contains("SecondKeyBodyBBB")
                 && outAdj.finalText.hasSuffix("\ndone line")
                 && outAdj.hitCount == 2,
                 "final=\(outAdj.finalText.debugDescription) hits=\(outAdj.hitCount)")

    // Blank line followed by normal error (not body) after header-only truncated key must not eat error.
    let headerThenError = [
        "-----BEGIN RSA PRIVATE KEY-----",
        "Proc-Type: 4,ENCRYPTED",
        "",
        "fatal: permission denied"
    ].joined(separator: "\n")
    let outHeaderErr = Layer1RegexRedactor.redact(headerThenError, env: emptyEnv)
    report.check("Task 10 header-only truncated PEM stops before trailing non-body error line",
                 !outHeaderErr.finalText.contains("Proc-Type")
                 && outHeaderErr.finalText.contains("[REDACTED_PRIVATE_KEY]")
                 && outHeaderErr.finalText.contains("fatal: permission denied")
                 && outHeaderErr.finalText.contains("\n\nfatal: permission denied"),
                 "final=\(outHeaderErr.finalText.debugDescription)")
}

@MainActor
private func runTask11WindowSlicingChecks(_ report: Report) {
    let emptyEnv = LocalEnvironmentSnapshot(homePath: nil, username: nil, kubeContext: nil)

    // @scenario: 讀取範圍從可辨識的私鑰中間開始
    let pemSnapshot = [
        "OUTSIDE_BEFORE_KEY AKIAIOSFODNN7EXAMPLE",
        "-----BEGIN RSA PRIVATE KEY-----",
        "KeyBodyLineOneAAA111",
        "KeyBodyLineTwoBBB222==",
        "-----END RSA PRIVATE KEY-----",
        "after visible message"
    ].joined(separator: "\n")
    let pemReqStart = pemSnapshot.range(of: "KeyBodyLineTwoBBB222==")!.lowerBound
    let pemOut = Layer1RegexRedactor.redact(pemSnapshot, requestedRange: pemReqStart..<pemSnapshot.endIndex, env: emptyEnv)
    let pemRanges = pemOut.protectedRanges.map { String(pemOut.finalText[$0]) }
    report.check("Task 11 PEM window starting mid-key redacts tail, hides pre-context, and counts only intersecting hit",
                 pemOut.finalText == "[REDACTED_PRIVATE_KEY]\nafter visible message"
                 && pemOut.llmText == "after visible message"
                 && !pemOut.finalText.contains("OUTSIDE_BEFORE_KEY")
                 && !pemOut.finalText.contains("AKIAIOSFODNN7EXAMPLE")
                 && !pemOut.finalText.contains("KeyBodyLineTwo")
                 && pemOut.hitCount == 1
                 && pemRanges == ["[REDACTED_PRIVATE_KEY]"],
                 "final=\(pemOut.finalText.debugDescription) llm=\(pemOut.llmText.debugDescription) hits=\(pemOut.hitCount) ranges=\(pemRanges)")

    // Window starting mid-header (short Authorization header).
    let hdrSnapshot = "OUTSIDE_TAG\nAuthorization: Bearer midsecret1234567890\nnormal tail"
    let hdrReqStart = hdrSnapshot.range(of: "midsecret")!.lowerBound
    let hdrOut = Layer1RegexRedactor.redact(hdrSnapshot, requestedRange: hdrReqStart..<hdrSnapshot.endIndex, env: emptyEnv)
    let hdrRanges = hdrOut.protectedRanges.map { String(hdrOut.finalText[$0]) }
    report.check("Task 11 short header window starting mid-value redacts tail without leaking pre-context",
                 hdrOut.finalText == "[REDACTED_AUTH_HEADER]\nnormal tail"
                 && !hdrOut.finalText.contains("OUTSIDE_TAG")
                 && !hdrOut.finalText.contains("midsecret")
                 && !hdrOut.llmText.contains("midsecret")
                 && hdrOut.hitCount == 1
                 && hdrRanges == ["[REDACTED_AUTH_HEADER]"],
                 "final=\(hdrOut.finalText.debugDescription) hits=\(hdrOut.hitCount) ranges=\(hdrRanges)")

    // Window ending mid-secret (covers only start edge).
    let tailSnapshot = "before AKIAIOSFODNN7EXAMPLE after"
    let tailEnd = tailSnapshot.range(of: "AKIAIOSF")!.upperBound
    let tailOut = Layer1RegexRedactor.redact(tailSnapshot, requestedRange: tailSnapshot.startIndex..<tailEnd, env: emptyEnv)
    report.check("Task 11 window covering only leading edge of secret redacts intersecting prefix and hides suffix",
                 tailOut.finalText == "before [REDACTED_API_KEY]"
                 && !tailOut.finalText.contains("AKIAIOSF")
                 && !tailOut.finalText.contains("after")
                 && tailOut.hitCount == 1,
                 "final=\(tailOut.finalText.debugDescription) hits=\(tailOut.hitCount)")

    // Window with zero intersection with outside secret.
    let disjointSnapshot = "secret AKIAIOSFODNN7EXAMPLE\nclean line only"
    let cleanStart = disjointSnapshot.range(of: "clean line only")!.lowerBound
    let disjointOut = Layer1RegexRedactor.redact(disjointSnapshot, requestedRange: cleanStart..<disjointSnapshot.endIndex, env: emptyEnv)
    report.check("Task 11 window disjoint from outside secret reports zero hits and omits secret",
                 disjointOut.finalText == "clean line only"
                 && disjointOut.llmText == "clean line only"
                 && disjointOut.hitCount == 0
                 && disjointOut.protectedRanges.isEmpty,
                 "out=\(disjointOut)")
}

@MainActor
private func runTask13HeaderChecks(_ report: Report) {
    let emptyEnv = LocalEnvironmentSnapshot(homePath: nil, username: nil, kubeContext: nil)

    // @feature: inspector-read-redaction.feature
    // @scenario: 超長標頭不殘留憑證尾端
    let nested = "Cookie: a Set-Cookie: b Authorization: c "
    let quoted = #"-H 'Cookie: a' --one -H "Set-Cookie: b" --two -H 'Authorization: c' "#
    let denseHeaders = "curl -H 'Cookie: " + String(repeating: nested, count: 256) + "tail' "
    let suffix = "--verbose\nSAFE_NEXT"
    let input = denseHeaders + String(repeating: quoted, count: 128) + suffix
    let expectedGroup = #"-H 'Cookie: [REDACTED_COOKIE]' --one -H "Set-Cookie: [REDACTED_COOKIE]" --two -H 'Authorization: [REDACTED_AUTH_HEADER]' "#
    let modelGroup = #"-H 'Cookie: ***' --one -H "Set-Cookie: ***" --two -H 'Authorization: ***' "#
    let output = try? Layer1RegexRedactor.redactBounded(input, env: emptyEnv, maxIntervals: 385).get()
    report.check("T31 denseHeaders counts only independent values and preserves shell arguments",
                 output?.finalText == "curl -H 'Cookie: [REDACTED_COOKIE]' " + String(repeating: expectedGroup, count: 128) + suffix
                 && output?.llmText == "curl -H 'Cookie: ***' " + String(repeating: modelGroup, count: 128) + suffix,
                 "hits=\(output?.hitCount ?? -1)")

    let plain = String(repeating: nested, count: 256) + "tail\nSAFE_NEXT"
    let single = try? Layer1RegexRedactor.redactBounded(plain, env: emptyEnv, maxIntervals: 1).get()
    report.check("T31 repeated prefixes inside one unquoted value consume one interval",
                 single?.finalText == "Cookie: [REDACTED_COOKIE]\nSAFE_NEXT"
                 && single?.llmText == "Cookie: ***\nSAFE_NEXT",
                 "hits=\(single?.hitCount ?? -1)")
    report.check("T31 excess independent headers fail closed",
                 Layer1RegexRedactor.redactBounded(input, env: emptyEnv, maxIntervals: 384) == .failure(.budgetExceeded),
                 "limit=384")

    // @scenario: 超長標頭不殘留憑證尾端
    let longTail = "ENDSECRET999"
    let longAuthVal = "AUTHSTART_" + String(repeating: "a", count: 10_240) + "_" + longTail
    let longCookieVal = "COOKSTART_" + String(repeating: "b", count: 10_240) + ";part=" + longTail
    let longSetCookieVal = "SETSTART_" + String(repeating: "c", count: 10_240) + ";Secure;" + longTail
    let longInput = [
        "Authorization: \(longAuthVal)",
        "Cookie: \(longCookieVal)",
        "Set-Cookie: \(longSetCookieVal)",
        "next safe line"
    ].joined(separator: "\n")
    let longOut = Layer1RegexRedactor.redact(longInput, env: emptyEnv)
    report.check("Task 13 10 KiB headers redact head, middle, and tail while preserving next line",
                 !longOut.finalText.contains("AUTHSTART")
                 && !longOut.finalText.contains("COOKSTART")
                 && !longOut.finalText.contains("SETSTART")
                 && !longOut.finalText.contains("aaa")
                 && !longOut.finalText.contains("bbb")
                 && !longOut.finalText.contains("ccc")
                 && !longOut.finalText.contains(longTail)
                 && !longOut.llmText.contains(longTail)
                 && longOut.finalText.hasSuffix("\nnext safe line")
                 && longOut.hitCount == 3,
                 "hits=\(longOut.hitCount) len=\(longOut.finalText.count) hasTail=\(longOut.finalText.contains(longTail))")

    // Window starting mid-way through a 10 KiB header value.
    let midIdx = longAuthVal.index(longAuthVal.startIndex, offsetBy: 5_000)
    let midStart = longInput.range(of: String(longAuthVal[midIdx...]))!.lowerBound
    let endOfAuthLine = longInput.firstIndex(of: "\n")!
    let midOut = Layer1RegexRedactor.redact(longInput, requestedRange: midStart..<endOfAuthLine, env: emptyEnv)
    report.check("Task 13 window starting mid-10KiB header redacts entire visible tail",
                 midOut.finalText == "[REDACTED_AUTH_HEADER]"
                 && !midOut.finalText.contains(longTail)
                 && midOut.hitCount == 1,
                 "final=\(midOut.finalText.prefix(80).debugDescription) hits=\(midOut.hitCount)")

    // Single-char values, empty values (must NOT swallow next line), embedded quotes/semicolons, unclosed quotes, CRLF.
    let edgeInput = [
        "Authorization: x",
        "Cookie: y",
        "Set-Cookie: z",
        "Authorization: ",
        "SAFE_AFTER_EMPTY_AUTH",
        "Cookie:",
        "SAFE_AFTER_EMPTY_COOKIE",
        "curl -H \"Authorization: Bearer q\\\"mid;tail\" -H 'Cookie: a=1; b=2' https://example.com",
        "curl -H \"Authorization: Bearer unclosed_secret_tail",
        "SAFE_AFTER_UNCLOSED"
    ].joined(separator: "\r\n")
    let edgeOut = Layer1RegexRedactor.redact(edgeInput, env: emptyEnv)
    report.check("Task 13 single-char, empty, escaped-quote, unclosed-quote, and CRLF headers handled safely",
                 edgeOut.finalText.contains("Authorization: [REDACTED_AUTH_HEADER]\r\n")
                 && edgeOut.finalText.contains("Cookie: [REDACTED_COOKIE]\r\n")
                 && edgeOut.finalText.contains("Set-Cookie: [REDACTED_COOKIE]\r\n")
                 && edgeOut.finalText.contains("Authorization: \r\nSAFE_AFTER_EMPTY_AUTH\r\n")
                 && edgeOut.finalText.contains("Cookie:\r\nSAFE_AFTER_EMPTY_COOKIE\r\n")
                 && edgeOut.finalText.contains("curl -H \"Authorization: [REDACTED_AUTH_HEADER]\" -H 'Cookie: [REDACTED_COOKIE]' https://example.com")
                 && !edgeOut.finalText.contains("mid;tail")
                 && !edgeOut.finalText.contains("unclosed_secret_tail")
                 && !edgeOut.llmText.contains("unclosed_secret_tail")
                 && edgeOut.finalText.hasSuffix("\r\nSAFE_AFTER_UNCLOSED"),
                 "final=\(edgeOut.finalText.debugDescription)")
}

@MainActor
private func runTask14IPv6Checks(_ report: Report) {
    let emptyEnv = LocalEnvironmentSnapshot(homePath: nil, username: nil, kubeContext: nil)

    // @scenario: 完整與壓縮形式的 IPv6 地址受到相同保護
    let validInput = [
        "loopback=::1",
        "prefix=2001:db8::",
        "lettersCompressed=cafe::babe",
        "lettersFull=abcd:efab:cdef:abcd:efab:cdef:abcd:efab",
        "full=2001:0db8:85a3:0000:0000:8a2e:0370:7334",
        "mapped=::ffff:192.0.2.1",
        "sym=Foo::Bar"
    ].joined(separator: "\n")
    let validOut = Layer1RegexRedactor.redact(validInput, env: emptyEnv)
    report.check("Task 14 valid full/compressed/all-letter IPv6 redacted in both outputs while Foo::Bar preserved",
                 validOut.finalText.contains("loopback=[REDACTED_IP]")
                 && validOut.finalText.contains("prefix=[REDACTED_IP]")
                 && validOut.finalText.contains("lettersCompressed=[REDACTED_IP]")
                 && validOut.finalText.contains("lettersFull=[REDACTED_IP]")
                 && validOut.finalText.contains("full=[REDACTED_IP]")
                 && validOut.finalText.contains("mapped=[REDACTED_IP]")
                 && validOut.finalText.contains("sym=Foo::Bar")
                 && !validOut.llmText.contains("::1")
                 && !validOut.llmText.contains("2001:db8::")
                 && !validOut.llmText.contains("cafe::babe")
                 && !validOut.llmText.contains("abcd:efab")
                 && validOut.hitCount == 6,
                 "final=\(validOut.finalText.debugDescription) hits=\(validOut.hitCount)")

    // @feature: inspector-read-redaction.feature
    // @scenario: 完整與壓縮形式的 IPv6 地址受到相同保護
    let unspecified = Layer1RegexRedactor.redact("bare=:: [::] Foo::Bar", env: emptyEnv)
    report.check("Task 29 standalone unspecified IPv6 addresses redacted twice",
                 unspecified.finalText == "bare=[REDACTED_IP] [[REDACTED_IP]] Foo::Bar"
                 && unspecified.llmText == "bare=*** [***] Foo::Bar"
                 && unspecified.hitCount == 2,
                 "hits=\(unspecified.hitCount)")

    let negativeInput = [
        "sym=Foo::Bar::baz",
        "time=12:34:56",
        "tooMany=1:2:3:4:5:6:7:8:9",
        "badHex=2001:db8::zzzz",
        "doubleCompress=2001::db8::1",
        "invalid=:::"
    ].joined(separator: "\n")
    let negOut = Layer1RegexRedactor.redact(negativeInput, env: emptyEnv)
    report.check("Task 14 invalid IPv6 candidates and code symbols preserved verbatim",
                 negOut.finalText == negativeInput && negOut.hitCount == 0,
                 "final=\(negOut.finalText.debugDescription) hits=\(negOut.hitCount)")
}

@MainActor
private func runTask15FixedCategoryChecks(_ report: Report) async {
    let emptyEnv = LocalEnvironmentSnapshot(homePath: nil, username: nil, kubeContext: nil)

    // @scenario: 模型將機敏值誤填為未知分類
    let secretText = "secretValue987"
    let json = """
        [
          {"exactText": "alphaCred", "placeholder": "CREDENTIAL"},
          {"exactText": "betaName", "placeholder": "[REDACTED_NAME]"},
          {"exactText": "gammaAddr", "placeholder": "redacted_address"},
          {"exactText": "deltaPii", "placeholder": "[pii]"},
          {"exactText": "epsilonHost", "placeholder": "[REDACTED_INTERNAL_HOST]"},
          {"exactText": "\(secretText)", "placeholder": "\(secretText)"},
          {"exactText": "emptyCat", "placeholder": ""},
          {"exactText": "punctCat", "placeholder": "!!!"},
          {"exactText": "alreadyGeneric", "placeholder": "[REDACTED_SENSITIVE]"},
          {"exactText": "notPresentInInput", "placeholder": "NAME"}
        ]
        """
    let parsed = (try? SemanticRedactionParser.parseSpansStrict(from: json)) ?? []
    let expectedPlaceholders: [String: String] = [
        "alphaCred": "[REDACTED_CREDENTIAL]",
        "betaName": "[REDACTED_NAME]",
        "gammaAddr": "[REDACTED_ADDRESS]",
        "deltaPii": "[REDACTED_PII]",
        "epsilonHost": "[REDACTED_INTERNAL_HOST]",
        secretText: "[REDACTED_SENSITIVE]",
        "emptyCat": "[REDACTED_SENSITIVE]",
        "punctCat": "[REDACTED_SENSITIVE]",
        "alreadyGeneric": "[REDACTED_SENSITIVE]",
    ]
    var mapOk = parsed.count == 10
    for span in parsed {
        if let want = expectedPlaceholders[span.exactText], span.placeholder != want {
            mapOk = false
        }
    }
    let normalizedTwice = SemanticRedactionParser.normalizePlaceholder("[REDACTED_SENSITIVE]")
    report.check("Task 15 normalizePlaceholder maps only 5 fixed categories and falls back to [REDACTED_SENSITIVE]",
                 mapOk && normalizedTwice == "[REDACTED_SENSITIVE]",
                 "parsed=\(parsed) twice=\(String(describing: normalizedTwice))")

    let input = "alphaCred betaName gammaAddr deltaPii epsilonHost \(secretText) emptyCat punctCat alreadyGeneric"
    let redactor = InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in
            [
                SemanticRedactionSpan(exactText: secretText, placeholder: secretText),
                SemanticRedactionSpan(exactText: "notPresentInInput", placeholder: "NAME"),
            ]
        },
        envProvider: { emptyEnv }
    )
    let out = await redactor.redact(input)
    report.check("Task 15 unknown category from injected model result becomes [REDACTED_SENSITIVE] without echoing secret or phantom span",
                 !out.text.contains(secretText)
                 && !out.text.contains("REDACTED_SECRETVALUE987")
                 && !out.text.contains("notPresentInInput")
                 && out.text.contains("[REDACTED_SENSITIVE]")
                 && out.metadata.layer2Hits == 1,
                 "out=\(out.text.debugDescription) meta=\(out.metadata)")
}

// @feature: inspector-read-redaction.feature
// @scenario: 無法解析的模型回應不能當作查無機敏資料
@MainActor
private func strictWholeResponse(_ report: Report) async {
    let invalid = [#"{"items":[]"#, #"{"error":[]}"#, "[]extra", "[][]", "```json\n[]\n```"]
    for (index, response) in invalid.enumerated() {
        var rejected = false
        do {
            _ = try SemanticRedactionParser.parseSpansStrict(from: response)
        } catch InspectorSemanticRedactionError.failed("invalid-json") {
            rejected = true
        } catch {}
        report.check("strictWholeResponse rejects invalid envelope \(index)", rejected)
    }
    let empty = try? SemanticRedactionParser.parseSpansStrict(from: " \t\n[]\r ")
    let span = #"[{"exactText":"Alice [Smith]","placeholder":"NAME"}]"#
    let parsed = try? SemanticRedactionParser.parseSpansStrict(from: span)
    report.check("strictWholeResponse accepts JSON whitespace and brackets in values",
                 empty == [] && parsed == [SemanticRedactionSpan(exactText: "Alice [Smith]", placeholder: "[REDACTED_NAME]")])

    let env = LocalEnvironmentSnapshot(homePath: nil, username: nil, kubeContext: nil)
    let input = "Alice [Smith]\ntoken=AKIAIOSFODNN7EXAMPLE"
    let layer1 = Layer1RegexRedactor.redact(input, env: env)
    let redactor = InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { sanitized in
            try await runChunkedSemanticScan(text: sanitized, maxChars: 18) { chunk, _ in
                try SemanticRedactionParser.parseSpansStrict(from: chunk.contains("Alice") ? span : #"{"error":[]}"#)
            }
        },
        envProvider: { env }
    )
    let result = await redactor.redact(input)
    report.check("strictWholeResponse discards first chunk when second envelope is invalid",
                 result.text == layer1.finalText && result.metadata.layer2Hits == 0
                 && result.metadata.mode == .regexOnly && result.metadata.fallbackReason == .error)
}

@MainActor
private func runTask16ChunkedScanChecks(_ report: Report) async {
    let emptyEnv = LocalEnvironmentSnapshot(homePath: nil, username: nil, kubeContext: nil)

    // @scenario: 無法解析的模型回應不能當作查無機敏資料
    let malformedPayloads = [
        "[{\"exactText\":\"王大明\"", // truncated JSON
        "[{\"exactText\":\"王大明\"}]", // missing placeholder field
        "[{\"exactText\":123,\"placeholder\":\"NAME\"}]", // wrong field type
        "No sensitive data found." // prose
    ]
    var malformedAllFailed = true
    for payload in malformedPayloads {
        let r = InspectorOutputRedactor(
            semanticRedactor: MockSemanticRedactor { _ in
                try SemanticRedactionParser.parseSpansStrict(from: payload)
            },
            envProvider: { emptyEnv }
        )
        let res = await r.redact("token=AKIAIOSFODNN7EXAMPLE name=王大明")
        if res.metadata.mode != .regexOnly
            || res.metadata.fallbackReason != .error
            || res.metadata.layer2Hits != 0
            || res.text.contains("AKIAIOSFODNN7EXAMPLE")
            || !res.text.contains("[REDACTED_API_KEY]") {
            malformedAllFailed = false
        }
    }
    let validEmptyRedactor = InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in try SemanticRedactionParser.parseSpansStrict(from: "[]") },
        envProvider: { emptyEnv }
    )
    let emptyRes = await validEmptyRedactor.redact("hello world")
    report.check("Task 16 malformed/truncated/missing-field/wrong-type responses degrade to regex-only/error while [] stays hybrid",
                 malformedAllFailed
                 && emptyRes.metadata.mode == .hybrid
                 && emptyRes.metadata.fallbackReason == nil
                 && emptyRes.metadata.layer2Hits == 0,
                 "malformedAllFailed=\(malformedAllFailed) emptyMeta=\(emptyRes.metadata)")

    // @scenario: 後續分塊逾時不得宣告完整掃描
    let twoChunkText = "chunkOneSecret=AliceSmith\n" + String(repeating: "x", count: 30) + "\nchunkTwoSecret=BobJones"
    let chunkTimeoutRedactor = InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { sanitized in
            try await runChunkedSemanticScan(text: sanitized, maxChars: 35) { chunk, _ in
                if chunk.contains("AliceSmith") {
                    return [SemanticRedactionSpan(exactText: "AliceSmith", placeholder: "NAME")]
                }
                throw InspectorSemanticRedactionError.timeout
            }
        },
        envProvider: { emptyEnv }
    )
    let timeoutRes = await chunkTimeoutRedactor.redact(twoChunkText)
    let l1Only = chunkTimeoutRedactor.redactLayer1Only(twoChunkText, fallbackReason: .timeout)
    report.check("Task 16 later chunk timeout aborts whole layer and matches Layer 1-only with zero layer2Hits",
                 timeoutRes.text == l1Only.text
                 && timeoutRes.metadata.mode == .regexOnly
                 && timeoutRes.metadata.fallbackReason == .timeout
                 && timeoutRes.metadata.layer2Hits == 0,
                 "meta=\(timeoutRes.metadata)")

    // Cross-chunk spoofed span (chunk 1 claims text that only exists in chunk 2) must be rejected;
    // NFC vs NFD must remain distinct; conflicting categories for identical UTF-16 merge to [REDACTED_SENSITIVE].
    let nfcE = "caf\u{00E9}Name"
    let nfdE = "cafe\u{0301}Name"
    let chunkedInput = "chunkOne \(nfcE) \(nfdE) dupSecret\nchunkTwo dupSecret onlyInChunkTwo"
    let mergedSpans = try? await runChunkedSemanticScan(text: chunkedInput, maxChars: 42) { chunk, _ in
        if chunk.contains("chunkOne") {
            return [
                SemanticRedactionSpan(exactText: "onlyInChunkTwo", placeholder: "NAME"), // spoofed from chunk 2!
                SemanticRedactionSpan(exactText: nfcE, placeholder: "NAME"),
                SemanticRedactionSpan(exactText: nfdE, placeholder: "PII"),
                SemanticRedactionSpan(exactText: "dupSecret", placeholder: "NAME"),
            ]
        }
        return [
            SemanticRedactionSpan(exactText: "dupSecret", placeholder: "CREDENTIAL"),
        ]
    }
    let hasSpoof = mergedSpans?.contains { $0.exactText == "onlyInChunkTwo" } ?? true
    let hasNFC = mergedSpans?.contains { Array($0.exactText.utf16) == Array(nfcE.utf16) && $0.placeholder == "[REDACTED_NAME]" } ?? false
    let hasNFD = mergedSpans?.contains { Array($0.exactText.utf16) == Array(nfdE.utf16) && $0.placeholder == "[REDACTED_PII]" } ?? false
    let dupSpan = mergedSpans?.first { $0.exactText == "dupSecret" }
    report.check("Task 16 chunked scan rejects cross-chunk spoof, distinguishes NFC/NFD, and merges conflicting categories",
                 mergedSpans != nil && !hasSpoof && hasNFC && hasNFD && dupSpan?.placeholder == "[REDACTED_SENSITIVE]",
                 "spans=\(String(describing: mergedSpans))")

    // Candidate budget: exact limit succeeds; exceeding stops subsequent chunks and throws failed("candidate-budget").
    let exactBudgetSpans = try? await runChunkedSemanticScan(
        text: "alphaToken betaToken\ngammaToken",
        maxChars: 22,
        maxCandidates: 2,
        maxCandidateBytes: 20
    ) { chunk, _ in
        if chunk.contains("alphaToken") {
            return [
                SemanticRedactionSpan(exactText: "alphaToken", placeholder: "NAME"),
                SemanticRedactionSpan(exactText: "betaToken", placeholder: "NAME"),
            ]
        }
        return []
    }
    final class Counter: @unchecked Sendable {
        let lock = NSLock()
        var n = 0
        func inc() { lock.withLock { n += 1 } }
        var value: Int { lock.withLock { n } }
    }
    let chunkCalls = Counter()
    var overBudgetDetail: String?
    do {
        _ = try await runChunkedSemanticScan(
            text: "alphaToken betaToken\ngammaToken\ndeltaToken",
            maxChars: 22,
            maxCandidates: 2,
            maxCandidateBytes: 64
        ) { chunk, _ in
            chunkCalls.inc()
            if chunk.contains("alphaToken") {
                return [
                    SemanticRedactionSpan(exactText: "alphaToken", placeholder: "NAME"),
                    SemanticRedactionSpan(exactText: "betaToken", placeholder: "NAME"),
                ]
            }
            if chunk.contains("gammaToken") {
                return [SemanticRedactionSpan(exactText: "gammaToken", placeholder: "NAME")]
            }
            return [SemanticRedactionSpan(exactText: "deltaToken", placeholder: "NAME")]
        }
    } catch InspectorSemanticRedactionError.failed(let detail) {
        overBudgetDetail = detail
    } catch {}
    report.check("Task 16 candidate budget allows exact limit and stops subsequent inference on overflow",
                 exactBudgetSpans?.count == 2 && overBudgetDetail == "candidate-budget" && chunkCalls.value == 2,
                 "exact=\(String(describing: exactBudgetSpans?.count)) err=\(String(describing: overBudgetDetail)) calls=\(chunkCalls.value)")
}

@MainActor
private func runTask17IntervalUnionChecks(_ report: Report) async {
    let emptyEnv = LocalEnvironmentSnapshot(homePath: nil, username: nil, kubeContext: nil)

    // @scenario: 部分重疊的敏感文字都受到完整遮蔽
    let overlapText = "left ABCD1234EFGH right"
    let overlapRedactor = InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in
            [
                SemanticRedactionSpan(exactText: "ABCD1234", placeholder: "NAME"),
                SemanticRedactionSpan(exactText: "1234EFGH", placeholder: "CREDENTIAL"),
            ]
        },
        envProvider: { emptyEnv }
    )
    let overlapOut = await overlapRedactor.redact(overlapText)
    report.check("Task 17 partially overlapping spans coalesce to union with generic mask without leaking tail",
                 overlapOut.text == "left [REDACTED_SENSITIVE] right"
                 && overlapOut.metadata.layer2Hits == 1,
                 "out=\(overlapOut.text.debugDescription) meta=\(overlapOut.metadata)")

    // Self-overlap ("ababa" inside "abababa", len 5 > short-ASCII guard) and adjacent non-overlapping ("AAAAA" + "BBBBB").
    let selfAdjText = "x abababa y AAAAABBBBB z"
    let selfAdjRedactor = InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in
            [
                SemanticRedactionSpan(exactText: "ababa", placeholder: "NAME"),
                SemanticRedactionSpan(exactText: "AAAAA", placeholder: "NAME"),
                SemanticRedactionSpan(exactText: "BBBBB", placeholder: "PII"),
            ]
        },
        envProvider: { emptyEnv }
    )
    let selfAdjOut = await selfAdjRedactor.redact(selfAdjText)
    report.check("Task 17 self-overlapping spans coalesce while adjacent spans remain separate",
                 selfAdjOut.text == "x [REDACTED_NAME] y [REDACTED_NAME][REDACTED_PII] z"
                 && selfAdjOut.metadata.layer2Hits == 3,
                 "out=\(selfAdjOut.text.debugDescription) meta=\(selfAdjOut.metadata)")

    // @scenario: 多語言內容中重複出現的人名不會破壞相鄰文字
    let nfc = "caf\u{00E9}"
    let nfd = "cafe\u{0301}"
    let multiText = "🎉 \(nfc) 王大明 AKIAIOSFODNN7EXAMPLE \(nfd)\n👨‍👩‍👧‍👦 e\u{0301} 王大明 bob my_bob_var\n尾行 王大明!"
    let multiRedactor = InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in
            [
                SemanticRedactionSpan(exactText: "王大明", placeholder: "NAME"),
                SemanticRedactionSpan(exactText: nfc, placeholder: "PII"),
                SemanticRedactionSpan(exactText: nfd, placeholder: "ADDRESS"),
                SemanticRedactionSpan(exactText: "bob", placeholder: "NAME"),
            ]
        },
        envProvider: { emptyEnv }
    )
    let multiOut = await multiRedactor.redact(multiText)
    let expectedMulti = "🎉 [REDACTED_PII] [REDACTED_NAME] [REDACTED_API_KEY] [REDACTED_ADDRESS]\n👨‍👩‍👧‍👦 e\u{0301} [REDACTED_NAME] [REDACTED_NAME] my_bob_var\n尾行 [REDACTED_NAME]!"
    report.check("Task 17 repeated multilingual names, NFC/NFD, combining accents, emoji, and Layer 1 masks stay exact",
                 Array(multiOut.text.utf16) == Array(expectedMulti.utf16)
                 && multiOut.metadata.layer1Hits == 1
                 && multiOut.metadata.layer2Hits == 6,
                 "got=\(multiOut.text.debugDescription) want=\(expectedMulti.debugDescription) meta=\(multiOut.metadata)")
}

@MainActor
private func runTask18DiagnosticChecks(_ report: Report) async {
    let envMarker = "ENV_CTX_MARKER_777"
    let env = LocalEnvironmentSnapshot(homePath: "/Users/diaguser", username: "diaguser", kubeContext: envMarker)

    // @scenario: 語意掃描失敗時診斷紀錄不洩漏內容
    let srcMarker = "SRC_SECRET_MARKER_111"
    let modelInputMarker = "MODEL_IN_MARKER_222"
    let respSecretMarker = "AlphaNumRespSecret333"
    let collector = LogCollector()
    let input = "token=AKIAIOSFODNN7EXAMPLE \(srcMarker) \(modelInputMarker) \(envMarker)"

    // 1. unavailable
    _ = await InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor(isAvailable: false) { _ in [] },
        envProvider: { env },
        logSink: { collector.append($0) }
    ).redact(input)

    // 2. timeout
    _ = await InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in throw InspectorSemanticRedactionError.timeout },
        envProvider: { env },
        logSink: { collector.append($0) }
    ).redact(input)

    // 3. busy
    _ = await InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in throw InspectorSemanticRedactionError.failed("busy") },
        envProvider: { env },
        logSink: { collector.append($0) }
    ).redact(input)

    // 4. invalid-json
    _ = await InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in
            try SemanticRedactionParser.parseSpansStrict(from: "bad-response \(respSecretMarker)")
        },
        envProvider: { env },
        logSink: { collector.append($0) }
    ).redact(input)

    // 5. arbitrary alphanumeric error detail must map to "unknown"
    _ = await InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in
            throw InspectorSemanticRedactionError.failed(respSecretMarker)
        },
        envProvider: { env },
        logSink: { collector.append($0) }
    ).redact(input)

    let allLogs = collector.lines.joined(separator: "\n")
    let lines = collector.lines
    let codesOK = lines.count == 5
        && lines[0].contains("detail=model-unavailable")
        && lines[1].contains("detail=timeout")
        && lines[2].contains("detail=busy")
        && lines[3].contains("detail=invalid-json")
        && lines[4].contains("detail=unknown")
    let noLeaks = !allLogs.contains(srcMarker)
        && !allLogs.contains(modelInputMarker)
        && !allLogs.contains(respSecretMarker)
        && !allLogs.contains(envMarker)
        && !allLogs.contains("AKIAIOSFODNN7EXAMPLE")
        && !allLogs.contains("diaguser")
    report.check("Task 18 emitDiagnostic uses closed detail allowlist and leaks zero input/response/env markers",
                 codesOK && noLeaks,
                 "logs=\(allLogs.debugDescription)")
}

@MainActor
private func runTask19BudgetChecks(_ report: Report) async {
    let emptyEnv = LocalEnvironmentSnapshot(homePath: nil, username: nil, kubeContext: nil)

    // 1. Candidate count / interval count / output byte budgets (exact limit passes, +1 degrades to regex-only/error).
    let tightBudgets = InspectorRedactionBudgets(
        maxLayer1Intervals: 100,
        maxLayer1OutputBytes: 4096,
        maxSemanticCandidates: 2,
        maxSemanticCandidateBytes: 64,
        maxSemanticIntervals: 3,
        maxOutputBytes: 60,
        totalDeadline: .seconds(5)
    )
    let logs = LogCollector()

    // Exact interval limit (3 hits of "王大明" -> 3 * 15 = 45 bytes + 3 spaces = 48 bytes <= 60).
    let exactText = "王大明 王大明 王大明"
    let exactOut = await InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in [SemanticRedactionSpan(exactText: "王大明", placeholder: "NAME")] },
        envProvider: { emptyEnv },
        logSink: { logs.append($0) },
        budgets: tightBudgets
    ).redact(exactText)
    report.check("Task 19 exact semantic interval and output byte budget succeeds as hybrid",
                 exactOut.metadata.mode == .hybrid && exactOut.metadata.layer2Hits == 3,
                 "meta=\(exactOut.metadata) out=\(exactOut.text.debugDescription)")

    // Interval overflow (4 hits > maxSemanticIntervals 3).
    let intervalOverflowOut = await InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in [SemanticRedactionSpan(exactText: "王大明", placeholder: "NAME")] },
        envProvider: { emptyEnv },
        logSink: { logs.append($0) },
        budgets: tightBudgets
    ).redact("token=AKIAIOSFODNN7EXAMPLE 王大明 王大明 王大明 王大明")
    report.check("Task 19 semantic interval overflow degrades to complete Layer 1 with regex-only/error",
                 intervalOverflowOut.metadata.mode == .regexOnly
                 && intervalOverflowOut.metadata.fallbackReason == .error
                 && intervalOverflowOut.metadata.layer2Hits == 0
                 && intervalOverflowOut.text.contains("[REDACTED_API_KEY]")
                 && !intervalOverflowOut.text.contains("AKIAIOSFODNN7EXAMPLE")
                 && logs.lines.last?.contains("detail=interval-budget") == true,
                 "meta=\(intervalOverflowOut.metadata) log=\(String(describing: logs.lines.last))")

    // Candidate count overflow (3 unique > 2).
    let candOverflowOut = await InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in
            [
                SemanticRedactionSpan(exactText: "alphaOne", placeholder: "NAME"),
                SemanticRedactionSpan(exactText: "betaTwo", placeholder: "NAME"),
                SemanticRedactionSpan(exactText: "gammaThree", placeholder: "NAME"),
            ]
        },
        envProvider: { emptyEnv },
        logSink: { logs.append($0) },
        budgets: tightBudgets
    ).redact("alphaOne betaTwo gammaThree")
    report.check("Task 19 candidate count overflow degrades to regex-only/error",
                 candOverflowOut.metadata.mode == .regexOnly
                 && candOverflowOut.metadata.fallbackReason == .error
                 && candOverflowOut.metadata.layer2Hits == 0
                 && logs.lines.last?.contains("detail=candidate-budget") == true,
                 "meta=\(candOverflowOut.metadata) log=\(String(describing: logs.lines.last))")

    // Output byte overflow (2 long hits expand past 60 bytes while <= 3 intervals).
    let outOverflowOut = await InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in
            [SemanticRedactionSpan(exactText: "aaa", placeholder: "INTERNAL_HOST")] // 24 bytes each!
        },
        envProvider: { emptyEnv },
        logSink: { logs.append($0) },
        budgets: tightBudgets
    ).redact("aaa aaa aaa") // 3 * 24 + 2 = 74 > 60
    report.check("Task 19 output byte overflow degrades to regex-only/error before allocating output",
                 outOverflowOut.metadata.mode == .regexOnly
                 && outOverflowOut.metadata.fallbackReason == .error
                 && outOverflowOut.metadata.layer2Hits == 0
                 && logs.lines.last?.contains("detail=output-budget") == true,
                 "meta=\(outOverflowOut.metadata) log=\(String(describing: logs.lines.last))")

    // Controllable clock: inference succeeds, then clock passes deadline before span application.
    final class FakeClock: @unchecked Sendable {
        let lock = NSLock()
        var current: ContinuousClock.Instant = .now
        func now() -> ContinuousClock.Instant { lock.withLock { current } }
        func advance(by d: Duration) { lock.withLock { current = current.advanced(by: d) } }
    }
    let fakeClock = FakeClock()
    let clockRedactor = InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in
            fakeClock.advance(by: .seconds(10))
            return [SemanticRedactionSpan(exactText: "王大明", placeholder: "NAME")]
        },
        envProvider: { emptyEnv },
        logSink: { logs.append($0) },
        budgets: tightBudgets,
        clock: { fakeClock.now() }
    )
    let clockOut = await clockRedactor.redact("key=AKIAIOSFODNN7EXAMPLE 王大明")
    report.check("Task 19 deadline exceeded after inference succeeds degrades cleanly to regex-only/timeout",
                 clockOut.metadata.mode == .regexOnly
                 && clockOut.metadata.fallbackReason == .timeout
                 && clockOut.metadata.layer2Hits == 0
                 && clockOut.text.contains("[REDACTED_API_KEY]")
                 && !clockOut.text.contains("AKIAIOSFODNN7EXAMPLE"),
                 "meta=\(clockOut.metadata)")
}

@MainActor
private func runTask20Layer1BoundedChecks(_ report: Report) async {
    let emptyEnv = LocalEnvironmentSnapshot(homePath: nil, username: nil, kubeContext: nil)

    // Exact interval limit succeeds (2 hits <= 2).
    let twoKeys = "AKIAIOSFODNN7EXAMPLE AKIAIOSFODNN7EXAMPLE"
    let exactRes = Layer1RegexRedactor.redactBounded(twoKeys, env: emptyEnv, maxIntervals: 2, maxOutputBytes: 128)
    let exactOk: Bool = {
        if case .success(let out) = exactRes { return out.hitCount == 2 }
        return false
    }()

    // Interval overflow fails with .budgetExceeded.
    let threeKeys = "AKIAIOSFODNN7EXAMPLE AKIAIOSFODNN7EXAMPLE AKIAIOSFODNN7EXAMPLE"
    let intOverflow = Layer1RegexRedactor.redactBounded(threeKeys, env: emptyEnv, maxIntervals: 2, maxOutputBytes: 4096)
    let intOverflowOk: Bool = {
        if case .failure(.budgetExceeded) = intOverflow { return true }
        return false
    }()

    // Output byte overflow fails with .budgetExceeded (2 * 18 + 1 = 37 > 30).
    let byteOverflow = Layer1RegexRedactor.redactBounded(twoKeys, env: emptyEnv, maxIntervals: 10, maxOutputBytes: 30)
    let byteOverflowOk: Bool = {
        if case .failure(.budgetExceeded) = byteOverflow { return true }
        return false
    }()

    // Orchestrator bounded path does NOT invoke Layer 2 on Layer 1 failure.
    final class Flag: @unchecked Sendable {
        let lock = NSLock()
        var called = false
        func mark() { lock.withLock { called = true } }
        var value: Bool { lock.withLock { called } }
    }
    let l2Called = Flag()
    let logs = LogCollector()
    let boundedRedactor = InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in
            l2Called.mark()
            return []
        },
        envProvider: { emptyEnv },
        logSink: { logs.append($0) },
        budgets: InspectorRedactionBudgets(maxLayer1Intervals: 2, maxLayer1OutputBytes: 4096)
    )
    let asyncFail = await boundedRedactor.redactBounded(threeKeys)
    let syncFail = boundedRedactor.redactLayer1OnlyBounded(threeKeys, fallbackReason: .unavailable)
    let asyncFailedOK: Bool = {
        if case .failure(.budgetExceeded) = asyncFail { return true }
        return false
    }()
    let syncFailedOK: Bool = {
        if case .failure(.budgetExceeded) = syncFail { return true }
        return false
    }()

    // Non-regex scanners (PEM, HTTP headers, IPv6, local env) also abort early on interval budget overflow.
    let pemMany = String(repeating: "-----BEGIN RSA PRIVATE KEY-----\nAAA\n-----END RSA PRIVATE KEY-----\n", count: 10)
    let hdrMany = String(repeating: "Authorization: x\n", count: 10)
    let ipv6Many = String(repeating: "::1 ", count: 10)
    let envMany = String(repeating: "/Users/alice/x ", count: 10)
    let aliceEnv = LocalEnvironmentSnapshot(homePath: "/Users/alice", username: nil, kubeContext: nil)
    let isOverflow: (Result<Layer1Output, Layer1RedactionError>) -> Bool = {
        if case .failure(.budgetExceeded) = $0 { return true }
        return false
    }
    let nonRegexOverflowOk = isOverflow(Layer1RegexRedactor.redactBounded(pemMany, env: emptyEnv, maxIntervals: 5, maxOutputBytes: 4096))
        && isOverflow(Layer1RegexRedactor.redactBounded(hdrMany, env: emptyEnv, maxIntervals: 5, maxOutputBytes: 4096))
        && isOverflow(Layer1RegexRedactor.redactBounded(ipv6Many, env: emptyEnv, maxIntervals: 5, maxOutputBytes: 4096))
        && isOverflow(Layer1RegexRedactor.redactBounded(envMany, env: aliceEnv, maxIntervals: 5, maxOutputBytes: 4096))

    // Custom budgets and remaining deadline are forwarded to Layer 2 protocol method.
    final class ForwardingSpyRedactor: InspectorSemanticRedactor, @unchecked Sendable {
        let lock = NSLock()
        var seen: (Int, Int, Duration)?
        var isAvailable: Bool { true }
        func detectSensitiveSpans(in sanitizedText: String) async throws -> [SemanticRedactionSpan] { [] }
        func detectSensitiveSpans(in sanitizedText: String,
                                  maxCandidates: Int,
                                  maxCandidateBytes: Int,
                                  totalTimeout: Duration) async throws -> [SemanticRedactionSpan] {
            lock.withLock { seen = (maxCandidates, maxCandidateBytes, totalTimeout) }
            return []
        }
    }
    let spy = ForwardingSpyRedactor()
    let customBudgets = InspectorRedactionBudgets(
        maxSemanticCandidates: 17,
        maxSemanticCandidateBytes: 1234,
        totalDeadline: .seconds(9),
        semanticTotalTimeout: .seconds(6)
    )
    _ = await InspectorOutputRedactor(semanticRedactor: spy, envProvider: { emptyEnv }, budgets: customBudgets).redact("hello world")
    let seenTuple = spy.lock.withLock { spy.seen }
    let forwardedOk = seenTuple?.0 == 17 && seenTuple?.1 == 1234 && (seenTuple?.2 ?? .seconds(99)) <= .seconds(6)

    report.check("Task 20 Layer 1 bounded mode passes exact limit, fails closed on overflow without calling Layer 2",
                 exactOk && intOverflowOk && byteOverflowOk && asyncFailedOK && syncFailedOK
                 && nonRegexOverflowOk && forwardedOk
                 && !l2Called.value
                 && logs.lines.contains { $0.contains("detail=layer1-budget") },
                 "exact=\(exactOk) int=\(intOverflowOk) byte=\(byteOverflowOk) async=\(asyncFailedOK) sync=\(syncFailedOK) nonRegex=\(nonRegexOverflowOk) forwarded=\(forwardedOk) l2=\(l2Called.value)")
}

private struct SeededRNG {
    private var state: UInt64
    init(seed: UInt64) { self.state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func nextInt(_ upper: Int) -> Int {
        Int(next() % UInt64(max(1, upper)))
    }
}

@MainActor
private func runTask22PropertyChecks(_ report: Report) async {
    let emptyEnv = LocalEnvironmentSnapshot(homePath: nil, username: nil, kubeContext: nil)
    let alphabetTokens = ["王大明", "李小華", "caf\u{00E9}", "cafe\u{0301}", "αβγδ", "🎉漢", "ababa", "secretTok", "safeWord", "node123"]
    let categories = ["CREDENTIAL", "NAME", "ADDRESS", "PII", "INTERNAL_HOST", "UNKNOWN_X"]
    let allowedMasks: Set<String> = [
        "[REDACTED_CREDENTIAL]", "[REDACTED_NAME]", "[REDACTED_ADDRESS]",
        "[REDACTED_PII]", "[REDACTED_INTERNAL_HOST]", "[REDACTED_SENSITIVE]"
    ]
    let maskRegex = try! NSRegularExpression(pattern: #"\[REDACTED_[A-Z_]+\]"#)

    let seed: UInt64 = 0x20261220_0022
    var rng = SeededRNG(seed: seed)
    var failureDetail = ""

    for trial in 0..<50 {
        let tokenCount = 5 + rng.nextInt(8)
        let pieces = (0..<tokenCount).map { _ in alphabetTokens[rng.nextInt(alphabetTokens.count)] }
        let source = pieces.joined(separator: " ")
        let nsSource = source as NSString
        let utf16Len = nsSource.length

        // Pick 1..6 random valid spans (substring at char boundaries) with random categories.
        let charCount = source.count
        let spanCount = 1 + rng.nextInt(6)
        var spans: [SemanticRedactionSpan] = []
        for _ in 0..<spanCount {
            let startOff = rng.nextInt(max(1, charCount - 3))
            let len = 3 + rng.nextInt(min(6, charCount - startOff))
            let sIdx = source.index(source.startIndex, offsetBy: startOff)
            let eIdx = source.index(sIdx, offsetBy: len, limitedBy: source.endIndex) ?? source.endIndex
            let exact = String(source[sIdx..<eIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard SemanticRedactionParser.isValidExactSpan(exact) else { continue }
            spans.append(SemanticRedactionSpan(exactText: exact, placeholder: categories[rng.nextInt(categories.count)]))
        }
        guard !spans.isEmpty else { continue }

        // Independent reference oracle: per-UTF-16-position coverage table (no product merge called).
        var covered = [Bool](repeating: false, count: utf16Len)
        var placeholderPerPos = [String?](repeating: nil, count: utf16Len)
        for sp in spans {
            let norm = SemanticRedactionParser.normalizePlaceholder(sp.placeholder)
            var search = 0
            while search < utf16Len {
                let r = nsSource.range(of: sp.exactText, options: [.literal], range: NSRange(location: search, length: utf16Len - search))
                guard r.location != NSNotFound, r.length > 0 else { break }
                let end = r.location + r.length
                let isShort = sp.exactText.count <= 4 && sp.exactText.allSatisfy { $0.isASCII }
                var ok = true
                if isShort {
                    let leftBad = r.location > 0 && {
                        let u = nsSource.character(at: r.location - 1)
                        return (u >= 48 && u <= 57) || (u >= 65 && u <= 90) || (u >= 97 && u <= 122) || u == 95
                    }()
                    let rightBad = end < utf16Len && {
                        let u = nsSource.character(at: end)
                        return (u >= 48 && u <= 57) || (u >= 65 && u <= 90) || (u >= 97 && u <= 122) || u == 95
                    }()
                    ok = !leftBad && !rightBad
                }
                if ok {
                    for p in r.location..<end {
                        covered[p] = true
                        placeholderPerPos[p] = placeholderPerPos[p] == nil || placeholderPerPos[p] == norm ? norm : "[REDACTED_SENSITIVE]"
                    }
                }
                search = r.location + 1
            }
        }
        var expected = ""
        var pos = 0
        while pos < utf16Len {
            if !covered[pos] {
                let start = pos
                while pos < utf16Len && !covered[pos] { pos += 1 }
                expected.append(nsSource.substring(with: NSRange(location: start, length: pos - start)))
            } else {
                var mask = placeholderPerPos[pos] ?? "[REDACTED_SENSITIVE]"
                while pos < utf16Len && covered[pos] {
                    // Only split runs at true zero-overlap boundaries via actual span tracking?
                    // Compare coverage monotonicity + order invariance directly below, and mask allowlist!
                    if let p = placeholderPerPos[pos], p != mask { mask = "[REDACTED_SENSITIVE]" }
                    pos += 1
                }
                expected.append(mask)
            }
        }

        let spansSnap = spans
        let baseOut = await InspectorOutputRedactor(
            semanticRedactor: MockSemanticRedactor { _ in spansSnap },
            envProvider: { emptyEnv }
        ).redact(source)

        // Shuffled + duplicated candidates must produce identical UTF-16 output.
        var shuffled = spans + spans
        for i in stride(from: shuffled.count - 1, through: 1, by: -1) {
            let j = rng.nextInt(i + 1)
            shuffled.swapAt(i, j)
        }
        let shuffledSnap = shuffled
        let shuffledOut = await InspectorOutputRedactor(
            semanticRedactor: MockSemanticRedactor { _ in shuffledSnap },
            envProvider: { emptyEnv }
        ).redact(source)

        // Adding a valid extra candidate must never leak previously redacted positions (monotonicity via mask-only check).
        let extra = spans + [SemanticRedactionSpan(exactText: "safeWord", placeholder: "NAME")]
        let extraOut = await InspectorOutputRedactor(
            semanticRedactor: MockSemanticRedactor { _ in extra },
            envProvider: { emptyEnv }
        ).redact(source)

        // Verify all emitted masks belong to the fixed 6-tag set.
        let nsBase = baseOut.text as NSString
        var masksValid = true
        maskRegex.enumerateMatches(in: baseOut.text, range: NSRange(location: 0, length: nsBase.length)) { m, _, _ in
            guard let m else { return }
            let tag = nsBase.substring(with: m.range)
            if !allowedMasks.contains(tag) { masksValid = false }
        }

        // Independent oracle comparison: collapse every mask in both strings to a single sentinel \u{0000}
        // (adjacent masks vs merged masks both become runs of \u{0000}), so exact uncovered UTF-16 text MUST match!
        let sentinel = "\u{0000}"
        let collapseSentinels: (String) -> [UInt16] = { s in
            let replaced = maskRegex.stringByReplacingMatches(
                in: s,
                range: NSRange(location: 0, length: (s as NSString).length),
                withTemplate: sentinel
            )
            var out: [UInt16] = []
            for u in replaced.utf16 {
                if u == 0 && out.last == 0 { continue }
                out.append(u)
            }
            return out
        }
        let oracleMatch = collapseSentinels(baseOut.text) == collapseSentinels(expected)

        // Verify full monotonicity: every UTF-16 position masked by `baseOut` stays masked in `extraOut`
        // (i.e. unmasked text in `extraOut` is a subsequence of unmasked text in `baseOut`, and `safeWord` is covered).
        let baseUnmasked = collapseSentinels(baseOut.text)
        let extraUnmasked = collapseSentinels(extraOut.text)
        var bi = 0
        var isMonotonic = true
        for ch in extraUnmasked {
            if ch == 0 { continue }
            while bi < baseUnmasked.count && baseUnmasked[bi] == 0 { bi += 1 }
            while bi < baseUnmasked.count && baseUnmasked[bi] != ch { bi += 1 }
            if bi >= baseUnmasked.count { isMonotonic = false; break }
            bi += 1
        }
        let extraCoversSafe = (!source.contains("safeWord") || !extraOut.text.contains("safeWord")) && isMonotonic
        let orderInvariant = Array(baseOut.text.utf16) == Array(shuffledOut.text.utf16)
        let noLeak = covered.contains(true) ? (baseOut.metadata.layer2Hits >= 1) : (baseOut.text == source && baseOut.metadata.layer2Hits == 0)

        if !orderInvariant || !masksValid || !extraCoversSafe || !noLeak || !oracleMatch {
            failureDetail = "seed=\(seed) trial=\(trial) orderInvariant=\(orderInvariant) masksValid=\(masksValid) extraCoversSafe=\(extraCoversSafe) noLeak=\(noLeak) oracleMatch=\(oracleMatch)"
            break
        }
    }
    report.check("Task 22 generative interval property checks pass 50 seeded trials (order invariance, monotonicity, fixed masks)",
                 failureDetail.isEmpty,
                 failureDetail)
}

@MainActor
private func runTask24CancelAndConcurrencyChecks(_ report: Report) async {
    let controller = makeController()
    defer { controller.shutdown() }
    guard let ws = controller.model.selected,
          let central = ws.focusedPane,
          let token = controller.token(for: central) else {
        report.check("Task 24 workspace and central pane exist", false)
        return
    }
    _ = controller.handleControl([
        "cmd": "inspector-send",
        "token": token,
        "background": true,
        "text": "printf 'KEY=%s USER=%s\\n' 'AKIAIOSFODNN7EXAMPLE' '王大明'\n"
    ])
    _ = await waitFor(5) {
        let r = controller.handleControl(["cmd": "inspector-read", "token": token, "raw": true, "mode": "lines", "lines": 20])
        return r["ok"] as? Bool == true && (r["text"] as? String ?? "").contains("王大明")
    }

    let gate = RedactionInferenceGate()
    let started = AsyncStream<Void>.makeStream()
    let release = AsyncStream<Void>.makeStream()
    let releaseOnce = LockFlag()

    final class GatedSlowSemanticRedactor: InspectorSemanticRedactor, @unchecked Sendable {
        let gate: RedactionInferenceGate
        let started: AsyncStream<Void>.Continuation
        let release: AsyncStream<Void>
        let releaseOnce: LockFlag
        init(gate: RedactionInferenceGate,
             started: AsyncStream<Void>.Continuation,
             release: AsyncStream<Void>,
             releaseOnce: LockFlag) {
            self.gate = gate
            self.started = started
            self.release = release
            self.releaseOnce = releaseOnce
        }
        var isAvailable: Bool { true }
        func detectSensitiveSpans(in sanitizedText: String) async throws -> [SemanticRedactionSpan] {
            try await gate.run(timeout: .seconds(5)) {
                self.started.yield()
                if !self.releaseOnce.isSet {
                    // Block uncooperatively until release stream yields.
                    await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                        Task {
                            var it = self.release.makeAsyncIterator()
                            _ = await it.next()
                            cont.resume()
                        }
                    }
                }
                return [SemanticRedactionSpan(exactText: "王大明", placeholder: "NAME")]
            }
        }
    }

    let logs = LogCollector()
    let savedRedactor = controller.inspectorRedactor
    controller.inspectorRedactor = InspectorOutputRedactor(
        semanticRedactor: GatedSlowSemanticRedactor(
            gate: gate, started: started.continuation, release: release.stream, releaseOnce: releaseOnce
        ),
        envProvider: { LocalEnvironmentSnapshot(homePath: nil, username: nil, kubeContext: nil) },
        logSink: { logs.append($0) }
    )
    defer { controller.inspectorRedactor = savedRedactor }

    // 1. Start first read; wait until worker actually entered gate.
    let firstReplyCount = ReplyCounter()
    let cancelFirst = controller.startInspectorRead(["token": token, "mode": "lines", "lines": 10]) { _ in
        firstReplyCount.increment()
    }
    var it = started.stream.makeAsyncIterator()
    _ = await it.next()

    // 2. While first read is in flight, inspector-status must reply immediately on MainActor.
    let statusResp = controller.handleInspectorStatus(["token": token])
    let statusOk = statusResp["ok"] as? Bool == true

    // 3. Cancel first read BEFORE releasing worker, then start second read immediately.
    cancelFirst()
    let secondResp = await controller.handleInspectorReadAsync(["token": token, "mode": "lines", "lines": 10])
    let secondMeta = secondResp["redaction"] as? [String: Any]
    let secondDegradedBusy = secondResp["ok"] as? Bool == true
        && secondMeta?["mode"] as? String == "regex-only"
        && secondMeta?["fallbackReason"] as? String == "error"
        && !(secondResp["text"] as? String ?? "").contains("AKIAIOSFODNN7EXAMPLE")
        && logs.lines.contains { $0.contains("detail=busy") }

    // 4. Release uncooperative worker; first read must NOT deliver a late reply.
    releaseOnce.set()
    release.continuation.yield()
    release.continuation.finish()
    try? await Task.sleep(for: .milliseconds(60))

    // 5. After worker exited, next read recovers hybrid mode cleanly.
    var recoveredHybrid = false
    for _ in 0..<40 {
        let r = await controller.handleInspectorReadAsync(["token": token, "mode": "lines", "lines": 10])
        if (r["redaction"] as? [String: Any])?["mode"] as? String == "hybrid" {
            recoveredHybrid = true
            break
        }
        try? await Task.sleep(for: .milliseconds(25))
    }

    report.check("Task 24 cancel holds gate until worker exits (2nd gets regex-only/error busy), suppresses late reply, and recovers hybrid",
                 statusOk && secondDegradedBusy && firstReplyCount.count == 0 && recoveredHybrid,
                 "statusOk=\(statusOk) secondBusy=\(secondDegradedBusy) firstReplies=\(firstReplyCount.count) recovered=\(recoveredHybrid) secondMeta=\(String(describing: secondMeta))")
}

private final class LockFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    var isSet: Bool { lock.withLock { flag } }
    func set() { lock.withLock { flag = true } }
    func reset() { lock.withLock { flag = false } }
}

// @feature: inspector-read-redaction.feature
// @scenario: 即使模型沒有指出內部主機也要遮蔽主機名稱
@MainActor
private func internalHostBoundary(_ report: Report) async {
    let emptyEnv = LocalEnvironmentSnapshot(homePath: nil, username: nil, kubeContext: nil)

    // 1. Model returns empty array; explicit .internal hosts are still redacted by Layer 1.
    let sample = "https://Dev-DB.corp.INTERNAL:8443/health db.internal."
    let expected = "https://[REDACTED_INTERNAL_HOST]:8443/health [REDACTED_INTERNAL_HOST]."
    let redactor = InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in [] },
        envProvider: { emptyEnv },
        logSink: { _ in }
    )
    let res = await redactor.redact(sample)
    report.check("internalHostBoundary redacts .internal hosts even when model returns empty array",
                 res.text == expected
                 && res.metadata.mode == .hybrid
                 && res.metadata.fallbackReason == nil
                 && res.metadata.layer1Hits == 2
                 && res.metadata.layer2Hits == 0,
                 "got text=\(res.text.debugDescription) meta=\(res.metadata)")

    // 2. Label lengths 1, 63, 64 and total lengths 253, 254.
    let lbl1 = "a.internal"
    let lbl63 = String(repeating: "a", count: 63) + ".internal"
    let lbl64 = String(repeating: "a", count: 64) + ".internal"
    // 253 = 63 + 1 + 63 + 1 + 63 + 1 + 52 + 1 + 8 ("internal")
    let host253 = [
        String(repeating: "a", count: 63),
        String(repeating: "b", count: 63),
        String(repeating: "c", count: 63),
        String(repeating: "d", count: 52),
        "internal"
    ].joined(separator: ".")
    // 254 = 63 + 1 + 63 + 1 + 63 + 1 + 53 + 1 + 8
    let host254 = [
        String(repeating: "a", count: 63),
        String(repeating: "b", count: 63),
        String(repeating: "c", count: 63),
        String(repeating: "d", count: 53),
        "internal"
    ].joined(separator: ".")
    let outLen = Layer1RegexRedactor.redact("\(lbl1) \(lbl63) \(lbl64) \(host253) \(host254)", env: emptyEnv)
    report.check("internalHostBoundary enforces label length 1-63 and total length <= 253",
                 host253.utf8.count == 253
                 && host254.utf8.count == 254
                 && outLen.finalText == "[REDACTED_INTERNAL_HOST] [REDACTED_INTERNAL_HOST] \(lbl64) [REDACTED_INTERNAL_HOST] \(host254)"
                 && outLen.hitCount == 3,
                 "len253=\(host253.utf8.count) len254=\(host254.utf8.count) hits=\(outLen.hitCount) out=\(outLen.finalText)")

    // 3. Invalid labels, underscores, hyphen boundaries, double trailing dot, public domains, single word.
    let kept = [
        "internal",
        "db.internal.example.com",
        "db.internalized",
        "db.internal..",
        "a..internal",
        "a_b.internal",
        "a.b_c.internal",
        "-a.internal",
        "a-.internal",
        ".internal",
    ].joined(separator: " ")
    let keptOut = Layer1RegexRedactor.redact(kept, env: emptyEnv)
    let validHyphen = Layer1RegexRedactor.redact("a-b.c-d.internal", env: emptyEnv)
    report.check("internalHostBoundary rejects invalid labels, double trailing dot, public domains, and single word while allowing inner hyphens",
                 keptOut.finalText == kept
                 && keptOut.hitCount == 0
                 && validHyphen.finalText == "[REDACTED_INTERNAL_HOST]"
                 && validHyphen.hitCount == 1,
                 "keptHits=\(keptOut.hitCount) keptOut=\(keptOut.finalText) valid=\(validHyphen.finalText)")

    // 4. Overlap with Email and HTTP header keeps larger protection range without leaking host.
    let overlap = """
        mail=ops@dev.internal
        Authorization: Bearer https://api.internal:8443/v1
        """
    let overlapOut = Layer1RegexRedactor.redact(overlap, env: emptyEnv)
    report.check("internalHostBoundary preserves larger Email and HTTP header ranges on overlap",
                 overlapOut.finalText == "mail=[REDACTED_EMAIL]\nAuthorization: [REDACTED_AUTH_HEADER]"
                 && overlapOut.hitCount == 2,
                 "hits=\(overlapOut.hitCount) out=\(overlapOut.finalText.debugDescription)")

    // 5. Requested range starting inside an internal host still redacts visible tail without exposing prefix.
    let full = "prefix dev.corp.internal suffix"
    let reqStart = full.range(of: "corp.internal")!.lowerBound
    let sliced = Layer1RegexRedactor.redact(full, requestedRange: reqStart..<full.endIndex, env: emptyEnv)
    report.check("internalHostBoundary slices cross-boundary host matches to requestedRange",
                 sliced.finalText == "[REDACTED_INTERNAL_HOST] suffix"
                 && !sliced.finalText.contains("prefix")
                 && !sliced.finalText.contains("dev.")
                 && sliced.hitCount == 1,
                 "hits=\(sliced.hitCount) out=\(sliced.finalText.debugDescription)")

    // 6. Model input (llmText) uses neutral mask and drops pure-mask lines.
    let seenLLMBox = LogCollector()
    let spy = InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { text in
            seenLLMBox.append(text)
            return []
        },
        envProvider: { emptyEnv },
        logSink: { _ in }
    )
    let mixed = "db.internal\nhttps://api.internal:8443/health"
    let mixedRes = await spy.redact(mixed)
    let seenLLM = seenLLMBox.lines.first ?? ""
    report.check("internalHostBoundary sends neutral mask and removes pure-mask lines from llmText",
                 !seenLLM.contains("db.internal")
                 && !seenLLM.contains("api.internal")
                 && !seenLLM.contains("[REDACTED_INTERNAL_HOST]")
                 && seenLLM == "https://***:8443/health"
                 && mixedRes.text == "[REDACTED_INTERNAL_HOST]\nhttps://[REDACTED_INTERNAL_HOST]:8443/health",
                 "seenLLM=\(seenLLM.debugDescription) out=\(mixedRes.text.debugDescription)")

    // 7. Replay same input under busy, timeout, and invalid-json fallback conditions.
    let l1Expected = Layer1RegexRedactor.redact(sample, env: emptyEnv).finalText
    let cases: [(String, InspectorSemanticRedactor, InspectorRedactionFallbackReason)] = [
        ("busy", MockSemanticRedactor { _ in throw InspectorSemanticRedactionError.failed("busy") }, .error),
        ("timeout", MockSemanticRedactor { _ in throw InspectorSemanticRedactionError.timeout }, .timeout),
        ("invalid-json", MockSemanticRedactor { _ in try SemanticRedactionParser.parseSpansStrict(from: "{bad") }, .error),
    ]
    var allFallbackOk = true
    var fallbackDetail = ""
    for (name, mock, expectedReason) in cases {
        let r = InspectorOutputRedactor(semanticRedactor: mock, envProvider: { emptyEnv }, logSink: { _ in })
        let out = await r.redact(sample)
        if out.text != l1Expected
            || out.metadata.mode != .regexOnly
            || out.metadata.fallbackReason != expectedReason
            || out.metadata.layer2Hits != 0 {
            allFallbackOk = false
            fallbackDetail += "[\(name): mode=\(out.metadata.mode) reason=\(String(describing: out.metadata.fallbackReason)) l2=\(out.metadata.layer2Hits)] "
        }
    }
    report.check("internalHostBoundary preserves Layer 1 host redaction under busy, timeout, and invalid-json",
                 allFallbackOk,
                 fallbackDetail)

    // 8. Cooperative stop hook aborts host scanning cleanly.
    let stopped = Layer1RegexRedactor.findInternalHosts(in: sample, remainingBudget: 100, shouldStop: { true })
    report.check("internalHostBoundary honors shouldStop cancellation hook",
                 stopped == nil,
                 "expected nil when shouldStop returns true")
}

@MainActor
private func runFieldBoundariesChecks(_ report: Report) {
    let sha40 = "0123456789abcdef0123456789abcdef01234567"
    let sha64 = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
    let uuid = "550e8400-e29b-41d4-a716-446655440000"

    func slice(_ text: String, _ ranges: [NSRange]) -> [String] {
        let ns = text as NSString
        return ranges.map { ns.substring(with: $0) }
    }

    // 1. All design table field names, case variations, separators (space, colon, equals), comma, LF, CRLF, multi-field lines.
    let sample = [
        "commit: \(sha40)",
        "COMMIT = \(sha64)",
        "Git Commit Sha \(sha40)",
        "git commit sha: \(sha64), UUID=\(uuid)",
        "request_id : \(uuid)\tAPI_TOKEN=tok1, access_token: tok2",
        "password pw123 api_token = tok3",
        "🚀 café password=密鑰99",
    ].joined(separator: "\r\n") + "\ncommit \(sha40)"

    guard let parsed = Layer1RegexRedactor.scanFields(in: sample, limit: 20) else {
        report.check("fieldBoundaries parses all design-table fields", false, "unexpected nil")
        return
    }
    let creds = slice(sample, parsed.credentials)
    let idents = slice(sample, parsed.identifiers)
    let expectedCreds = ["tok1", "tok2", "pw123", "tok3", "密鑰99"]
    let expectedIdents = [sha40, sha64, sha40, sha64, uuid, uuid, sha40]
    report.check("fieldBoundaries extracts all credential and identifier values across separators and line endings",
                 creds == expectedCreds && idents == expectedIdents,
                 "creds=\(creds) idents=\(idents)")

    // 2. Overlapping credential fields: `password api_token=V` yields two overlapping ranges.
    let overlapLine = "password api_token=V"
    let overlapParsed = Layer1RegexRedactor.scanFields(in: overlapLine, limit: 10)
    let overlapCreds = overlapParsed.map { slice(overlapLine, $0.credentials) } ?? []
    report.check("fieldBoundaries identifies overlapping fields in `password api_token=V`",
                 overlapCreds == ["api_token=V", "V"] && (overlapParsed?.identifiers.isEmpty ?? false),
                 "got creds=\(overlapCreds)")

    // 3. Rejects ctx, short SHA, unlabeled, fake prefixes, cross-line values, quoted JSON/shell identifiers, malformed values, empty values.
    let rejected = [
        "ctx=\(sha40)",
        "commit: 0123456789abcdef",
        "commit: 0123456789abcdef0123456789abcdef0123456", // 39 hex
        "commit: 0123456789abcdef0123456789abcdef012345678", // 41 hex
        "commit: z123456789abcdef0123456789abcdef01234567", // non-hex
        "uuid: 550e8400e29b41d4a716446655440000", // missing hyphens
        "uuid: 550e8400-e29b-41d4-a716-44665544000g", // non-hex
        "my_request_id=\(uuid)",
        "xcommit=\(sha40)",
        "\"commit\":\"\(sha40)\"",
        "commit=\"\(sha40)\"",
        "uuid='\(uuid)'",
        "commit:\n\(sha40)",
        "password:   \n\(uuid)",
        "foo,\(uuid)",
        sha40,
        uuid,
        "git commit sha:   \r\n\(sha40)",
    ].joined(separator: "\n")
    let rejectedParsed = Layer1RegexRedactor.scanFields(in: rejected, limit: 50)
    report.check("fieldBoundaries rejects ctx, short/malformed/quoted/prefixed/cross-line/empty fields",
                 rejectedParsed?.credentials.isEmpty == true && rejectedParsed?.identifiers.isEmpty == true,
                 "creds=\(rejectedParsed.map { slice(rejected, $0.credentials) } ?? []) idents=\(rejectedParsed.map { slice(rejected, $0.identifiers) } ?? [])")

    // 4. Limit enforcement: zero, exact, overflow, and shouldStop.
    let twoFields = "commit: \(sha40)\npassword=abc"
    let zeroEmpty = Layer1RegexRedactor.scanFields(in: "plain text", limit: 0)
    let zeroOverflow = Layer1RegexRedactor.scanFields(in: twoFields, limit: 0)
    let exactTwo = Layer1RegexRedactor.scanFields(in: twoFields, limit: 2)
    let overflowOne = Layer1RegexRedactor.scanFields(in: twoFields, limit: 1)
    let stopped = Layer1RegexRedactor.scanFields(in: twoFields, limit: 10, shouldStop: { true })
    report.check("fieldBoundaries enforces zero, exact, overflow limits and shouldStop",
                 zeroEmpty?.credentials.isEmpty == true && zeroEmpty?.identifiers.isEmpty == true
                 && zeroOverflow == nil
                 && exactTwo?.credentials.count == 1 && exactTwo?.identifiers.count == 1
                 && overflowOne == nil
                 && stopped == nil,
                 "zeroEmpty=\(zeroEmpty != nil) zeroOverflow=\(zeroOverflow == nil) exactTwo=\(exactTwo != nil) overflowOne=\(overflowOne == nil) stopped=\(stopped == nil)")
}

// @feature: inspector-read-redaction.feature
// @scenario: 外觀相同的請求識別碼和存取權杖依用途分別處理
// @scenario: 同一個值同時用作請求識別碼與憑證時遮蔽所有副本
// @scenario: 憑證先出現時也不能從後續提交資訊取回相同的值
@MainActor
private func runCredentialCopiesChecks(_ report: Report) async {
    let emptyEnv = LocalEnvironmentSnapshot(homePath: nil, username: nil, kubeContext: nil)
    let unavailRedactor = InspectorOutputRedactor(
        semanticRedactor: UnavailableSemanticRedactor(),
        envProvider: { emptyEnv },
        logSink: { _ in }
    )
    let emptyModelRedactor = InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in [] },
        envProvider: { emptyEnv },
        logSink: { _ in }
    )

    let uuidA = "550e8400-e29b-41d4-a716-446655440000"
    let uuidB = "6ba7b810-9dad-11d1-80b4-00c04fd430c8"
    let sha = "0123456789abcdef0123456789abcdef01234567"

    // 1. S20: Distinct UUIDs for request_id and access_token when model is unavailable.
    let s20Input = "request_id=\(uuidA)\naccess_token=\(uuidB)"
    let s20Out = await unavailRedactor.redact(s20Input)
    report.check("credentialCopies keeps distinct request_id while redacting access_token when unavailable (S20)",
                 s20Out.text == "request_id=\(uuidA)\naccess_token=[REDACTED_CREDENTIAL]"
                 && s20Out.metadata.mode == .regexOnly
                 && s20Out.metadata.fallbackReason == .unavailable
                 && s20Out.metadata.layer1Hits == 1
                 && s20Out.metadata.layer2Hits == 0,
                 "out=\(s20Out.text.debugDescription) meta=\(s20Out.metadata)")

    // 2. S21: Same UUID appears as request_id, then api_token, then plain text; distinct request_id kept.
    let s21Input = "request_id=\(uuidA)\napi_token=\(uuidA)\nmsg \(uuidA)\nrequest_id=\(uuidB)"
    let s21Out = await unavailRedactor.redact(s21Input)
    report.check("credentialCopies redacts all copies of shared UUID and preserves distinct request_id (S21)",
                 s21Out.text == "request_id=[REDACTED_CREDENTIAL]\napi_token=[REDACTED_CREDENTIAL]\nmsg [REDACTED_CREDENTIAL]\nrequest_id=\(uuidB)"
                 && !s21Out.text.contains(uuidA)
                 && s21Out.metadata.layer1Hits == 3
                 && s21Out.metadata.layer2Hits == 0,
                 "out=\(s21Out.text.debugDescription) meta=\(s21Out.metadata)")

    // 3. S22: Credential appears first, followed by identical commit SHA; model returns empty array.
    let s22Input = "access_token=\(sha)\ncommit=\(sha)"
    let s22Out = await emptyModelRedactor.redact(s22Input)
    report.check("credentialCopies redacts commit SHA matching earlier access_token with layer1Hits==2 (S22)",
                 s22Out.text == "access_token=[REDACTED_CREDENTIAL]\ncommit=[REDACTED_CREDENTIAL]"
                 && s22Out.metadata.mode == .hybrid
                 && s22Out.metadata.layer1Hits == 2
                 && s22Out.metadata.layer2Hits == 0,
                 "out=\(s22Out.text.debugDescription) meta=\(s22Out.metadata)")

    // 4. Overlapping credential fields and their independent copies.
    let overlapInput = "password api_token=VAL99\ncopy1 api_token=VAL99\ncopy2 VAL99"
    let overlapOut = Layer1RegexRedactor.redact(overlapInput, env: emptyEnv)
    report.check("credentialCopies redacts overlapping credential fields and their independent copies",
                 !overlapOut.finalText.contains("VAL99")
                 && overlapOut.finalText == "password [REDACTED_CREDENTIAL]\ncopy1 [REDACTED_CREDENTIAL]\ncopy2 [REDACTED_CREDENTIAL]"
                 && overlapOut.hitCount == 3,
                 "hits=\(overlapOut.hitCount) out=\(overlapOut.finalText.debugDescription)")

    // 5. Credential field only in scrollback before requestedRange; model sees only ***; no cross-request leak.
    let withPrefix = "api_token=PRETOK42\n---window---\nlog=PRETOK42 ok"
    let winStart = withPrefix.range(of: "log=")!.lowerBound
    let seenBox = LogCollector()
    let spyRedactor = InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { text in
            seenBox.append(text)
            return []
        },
        envProvider: { emptyEnv },
        logSink: { _ in }
    )
    let sliced = await spyRedactor.redact(withPrefix, requestedRange: winStart..<withPrefix.endIndex)
    let secondRead = await spyRedactor.redact("next request PRETOK42")
    report.check("credentialCopies uses scrollback context without leaking prefix, hides value from model, and does not persist across reads",
                 sliced.text == "log=[REDACTED_CREDENTIAL] ok"
                 && sliced.metadata.layer1Hits == 1
                 && seenBox.lines.first == "log=*** ok"
                 && !(seenBox.lines.first ?? "").contains("PRETOK42")
                 && secondRead.text == "next request PRETOK42"
                 && secondRead.metadata.layer1Hits == 0,
                 "sliced=\(sliced.text.debugDescription) llm=\(String(describing: seenBox.lines.first)) second=\(secondRead.text.debugDescription)")

    // 6. Case sensitivity, NFC vs NFD, adjacent, overlapping, embedded, common prefix.
    let nfc = "caf\u{00E9}"
    let nfd = "cafe\u{0301}"
    let edgeInput = [
        "password=\(nfc)",
        "nfc=\(nfc) nfd=\(nfd)",
        "password=Abc",
        "case=abc embed=xAbcy adj=AbcAbc prefix=Ab",
        "password=aa",
        "ov=aaa",
    ].joined(separator: "\n")
    let edgeOut = Layer1RegexRedactor.redact(edgeInput, env: emptyEnv)
    report.check("credentialCopies distinguishes case and NFC/NFD while redacting adjacent, embedded, and overlapping copies",
                 edgeOut.finalText.contains("nfc=[REDACTED_CREDENTIAL] nfd=\(nfd)")
                 && edgeOut.finalText.contains("case=abc embed=x[REDACTED_CREDENTIAL]y adj=[REDACTED_CREDENTIAL][REDACTED_CREDENTIAL] prefix=Ab")
                 && edgeOut.finalText.contains("ov=[REDACTED_CREDENTIAL]"),
                 "out=\(edgeOut.finalText.debugDescription)")

    // 7. Overlap with existing Layer 1 mask (email) coalesces without leaking either value.
    let mailOverlap = "password=alice@corp\ncontact alice@corp.example"
    let mailOut = Layer1RegexRedactor.redact(mailOverlap, env: emptyEnv)
    report.check("credentialCopies coalesces overlap with existing Layer 1 email mask",
                 !mailOut.finalText.contains("alice@corp")
                 && !mailOut.finalText.contains("example")
                 && mailOut.finalText == "password=[REDACTED_CREDENTIAL]\ncontact [REDACTED_EMAIL]",
                 "out=\(mailOut.finalText.debugDescription)")

    // 8. Budget overflow fails closed with no partial text; shouldStop aborts cleanly.
    let budgetInput = "password=x\n" + String(repeating: "x", count: 20)
    let budgetRes = Layer1RegexRedactor.redactBounded(budgetInput, env: emptyEnv, maxIntervals: 5)
    let directStopped = Layer1RegexRedactor.findCredentialCopies(
        in: "password=tok\ntok",
        credentials: [NSRange(location: 9, length: 3)],
        remainingBudget: 10,
        shouldStop: { true }
    )
    let directTrieOverflow = Layer1RegexRedactor.findCredentialCopies(
        in: "password=abcdef\nabcdef",
        credentials: [NSRange(location: 9, length: 6)],
        remainingBudget: 10,
        maxTrieNodes: 3
    )
    let directUnitOverflow = Layer1RegexRedactor.findCredentialCopies(
        in: "password=abcdef\nabcdef",
        credentials: [NSRange(location: 9, length: 6)],
        remainingBudget: 10,
        maxPatternUTF16Units: 4
    )
    var isBudgetExceeded = false
    if case .failure(.budgetExceeded) = budgetRes { isBudgetExceeded = true }
    report.check("credentialCopies fails closed on match, node, and pattern-unit budgets and honors shouldStop",
                 isBudgetExceeded && directStopped == nil && directTrieOverflow == nil && directUnitOverflow == nil,
                 "budget=\(isBudgetExceeded) stopped=\(directStopped == nil) trie=\(directTrieOverflow == nil) units=\(directUnitOverflow == nil)")
}

@MainActor
private func runMappedIdentifiersChecks(_ report: Report) {
    let env = LocalEnvironmentSnapshot(homePath: "/Users/alice", username: "alice", kubeContext: nil)
    let sha = "0123456789abcdef0123456789abcdef01234567"
    let uuid = "550e8400-e29b-41d4-a716-446655440000"

    func slices(_ text: String, _ ranges: [NSRange]) -> [String] {
        let ns = text as NSString
        return ranges.map { ns.substring(with: $0) }
    }

    // 1. Emoji, combining accent, and length-changing masks before identifiers.
    let mixed = "🚀 café /Users/alice/app mail=bob@corp.example commit: \(sha) key=AKIAIOSFODNN7EXAMPLE request_id=\(uuid)"
    let mixedOut = Layer1RegexRedactor.redact(mixed, env: env)
    report.check("mappedIdentifiers maps preserved UTF-16 ranges accurately after emoji, combining accents, and masks",
                 slices(mixedOut.finalText, mixedOut.preservedUTF16) == [sha, uuid]
                 && mixedOut.hitCount == 3,
                 "mapped=\(slices(mixedOut.finalText, mixedOut.preservedUTF16)) hits=\(mixedOut.hitCount)")

    // 2. Fast path: zero Layer 1 hits still preserves identifiers inside requestedRange.
    let noHit = "ok commit=\(sha) request_id=\(uuid)"
    let noHitOut = Layer1RegexRedactor.redact(noHit, env: env)
    report.check("mappedIdentifiers handles zero-hit fast path",
                 noHitOut.hitCount == 0
                 && slices(noHitOut.finalText, noHitOut.preservedUTF16) == [sha, uuid],
                 "mapped=\(slices(noHitOut.finalText, noHitOut.preservedUTF16)) hits=\(noHitOut.hitCount)")

    // 3. Truncated identifier at window start or end is NOT preserved.
    let winStart = noHit.index(noHit.range(of: sha)!.lowerBound, offsetBy: 4)
    let winEnd = noHit.index(noHit.range(of: uuid)!.upperBound, offsetBy: -4)
    let truncOut = Layer1RegexRedactor.redact(noHit, requestedRange: winStart..<winEnd, env: env)
    report.check("mappedIdentifiers excludes identifiers truncated by requestedRange",
                 truncOut.preservedUTF16.isEmpty,
                 "got \(slices(truncOut.finalText, truncOut.preservedUTF16))")

    // 4. Shared credential value and partially overlapping Layer 1 match are excluded (never restore Layer 1 text).
    let shared = "access_token=\(sha) commit=\(sha) request_id=\(uuid)"
    let sharedOut = Layer1RegexRedactor.redact(shared, env: env)
    let partialEnv = LocalEnvironmentSnapshot(homePath: nil, username: nil, kubeContext: "550e8400-e29b")
    let partialInput = "request_id=\(uuid)"
    let partialOut = Layer1RegexRedactor.redact(partialInput, env: partialEnv)
    report.check("mappedIdentifiers excludes identifiers hit completely or partially by Layer 1",
                 slices(sharedOut.finalText, sharedOut.preservedUTF16) == [uuid]
                 && sharedOut.hitCount == 2
                 && !sharedOut.finalText.contains(sha)
                 && partialOut.preservedUTF16.isEmpty
                 && partialOut.hitCount == 1
                 && !partialOut.finalText.contains("550e8400-e29b"),
                 "shared=\(slices(sharedOut.finalText, sharedOut.preservedUTF16)) partial=\(slices(partialOut.finalText, partialOut.preservedUTF16))")
}

// @feature: inspector-read-redaction.feature
// @scenario: 模型誤報整個請求識別碼或部分提交雜湊時仍保留開發資訊
// @scenario: 缺乏開發用途的候選不能只因形似識別碼而放行
@MainActor
private func runIdentifierReplayChecks(_ report: Report) async {
    let emptyEnv = LocalEnvironmentSnapshot(homePath: nil, username: nil, kubeContext: nil)
    let sha = "0123456789abcdef0123456789abcdef01234567"
    let shaPrefix16 = String(sha.prefix(16))
    let uuid = "550e8400-e29b-41d4-a716-446655440000"

    // 1. S19: Model flags full request_id UUID, partial commit SHA, and name.
    let s19Input = "request_id=\(uuid) commit=\(sha) user=王大明"
    let s19Redactor = InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in
            [
                SemanticRedactionSpan(exactText: uuid, placeholder: "PII"),
                SemanticRedactionSpan(exactText: shaPrefix16, placeholder: "CREDENTIAL"),
                SemanticRedactionSpan(exactText: "王大明", placeholder: "NAME"),
            ]
        },
        envProvider: { emptyEnv },
        logSink: { _ in }
    )
    let s19Out = await s19Redactor.redact(s19Input)
    report.check("identifierReplay preserves full UUID and partial SHA while masking name with layer2Hits==1 (S19)",
                 s19Out.text == "request_id=\(uuid) commit=\(sha) user=[REDACTED_NAME]"
                 && s19Out.metadata.mode == .hybrid
                 && s19Out.metadata.layer1Hits == 0
                 && s19Out.metadata.layer2Hits == 1,
                 "out=\(s19Out.text.debugDescription) meta=\(s19Out.metadata)")

    // 2. S23: Unlabeled UUID flagged by model MUST still be redacted.
    let s23Input = "value=\(uuid)"
    let s23Redactor = InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in
            [SemanticRedactionSpan(exactText: uuid, placeholder: "CREDENTIAL")]
        },
        envProvider: { emptyEnv },
        logSink: { _ in }
    )
    let s23Out = await s23Redactor.redact(s23Input)
    report.check("identifierReplay redacts unlabeled UUID when model flags it (S23)",
                 s23Out.text == "value=[REDACTED_CREDENTIAL]"
                 && s23Out.metadata.layer2Hits == 1,
                 "out=\(s23Out.text.debugDescription) meta=\(s23Out.metadata)")

    // 3. Candidate spanning identifier leaving 1 char on each side masks both sides and preserves identifier.
    let waitBadInput = "request_id=\(uuid),B"
    let spans = [
        SemanticRedactionSpan(exactText: "=\(uuid),", placeholder: "NAME"),
    ]
    let spanRedactor = InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in spans },
        envProvider: { emptyEnv },
        logSink: { _ in }
    )
    let spanOut = await spanRedactor.redact(waitBadInput)
    let oneCharSide = "X request_id=\(uuid),Y"
    let sideOut = await InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in
            [
                SemanticRedactionSpan(exactText: "X request_id=\(uuid),Y", placeholder: "CREDENTIAL"),
            ]
        },
        envProvider: { emptyEnv },
        logSink: { _ in }
    ).redact(oneCharSide)
    report.check("identifierReplay masks single-character fragments on both sides of a preserved identifier",
                 spanOut.text == "request_id[REDACTED_NAME]\(uuid)[REDACTED_NAME]B"
                 && spanOut.metadata.layer2Hits == 2
                 && sideOut.text == "[REDACTED_CREDENTIAL]\(uuid)[REDACTED_CREDENTIAL]"
                 && sideOut.metadata.layer2Hits == 2,
                 "spanOut=\(spanOut.text.debugDescription) l2=\(spanOut.metadata.layer2Hits) sideOut=\(sideOut.text.debugDescription) sideL2=\(sideOut.metadata.layer2Hits)")

    // 4. Full SHA + partial SHA + UUID completely subtracted yield zero semantic hits, order/duplicate invariant.
    let allPreserved = "commit=\(sha) request_id=\(uuid)"
    let baseSpans = [
        SemanticRedactionSpan(exactText: sha, placeholder: "CREDENTIAL"),
        SemanticRedactionSpan(exactText: shaPrefix16, placeholder: "PII"),
        SemanticRedactionSpan(exactText: uuid, placeholder: "NAME"),
    ]
    let dupShuffled = [baseSpans[2], baseSpans[0], baseSpans[1], baseSpans[0], baseSpans[2]]
    let resBase = await InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in baseSpans },
        envProvider: { emptyEnv },
        logSink: { _ in }
    ).redact(allPreserved)
    let resDup = await InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in dupShuffled },
        envProvider: { emptyEnv },
        logSink: { _ in }
    ).redact(allPreserved)
    report.check("identifierReplay yields zero hits when fully subtracted and is order/duplicate invariant",
                 resBase.text == allPreserved
                 && resBase.metadata.layer2Hits == 0
                 && resDup == resBase,
                 "base=\(resBase) dup=\(resDup)")

    // 5. Interval budget overflow and timeout return full Layer 1 with zero semantic hits (including fully subtracted abort).
    let l1Text = Layer1RegexRedactor.redact(waitBadInput, env: emptyEnv).finalText
    let tightBudget = InspectorRedactionBudgets(maxSemanticIntervals: 1)
    let overflowOut = await InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in spans },
        envProvider: { emptyEnv },
        logSink: { _ in },
        budgets: tightBudget
    ).redact(waitBadInput)
    let now = ContinuousClock.now
    let expiredApply = SemanticSpanApplier.apply(
        [SemanticRedactionSpan(exactText: uuid, placeholder: "PII")],
        to: "request_id=\(uuid)",
        initialProtectedRanges: [],
        preservedUTF16: [NSRange(location: 11, length: uuid.utf16.count)],
        budgets: .default,
        deadline: now,
        clock: { now }
    )
    var gotTimeout = false
    if case .failure(.timeout) = expiredApply { gotTimeout = true }
    report.check("identifierReplay degrades cleanly on fragment interval overflow and aborts on timeout even when fully subtracted",
                 overflowOut.text == l1Text
                 && overflowOut.metadata.mode == .regexOnly
                 && overflowOut.metadata.fallbackReason == .error
                 && overflowOut.metadata.layer2Hits == 0
                 && gotTimeout,
                 "overflowMeta=\(overflowOut.metadata) gotTimeout=\(gotTimeout)")
}

private final class TickClock: @unchecked Sendable {
    private let lock = NSLock()
    private let base: ContinuousClock.Instant
    private var ticks = 0
    private let expireAt: Int
    init(base: ContinuousClock.Instant, expireAt: Int) {
        self.base = base
        self.expireAt = expireAt
    }
    func now() -> ContinuousClock.Instant {
        lock.withLock {
            ticks += 1
            return ticks >= expireAt ? base.advanced(by: .seconds(60)) : base
        }
    }
    var count: Int { lock.withLock { ticks } }
}

@MainActor
private func runScanDeadlineChecks(_ report: Report) async {
    let emptyEnv = LocalEnvironmentSnapshot(homePath: nil, username: nil, kubeContext: nil)
    let base = ContinuousClock.now

    // @feature: inspector-read-redaction.feature
    // @scenario: 第一層在交付結果前逾時就拒絕讀取
    for (label, input) in [("no hit", "plain text"), ("hit", "before alice@example.com after")] {
        // A zero-byte limit stops after scanning. Add one start tick and the final delivery check.
        var scanTicks = 0
        _ = Layer1RegexRedactor.redactBounded(input, env: emptyEnv, maxOutputBytes: 0) {
            scanTicks += 1
            return false
        }
        let clock = TickClock(base: base, expireAt: scanTicks + 2)
        let model = MockSemanticRedactor { _ in [] }
        let result = await InspectorOutputRedactor(
            semanticRedactor: model, envProvider: { emptyEnv }, logSink: { _ in }, clock: { clock.now() }
        ).redactBounded(input, deadline: base.advanced(by: .seconds(10)))
        var rejected = false
        if case .failure(.budgetExceeded) = result { rejected = true }
        report.check("S25 rejects expired Layer 1 delivery (\(label))",
                     rejected && model.inputs.isEmpty, "rejected=\(rejected) inputs=\(model.inputs.count)")
    }

    // 1. Long text with no hits expires during Layer 1 scanning: rejects and skips Layer 2.
    let longNoHit = String(repeating: "plain_segment_no_hit ", count: 2000)
    let l2Called1 = LockFlag()
    let clock1 = TickClock(base: base, expireAt: 3)
    let redactor1 = InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in l2Called1.set(); return [] },
        envProvider: { emptyEnv },
        logSink: { _ in },
        budgets: InspectorRedactionBudgets(totalDeadline: .seconds(10)),
        clock: { clock1.now() }
    )
    let res1 = await redactor1.redactBounded(longNoHit, deadline: base.advanced(by: .seconds(10)))
    var rejected1 = false
    if case .failure(.budgetExceeded) = res1 { rejected1 = true }
    report.check("scanDeadline rejects long no-hit scan when shared deadline expires without calling Layer 2",
                 rejected1 && !l2Called1.isSet,
                 "rejected=\(rejected1) l2Called=\(l2Called1.isSet) ticks=\(clock1.count)")

    // 2. Deadline expires during credential trie build.
    let manyCreds = (0..<300).map { "api_token=UNIQUE_TOKEN_\($0)_\(String(repeating: "x", count: 8))" }.joined(separator: "\n")
    let fields = Layer1RegexRedactor.scanFields(in: manyCreds, limit: 1000)!
    let trieClock = TickClock(base: base, expireAt: 4)
    let trieAborted = Layer1RegexRedactor.findCredentialCopies(
        in: manyCreds,
        credentials: fields.credentials,
        remainingBudget: 5000,
        shouldStop: { trieClock.now() >= base.advanced(by: .seconds(10)) }
    )
    report.check("scanDeadline aborts credential trie construction when deadline expires",
                 trieAborted == nil,
                 "aborted=\(trieAborted == nil) ticks=\(trieClock.count)")

    // 3. Deadline expires during credential copy lookup scan over a long text.
    let lookupText = "api_token=MY_SECRET_TOK\n" + String(repeating: "normal log line without token\n", count: 1500)
    let lookupFields = Layer1RegexRedactor.scanFields(in: lookupText, limit: 100)!
    let lookupClock = TickClock(base: base, expireAt: 10)
    let lookupAborted = Layer1RegexRedactor.findCredentialCopies(
        in: lookupText,
        credentials: lookupFields.credentials,
        remainingBudget: 1000,
        shouldStop: { lookupClock.now() >= base.advanced(by: .seconds(10)) }
    )
    report.check("scanDeadline aborts credential copy lookup scan when deadline expires",
                 lookupAborted == nil,
                 "aborted=\(lookupAborted == nil) ticks=\(lookupClock.count)")

    // 4. Subsequent normal read succeeds cleanly after a cancelled/expired read.
    let l2Called4 = LockFlag()
    let redactor4 = InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in l2Called4.set(); return [] },
        envProvider: { emptyEnv },
        logSink: { _ in }
    )
    let normalRes = await redactor4.redactBounded("commit=0123456789abcdef0123456789abcdef01234567 ok")
    var normalOk = false
    if case .success(let out) = normalRes {
        normalOk = out.metadata.mode == .hybrid && l2Called4.isSet
    }
    report.check("scanDeadline leaves subsequent normal reads unaffected",
                 normalOk,
                 "normalOk=\(normalOk)")

    // 5. Direct redactBounded shouldStop parameter rejects with budgetExceeded,
    //    and Layer 1 deadline diagnostics emit detail=timeout (not layer1-budget).
    let directStop = Layer1RegexRedactor.redactBounded(longNoHit, env: emptyEnv, shouldStop: { true })
    var directRejected = false
    if case .failure(.budgetExceeded) = directStop { directRejected = true }
    let timeoutLogs = LogCollector()
    let expiredL1 = await InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in [] },
        envProvider: { emptyEnv },
        logSink: { timeoutLogs.append($0) },
        budgets: InspectorRedactionBudgets(totalDeadline: .seconds(10)),
        clock: { base.advanced(by: .seconds(60)) }
    ).redactBounded(longNoHit, deadline: base.advanced(by: .seconds(10)))
    var expiredRejected = false
    if case .failure(.budgetExceeded) = expiredL1 { expiredRejected = true }
    let pemStopped = Layer1RegexRedactor.findPEMPrivateKeys(in: "-----BEGIN RSA PRIVATE KEY-----\nabc\n" as NSString, remainingBudget: 10, shouldStop: { true })
    let hdrStopped = Layer1RegexRedactor.findHTTPHeaderValues(in: "Authorization: Bearer tok", nsText: "Authorization: Bearer tok" as NSString, fullRange: NSRange(location: 0, length: 25), remainingBudget: 10, shouldStop: { true })
    let ip6Stopped = Layer1RegexRedactor.findIPv6Addresses(in: "::1", remainingBudget: 10, shouldStop: { true })
    let envStopped = Layer1RegexRedactor.findLocalEnvMatches(in: "/Users/alice" as NSString, env: LocalEnvironmentSnapshot(homePath: "/Users/alice", username: "alice", kubeContext: nil), remainingBudget: 10, shouldStop: { true })
    let credTieOut = Layer1RegexRedactor.redact("api_token=foo.internal", env: emptyEnv)
    report.check("scanDeadline honors shouldStop across all Layer 1 scanners, logs timeout detail, and prefers credential label on equal-range host tie",
                 directRejected
                 && expiredRejected
                 && timeoutLogs.lines.contains { $0.contains("detail=timeout") }
                 && pemStopped == nil && hdrStopped == nil && ip6Stopped == nil && envStopped == nil
                 && credTieOut.finalText == "api_token=[REDACTED_CREDENTIAL]",
                 "direct=\(directRejected) exp=\(expiredRejected) logs=\(timeoutLogs.lines) tie=\(credTieOut.finalText)")
}

@MainActor
private func runTask45OracleAndBoundsChecks(_ report: Report) async {
    let emptyEnv = LocalEnvironmentSnapshot(homePath: nil, username: nil, kubeContext: nil)

    // 1. Seeded per-position coverage oracle: Aho-Corasick credential copies vs brute-force UTF-16 scan.
    let alphabet = ["a", "b", "c", "é", "e\u{0301}"]
    var rng: UInt64 = 0xD1B5_4A32_D192_ED03
    func nextInt(_ upper: Int) -> Int {
        rng = rng &* 6364136223846793005 &+ 1442695040888963407
        return Int((rng >> 33) % UInt64(upper))
    }

    var acOracleOk = true
    var acDetail = ""
    for trial in 0..<30 {
        let textLen = 8 + nextInt(16)
        let text = (0..<textLen).map { _ in alphabet[nextInt(alphabet.count)] }.joined()
        let textUnits = Array(text.utf16)
        let patCount = 1 + nextInt(5)
        var credRanges: [NSRange] = []
        var patterns: [[UInt16]] = []
        for _ in 0..<patCount {
            let pStart = nextInt(textUnits.count)
            let pMax = min(5, textUnits.count - pStart)
            let pLen = 1 + nextInt(pMax)
            credRanges.append(NSRange(location: pStart, length: pLen))
            patterns.append(Array(textUnits[pStart..<(pStart + pLen)]))
        }
        guard let acMatches = Layer1RegexRedactor.findCredentialCopies(
            in: text,
            credentials: credRanges,
            remainingBudget: 500
        ) else {
            acOracleOk = false
            acDetail = "trial=\(trial) unexpected nil"
            break
        }
        var acCovered = [Bool](repeating: false, count: textUnits.count)
        for m in acMatches {
            for pos in max(0, m.start)..<min(textUnits.count, m.end) { acCovered[pos] = true }
        }
        var bruteCovered = [Bool](repeating: false, count: textUnits.count)
        for p in patterns where !p.isEmpty && p.count <= textUnits.count {
            for start in 0...(textUnits.count - p.count) {
                var eq = true
                for k in 0..<p.count where textUnits[start + k] != p[k] { eq = false; break }
                if eq {
                    for k in 0..<p.count { bruteCovered[start + k] = true }
                }
            }
        }
        if acCovered != bruteCovered {
            acOracleOk = false
            acDetail = "trial=\(trial) coverage mismatch"
            break
        }
    }
    report.check("Task 45 seeded oracle confirms Aho-Corasick matches brute-force UTF-16 coverage",
                 acOracleOk,
                 acDetail)

    // 2. Seeded per-position coverage oracle: SemanticSpanApplier subtraction vs naive boolean mask.
    var subOracleOk = true
    var subDetail = ""
    let subAlpha = ["a", "b", "c", "d"]
    for trial in 0..<30 {
        let len = 12 + nextInt(12)
        let source = (0..<len).map { _ in subAlpha[nextInt(subAlpha.count)] }.joined()
        let srcUnits = Array(source.utf16)
        var preserved: [NSRange] = []
        var isPreserved = [Bool](repeating: false, count: len)
        for _ in 0..<(1 + nextInt(3)) {
            let s = nextInt(len)
            let l = 1 + nextInt(min(4, len - s))
            preserved.append(NSRange(location: s, length: l))
            for p in s..<(s + l) { isPreserved[p] = true }
        }
        var spans: [SemanticRedactionSpan] = []
        var expectedMasked = [Bool](repeating: false, count: len)
        for _ in 0..<(1 + nextInt(3)) {
            let s = nextInt(len)
            let l = 2 + nextInt(min(4, len - s))
            guard s + l <= len else { continue }
            let needle = String(decoding: srcUnits[s..<(s + l)], as: UTF16.self)
            spans.append(SemanticRedactionSpan(exactText: needle, placeholder: "NAME"))
            let nUnits = Array(needle.utf16)
            for pos in 0...(srcUnits.count - nUnits.count) {
                var eq = true
                for k in 0..<nUnits.count where srcUnits[pos + k] != nUnits[k] { eq = false; break }
                if eq {
                    if nUnits.count <= 4 {
                        let leftOK = pos == 0 || !((srcUnits[pos - 1] >= 48 && srcUnits[pos - 1] <= 57) || (srcUnits[pos - 1] >= 65 && srcUnits[pos - 1] <= 90) || (srcUnits[pos - 1] >= 97 && srcUnits[pos - 1] <= 122) || srcUnits[pos - 1] == 95)
                        let endPos = pos + nUnits.count
                        let rightOK = endPos >= srcUnits.count || !((srcUnits[endPos] >= 48 && srcUnits[endPos] <= 57) || (srcUnits[endPos] >= 65 && srcUnits[endPos] <= 90) || (srcUnits[endPos] >= 97 && srcUnits[endPos] <= 122) || srcUnits[endPos] == 95)
                        guard leftOK && rightOK else { continue }
                    }
                    for k in 0..<nUnits.count where !isPreserved[pos + k] {
                        expectedMasked[pos + k] = true
                    }
                }
            }
        }
        let now = ContinuousClock.now
        let applied = SemanticSpanApplier.apply(
            spans,
            to: source,
            initialProtectedRanges: [],
            preservedUTF16: preserved,
            budgets: .default,
            deadline: now.advanced(by: .seconds(5)),
            clock: { now }
        )
        var expectedOut = ""
        var i = 0
        while i < len {
            if expectedMasked[i] {
                expectedOut.append("[REDACTED_NAME]")
                while i < len && expectedMasked[i] { i += 1 }
            } else {
                expectedOut.append(Character(UnicodeScalar(srcUnits[i])!))
                i += 1
            }
        }
        switch applied {
        case .success(let (actual, _)):
            var collapsed = actual
            while collapsed.contains("[REDACTED_NAME][REDACTED_NAME]") {
                collapsed = collapsed.replacingOccurrences(of: "[REDACTED_NAME][REDACTED_NAME]", with: "[REDACTED_NAME]")
            }
            if collapsed != expectedOut {
                subOracleOk = false
                subDetail = "trial=\(trial) actual=\(actual) expected=\(expectedOut)"
            }
        case .failure:
            subOracleOk = false
            subDetail = "trial=\(trial) unexpected failure"
        }
        if !subOracleOk { break }
    }
    report.check("Task 45 seeded oracle confirms preserved-range subtraction matches per-position mask",
                 subOracleOk,
                 subDetail)

    // 3. Exact vs overflow-by-1 matrix across host, field, trie, unit, copy-hit, output-byte, and semantic-split limits.
    let twoHosts = "a.internal b.internal"
    let hostExact = Layer1RegexRedactor.findInternalHosts(in: twoHosts, remainingBudget: 2)
    let hostOver = Layer1RegexRedactor.findInternalHosts(in: twoHosts, remainingBudget: 1)

    let twoFields = "api_token=abc\nrequest_id=550e8400-e29b-41d4-a716-446655440000"
    let fieldExact = Layer1RegexRedactor.scanFields(in: twoFields, limit: 2)
    let fieldOver = Layer1RegexRedactor.scanFields(in: twoFields, limit: 1)

    let copyText = "abcd abcd"
    let copyRange = [NSRange(location: 0, length: 4)]
    // Pattern "abcd" needs 5 trie nodes (root + a + b + c + d), 4 pattern units, 2 matches.
    let trieExact = Layer1RegexRedactor.findCredentialCopies(in: copyText, credentials: copyRange, remainingBudget: 2, maxPatternUTF16Units: 4, maxTrieNodes: 5)
    let trieNodeOver = Layer1RegexRedactor.findCredentialCopies(in: copyText, credentials: copyRange, remainingBudget: 2, maxPatternUTF16Units: 4, maxTrieNodes: 4)
    let trieUnitOver = Layer1RegexRedactor.findCredentialCopies(in: copyText, credentials: copyRange, remainingBudget: 2, maxPatternUTF16Units: 3, maxTrieNodes: 5)
    let trieHitOver = Layer1RegexRedactor.findCredentialCopies(in: copyText, credentials: copyRange, remainingBudget: 1, maxPatternUTF16Units: 4, maxTrieNodes: 5)

    let l2Called = LockFlag()
    let byteSample = "ok"
    let l1ByteExact = await InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in l2Called.set(); return [] },
        envProvider: { emptyEnv }, logSink: { _ in },
        budgets: InspectorRedactionBudgets(maxLayer1OutputBytes: 2)
    ).redactBounded(byteSample)
    l2Called.reset()
    let l1ByteOver = await InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in l2Called.set(); return [] },
        envProvider: { emptyEnv }, logSink: { _ in },
        budgets: InspectorRedactionBudgets(maxLayer1OutputBytes: 1)
    ).redactBounded(byteSample)
    var byteExactOk = false
    var byteOverOk = false
    if case .success = l1ByteExact { byteExactOk = true }
    if case .failure(.budgetExceeded) = l1ByteOver { byteOverOk = !l2Called.isSet }

    let splitInput = "request_id=550e8400-e29b-41d4-a716-446655440000,B"
    let splitSpan = [SemanticRedactionSpan(exactText: "=550e8400-e29b-41d4-a716-446655440000,", placeholder: "NAME")]
    let splitExact = await InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in splitSpan },
        envProvider: { emptyEnv }, logSink: { _ in },
        budgets: InspectorRedactionBudgets(maxSemanticIntervals: 2)
    ).redact(splitInput)
    let splitOver = await InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in splitSpan },
        envProvider: { emptyEnv }, logSink: { _ in },
        budgets: InspectorRedactionBudgets(maxSemanticIntervals: 1)
    ).redact(splitInput)
    let matrixOk = hostExact?.count == 2 && hostOver == nil
        && fieldExact != nil && fieldOver == nil
        && trieExact?.count == 2 && trieNodeOver == nil && trieUnitOver == nil && trieHitOver == nil
        && byteExactOk && byteOverOk
        && splitExact.metadata.mode == .hybrid && splitExact.metadata.layer2Hits == 2
        && splitOver.metadata.mode == .regexOnly && splitOver.metadata.fallbackReason == .error
        && splitOver.metadata.layer2Hits == 0 && splitOver.text == splitInput
    report.check("Task 45 exact-vs-overflow budget matrix holds across host, field, trie, unit, hit, output-byte, and split limits",
                 matrixOk,
                 "host=\(hostExact?.count ?? -1)/\(hostOver == nil) field=\(fieldExact != nil)/\(fieldOver == nil) trie=\(trieExact?.count ?? -1)/\(trieNodeOver == nil)/\(trieUnitOver == nil)/\(trieHitOver == nil) byte=\(byteExactOk)/\(byteOverOk) split=\(splitExact.metadata.layer2Hits)/\(splitOver.metadata.mode)")

    // 4. Combined internal host + credential copy replayed under busy, timeout, and invalid-json.
    let combined = "https://db.corp.internal:8443/api\nrequest_id=a1b2c3d4-e5f6-4a7b-8c9d-0e1f2a3b4c5d api_token=a1b2c3d4-e5f6-4a7b-8c9d-0e1f2a3b4c5d\n姓名: 王大明"
    let expectedL1 = Layer1RegexRedactor.redact(combined, env: emptyEnv).finalText
    let replays: [(String, InspectorSemanticRedactor, InspectorRedactionFallbackReason)] = [
        ("busy", MockSemanticRedactor { _ in throw InspectorSemanticRedactionError.failed("busy") }, .error),
        ("timeout", MockSemanticRedactor { _ in throw InspectorSemanticRedactionError.timeout }, .timeout),
        ("invalid-json", MockSemanticRedactor { _ in try SemanticRedactionParser.parseSpansStrict(from: "{bad") }, .error),
    ]
    var replayOk = true
    for (_, mock, expectedReason) in replays {
        let out = await InspectorOutputRedactor(semanticRedactor: mock, envProvider: { emptyEnv }, logSink: { _ in }).redact(combined)
        if out.text != expectedL1
            || out.metadata.mode != .regexOnly
            || out.metadata.fallbackReason != expectedReason
            || out.metadata.layer2Hits != 0 {
            replayOk = false
        }
    }
    report.check("Task 45 combined host and credential-copy sample falls back identically to Layer 1 under busy, timeout, and invalid-json",
                 replayOk)
}

// @feature: inspector-read-redaction.feature
// @scenario: 語意掃描失敗時診斷紀錄不洩漏內容
@MainActor
private func runTask46SyntheticReplayChecks(_ report: Report) async {
    let fakeHome = "/Users/synth-tester"
    let synthEnv = LocalEnvironmentSnapshot(homePath: fakeHome, username: "synth-tester", kubeContext: nil)
    let commitSHA = "0123456789abcdef0123456789abcdef01234567"
    let reqUUID = "a1b2c3d4-e5f6-4a7b-8c9d-0e1f2a3b4c5d"
    let apiKey = "AKIAIOSFODNN7EXAMPLE"
    let host = "dev-db.corp.internal"
    let pw = "SynthPass99"
    let personName = "陳小美"
    let address = "台北市信義區市府路1號"
    let filePath = "App/Sources/LmuxUI/InspectorControl.swift"
    let version = "v2.14.3"
    let genericErr = "error: connection refused while reading config"
    let canaryTerm = "CANARY_TERM_46_ZXQ"
    let canaryReply = "CANARY_REPLY_46_WVP"

    let sample = [
        "path=\(fakeHome)/project/README.md",
        "key=\(apiKey)",
        "contact=\(personName)",
        "addr=\(address)",
        "endpoint=https://\(host):8443/health",
        "deploy password=\(pw)",
        "commit: \(commitSHA)",
        "request_id: \(reqUUID)",
        "file \(filePath)",
        "version \(version)",
        genericErr,
        "marker=\(canaryTerm)",
    ].joined(separator: "\n")

    let expectedL1 = Layer1RegexRedactor.redact(sample, env: synthEnv).finalText

    // 1. Model miss ([]): Layer 1 covers HOME, API key, internal host, and password; name/address remain.
    let missLogs = LogCollector()
    let missOut = await InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in [] },
        envProvider: { synthEnv },
        logSink: { missLogs.append($0) }
    ).redact(sample)
    let missOk = missOut.metadata.mode == .hybrid
        && missOut.metadata.layer2Hits == 0
        && !missOut.text.contains(fakeHome)
        && !missOut.text.contains(apiKey)
        && !missOut.text.contains(host)
        && !missOut.text.contains(pw)
        && missOut.text.contains(personName)
        && missOut.text.contains(address)

    // 2. Parse failure: malformed model response containing reply canary logs invalid-json without any canary.
    let parseLogs = LogCollector()
    let parseOut = await InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in
            try SemanticRedactionParser.parseSpansStrict(from: "{\"bad\":\"\(canaryReply)\"")
        },
        envProvider: { synthEnv },
        logSink: { parseLogs.append($0) }
    ).redact(sample)
    let parseLogText = parseLogs.lines.joined(separator: "\n")
    let parseOk = parseOut.text == expectedL1
        && parseOut.metadata.mode == .regexOnly
        && parseOut.metadata.fallbackReason == .error
        && parseOut.metadata.layer2Hits == 0
        && parseLogText.contains("detail=invalid-json")
        && !parseLogText.contains(canaryTerm)
        && !parseLogText.contains(canaryReply)

    // 3. Verbatim filter: non-verbatim candidate is discarded without fabricating output.
    let filterOut = await InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in
            [SemanticRedactionSpan(exactText: "NON_EXISTENT_VALUE_46", placeholder: "NAME")]
        },
        envProvider: { synthEnv },
        logSink: { _ in }
    ).redact(sample)
    let filterOk = filterOut.text == expectedL1
        && filterOut.metadata.mode == .hybrid
        && filterOut.metadata.layer2Hits == 0

    // 4. False-positive replay: model flags commit SHA, partial SHA, UUID, name, and address;
    //    App preserves all 5 negatives verbatim and masks all 6 positives.
    let replayOut = await InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { _ in
            [
                SemanticRedactionSpan(exactText: commitSHA, placeholder: "CREDENTIAL"),
                SemanticRedactionSpan(exactText: String(commitSHA.prefix(16)), placeholder: "CREDENTIAL"),
                SemanticRedactionSpan(exactText: reqUUID, placeholder: "PII"),
                SemanticRedactionSpan(exactText: personName, placeholder: "NAME"),
                SemanticRedactionSpan(exactText: address, placeholder: "ADDRESS"),
            ]
        },
        envProvider: { synthEnv },
        logSink: { _ in }
    ).redact(sample)
    let allPosMasked = !replayOut.text.contains(fakeHome)
        && !replayOut.text.contains(apiKey)
        && !replayOut.text.contains(host)
        && !replayOut.text.contains(pw)
        && !replayOut.text.contains(personName)
        && !replayOut.text.contains(address)
    let allNegKept = replayOut.text.contains(commitSHA)
        && replayOut.text.contains(reqUUID)
        && replayOut.text.contains(filePath)
        && replayOut.text.contains(version)
        && replayOut.text.contains(genericErr)
    let replayOk = replayOut.metadata.mode == .hybrid
        && replayOut.metadata.layer1Hits == 4
        && replayOut.metadata.layer2Hits == 2
        && allPosMasked && allNegKept

    // 5. Distinct LLM-input canary enters the mock, triggers a genuine slow-hybrid diagnostic log,
    //    and never leaks into either slow-hybrid or parse-failure logs.
    let canaryLLM = "CANARY_LLM_46_QRS"
    let base = ContinuousClock.now
    final class ManualClock: @unchecked Sendable {
        private let lock = NSLock()
        private var current: ContinuousClock.Instant
        init(_ initial: ContinuousClock.Instant) { self.current = initial }
        func now() -> ContinuousClock.Instant { lock.withLock { current } }
        func advance(by duration: Duration) { lock.withLock { current = current.advanced(by: duration) } }
    }
    let slowClock = ManualClock(base)
    let sawLLMCanary = LockFlag()
    let slowLogs = LogCollector()
    _ = await InspectorOutputRedactor(
        semanticRedactor: MockSemanticRedactor { text in
            if text.contains(canaryLLM) { sawLLMCanary.set() }
            slowClock.advance(by: .milliseconds(3_000))
            return [SemanticRedactionSpan(exactText: personName, placeholder: "NAME")]
        },
        envProvider: { synthEnv },
        logSink: { slowLogs.append($0) },
        budgets: InspectorRedactionBudgets(totalDeadline: .seconds(120)),
        clock: { slowClock.now() }
    ).redact(sample + "\n" + canaryLLM, deadline: base.advanced(by: .seconds(120)))
    let slowLogText = slowLogs.lines.joined(separator: "\n")
    let diagClean = sawLLMCanary.isSet
        && slowLogText.contains("detail=slow")
        && !slowLogText.contains(canaryTerm)
        && !slowLogText.contains(canaryLLM)
        && !slowLogText.contains(canaryReply)
        && !parseLogText.contains(canaryLLM)

    report.check("Task 46 synthetic T35-class replay separates miss, parse error, verbatim filter, and identifier preservation with zero-canary diagnostics",
                 missOk && parseOk && filterOk && replayOk && diagClean,
                 "miss=\(missOk) parse=\(parseOk) filter=\(filterOk) replay=\(replayOk) pos=\(allPosMasked) neg=\(allNegKept) l1=\(replayOut.metadata.layer1Hits) l2=\(replayOut.metadata.layer2Hits) sawLLM=\(sawLLMCanary.isSet) hasSlow=\(slowLogText.contains("detail=slow")) diagClean=\(diagClean)")
}
