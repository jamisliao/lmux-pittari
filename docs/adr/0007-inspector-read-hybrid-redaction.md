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
- **Known limitation (baseline live recall)**: A standalone macOS 27.0.1 / Apple M5 Max `FoundationModels` probe on synthetic data parsed cleanly in 905.4 ms with 0/5 false positives, but recalled 1/4 categories (`NAME` only). Unmocked GUI `lmux.app` workspace verification remains `NOT_RUN`.
