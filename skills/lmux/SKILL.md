---
name: lmux
description: Drive the lmux terminal from inside it - open a workspace running another agent (Codex, Claude Code, any CLI), wait for it to finish or need the user, read/control this workspace's right Inspector terminal, and read its result. Use when running in an lmux pane ($LMUX_PANE_ID is set) and the user asks to hand work to another agent, run something in a new workspace, wait for another pane, or inspect/control the right Inspector terminal.
---

# lmux

You're in an lmux pane when `$LMUX_PANE_ID` is set; the `lmux` command is on `PATH`. Full
reference: https://github.com/jamisliao/lmux-pittari/blob/main/docs/agents.md

## Commands

- `lmux new-workspace --background --cwd DIR --cmd "CMD"` opens a workspace running CMD without
  switching the user's screen to it, prints `workspace <id> pane <id>`. Always pass `--background`. Put the other agent's whole task in CMD
  (`codex 'Review …'`, `claude 'Fix …'`): from inside a pane, `lmux send` only types into your
  own pane.
- `lmux list --json`: every pane's `id`, `state` (`idle`, `running`, `needs input`, `done`,
  `failed`), `agent` (`claude`, `codex`, another agent's name or `""`), `session`, `cwd`,
  `title`, `workspaceTitle`.
- `lmux wait ID [--until done|needs-you|idle|any] [--timeout SECS] [--json]` blocks until the pane
  (or workspace) gets there. Default: until it's not running. Prints the state, then the reply
  of a done turn or the row's detail; `--json` adds `reply` (the last reply, when the agent's
  hooks gave it), `agent`, `session`. Exit 0 got there, 1 timeout, 2 target gone, 3 error.
- `lmux notify "TEXT"` notifies the user from your pane.
- `lmux ask --spec PATH|- [--timeout SECS] [--pane ID] [--lenient]` presents a native multi-question
  form (with zero-token session context) in the pane's right Inspector and waits for the user's
  JSON answer on stdout (`status: "submitted" | "cancelled" | "pending" | "lost"`). Use `PATH` or `-`
  for stdin. Strict mode validates `intro` (>= 25 chars), `header`, `detail` (>= 20 chars when options
  are present), and at least 1 question (pass `--lenient` for short/quick prompts). You can attach
  workspace file references (`refs`: path + line range), `gitDiff` paths, or `mermaid` strings (shown
  as collapsible copyable code cards without overwriting the user's live preview).
- `lmux ask --wait SESSION_ID [--timeout SECS]` resumes waiting on a `pending` ask session from the
  same authorized pane after a timeout.
- `lmux inspector status [--json]` checks your workspace's right Inspector terminal (`open`,
  `visible`, foreground `running` process, `passwordInput`).
- `lmux inspector open [--background] [--json]` launches your workspace's right Inspector terminal and
  reveals it (unless `--background`) without stealing keyboard focus.
- `lmux inspector read [--lines N | --viewport | --all] [--json]` reads clean plain-text output
  from your workspace's right Inspector terminal (default: last 100 rows; `--lines` and `--all` are
  silently capped to the trailing 10,000 rows and 1 MiB UTF-8; blocked during password prompts).
- `lmux inspector send [--background] [--no-open] TEXT` sends text or keys (`\n`, `\r`, `\x03` for
  Ctrl-C, `\x04` for Ctrl-D, `\x1a` for Ctrl-Z, `\x1b` for Esc) to your workspace's right Inspector
  terminal. Auto-opens and reveals it without stealing focus unless `--no-open` / `--background` is
  set. Scoped strictly to your own workspace.

## Hand a task to another agent

```sh
out=$(lmux new-workspace --background --cwd "$PWD" --cmd "codex 'Review the uncommitted changes. Write your findings to .review.md.'")
pane=${out##* }
lmux wait "$pane" --until done --timeout 1800 && cat .review.md
```

- Ask the other agent to write its result to a file: its last reply can be cut short or missing.
- If `lmux wait "$pane"` returns `needs input`, the other agent is waiting for an approval or an
  answer. Tell the user which workspace needs them; don't try to answer it yourself.
- Always pass `--timeout`: a wait whose target never changes state never ends. Say what happened
  on exit 1 or 2 instead of retrying blindly.
- Don't close or type into panes you didn't open.
