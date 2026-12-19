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

    // Credentials: JWT, API keys, webhooks, inline case-insensitive HTTP headers.
    let creds = [
        "jwt=eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.dozjgNryP4J3jVmNHl0w5N_XgL0n3I9PlFUP0THsR8U",
        "openai=sk-proj-1234567890abcdefghijklmnopqrstuvwxyz1234",
        "anthropic=sk-ant-api03-1234567890abcdefghijklmnopqrstuvwxyz",
        "aws=AKIAIOSFODNN7EXAMPLE",
        "gh=ghp_1234567890abcdefghijklmnopqrstuvwxyz",
        "ghp2=github_pat_1234567890abcdefghijklmnopqrstuvwxyz",
        "slack=xoxb-123456789012-123456789012-abcdefghij",
        "google=AIzaSyD1234567890abcdefghijklmnopqrstuv",
        "hook=https://hooks.slack.com/services/T00000000/B00000000/XXXXXXXXXXXXXXXXXXXXXXXX",
        "discord=https://discord.com/api/webhooks/1234567890/abcdefghijklmnopqrstuvwxyz",
        "curl -H \"authorization: Bearer supersecret-token-value-123\" https://api.example.com",
        "Cookie: session_id=abc123def456; theme=dark",
        "set-cookie: auth=xyz789; HttpOnly",
    ].joined(separator: "\n")
    let credsOut = Layer1RegexRedactor.redact(creds, env: env)
    report.check("Layer 1 redacts JWT, API keys, webhooks, and case-insensitive inline HTTP auth headers",
                 credsOut.finalText.contains("[REDACTED_JWT]")
                 && credsOut.finalText.contains("[REDACTED_API_KEY]")
                 && credsOut.finalText.contains("[REDACTED_WEBHOOK]")
                 && credsOut.finalText.contains("[REDACTED_AUTH_HEADER]")
                 && credsOut.finalText.contains("[REDACTED_COOKIE]")
                 && !credsOut.finalText.contains("AKIAIOSFODNN7EXAMPLE")
                 && !credsOut.finalText.contains("supersecret-token-value-123")
                 && !credsOut.finalText.contains("session_id=abc123def456")
                 && !credsOut.finalText.contains("auth=xyz789")
                 && credsOut.hitCount >= 13,
                 "hits=\(credsOut.hitCount) final=\(credsOut.finalText)")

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

    // Adversarial ReDoS performance guard on 1 MiB pathological inputs (< 100 ms each).
    let unclosedPem = "-----BEGIN PRIVATE KEY-----\n" + String(repeating: "!not-base64!", count: 80_000)
    let repetitivePunct = String(repeating: "a@b.c:d:e:", count: 100_000)
    let t0 = ContinuousClock.now
    let redos1 = Layer1RegexRedactor.redact(unclosedPem, env: env)
    let redos2 = Layer1RegexRedactor.redact(repetitivePunct, env: env)
    let elapsedMs = (ContinuousClock.now - t0).components
    let totalMs = Double(elapsedMs.seconds) * 1000.0 + Double(elapsedMs.attoseconds) / 1e15
    report.check("Layer 1 completes 1 MiB pathological inputs without ReDoS (< 250ms total)",
                 totalMs < 250.0 && redos1.finalText.contains("[REDACTED_PRIVATE_KEY]") && !redos2.finalText.isEmpty,
                 "elapsedMs=\(String(format: "%.2f", totalMs))")
}
