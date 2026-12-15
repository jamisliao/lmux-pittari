#!/bin/bash
# End-to-end message actions on the real Claude Code binary, offline: ✎ edit & resend, × remove,
# ⌘Z undo send (all through Claude Code's own rewind menu, in the running claude), Copy original.
# Headless: no window on screen, no focus change.
#
# Nothing outside a temp dir is read or written: claude runs with its own HOME and
# CLAUDE_CONFIG_DIR in the temp dir (onboarding done, the fake API key approved, the scratch dir
# trusted, with a personal hook and lmux's session-scoped settings), and talks to a local stand-in for the Anthropic API
# (scripts/claude-api-mock.py), which logs every request, so the run can check what Claude really
# sent after a rewind. No login, no network, no cost.
#
#   App/scripts/e2etest.sh            (LMUX_E2E_DUMP=1 prints the screens;
#                                      --bench: rewind timings instead, see RewindBench.swift;
#                                      --hover: hover band / pill / × per turn, see E2EHover.swift;
#                                      --running: ✎ / × on the turn Claude is still on, see E2ERunning.swift;
#                                      --working-indicator / --native-working-indicator:
#                                          Claude shell and approval state with fallback / OSC enabled;
#                                      --session-hooks: scoped settings, migrated hooks and sidebar state;
#                                      LMUX_E2E_THEME=light: Claude's light theme;
#                                      LMUX_E2E_CLAUDE=/path/to/claude picks the binary)
set -euo pipefail
APP_DIR="$(cd "$(dirname "$0")/.." && pwd)"
export DEVELOPER_DIR="${DEVELOPER_DIR:-$(xcode-select -p)}"
source "$APP_DIR/scripts/swift-sdk.sh"
cd "$APP_DIR"
if [ "$#" -eq 0 ]; then
  "$APP_DIR/scripts/e2etest.sh" --session-hooks
  "$APP_DIR/scripts/e2etest.sh" --command-dock
fi

# The claude binary itself (a version manager's shim would need the real HOME).
CLAUDE_BIN="${LMUX_E2E_CLAUDE:-}"
if [ -z "$CLAUDE_BIN" ]; then
  CLAUDE_BIN="$( (asdf which claude 2>/dev/null) || command -v claude || true)"
fi
[ -n "$CLAUDE_BIN" ] || { echo "FAIL  [e2e] claude not found (set LMUX_E2E_CLAUDE)"; exit 1; }
CLAUDE_BIN="$(python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$CLAUDE_BIN")"
echo "      claude: $CLAUDE_BIN ($("$CLAUDE_BIN" --version 2>/dev/null | head -1))"

swift build --product lmux-apptest >/dev/null
(cd ../Core && swift build --product lmux-hook >/dev/null)
BIN="$(swift build --show-bin-path)"

cleanup() {
  pkill -f "$T/bin/lmux-apptest" 2>/dev/null || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    pgrep -f -- "$T/real/claude .*--model claude-e2e-mock" >/dev/null 2>&1 || break
    pkill -f -- "$T/real/claude .*--model claude-e2e-mock" 2>/dev/null || true
    sleep 0.5
  done
  if [ -n "${API_PID:-}" ]; then
    kill "$API_PID" 2>/dev/null || true
    wait "$API_PID" 2>/dev/null || true
  fi
  # Claude Code keeps per-project scratch under /private/tmp/claude-<uid>/<cwd as a name>: only this run's.
  local token
  token="$(basename "$T")"
  case "$token" in
    lmux-e2e.??????)
      for d in "/private/tmp/claude-$(id -u)"/*"${token//./-}"*; do
        [ -d "$d" ] && rm -rf "$d"
      done ;;
  esac
  rm -rf "$T"
}

# Short temp path: Unix socket paths are limited to ~104 bytes.
T="$(mktemp -d /tmp/lmux-e2e.XXXXXX)"
API_PID=
trap cleanup EXIT
T_PHYSICAL="$(cd "$T" && pwd -P)"
T="$T_PHYSICAL"
mkdir -p "$T/tmp" "$T/bin" "$T/real" "$T/state" "$T/home/.claude" "$T/work" "$T/argv"
WORK="$T/work"
CFG="$T/home/.claude"
cp "$(cd ../Core && swift build --show-bin-path)/lmux-hook" "$T/bin/lmux-hook"
python3 - "$CFG/settings.json" "$T" "${1:-}" <<'PY'
import json, shlex, sys
path, root, mode = sys.argv[1:]
personal = "echo personal >> " + shlex.quote(root + "/personal.log")
legacy = "echo legacy >> " + shlex.quote(root + "/legacy.log") + " # lmux-managed"
commands = [{"type": "command", "command": personal}]
if mode == "--session-hooks":
    commands.append({"type": "command", "command": legacy})
with open(path, "w") as out:
    settings = {"hooks": {"SessionStart": [{"hooks": commands}]}}
    if mode in ("--running", "--working-indicator", "--native-working-indicator"):
        settings["permissions"] = {"ask": ["Bash(sleep 4)"]}
    if mode in ("--running", "--working-indicator"):
        settings["env"] = {"CLAUDE_CODE_DISABLE_TERMINAL_TITLE": "1"}
    json.dump(settings, out)
PY
env HOME="$T/home" ZDOTDIR="$T/home" SHELL=/bin/zsh LMUX_STATE_DIR="$T/state" \
  "$T/bin/lmux-hook" install --settings "$CFG/settings.json" >/dev/null

PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
KEY="sk-ant-api03-lmux-e2e-$(python3 -c 'import secrets; print(secrets.token_hex(24))')"
python3 - "$CFG/.claude.json" "$KEY" "$WORK" <<'PY'
import json, os, sys
path, key, work = sys.argv[1:4]
json.dump({"hasCompletedOnboarding": True, "theme": os.environ.get("LMUX_E2E_THEME", "dark"),
           "customApiKeyResponses": {"approved": [key[-20:]], "rejected": []},
           "projects": {work: {"hasTrustDialogAccepted": True, "hasCompletedProjectOnboarding": True}}},
          open(path, "w"))
PY
ln -s "$CLAUDE_BIN" "$T/real/claude"
# The pane resolves the isolated Claude binary with the temp HOME / config and mock API.
cat > "$T/bin/claude" <<SH
#!/bin/sh
export HOME='$T/home' CLAUDE_CONFIG_DIR='$CFG' ANTHROPIC_API_KEY='$KEY' ANTHROPIC_BASE_URL='http://127.0.0.1:$PORT'
export CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1 DISABLE_AUTOUPDATER=1 DISABLE_TELEMETRY=1 TMPDIR='$T/tmp'
if [ -n "\${LMUX_E2E_CAPTURE_ARGS:-}" ]; then
  printf '%s\n' "\$@" > '$T/argv/'"\${LMUX_PANE_ID:-external}.\$\$"
fi
exec '$T/real/claude' "\$@"
SH
chmod +x "$T/bin/claude"

python3 "$APP_DIR/scripts/claude-api-mock.py" "$PORT" "$T/api.log" >/dev/null 2>"$T/api.err" &
API_PID=$!

# Running this from inside a Claude Code session must not leak its child-session markers
# (they turn off transcript saving in the Claude we start).
for v in $(env | grep -o '^CLAUDE[A-Z_]*=' | tr -d '=' | grep -v '^CLAUDE_CONFIG_DIR$'); do unset "$v"; done
export TMPDIR="$T/tmp"
export LMUX_HEADLESS=1 LMUX_STATE_DIR="$T/state" LMUX_BIN_DIR="$T/bin"
export LMUX_FONTS_DIR="$APP_DIR/Resources/Fonts" LMUX_CLAUDE_PROJECTS="$CFG/projects"
export LMUX_E2E_CWD="$WORK" LMUX_E2E_API_LOG="$T/api.log" LMUX_E2E_CLAUDE_CMD=claude
export LMUX_E2E_FIXTURE="$T"
# Plain zsh (no rc files, so no history), from an isolated environment (temp ZDOTDIR / HISTFILE).
source "$APP_DIR/scripts/isolated-shell.sh"
lmux_isolated_shell "$T/shell"
printf '\nsource %q\n' "$T/home/.zshrc" >> "$T/shell/zdot/.zshrc"
if [ -d "$APP_DIR/build/lmux.app/Contents/Resources/ghostty" ]; then
  export GHOSTTY_RESOURCES_DIR="$APP_DIR/build/lmux.app/Contents/Resources/ghostty"
fi
# Restored and forked panes also run against the isolated config and mock API.
export CLAUDE_CONFIG_DIR="$CFG" ANTHROPIC_API_KEY="$KEY" ANTHROPIC_BASE_URL="http://127.0.0.1:$PORT"
export CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1 DISABLE_AUTOUPDATER=1 DISABLE_TELEMETRY=1
MODE=--e2e
[ "${1:-}" = "--bench" ] && MODE=--e2e-bench
[ "${1:-}" = "--hover" ] && MODE=--e2e-hover
[ "${1:-}" = "--running" ] && MODE=--e2e-running
[ "${1:-}" = "--working-indicator" ] && MODE=--e2e-working-indicator
[ "${1:-}" = "--native-working-indicator" ] && MODE=--e2e-native-working-indicator
[ "${1:-}" = "--command-dock-transport" ] && MODE=--command-dock-transport
[ "${1:-}" = "--command-dock" ] && MODE=--command-dock
if [ "$#" -gt 0 ] && [ "$1" = "--session-hooks" ]; then
  MODE=--newuser
  export LMUX_APPTEST_SESSION_HOOKS=real-claude
  export LMUX_E2E_CAPTURE_ARGS=1
  export LMUX_APPTEST_HOOKS_HOME="$T/hooks-home" LMUX_IGNORE_GHOSTTY_CONFIG=1 LMUX_CONFIG_FILE="$T/lmux-config"
  mkdir -p "$LMUX_APPTEST_HOOKS_HOME/Library/Application Support/lmux/claude-shell-pristine" "$T/state/hooks-pristine"
  cp "$T/home/.zshrc" "$LMUX_APPTEST_HOOKS_HOME/.zshrc"
  printf '%s\n' 'command = /bin/zsh' > "$LMUX_CONFIG_FILE"
fi
ln -s "$BIN/lmux-apptest" "$T/bin/lmux-apptest"
"$T/bin/lmux-apptest" "$MODE" 2>/dev/null | grep -v '^\(info\|debug\|warning\)(' | tee "$T/out.txt"
exit "${PIPESTATUS[0]}"
