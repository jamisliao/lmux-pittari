# Core / LmuxHooks

`LmuxHooks` implements lmux's non-wrapping agent integration layer: hook installation for Claude Code, Codex CLI, and Google Antigravity (`agy`), Unix socket wire framing (`lmux-hook`), payload normalization (`HookEvent`), per-pane agent state (`PaneAgent`), and live tool tracking (`ToolCallStream`).

## Hook Installers

- `HookInstaller`: Byte-preserving JSON editor (`JSONText`, `Pristine`) configured via `HookInstaller.Target` (`rootKey`, `style: .standard | .agyLifecycle`, `events`, `argument`, `appends`).
- `CodexHookInstaller`: Manages `$CODEX_HOME/hooks.json` (default `~/.codex/hooks.json`) under `"hooks"`.
- `AgyHookInstaller`: Manages `$LMUX_AGY_HOOKS_PATH` (default `~/.gemini/config/hooks.json`) under the top-level `"lmux"` group:
  - Events: `SessionStart`, `PreInvocation`, `PostInvocation`, `PreToolUse`, `PostToolUse`, `Stop`.
  - Tool events (`PreToolUse`, `PostToolUse`) wrap entries in `{"matcher":"*","hooks":[...]}`; lifecycle events use flat command handler arrays.
  - `HookInstaller.status(of:target:)` reports disabled Antigravity groups and verifies each event's command and tool coverage. Tool events require a managed handler that covers all tools. Installation can re-enable a disabled group when it contains only lmux hooks, and reports an error when it also contains other handlers.
  - Foreign groups remain byte-for-byte untouched; uninstall of an unmodified install restores the original file bytes via `Pristine`.

## Socket Wire Contract (`HookSocket` / `HookClient` / `lmux-hook`)

`lmux-hook` connects to `$LMUX_SOCKET` (default `~/Library/Application Support/lmux/lmux.sock`) and sends one newline-delimited JSON envelope per event:

```json
{"lmux":1,"pane":"<LMUX_PANE_ID>","agent":"agy","event":"PreToolUse","token":"<LMUX_PANE_NONCE>","sent_ns":0,"ppid":123,"ppgid":123,"pgroups":[],"penv":{},"hook":{...}}
```

- `"agent"`: `"codex"` or `"agy"` (omitted for Claude Code).
- `"event"`: Validated event name passed via CLI argv (`lmux-hook agy <Event>`), used as fallback by `HookEvent.parse(line:)` when stdin JSON omits `hookEventName` / `hook_event_name`.
- `"token"`: `LMUX_PANE_NONCE` (falls back to `LMUX_PANE_TOKEN`); events without the pane's nonce are dropped.

### Antigravity (`lmux-hook agy <Event>`) Stdout & Fast-Path Contract

- Outside lmux (`LMUX_PANE_ID` unset or binary missing), installed shell commands output JSON directly without launching `lmux-hook`.
- Inside lmux, `exec lmux-hook agy <Event>` replaces `sh` so `getppid()` resolves directly to `agy`.
- `PreToolUse` and `Stop` always emit `{"decision":"allow"}\n` (neutral pass-through / allow-stop per Antigravity's required `decision` schema, never `"auto_approve"`). All other Antigravity events (`SessionStart`, `PreInvocation`, `PostInvocation`, `PostToolUse`) emit `{}\n`.

## Claude Code status line

The optional status line bridge is installed separately from Claude lifecycle hooks. Settings offers a preview before writing Claude's settings file. The CLI equivalents are `lmux-hook statusline-status`, `lmux-hook statusline-install`, and `lmux-hook statusline-uninstall`. Install and uninstall accept `--settings <path>` and `--dry-run`.

The bridge preserves the configured status line command's stdin and output while sending a bounded telemetry envelope to lmux. The App accepts the envelope only for its authenticated Claude pane and current session binding.

## Subagent activity

`PaneAgent.subagentActivities` keeps active child records and a limited number of recent completions within the parent session. Activity can still be known when a start or end time is missing. Claude's `SubagentStop` reports `agent_transcript_path` separately from the parent transcript. Usage is optional and can be recorded for the matching child after reading its attributable transcript.

## Usage limits and terminal status

`PaneAgent.resumeFromUsageLimit(on:)` lets the App apply the main-agent hook rules for ending a usage-limit wait while OSC controls ordinary pane state. It clears the limit without changing the visible agent state or emitting a notification.

When an OSC completion is waiting, the App preserves the background pause while handling a recoverable rate-limit failure. The usage-limit deadline can also clear the limit without announcing completion, leaving the App to publish the accepted result once its other conditions are met.
