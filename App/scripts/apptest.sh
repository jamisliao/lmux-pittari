#!/bin/bash
# Headless app harness: workspaces, splits, focus-by-click, hooks -> sidebar ->
# notify decision, CLI, hooks installer, persistence round trip. No window is
# shown, no focus is taken, no system notification is posted, and nothing
# outside a temp dir is written (state dir, sockets, settings.json and shell rc files are temp).
#
#   App/scripts/apptest.sh                  run the checks (panes that run a shell get an isolated zsh:
#                                           temp ZDOTDIR / HISTFILE, see isolated-shell.sh)
#   App/scripts/apptest.sh --quick          only the main pass (no restore / 50MB transcript / latency runs)
#   App/scripts/apptest.sh --inspector-terminal [CASE ...]   all Inspector cases, or the named subset
#   App/scripts/apptest.sh --session-command-dock [CASE ...] all Session Command Dock cases, or the named subset
#   App/scripts/apptest.sh --workspace-digest  only the workspace digest suite
#   App/scripts/apptest.sh --inspector-redaction  only the inspector read redaction suite
#   App/scripts/apptest.sh --rewind         only ✎ × ⌘Z on the fake rewind menu (part of the main pass too)
#   App/scripts/apptest.sh --preview        only the preview suite (preview-check, preview-webkit-check, --preview, --preview-restore)
#   App/scripts/apptest.sh --sidebar-tabs   only the sidebar tab tree suite (--sidebar-tabs, --sidebar-tabs-restore)
#   App/scripts/apptest.sh --worker-tabs    only the worker tab suite
#   App/scripts/apptest.sh --agents         only the OSC 7501 agent status, wait and list suite
#   App/scripts/apptest.sh --agy            only the Antigravity hooks and restore suite
#   App/scripts/apptest.sh --agy-native     real Antigravity CLI with a local Gemini mock
#   App/scripts/apptest.sh --codex          only the Codex hooks and restore suite
#   App/scripts/apptest.sh --esc-idle       Esc / Ctrl+C interruption and subsequent idle cost
#   App/scripts/apptest.sh --session-hooks  only the Claude session settings startup tests
#   App/scripts/apptest.sh --history-isolation  real pane with a disposable home
#   App/scripts/apptest.sh --gpu-idle       GPU release/rebuild checks with memory diagnostics on failure
#   App/scripts/apptest.sh --gpu-idle-control  same GPU setup, with no redraws in the sampling phase
#   App/scripts/apptest.sh --parity         only the Ghostty scrollbar and link parity suite
#   App/scripts/apptest.sh --screenshots D  also write D/p1-dark.png and D/p1-light.png
#   App/scripts/apptest.sh --real-window [SHOTS_DIR]
#                                           CI ONLY (refuses unless GITHUB_ACTIONS=true): a VISIBLE window
#                                           driven by real CGEvents (window drag, traffic lights, titlebar
#                                           buttons, clicks after every overlay, 200 randomized steps)
set -euo pipefail
if [ "${1:-}" = "--real-window" ] && [ "${GITHUB_ACTIONS:-}" != "true" ]; then
  echo "apptest.sh --real-window shows a window and moves the pointer: GitHub Actions only (GITHUB_ACTIONS=true)" >&2
  exit 2
fi
APP_DIR="$(cd "$(dirname "$0")/.." && pwd)"
if [ "${1:-}" = "--agy-native" ]; then
  AGY_BIN="$(command -v agy)" || { echo "FAIL  [agy-native] agy is required"; exit 1; }
fi
export DEVELOPER_DIR="${DEVELOPER_DIR:-$(xcode-select -p)}"
source "$APP_DIR/scripts/swift-sdk.sh"
cd "$APP_DIR"
swift build --product lmux-apptest >/dev/null
swift build --product lmux-cli >/dev/null
(cd ../Core && swift build --product lmux-hook >/dev/null)
BIN="$(swift build --show-bin-path)"

# Short temp path: Unix socket paths are limited to ~104 bytes.
T="$(mktemp -d /tmp/lmux-apptest.XXXXXX)"
# #14: a run ended with exit 1 and no FAIL line. Name whatever fails: a command that trips set -e,
# a failed cleanup, and the status the script really exits with. (Not under set +e, where a
# non-zero wait is expected.)
trap 'rc=$? ln=$LINENO cmd=$BASH_COMMAND; [[ $- == *e* ]] && echo "FAIL  [harness] apptest.sh line $ln: \"$cmd\" exited $rc"' ERR
cleanup_apptest() {
  local st=$? pid
  # Closing the PTY sends SIGHUP. The CLI can still be saving its profile.
  if [ -s "$T/agy.pid" ]; then
    pid="$(cat "$T/agy.pid")"
    if [[ "$pid" =~ ^[1-9][0-9]*$ ]]; then
      for _ in {1..100}; do
        kill -0 "$pid" 2>/dev/null || break
        sleep 0.1
      done
      if kill -0 "$pid" 2>/dev/null; then
        echo "FAIL  [harness] agy $pid did not exit, preserved $T"
        [ "$st" != 0 ] || st=1
        exit "$st"
      fi
      echo "PASS  [harness] agy exited before profile cleanup"
    fi
  fi
  rm -rf "$T" || {
    echo "FAIL  [harness] cleanup: rm -rf $T exited $?"
    [ "$st" != 0 ] || st=1
  }
  [ "$st" = 0 ] || echo "INFO  [harness] apptest.sh exits $st"
  exit "$st"
}
trap cleanup_apptest EXIT
mkdir -p "$T/bin" "$T/sink" "$T/state" "$T/tmp" "$T/home"
# Child processes use a private home. Watch its default zsh history path for
# fallbacks so concurrent interactive shells cannot contaminate this assertion.
source "$APP_DIR/scripts/isolated-shell.sh"
LMUX_HOOK_BIN="$(cd ../Core && swift build --show-bin-path)/lmux-hook"
export HOME="$T/home" CFFIXED_USER_HOME="$T/home"
HIST0="$(history_stamp)"
lmux_isolated_shell "$T/shell" "$HOME"
# The harness's own temp files (pasted images, diffs, config snippets) go in the run dir.
ORIG_TMP="${TMPDIR:-/tmp}"
before_tmp="$(ls -d "$ORIG_TMP"/lmux-* 2>/dev/null | sort || true)"
export TMPDIR="$T/tmp"
leftovers() {
  # No lmux-* temp dir from this run may be left behind in the real temp dir.
  local after new
  after="$(ls -d "$ORIG_TMP"/lmux-* 2>/dev/null | sort || true)"
  new="$(comm -13 <(echo "$before_tmp") <(echo "$after") | grep -v '^$' || true)"
  if [ -n "$new" ]; then echo "FAIL  [hygiene] temp dirs left behind: $new"; return 1; fi
  echo "PASS  [hygiene] no temp dirs left behind in $ORIG_TMP"
}
# Every window of this run's processes stays off every display, and none of them is a regular
# (Dock / ⌘Tab) app: the window server is polled every 50 ms for the whole run (window-watch.swift).
WATCH_BIN="$APP_DIR/.build/window-watch"
if [ ! -x "$WATCH_BIN" ] || [ "$APP_DIR/scripts/window-watch.swift" -nt "$WATCH_BIN" ]; then
  xcrun swiftc -O "$APP_DIR/scripts/window-watch.swift" -o "$WATCH_BIN"
fi
if [ "${1:-}" != "--real-window" ]; then
  "$WATCH_BIN" $$ "$T/watch.out" "$T/watch.stop" &
  WATCH=$!
fi
windows_unseen() {
  touch "$T/watch.stop"; wait "$WATCH" 2>/dev/null || true
  if [ -s "$T/watch.out" ]; then
    echo "FAIL  [hygiene] a test window reached a display or a test process was a regular app:"; sed 's/^/      /' "$T/watch.out"
    return 1
  fi
  echo "PASS  [hygiene] no window of this run on any display, no test process in the Dock / ⌘Tab (polled every 50 ms)"
}
history_unchanged() {
  # A child that falls back to default zsh history writes inside the fixture home.
  local now; now="$(history_stamp)"
  if [ "$now" != "$HIST0" ]; then echo "FAIL  [hygiene] fixture ~/.zsh_history changed during the run ($HIST0 -> $now)"; return 1; fi
  echo "PASS  [hygiene] fixture ~/.zsh_history untouched (size/mtime $now)"
}
cp "$BIN/lmux-cli" "$T/bin/lmux"
cp "$LMUX_HOOK_BIN" "$T/bin/lmux-hook"
cat > "$T/sink.sh" <<'SINK'
#!/bin/sh
# Pane stand-in: raw pty, everything the terminal writes lands in a file named by LMUX_PANE_ID.
stty raw echo
: > "$LMUX_SINK_DIR/$LMUX_PANE_ID.bin"
env > "$LMUX_SINK_DIR/$LMUX_PANE_ID.env"
touch "$LMUX_SINK_DIR/$LMUX_PANE_ID.ready"
exec /bin/cat > "$LMUX_SINK_DIR/$LMUX_PANE_ID.bin"
SINK
chmod +x "$T/sink.sh"

export LMUX_HEADLESS=1 LMUX_STATE_DIR="$T/state" LMUX_BIN_DIR="$T/bin" LMUX_SINK_DIR="$T/sink"
unset LMUX_PLUGIN_DIR
export LMUX_FONTS_DIR="$APP_DIR/Resources/Fonts" LMUX_SCRIPTS_DIR="$APP_DIR/scripts"
export CLAUDE_CONFIG_DIR="$T/claude"   # never the real ~/.claude
# The headless and RealWindow hook installers receive a dedicated home fixture.
export LMUX_APPTEST_HOOKS_HOME="$T/hooks-home"
mkdir "$LMUX_APPTEST_HOOKS_HOME"
if [ "$(cd "$LMUX_APPTEST_HOOKS_HOME" && pwd -P)" != "$(cd "$T" && pwd -P)/hooks-home" ]; then
  echo "FAIL  [harness] Claude hooks home is outside this run's temp directory" >&2
  exit 1
fi
printf '%s\n' '# apptest shell startup fixture' > "$LMUX_APPTEST_HOOKS_HOME/.zshrc"
export CODEX_HOME="$T/codex" LMUX_CODEX_HOME="$T/codex"   # never the real ~/.codex
export LMUX_AGY_HOOKS_PATH="$T/agy-hooks.json"        # never the real ~/.gemini/config/hooks.json
export LMUX_CONFIG_FILE="$T/lmux-config"   # never the real ~/.config/lmux/config
export LMUX_CMUX_HOME="$T/no-cmux"         # cmux import reads only fixtures, never the real cmux
export LMUX_ALLOW_EXTERNAL_SEND=1          # the harness drives panes with `lmux send` from outside (security.swift turns it off)
RES="$APP_DIR/build/test-resources/ghostty"
mkdir -p "$RES/themes" && cp "$APP_DIR/Resources/themes/"* "$RES/themes/"
export GHOSTTY_RESOURCES_DIR="$RES"

filter() { grep -v '^\(info\|debug\|warning\)(' || true; }
status=0
# A phase that exits non-zero fails the run; say which, since it may have printed no FAIL line.
phase_failed() { echo "FAIL  [harness] the phase on apptest.sh line ${BASH_LINENO[0]} exited $1"; status=1; }

run_history_isolation() {
  local fixture="$T/history-isolation"
  mkdir -p "$fixture/home"
  printf '%s\n' 'existing history entry' > "$fixture/original"
  cp "$fixture/original" "$fixture/home/.zsh_history"
  cat > "$fixture/home/.zshrc" <<'ZSH'
HISTFILE="$HOME/.zsh_history"
HISTSIZE=2000
SAVEHIST=1000
printf '%s\n' 'home startup file read' >> "$HISTFILE"
PROMPT='%~ %# '
ZSH
  (
    lmux_isolated_shell "$fixture/shell" "$fixture/home"
    LMUX_STATE_DIR="$fixture/state" LMUX_IGNORE_GHOSTTY_CONFIG=1 \
      LMUX_HISTORY_FIXTURE_HOME="$fixture/home" "$BIN/lmux-apptest" --history-isolation | filter
  ) || phase_failed $?
  if cmp -s "$fixture/original" "$fixture/home/.zsh_history"; then
    echo "PASS  [history isolation] the disposable home's history stayed unchanged"
  else
    echo "FAIL  [history isolation] the disposable home's history changed"
    status=1
  fi
}

run_gpu_idle() {
  mkdir -p "$T/gpuidle"
  LMUX_STATE_DIR="$T/gpuidle" LMUX_IGNORE_GHOSTTY_CONFIG=1 LMUX_CONFIG_FILE="$T/gpuidle/lmux-config" \
    "$BIN/lmux-apptest" "$1" 2>/dev/null | filter || phase_failed $?
}

run_esc_idle() {
  mkdir -p "$T/escidle"
  LMUX_STATE_DIR="$T/escidle" LMUX_PANE_COMMAND="$T/sink.sh" \
    "$BIN/lmux-apptest" --esc-idle 2>/dev/null | filter || phase_failed $?
}

case "${1:-}" in
  --history-isolation|--esc-idle|--gpu-idle|--gpu-idle-control)
    if [ "$1" = "--history-isolation" ]; then
      run_history_isolation
    elif [ "$1" = "--esc-idle" ]; then
      run_esc_idle
    else
      run_gpu_idle "$1"
    fi
    leftovers || status=1
    history_unchanged || status=1
    windows_unseen || status=1
    exit $status
    ;;
esac

if [ "${1:-}" = "--real-window" ]; then
  unset LMUX_HEADLESS
  [ -n "${2:-}" ] && export LMUX_SHOTS_DIR="$2"
  LMUX_CONFIG_FILE="$T/state/lmux-config" LMUX_PANE_COMMAND="$T/sink.sh" \
    "$BIN/lmux-apptest" --real-window 2>/dev/null | filter || phase_failed $?
  exit $status
fi
if [ "${1:-}" = "--rewind" ]; then
  LMUX_PANE_COMMAND="$T/sink.sh" "$BIN/lmux-apptest" --rewind 2>/dev/null | filter || phase_failed $?
  exit $status
fi
run_preview_suite() {
  local swift_ui="$APP_DIR/Sources/LmuxUI"
  mkdir -p "$T/preview"
  # Keep Homebrew's GNU libtool out of PATH while invoking Apple swiftc.
  if PATH="/usr/bin:$PATH" xcrun swiftc -parse-as-library -o "$T/bin/preview-check" \
      "$swift_ui/PreviewTarget.swift" "$swift_ui/MarkdownHTML.swift" \
      "$APP_DIR/scripts/preview-check.swift"; then
    "$T/bin/preview-check" | filter || { echo "FAIL  [preview] preview-check.swift"; status=1; }
  else
    echo "FAIL  [preview] swiftc preview-check.swift failed"; status=1
  fi
  if PATH="/usr/bin:$PATH" xcrun swiftc -parse-as-library -o "$T/bin/preview-webkit-check" \
      "$swift_ui/PreviewTarget.swift" "$swift_ui/MarkdownHTML.swift" \
      "$swift_ui/PreviewScheme.swift" "$swift_ui/PreviewWatcher.swift" "$swift_ui/MermaidPreviewRenderer.swift" \
      "$swift_ui/PreviewView.swift" "$swift_ui/PreviewViewNavigation.swift" \
      "$APP_DIR"/scripts/preview-webkit-check*.swift; then
    "$T/bin/preview-webkit-check" | filter || { echo "FAIL  [preview] preview-webkit-check.swift"; status=1; }
  else
    echo "FAIL  [preview] swiftc preview-webkit-check.swift failed"; status=1
  fi
  for phase in --preview --preview-restore; do
    LMUX_STATE_DIR="$T/preview" LMUX_PANE_COMMAND="$T/sink.sh" LMUX_IGNORE_GHOSTTY_CONFIG=1 LMUX_CONFIG_FILE="$T/preview/lmux-config" \
      "$BIN/lmux-apptest" $phase 2>/dev/null | filter || phase_failed $?
  done
}
if [ "${1:-}" = "--preview" ]; then
  run_preview_suite
  exit $status
fi
# Sidebar tab tree (beat: sidebar-tab-tree.feature): expand a workspace's tabs, then the relaunch.
run_sidebar_tabs_suite() {
  mkdir -p "$T/sidebar-tabs"
  for phase in --sidebar-tabs --sidebar-tabs-restore; do
    LMUX_STATE_DIR="$T/sidebar-tabs" LMUX_IGNORE_GHOSTTY_CONFIG=1 "$BIN/lmux-apptest" $phase 2>/dev/null | filter || phase_failed $?
  done
}
if [ "${1:-}" = "--sidebar-tabs" ]; then
  run_sidebar_tabs_suite
  exit $status
fi
# Real isolated zsh with Ghostty's shell integration: `lmux close` asks whether the shell is at its prompt.
run_worker_tabs_suite() {
  mkdir -p "$T/worker-tabs"
  LMUX_STATE_DIR="$T/worker-tabs" LMUX_IGNORE_GHOSTTY_CONFIG=1 \
    GHOSTTY_RESOURCES_DIR="$APP_DIR/../vendor/ghostty/zig-out/share/ghostty" \
    "$BIN/lmux-apptest" --worker-tabs 2>/dev/null | filter || phase_failed $?
}
if [ "${1:-}" = "--worker-tabs" ]; then
  run_worker_tabs_suite
  leftovers || status=1
  history_unchanged || status=1
  windows_unseen || status=1
  exit "$status"
fi
run_agents_suite() {
  mkdir -p "$T/agents"
  LMUX_STATE_DIR="$T/agents" LMUX_PANE_COMMAND="$T/sink.sh" "$BIN/lmux-apptest" --agents 2>/dev/null | filter || phase_failed $?
}
if [ "${1:-}" = "--agents" ]; then
  run_agents_suite
  leftovers || status=1
  history_unchanged || status=1
  windows_unseen || status=1
  exit $status
fi
if [ "${1:-}" = "--agy-native" ]; then
  mkdir -m 700 -p "$HOME/.gemini/antigravity-cli" "$T/agy-work"
  AGY_WORK="$(cd "$T/agy-work" && pwd -P)"
  python3 - "$HOME/.gemini/antigravity-cli/settings.json" <<'PY'
import json, sys
with open(sys.argv[1], "w") as settings:
    json.dump({"modelProvider": "gemini",
               "model": "gemini-3.1-pro-preview", "toolPermission": "request-review",
               "permissions": {"ask": ["command(*)"]}}, settings)
PY
  (
    python3 "$APP_DIR/scripts/agy-api-mock.py" "$T/agy-port" > "$T/agy-mock.log" 2>&1 &
    agy_mock_pid=$!
    trap 'kill "$agy_mock_pid" 2>/dev/null || true; wait "$agy_mock_pid" 2>/dev/null || true' EXIT
    for _ in {1..50}; do [ -s "$T/agy-port" ] && break; sleep 0.1; done
    [ -s "$T/agy-port" ] || exit 1
    # Set the disposable profile in the launcher so shell startup files cannot replace it.
    python3 - "$T/agy-launch" "$HOME" "$AGY_WORK" "$AGY_BIN" "$T/agy-port" <<'PY'
import shlex, sys
from pathlib import Path
launch, home, cwd, agy, port_file = sys.argv[1:]
url = "http://127.0.0.1:" + Path(port_file).read_text()
args = ["/usr/bin/env", "-i", "HOME=" + home, "CFFIXED_USER_HOME=" + home,
        "PATH=/usr/bin:/bin", "TMPDIR=" + str(Path(home).parent / "tmp"),
        "TERM=xterm-256color", "GEMINI_API_KEY=lmux-agy-test",
        "GOOGLE_GEMINI_BASE_URL=" + url, agy,
        "--settings", home + "/.gemini/antigravity-cli/settings.json", "--mode", "accept-edits"]
pid_file = shlex.quote(str(Path(launch).with_name("agy.pid")))
Path(launch).write_text("#!/bin/sh\nset -e\ncd " + shlex.quote(cwd)
                        + '\necho "$$" > ' + pid_file + "\nexec " + shlex.join(args) + "\n")
Path(launch).chmod(0o700)
PY
    export LMUX_AGY_E2E_BIN="$T/agy-launch" LMUX_AGY_E2E_CWD="$AGY_WORK" LMUX_IGNORE_GHOSTTY_CONFIG=1
    if ! "$BIN/lmux-apptest" --agy-native 2>/dev/null | filter; then
      cat "$T/agy-mock.log"
      exit 1
    fi
  ) || phase_failed $?
  leftovers || status=1
  history_unchanged || status=1
  windows_unseen || status=1
  exit $status
fi
run_agent_session_suite() {
  local agent="$1" phase
  mkdir -p "$T/$agent-state"
  for phase in "--$agent" "--$agent-restore"; do
    LMUX_STATE_DIR="$T/$agent-state" LMUX_PANE_COMMAND="$T/sink.sh" \
      "$BIN/lmux-apptest" "$phase" 2>/dev/null | filter || phase_failed $?
  done
}
if [ "${1:-}" = "--agy" ] || [ "${1:-}" = "--codex" ]; then
  run_agent_session_suite "${1#--}"
  leftovers || status=1
  history_unchanged || status=1
  windows_unseen || status=1
  exit $status
fi
run_session_hooks_suite() {
  local fixture="$T/session-hooks"
  local LMUX_IGNORE_GHOSTTY_CONFIG=1 LMUX_CONFIG_FILE="$fixture/lmux-config"
  export LMUX_IGNORE_GHOSTTY_CONFIG LMUX_CONFIG_FILE
  mkdir -p "$fixture/fakebin" "$fixture/outer" "$fixture/inner" "$fixture/blocked/claude-hooks.json"
  printf '%s\n' 'command = /bin/zsh' > "$LMUX_CONFIG_FILE"
  printf '%s\n' '{"hooks":{}}' > "$fixture/outer/claude-hooks.json"
  printf '%s\n' '{"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"/old/lmux-hook"}]}]}}' \
    > "$fixture/inner/claude-hooks.json"
  chmod 0644 "$fixture/inner/claude-hooks.json"
  touch "$fixture/blocked/claude-hooks.json/occupied"
  cat > "$fixture/fakebin/claude" <<'CLAUDE'
#!/bin/sh
if [ "${1:-}" = --settings ] && [ "${2##*/}" = claude-hooks-verification.json ]; then
  if [ "${3:-}" = legacy-only ]; then
    printf '%s\n' '{"hook_event_name":"SessionStart","session_id":"legacy-test"}' | "$LMUX_BIN_DIR/lmux-hook"
  else
    /usr/bin/python3 - "$2" <<'PY'
import json
import os
import subprocess
import sys
import time

with open(sys.argv[1]) as settings:
    command = json.load(settings)["hooks"]["SessionStart"][0]["hooks"][0]["command"]
subprocess.run(command, shell=True, check=True,
               input=b'{"hook_event_name":"SessionStart","session_id":"scoped-test"}')
for _ in range(50):
    if not os.path.exists(sys.argv[1]):
        break
    time.sleep(0.1)
PY
  fi
  exit $?
fi
printf '%s\n' "${LMUX_CLAUDE_SETTINGS:-}" "$@" > "$LMUX_APPTEST_SESSION_CAPTURE.pending"
mv "$LMUX_APPTEST_SESSION_CAPTURE.pending" "$LMUX_APPTEST_SESSION_CAPTURE"
CLAUDE
  chmod +x "$fixture/fakebin/claude"
  (
    lmux_isolated_shell "$fixture/shell"
    printf "PATH='%s':\$PATH\n" "$fixture/fakebin" >> "$fixture/shell/zdot/.zshrc"
    export LMUX_CLAUDE_SETTINGS="$fixture/outer/claude-hooks.json"
    export LMUX_APPTEST_SESSION_CAPTURE="$fixture/claude-argv"
    LMUX_STATE_DIR="$fixture/inner" LMUX_APPTEST_SESSION_HOOKS=startup "$BIN/lmux-apptest" --newuser
  ) 2>/dev/null | filter || phase_failed $?
  LMUX_STATE_DIR="$fixture/blocked" LMUX_APPTEST_SESSION_HOOKS=write-failure \
    LMUX_PANE_COMMAND="$fixture/shell/pane-shell" LMUX_APPTEST_SESSION_CAPTURE="$fixture/blocked-argv" \
    "$BIN/lmux-apptest" --newuser 2>/dev/null | filter || phase_failed $?
}
if [ "${1:-}" = "--session-hooks" ]; then
  run_session_hooks_suite
  leftovers || status=1
  history_unchanged || status=1
  windows_unseen || status=1
  exit $status
fi
run_liquid_glass_telemetry_suite() {
  mkdir -p "$T/liquid-glass-telemetry"
  LMUX_STATE_DIR="$T/liquid-glass-telemetry" LMUX_IGNORE_GHOSTTY_CONFIG=1 LMUX_PANE_COMMAND="$T/sink.sh" \
    "$BIN/lmux-apptest" --liquid-glass-telemetry 2>/dev/null | filter || status=1
}
run_statusline_suite() {
  mkdir -p "$T/statusline"
  LMUX_STATE_DIR="$T/statusline" LMUX_IGNORE_GHOSTTY_CONFIG=1 LMUX_PANE_COMMAND="$T/sink.sh" \
    "$BIN/lmux-apptest" --statusline 2>/dev/null | filter || status=1
}
run_liquid_glass_suite() {
  local swift_tokens="$APP_DIR/Sources/LmuxTokens"
  local swift_ui="$APP_DIR/Sources/LmuxUI"
  mkdir -p "$T/liquid-glass"
  if PATH="/usr/bin:$PATH" xcrun swiftc -parse-as-library -o "$T/bin/liquid-glass-app-check" \
      "$swift_tokens/Tokens.swift" "$swift_ui/PreviewTarget.swift" "$swift_ui/MarkdownHTML.swift" \
      "$APP_DIR/scripts/liquid-glass-app-check.swift"; then
    "$T/bin/liquid-glass-app-check" | filter || { echo "FAIL  [liquid-glass] liquid-glass-app-check.swift"; status=1; }
  else
    echo "FAIL  [liquid-glass] swiftc liquid-glass-app-check.swift failed"; status=1
  fi
  mkdir -p "$T/liquid-glass-workbench"
  LMUX_STATE_DIR="$T/liquid-glass" LMUX_IGNORE_GHOSTTY_CONFIG=1 LMUX_PANE_COMMAND="$T/sink.sh" \
    "$BIN/lmux-apptest" --liquid-glass 2>/dev/null | filter || phase_failed $?
  LMUX_STATE_DIR="$T/liquid-glass-workbench" LMUX_IGNORE_GHOSTTY_CONFIG=1 LMUX_PANE_COMMAND="$T/sink.sh" \
    "$BIN/lmux-apptest" --liquid-glass-workbench 2>/dev/null | filter || phase_failed $?
  LMUX_STATE_DIR="$T/liquid-glass-workbench" LMUX_IGNORE_GHOSTTY_CONFIG=1 LMUX_PANE_COMMAND="$T/sink.sh" \
    "$BIN/lmux-apptest" --liquid-glass-restore 2>/dev/null | filter || phase_failed $?
  run_liquid_glass_telemetry_suite
  run_statusline_suite
}
if [ "${1:-}" = "--liquid-glass-workbench" ]; then
  mkdir -p "$T/liquid-glass-workbench"
  LMUX_STATE_DIR="$T/liquid-glass-workbench" LMUX_IGNORE_GHOSTTY_CONFIG=1 LMUX_PANE_COMMAND="$T/sink.sh" \
    "$BIN/lmux-apptest" --liquid-glass-workbench 2>/dev/null | filter || phase_failed $?
  exit $status
fi
if [ "${1:-}" = "--liquid-glass-restore" ]; then
  mkdir -p "$T/liquid-glass-workbench"
  LMUX_STATE_DIR="$T/liquid-glass-workbench" LMUX_IGNORE_GHOSTTY_CONFIG=1 LMUX_PANE_COMMAND="$T/sink.sh" \
    "$BIN/lmux-apptest" --liquid-glass-workbench 2>/dev/null | filter || phase_failed $?
  LMUX_STATE_DIR="$T/liquid-glass-workbench" LMUX_IGNORE_GHOSTTY_CONFIG=1 LMUX_PANE_COMMAND="$T/sink.sh" \
    "$BIN/lmux-apptest" --liquid-glass-restore 2>/dev/null | filter || phase_failed $?
  exit $status
fi
if [ "${1:-}" = "--liquid-glass" ]; then
  run_liquid_glass_suite
  for arg in "$@"; do
    if [ "$arg" = "--bell" ]; then
      mkdir -p "$T/bell"
      LMUX_STATE_DIR="$T/bell" LMUX_PANE_COMMAND="$T/sink.sh" "$BIN/lmux-apptest" --bell 2>/dev/null | filter || status=1
    fi
  done
  leftovers || status=1
  history_unchanged || status=1
  windows_unseen || status=1
  exit $status
fi
if [ "${1:-}" = "--bell" ]; then
  mkdir -p "$T/bell"
  LMUX_STATE_DIR="$T/bell" LMUX_PANE_COMMAND="$T/sink.sh" "$BIN/lmux-apptest" --bell 2>/dev/null | filter || status=1
  leftovers || status=1
  history_unchanged || status=1
  windows_unseen || status=1
  exit $status
fi
run_pane_tabs_suite() {
  mkdir -p "$T/tabs"
  for phase in --pane-tabs --pane-tabs-restore; do
    LMUX_STATE_DIR="$T/tabs" LMUX_IGNORE_GHOSTTY_CONFIG=1 LMUX_PANE_COMMAND="$T/sink.sh" "$BIN/lmux-apptest" $phase 2>/dev/null | filter || status=1
  done
}
if [ "${1:-}" = "--pane-tabs" ]; then
  run_pane_tabs_suite
  for arg in "$@"; do
    if [ "$arg" = "--preview" ]; then run_preview_suite; fi
    if [ "$arg" = "--liquid-glass" ]; then run_liquid_glass_suite; fi
  done
  exit $status
fi

if [ "${1:-}" = "--liquid-glass-telemetry" ]; then
  run_liquid_glass_telemetry_suite
  exit $status
fi
if [ "${1:-}" = "--statusline" ]; then
  run_statusline_suite
  exit $status
fi
run_contrast_suite() {
  mkdir -p "$T/contrast"
  LMUX_STATE_DIR="$T/contrast" LMUX_CONTRAST_DIR="$APP_DIR/scripts/contrast" LMUX_PANE_COMMAND="$T/sink.sh" \
    LMUX_IGNORE_GHOSTTY_CONFIG=1 LMUX_CONFIG_FILE="$T/contrast/lmux-config" \
    "$BIN/lmux-apptest" --contrast 2>/dev/null | filter || phase_failed $?
}
if [ "${1:-}" = "--contrast" ]; then
  run_contrast_suite
  if [ "${2:-}" = "--liquid-glass" ]; then
    run_liquid_glass_suite
  fi
  exit $status
fi
run_parity_suite() {
  mkdir -p "$T/parity"
  LMUX_STATE_DIR="$T/parity" LMUX_PANE_COMMAND="$T/sink.sh" \
    LMUX_IGNORE_GHOSTTY_CONFIG=1 LMUX_CONFIG_FILE="$T/parity/lmux-config" \
    "$BIN/lmux-apptest" --parity 2>/dev/null | filter || phase_failed $?
}
if [ "${1:-}" = "--parity" ]; then
  run_parity_suite
  exit $status
fi
run_compat_suite() {
  mkdir -p "$T/compat"
  LMUX_IGNORE_GHOSTTY_CONFIG=1 LMUX_COMPAT_TERMINFO="$APP_DIR/../vendor/ghostty/zig-out/share/terminfo" \
    LMUX_STATE_DIR="$T/compat" "$BIN/lmux-apptest" --compat 2>/dev/null \
    | filter || phase_failed $?
}
if [ "${1:-}" = "--compat" ]; then
  run_compat_suite
  exit $status
fi
run_newuser_suite() {
  mkdir -p "$T/newuser" "$T/xdg"
  LMUX_STATE_DIR="$T/newuser" XDG_CONFIG_HOME="$T/xdg" "$BIN/lmux-apptest" --newuser 2>/dev/null | filter || phase_failed $?
}
if [ "${1:-}" = "--newuser" ]; then
  run_newuser_suite
  exit $status
fi
run_titlebar_suite() {
  mkdir -p "$T/titlebar"
  LMUX_STATE_DIR="$T/titlebar" LMUX_PANE_COMMAND="$T/sink.sh" "$BIN/lmux-apptest" --titlebar 2>/dev/null | filter || phase_failed $?
}
if [ "${1:-}" = "--titlebar" ]; then
  run_titlebar_suite
  exit $status
fi
run_sidebar_suite() {
  mkdir -p "$T/sidebar"
  LMUX_STATE_DIR="$T/sidebar" "$BIN/lmux-apptest" --sidebar 2>/dev/null | filter || phase_failed $?
}
run_zoom_clear_reorder_suite() {
  mkdir -p "$T/zoomclear"
  LMUX_STATE_DIR="$T/zoomclear" LMUX_PANE_COMMAND="$T/sink.sh" "$BIN/lmux-apptest" --zoom-clear-reorder 2>/dev/null | filter || phase_failed $?
}
if [ "${1:-}" = "--sidebar" ]; then
  run_sidebar_suite
  for arg in "$@"; do
    if [ "$arg" = "--sidebar-tabs" ]; then run_sidebar_tabs_suite; fi
    if [ "$arg" = "--liquid-glass" ]; then run_liquid_glass_suite; fi
    if [ "$arg" = "--zoom-clear-reorder" ]; then run_zoom_clear_reorder_suite; fi
  done
  exit $status
fi
if [ "${1:-}" = "--zoom-clear-reorder" ]; then
  run_zoom_clear_reorder_suite
  exit $status
fi
run_inspector_ask_suite() {
  mkdir -p "$T/inspector-ask"
  LMUX_STATE_DIR="$T/inspector-ask" LMUX_IGNORE_GHOSTTY_CONFIG=1 LMUX_PANE_COMMAND="$T/sink.sh" \
    "$BIN/lmux-apptest" --inspector-ask 2>/dev/null | filter || phase_failed $?
}
run_workspace_digest_suite() {
  mkdir -p "$T/workspace-digest"
  LMUX_STATE_DIR="$T/workspace-digest" LMUX_IGNORE_GHOSTTY_CONFIG=1 LMUX_PANE_COMMAND="$T/sink.sh" \
    LMUX_CLAUDE_PROJECTS="$T/workspace-digest/projects" LMUX_CODEX_HOME="$T/workspace-digest/codex" \
    "$BIN/lmux-apptest" --workspace-digest 2>/dev/null | filter || phase_failed $?
}
run_inspector_redaction_suite() {
  mkdir -p "$T/inspector-redaction"
  LMUX_STATE_DIR="$T/inspector-redaction" LMUX_IGNORE_GHOSTTY_CONFIG=1 LMUX_PANE_COMMAND="$T/sink.sh" \
    "$BIN/lmux-apptest" --inspector-redaction 2>/dev/null | filter || phase_failed $?
}
run_inspector_terminal_suite() {
  local case_name state pane_command
  if [ "$#" -eq 0 ]; then set -- reflow ownership directory launch workspace lifecycle collapse launch-focus shortcut-toggle cli-control preview last-tab window close-confirmation cmux; fi
  for case_name in "$@"; do
    state="$(mktemp -d "$T/inspector-terminal.XXXXXX")"
    # Give the central fallback a predictable shell. The headless Inspector selects its shell independently.
    echo 'command = /bin/sh' > "$state/lmux-config"
    pane_command="$T/sink.sh"
    if [ "$case_name" = last-tab ]; then pane_command=""; fi
    LMUX_STATE_DIR="$state" LMUX_IGNORE_GHOSTTY_CONFIG=1 LMUX_PANE_COMMAND="$pane_command" \
      LMUX_CONFIG_FILE="$state/lmux-config" LMUX_TEST_INTEGRATED_SHELL="$T/shell/pane-shell" \
      GHOSTTY_RESOURCES_DIR="$APP_DIR/../vendor/ghostty/zig-out/share/ghostty" \
      "$BIN/lmux-apptest" --inspector-terminal "$case_name" 2>/dev/null | filter || phase_failed $?
  done
}
run_session_command_dock_suite() {
  local case_name state
  if [ "$#" -eq 0 ]; then set -- smoke source-lifecycle source draft copy-fallback handoff-ui inspector-terminal documents-preview layout accessibility dock-focus canvas-material chrome-material; fi
  for case_name in "$@"; do
    state="$(mktemp -d "$T/session-command-dock.XXXXXX")"
    echo 'command = /bin/sh' > "$state/lmux-config"
    LMUX_STATE_DIR="$state" LMUX_IGNORE_GHOSTTY_CONFIG=1 LMUX_PANE_COMMAND="$T/sink.sh" \
      LMUX_CONFIG_FILE="$state/lmux-config" LMUX_TEST_INTEGRATED_SHELL="$T/shell/pane-shell" \
      "$BIN/lmux-apptest" --session-command-dock "$case_name" 2>/dev/null | filter || phase_failed $?
  done
}
if [ "${1:-}" = "--inspector-terminal" ]; then
  run_inspector_terminal_suite "${@:2}"
  windows_unseen || status=1
  exit "$status"
fi
if [ "${1:-}" = "--session-command-dock" ]; then
  run_session_command_dock_suite "${@:2}"
  leftovers || status=1
  history_unchanged || status=1
  windows_unseen || status=1
  exit "$status"
fi
if [ "${1:-}" = "--inspector-ask" ]; then
  run_inspector_ask_suite
  exit $status
fi
if [ "${1:-}" = "--workspace-digest" ]; then
  run_workspace_digest_suite
  leftovers || status=1
  history_unchanged || status=1
  windows_unseen || status=1
  exit "$status"
fi
if [ "${1:-}" = "--inspector-redaction" ]; then
  run_inspector_redaction_suite
  leftovers || status=1
  history_unchanged || status=1
  windows_unseen || status=1
  exit "$status"
fi
run_workspace_digest_suite
run_inspector_redaction_suite
LMUX_IGNORE_GHOSTTY_CONFIG=1 LMUX_PANE_COMMAND="$T/sink.sh" "$BIN/lmux-apptest" 2>/dev/null | filter || phase_failed $?
# Titlebar buttons and ⇧⌘H in the real titled chrome (built off screen, never shown).
mkdir -p "$T/titlebar"
LMUX_STATE_DIR="$T/titlebar" LMUX_PANE_COMMAND="$T/sink.sh" "$BIN/lmux-apptest" --titlebar 2>/dev/null | filter || phase_failed $?
# Sidebar: the row × on hover, ⌘/⇧-click multi-selection, closing idle shells and busy panes.
mkdir -p "$T/sidebar"
LMUX_STATE_DIR="$T/sidebar" "$BIN/lmux-apptest" --sidebar 2>/dev/null | filter || phase_failed $?
run_sidebar_tabs_suite
run_worker_tabs_suite
run_liquid_glass_suite
# Split zoom, manual Clear Status, and sidebar drag-to-reorder.
mkdir -p "$T/zoomclear"
LMUX_STATE_DIR="$T/zoomclear" LMUX_PANE_COMMAND="$T/sink.sh" "$BIN/lmux-apptest" --zoom-clear-reorder 2>/dev/null | filter || phase_failed $?
# Tabs inside a pane (keys, strip, status across tabs, splits, CLI, layout.json), then the relaunch.
mkdir -p "$T/tabs"
for phase in --pane-tabs --pane-tabs-restore; do
  LMUX_STATE_DIR="$T/tabs" LMUX_IGNORE_GHOSTTY_CONFIG=1 LMUX_PANE_COMMAND="$T/sink.sh" "$BIN/lmux-apptest" $phase 2>/dev/null | filter || phase_failed $?
done
# Where a new workspace / split starts (Ghostty's working-directory keys, written to a temp lmux config;
# never the user's Ghostty config), then a relaunch: saved panes keep their directories.
mkdir -p "$T/nwd/state" "$T/nwd/sink"
cat > "$T/nwd/pwd.sh" <<'PWD'
#!/bin/sh
pwd -P > "$LMUX_SINK_DIR/$LMUX_PANE_ID.pwd"
exec /bin/cat > /dev/null
PWD
chmod +x "$T/nwd/pwd.sh"
for phase in --new-workspace-dir --new-workspace-dir-restore; do
  LMUX_STATE_DIR="$T/nwd/state" LMUX_SINK_DIR="$T/nwd/sink" LMUX_PANE_COMMAND="$T/nwd/pwd.sh" \
    LMUX_IGNORE_GHOSTTY_CONFIG=1 LMUX_CONFIG_FILE="$T/nwd/lmux-config" \
    "$BIN/lmux-apptest" $phase 2>/dev/null | filter || phase_failed $?
done
# Settings (themes, font, toggles; lmux's config is $LMUX_CONFIG_FILE) and the cmux import from fixtures.
mkdir -p "$T/settings"
LMUX_STATE_DIR="$T/settings" LMUX_IGNORE_GHOSTTY_CONFIG=1 LMUX_CONFIG_FILE="$T/settings/lmux-config" LMUX_PANE_COMMAND="$T/sink.sh" "$BIN/lmux-apptest" --settings 2>/dev/null | filter || phase_failed $?
# Unattended rows: the breathing reminder (fake clock) and its idle cost.
mkdir -p "$T/attention"
LMUX_STATE_DIR="$T/attention" LMUX_PANE_COMMAND="$T/sink.sh" "$BIN/lmux-apptest" --attention 2>/dev/null | filter || phase_failed $?
# Running rows' subagent count, the bypass / auto badge, the usage-limit wait, the quiet hint (fake clock).
mkdir -p "$T/extras"
LMUX_STATE_DIR="$T/extras" LMUX_PANE_COMMAND="$T/sink.sh" "$BIN/lmux-apptest" --status-extras 2>/dev/null | filter || phase_failed $?
# The bell's notification list.
mkdir -p "$T/bell"
LMUX_STATE_DIR="$T/bell" LMUX_PANE_COMMAND="$T/sink.sh" "$BIN/lmux-apptest" --bell 2>/dev/null | filter || phase_failed $?
# Esc / Ctrl+C stops Claude with no hook: the transcript's interrupt marker turns the row idle.
run_esc_idle
# Any agent's own status (OSC 7501 app=), lmux wait, lmux list --json.
run_agents_suite
# Codex CLI: a fake codex in a pane (real payloads, real lmux-hook), then the restore of that pane.
run_agent_session_suite codex
# Antigravity (agy CLI): safe resume, setup, runtime isolation, UI routing, and restore.
run_agent_session_suite agy
# Security: pane tokens on both sockets, external send off by default, typed commands, transcript
# paths, the state dir, link labels, socket read caps.
mkdir -p "$T/security"
LMUX_STATE_DIR="$T/security" LMUX_PANE_COMMAND="$T/sink.sh" "$BIN/lmux-apptest" --security 2>/dev/null | filter || phase_failed $?
# Right Inspector native Ask panel, CLI/socket flow, context extraction, security refs, focus & shortcuts.
run_inspector_ask_suite
run_inspector_terminal_suite
run_session_command_dock_suite
# Contrast: Claude Code's real output (its dark and light themes) and ls / git / ANSI samples stay
# readable in every theme pair, measured from the renderer's pixels (fixtures: scripts/contrast).
mkdir -p "$T/contrast"
# Hermetic: lmux's defaults only, never the user's Ghostty config (LMUX_CONFIG_FILE is a temp path).
LMUX_STATE_DIR="$T/contrast" LMUX_CONTRAST_DIR="$APP_DIR/scripts/contrast" LMUX_PANE_COMMAND="$T/sink.sh" \
  LMUX_IGNORE_GHOSTTY_CONFIG=1 LMUX_CONFIG_FILE="$T/contrast/lmux-config" \
  "$BIN/lmux-apptest" --contrast 2>/dev/null | filter || phase_failed $?
# Ghostty parity: the scrollback's overlay scroller, link hover and ⌘-click (opening is captured).
run_parity_suite
# 預覽 tab 與 ⌘-click 的開啟選單（beat: md-html-preview）。不讀使用者的 Ghostty 設定（⌘T 沿用目錄的檢查）。
run_preview_suite
# A new user's first days: the README's shortcut table on a real (isolated) zsh, a keybind in the
# "user's" Ghostty config (XDG_CONFIG_HOME on a temp dir), edge cases, cmux leftovers.
run_session_hooks_suite
mkdir -p "$T/newuser" "$T/xdg"
LMUX_STATE_DIR="$T/newuser" XDG_CONFIG_HOME="$T/xdg" "$BIN/lmux-apptest" --newuser 2>/dev/null | filter || phase_failed $?
# Where features meet (restore without hooks, zoom + arrows / attention, undo with an image, Clear
# Status vs pending work, drag + selection change): a real isolated zsh with a fake claude / codex
# first on its PATH (the phase writes them), so a resumed session never starts a real agent.
mkdir -p "$T/regress/state" "$T/regress/fakebin"
( lmux_isolated_shell "$T/regress/shell" "$HOME"
  echo "PATH='$T/regress/fakebin':\$PATH" >> "$T/regress/shell/zdot/.zshrc"
  LMUX_STATE_DIR="$T/regress/state" LMUX_QA_FAKEBIN="$T/regress/fakebin" \
    GHOSTTY_RESOURCES_DIR="$APP_DIR/../vendor/ghostty/zig-out/share/ghostty" \
    "$BIN/lmux-apptest" --regressions 2>/dev/null | filter ) || phase_failed $?
# Quitting by signal (kill, logout) hangs up the panes' processes like ⌘Q: none is orphaned.
swift build --product lmux >/dev/null
mkdir -p "$T/term"
cat > "$T/long.sh" <<'LONG'
#!/bin/sh
echo $$ > "$LMUX_SINK_DIR/long.pid"
exec /bin/sleep 600
LONG
chmod +x "$T/long.sh"
LMUX_STATE_DIR="$T/term" LMUX_PANE_COMMAND="$T/long.sh" "$BIN/lmux" >/dev/null 2>&1 &
APP=$!
for _ in $(seq 50); do [ -s "$T/sink/long.pid" ] && break; sleep 0.1; done
CHILD="$(cat "$T/sink/long.pid" 2>/dev/null || echo)"
kill -TERM $APP 2>/dev/null || true
gone=0
for _ in $(seq 20); do
  if [ -n "$CHILD" ] && ! kill -0 "$CHILD" 2>/dev/null && ! kill -0 $APP 2>/dev/null; then gone=1; break; fi
  sleep 0.1
done
if [ -n "$CHILD" ] && [ $gone = 1 ]; then
  echo "PASS  [lifecycle] SIGTERM quits lmux and its pane's process is gone within 2s"
else
  echo "FAIL  [lifecycle] SIGTERM: pane process ${CHILD:-?} or lmux $APP still running"; status=1
  [ -n "$CHILD" ] && kill "$CHILD" 2>/dev/null; kill -9 $APP 2>/dev/null || true
fi
rm -f "$T/sink/long.pid"
# One lmux per state dir, even when two start at the same moment (Finder double-launch, login
# item + click): the second hands off to the first and exits 0 without restoring the layout,
# so every pane runs once.
cat > "$T/race.sh" <<'RACE'
#!/bin/sh
echo $$ >> "$LMUX_SINK_DIR/race.pids"
exec /bin/sleep 600
RACE
chmod +x "$T/race.sh"
race_ok=0
for round in 1 2 3; do
  rm -rf "$T/race"; mkdir -p "$T/race"; : > "$T/sink/race.pids"
  LMUX_STATE_DIR="$T/race" LMUX_PANE_COMMAND="$T/race.sh" "$BIN/lmux" >/dev/null 2>&1 &
  A=$!
  LMUX_STATE_DIR="$T/race" LMUX_PANE_COMMAND="$T/race.sh" "$BIN/lmux" >/dev/null 2>&1 &
  B=$!
  for _ in $(seq 50); do [ -s "$T/sink/race.pids" ] && break; sleep 0.1; done
  sleep 2
  alive=""; for p in $A $B; do kill -0 $p 2>/dev/null && alive="$alive $p"; done
  panes="$(wc -l < "$T/sink/race.pids" | tr -d ' ')"
  loser_status=x
  for p in $A $B; do
    if ! kill -0 $p 2>/dev/null; then set +e; wait $p; loser_status=$?; set -e; fi
  done
  # A third launch while one runs: hands off and exits 0 right away.
  set +e
  LMUX_STATE_DIR="$T/race" LMUX_PANE_COMMAND="$T/race.sh" "$BIN/lmux" >/dev/null 2>&1
  third=$?
  set -e
  panes_after="$(wc -l < "$T/sink/race.pids" | tr -d ' ')"
  if [ "$(echo $alive | wc -w | tr -d ' ')" = 1 ] && [ "$panes" = 1 ] && [ "$loser_status" = 0 ] && [ "$third" = 0 ] \
     && [ "$panes_after" = 1 ]; then
    race_ok=$((race_ok + 1))
  else
    echo "      race round $round: alive=[$alive] panes=$panes loser_exit=$loser_status third_exit=$third panes_after=$panes_after"
  fi
  for p in $A $B; do kill -TERM $p 2>/dev/null || true; done
  for p in $A $B; do set +e; wait $p 2>/dev/null; set -e; done
  for c in $(cat "$T/sink/race.pids"); do kill "$c" 2>/dev/null || true; done
done
if [ $race_ok = 3 ]; then
  echo "PASS  [single-instance] two lmux started at once: one runs (one pane), the other exits 0 unrestored; a third hands off (3/3)"
else
  echo "FAIL  [single-instance] concurrent launches: $race_ok/3 rounds clean"; status=1
fi
rm -f "$T/sink/race.pids"
run_history_isolation
if [ "${1:-}" = "--quick" ]; then leftovers || status=1; history_unchanged || status=1; windows_unseen || status=1; exit $status; fi
rm -f "$T/sink/"*
# The restore fixture seeds these keys through the hook, so strip any inherited copies.
LMUX_PANE_COMMAND="$T/sink.sh" /usr/bin/env \
  -u ANTHROPIC_CUSTOM_HEADERS -u ANTHROPIC_BASE_URL -u ANTHROPIC_API_KEY -u CLAUDE_CONFIG_DIR_X \
  "$BIN/lmux-apptest" --restore 2>/dev/null | filter || phase_failed $?
# A fresh process (no panes left over from the run above), so its memory is the app's.
mkdir -p "$T/big"
LMUX_STATE_DIR="$T/big" LMUX_IGNORE_GHOSTTY_CONFIG=1 LMUX_PANE_COMMAND="$T/sink.sh" "$BIN/lmux-apptest" --big 2>/dev/null | filter || phase_failed $?
# Idle surfaces release their GPU memory and rebuild it on the next frame (scripts/ghostty.patch),
# under output, resize, zoom, split / close, occlusion, an appearance change and 220 cycles.
run_gpu_idle --gpu-idle
# Clicks the event queue held back (delivered directly, the queued copy later): every one still
# lands once and keeps its ⌘ / ⇧ / ⌥ (they used to come from whatever event was current).
mkdir -p "$T/late-titlebar" "$T/late-sidebar"
LMUX_APPTEST_LATE_COPY=1 LMUX_STATE_DIR="$T/late-titlebar" LMUX_PANE_COMMAND="$T/sink.sh" "$BIN/lmux-apptest" --titlebar 2>/dev/null | filter || phase_failed $?
LMUX_APPTEST_LATE_COPY=1 LMUX_STATE_DIR="$T/late-sidebar" "$BIN/lmux-apptest" --sidebar 2>/dev/null | filter || phase_failed $?
# Key -> pty latency (headless; reported, not asserted against Ghostty).
mkdir -p "$T/lat"
LMUX_STATE_DIR="$T/lat" LMUX_PANE_COMMAND="$T/sink.sh" "$BIN/lmux-apptest" --latency 2>/dev/null | filter || phase_failed $?
# Everyday terminal work off the happy path: real programs (python fixtures, vim, less, top) in the
# isolated shell, wide text, huge output, storms, kitty keys, mouse, pastes, resizes, corrupted state files.
# vim / less / top need xterm-ghostty's terminfo (the test resources dir has themes only).
run_compat_suite
# Terminal output across a relaunch: plain shell panes save it at quit, the next launch shows it
# above the new prompt. Real isolated zsh with Ghostty's shell integration (knows "at a prompt").
mkdir -p "$T/scrollback"
GHOSTTY_RESOURCES_DIR="$APP_DIR/../vendor/ghostty/zig-out/share/ghostty" LMUX_STATE_DIR="$T/scrollback" \
  "$BIN/lmux-apptest" --scrollback 2>/dev/null | filter || phase_failed $?
GHOSTTY_RESOURCES_DIR="$APP_DIR/../vendor/ghostty/zig-out/share/ghostty" LMUX_STATE_DIR="$T/scrollback" \
  "$BIN/lmux-apptest" --scrollback-restore 2>/dev/null | filter || phase_failed $?
if [ "${1:-}" = "--screenshots" ]; then
  mkdir -p "$T/shots"
  # Real shells with shell integration (titles, OSC 7 cwd) need the bundle's resources.
  if [ -d "$APP_DIR/build/lmux.app/Contents/Resources/ghostty/shell-integration" ]; then
    export GHOSTTY_RESOURCES_DIR="$APP_DIR/build/lmux.app/Contents/Resources/ghostty"
  fi
  LMUX_STATE_DIR="$T/shots" "$BIN/lmux-apptest" --screenshots "${2:?dir}" 2>/dev/null | filter
fi
leftovers || status=1
history_unchanged || status=1
windows_unseen || status=1
exit $status
