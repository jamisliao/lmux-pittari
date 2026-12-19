// @feature: inspector-read-redaction.feature

import Foundation
import LmuxTerminal
@testable import LmuxUI

@MainActor
func runInspectorRedaction() async -> Int32 {
    let report = Report()
    report.section = "inspector-redaction"

    runTask1CoreTypesChecks(report)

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
