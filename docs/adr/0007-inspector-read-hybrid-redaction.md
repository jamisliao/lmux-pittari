# ADR 0007: Inspector Read App-Side Hybrid Two-Layer Redaction

- **Status**: Accepted
- **Date**: 2026-12-19

## Decision

Run `lmux inspector read` redaction inside the `lmux` App control-socket handler as a two-layer on-device pipeline (deterministic Layer 1 regex + cached local env, followed by Apple `FoundationModels` Layer 2 semantic scan), replacing Layer 1 hits with neutral `***` masks (and filtering pure-mask lines) before feeding text to Layer 2, while gracefully degrading to Layer 1 with explicit metadata if Layer 2 is unavailable or times out.

## Rationale

Executing redaction in the App keeps raw terminal buffers off the control socket by default and reuses the App's `FoundationModels` runtime. Layer 1 guarantees deterministic coverage for high-entropy/structured secrets (PEM blocks, JWTs, API keys, headers, IPs, local env) that ~3B on-device models can drop or mis-copy, while masking Layer 1 hits with `***` instead of `[REDACTED_*]` prevents the small model from re-flagging semantic tags and wasting its 8,192-token budget.
