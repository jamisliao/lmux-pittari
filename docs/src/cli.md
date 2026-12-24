# The lmux CLI

lmux, a macOS terminal for Claude Code and Codex, ships a small command line tool, `lmux`, for scripts and agents. It's on the `PATH` in every lmux pane; the Homebrew cask also links it for other terminals ([Install](install.md)). It talks to the running lmux app over a local socket.

## `lmux list`

Lists workspaces and their terminal panes: ids, titles, folders, each pane's agent state (`idle`, `running`, `needs input`, `done`, `failed`) and agent (`claude`, `codex`, or [another agent's name](any-agent.md)). `--json` also has each pane's `session` and `workspaceTitle`. The selected workspace is marked with `*`. Each terminal tab is listed as its own pane, with its position (`tab 2/3`) and `*` on the visible one (preview tabs are omitted). In JSON: `tab`, `tabs` and `tabShown`. A worker tab also has `spawnedBy`, the id of the tab that opened it.

```sh
lmux list
lmux list --json   # the same, as JSON
```

## `lmux send`

Types text into a terminal pane (targeting a preview tab fails with `not a terminal`). `\n` presses Return (`\t` and `\\` work too).

```sh
lmux send "npm test\n"            # into this pane
lmux send --pane <id> "y\n"       # into a pane by id (lmux list shows them)
```

Without `--pane`, it's the pane it runs in (`$LMUX_PANE_ID`). From inside a pane, `send` may only target that same pane and the worker tabs it opened, so an agent can't type into the wrong one by mistake. To lift that:

```sh
defaults write dev.lmux.app allowCrossPaneSend -bool true
```

If the text starts with a dash, put `--` before it: nothing after that is read as an option. A `--` later in the text is sent as it is. `send` is refused while the target asks for a password or Secure Keyboard Entry is on.

## `lmux new-workspace`

Opens a workspace and prints its id and its pane's id.

```sh
lmux new-workspace                         # in your home folder (or Ghostty's working-directory)
lmux new-workspace --cwd ~/code/app        # in that folder
lmux new-workspace --cwd . --cmd "claude"  # and run a command in it
lmux new-workspace --background --cmd "codex"  # without switching to it
```

## `lmux new-tab`

Opens a tab and prints the workspace id and the new tab's id.

```sh
lmux new-tab                                  # after this tab, or in the focused pane from outside lmux
lmux new-tab --pane <id> --cmd "npm test"     # in that pane, running a command
lmux new-tab --background --cwd ~/api --title "fix login" --cmd "claude" --json
```

- `--background`: behind the current tab. Your screen and keyboard focus stay where they are.
- `--cwd`: its directory (default: the tab it opens next to). `--title`: a fixed name; lmux shows and returns at most 48 characters of it.
- `--json`: `workspace`, `pane`, `title`, `cwd` and, for a worker tab, `spawnedBy`.

A tab opened from inside another tab of the same workspace is that tab's **worker tab**, marked with a small arrow. The tab that opened it can `read`, `send` to and `close` it; it can't do the same back, open tabs or workspaces, or use the Inspector terminal. One tab can have 16. The link ends when the parent closes or either one moves to another workspace, and isn't kept across a restart.

## `lmux read`

Prints a terminal tab's text: its own (the default inside lmux) or a worker tab's.

```sh
lmux read --pane <id>              # the last 100 lines
lmux read --pane <id> --lines 500  # or --viewport (the visible screen), --all
```

At most 10,000 lines and 1 MiB. `--json` gives `pane`, `workspace`, `title`, `state`, `agent`, `session`, `running` (the foreground program) and `text`. Refused while the tab asks for a password or Secure Keyboard Entry is on. From inside a pane it reads that pane and the worker tabs it opened, or every tab with `allowCrossPaneSend` on.

## `lmux close`

Closes a worker tab and prints its final state. It always needs an id. From inside a pane it closes only the worker tabs that pane opened, whatever `allowCrossPaneSend` says.

```sh
lmux close <id> --json     # closed, pane, workspace, title, agent, session, state
```

- Refused, unless you add `--force`: a tab on screen in its pane, one whose agent is working, waiting for you or failed, or one with a program running. An agent that finished its turn and still sits at its prompt closes without it. So does a zsh or fish back at its prompt; lmux can't tell with macOS's own bash, which needs `--force`.
- Always refused: the calling tab, a pinned tab, a preview tab, a tab lmux is rewinding, the last tab of a workspace.

## `lmux notify`

Posts a notification, attributed to the pane it runs in. At most one per pane every 5 seconds; a burst becomes one, with the latest text.

```sh
lmux notify --title "Build" "done in 42 s"
```

## `lmux wait`

Blocks until a pane's agent (or a workspace, as its row shows it) gets somewhere, then prints its state and, for a done turn, its last reply (otherwise what the row says: the question asked, the error).

```sh
lmux wait <id>                          # until it's no longer running
lmux wait <id> --until done --timeout 1800 --json
```

- `--until`: `done` (done or failed), `needs-you`, `idle`, or `any` (the next change). By default, anything but running.
- Only a state reached after the last input lmux typed there with a Return (`lmux send "…\n"`, `new-workspace --cmd`, `new-tab --cmd`) counts, so `send` then `wait` never returns the previous turn. If that input starts nothing, the state never changes: always pass `--timeout`.
- `--json` gives `state`, `pane`, `workspace`, `title`, `agent`, `session`, `reply`, `detail` and, for a worker tab, `spawnedBy`.
- Exit 0 when it got there, 1 on timeout, 2 when the pane or workspace is gone (or lmux quit), 3 on other errors (lmux not running or not answering too).
- The CLI just waits on lmux's socket: nothing polls, in the CLI or in the app.

An agent starting another one: `lmux new-workspace --background --cwd . --cmd "codex 'Review the diff. Write your findings to .review.md.'"`, then `lmux wait <pane> --until done --timeout 1800 && cat .review.md`. `--background` adds the workspace's row without switching your screen to it. [Worked example](https://github.com/sooftware/lmux/blob/main/docs/agents.md#worked-example-claude-asks-codex-for-a-review).

## From outside lmux

From another terminal, Raycast or Hammerspoon, `lmux list` and `lmux notify` just work. `lmux send`, `lmux read`, `lmux close`, `lmux new-workspace --cmd` and `lmux new-tab --cmd` read or type into a shell, so they're refused from outside lmux unless you turn on **Settings → General → Allow other apps to send input to lmux** (the same as `defaults write dev.lmux.app allowExternalSend -bool true`). Leave it off unless you need it.

Outside lmux the CLI finds the app's socket in `~/Library/Application Support/lmux/control.sock` (or `$LMUX_CONTROL_SOCKET`). It only talks to lmux running as the same user. To drive another lmux from inside a pane, unset `LMUX_PANE_ID`, `LMUX_PANE_NONCE` and `LMUX_PANE_TOKEN` first: with a token that lmux doesn't know, only `list`, `wait`, `activate` and `notify` work.

These rules guard against mistakes, like an agent typing into the wrong pane. They aren't a security boundary.
