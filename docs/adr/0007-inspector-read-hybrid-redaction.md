# ADR 0007: Inspector Read App-Side Hybrid Two-Layer Redaction

- **Status**: Accepted
- **Date**: 2026-12-19

## Decision

Run `lmux inspector read` redaction inside the `lmux` App control-socket handler as a two-layer on-device pipeline (deterministic Layer 1 regex + cached local env, followed by Apple `FoundationModels` Layer 2 semantic scan), replacing Layer 1 hits with neutral `***` masks (and filtering pure-mask lines) before feeding text to Layer 2, while gracefully degrading to Layer 1 with explicit metadata if Layer 2 is unavailable or times out.

## Rationale

Executing redaction in the App keeps raw terminal buffers off the control socket by default and reuses the App's `FoundationModels` runtime. Layer 1 guarantees deterministic coverage for high-entropy/structured secrets (PEM blocks, JWTs, API keys, headers, IPs, local env) that ~3B on-device models can drop or mis-copy, while masking Layer 1 hits with `***` instead of `[REDACTED_*]` prevents the small model from re-flagging semantic tags and wasting its 8,192-token budget.

## 2026-12-20 Addendum

- **Strict JSON boolean `raw`**: Only a true JSON boolean `true` (`CFBooleanGetTypeID()`) enables `--raw`; numbers (`1`/`0`), strings (`"true"`), `null`, and omitted fields default to redacted reads. Auth and password/secure-input checks execute before capture or `raw` inspection.
- **Fail-closed Layer 1 budgets**: If Layer 1 exceeds interval or output byte budgets (enforced early across regex and non-regex scanners), the control socket rejects the read with a fixed error and omits `text` rather than returning partial output or invoking Layer 2.
- **Layer 2 strict parsing, fixed categories, and whole-layer degradation**: Malformed/truncated JSON, busy inference gate, budget overflow, or chunk timeouts degrade the entire layer to Layer 1 (`regex-only/error` or `regex-only/timeout`, `layer2Hits: 0`). Model placeholders map exclusively to `CREDENTIAL`, `NAME`, `ADDRESS`, `PII`, `INTERNAL_HOST`, or fallback `[REDACTED_SENSITIVE]`.
- **Immutable UTF-16 interval union & closed diagnostics**: Layer 2 spans match literally outside sorted Layer 1 ranges, coalesce overlapping extents (downgrading conflicting categories to `[REDACTED_SENSITIVE]`), and emit only allowlisted diagnostic codes.
- **Known limitation (baseline live recall)**: A standalone macOS 27.0.1 / Apple M5 Max `FoundationModels` probe on synthetic data parsed cleanly in 905.4 ms with 0/5 false positives, but recalled 1/4 categories (`NAME` only). Subsequent T48 synthetic staged diagnostics (5 runs on `22ff168` and refreshed on `4a39413`) masked 6/6 positives and preserved 5/5 negatives with 0 parse errors. Unmocked GUI `lmux.app` workspace verification in an isolated macOS test account (`T49`) is `SKIPPED` (explicit user waiver, 2026-12-20).
- **Deterministic `.internal` host redaction (KD-12)**: `Layer1HostScanner` redacts explicit `.internal` hostnames (total ≤ 253 bytes, label 1–63 ASCII alnum/inner hyphen, optional single trailing dot kept intact) so degraded reads and empty model responses cannot leak them.
- **Field-purpose identifier preservation & semantic-span clipping (KD-13)**: `Layer1Fields` extracts `commit`/`git commit sha` (40/64 hex) and `uuid`/`request_id` (8-4-4-4-12) values; `Layer1RegexRedactor` maps untouched in-window ranges to `finalText` UTF-16 coordinates (`preservedUTF16`), and `SemanticSpanApplier` subtracts them via binary search without re-checking minimum length on remaining fragments.
- **Same-read credential copy propagation (KD-14)**: `Layer1CredentialCopies` uses a bounded UTF-16 Aho-Corasick automaton (64 Ki pattern units, 65,536 trie nodes, shared `shouldStop` deadline/cancel hook) to redact every verbatim copy of `api_token`/`access_token`/`password` values across the snapshot (including scrollback context) without persisting values across reads.
