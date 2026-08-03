#!/bin/zsh
#
# auto-rename-screenshots — installer
#
# Installs a macOS Shortcut that auto-names new screenshots from their contents,
# and wires up a trigger so it runs automatically. Auto-detects whether your
# screenshot folder is iCloud-synced and picks the reliable trigger for your setup.
#
# Usage:
#   ./install.sh                  # auto-detect the best trigger
#   ./install.sh --watcher        # force the launchd watcher (works everywhere)
#   ./install.sh --folder         # force the native Folder automation (no Full Disk Access)
#   ./install.sh --uninstall      # remove everything this installed
#   ./install.sh --help
#
# Nothing here is hardcoded to any user: all paths derive from $HOME at runtime.

set -euo pipefail

# ---------------------------------------------------------------------------
# Config (neutral, per-user — no personal info)
# ---------------------------------------------------------------------------
SHORTCUT_NAME="Rename Screenshots"
PREFIX="Screenshot"                 # macOS screenshot filename prefix (localized on non-English systems — see README)
LABEL="com.screenshotrenamer.watch" # launchd label (per-user domain, so a static label is fine)

SCRIPT_DIR="${0:A:h}"               # directory this script lives in
XML_SRC="$SCRIPT_DIR/rename-screenshots.xml"
TPL_DIR="$SCRIPT_DIR/templates"

APP="$HOME/Applications/ScreenshotRenamer.app"
APP_EXEC="$APP/Contents/MacOS/ScreenshotRenamer"
WATCHER="$HOME/Library/Scripts/screenshot-rename-watcher.sh"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOGDIR="$HOME/Library/Logs/ScreenshotRenamer"
LOG="$LOGDIR/watcher.log"
ERRLOG="$LOGDIR/watcher.err.log"

# ---------------------------------------------------------------------------
# Pretty output
# ---------------------------------------------------------------------------
if [[ -t 1 ]]; then B=$'\e[1m'; G=$'\e[32m'; Y=$'\e[33m'; R=$'\e[31m'; C=$'\e[36m'; X=$'\e[0m'; else B=""; G=""; Y=""; R=""; C=""; X=""; fi
say()  { print -r -- "${C}▸${X} $*"; }
ok()   { print -r -- "${G}✔${X} $*"; }
warn() { print -r -- "${Y}⚠${X} $*"; }
die()  { print -r -- "${R}✘${X} $*" >&2; exit 1; }
step() { print -r -- "\n${B}$*${X}"; }

MODE="auto"   # auto | watcher | folder
ACTION="install"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --watcher) MODE="watcher"; shift;;
    --folder|--folder-automation) MODE="folder"; shift;;
    --uninstall) ACTION="uninstall"; shift;;
    -h|--help)
      cat <<'USAGE'
auto-rename-screenshots — installer

Usage:
  ./install.sh              Auto-detect the best trigger for your setup
  ./install.sh --watcher    Force the launchd watcher (works everywhere; needs Full Disk Access)
  ./install.sh --folder     Force the native Folder automation (no Full Disk Access)
  ./install.sh --uninstall  Remove everything this installed
  ./install.sh --help       Show this help

All paths derive from $HOME at runtime — nothing is hardcoded to any user.
USAGE
      exit 0;;
    *) die "Unknown option: $1 (try --help)";;
  esac
done

# ---------------------------------------------------------------------------
# Uninstall
# ---------------------------------------------------------------------------
if [[ "$ACTION" == "uninstall" ]]; then
  step "Uninstalling…"
  if launchctl print "gui/$(id -u)/$LABEL" >/dev/null 2>&1; then
    launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
    ok "Stopped launchd watcher"
  fi
  for f in "$PLIST" "$WATCHER"; do [[ -e "$f" ]] && rm -f "$f" && ok "Removed $f"; done
  [[ -d "$APP" ]] && rm -rf "$APP" && ok "Removed $APP"
  [[ -d "$LOGDIR" ]] && rm -rf "$LOGDIR" && ok "Removed logs"
  warn "Left in place (remove by hand if you want): the \"$SHORTCUT_NAME\" shortcut in Shortcuts.app, any Folder automation, and the app's Full Disk Access entry."
  ok "Done."
  exit 0
fi

# ---------------------------------------------------------------------------
# Preflight
# ---------------------------------------------------------------------------
step "Checking your system…"
[[ "$(uname)" == "Darwin" ]] || die "This only runs on macOS."
[[ -f "$XML_SRC" ]] || die "Can't find rename-screenshots.xml next to this script."
command -v shortcuts >/dev/null 2>&1 || die "The 'shortcuts' CLI is missing — needs macOS Monterey or later."

OSVER="$(sw_vers -productVersion)"
OSMAJOR="${OSVER%%.*}"
if (( OSMAJOR < 15 )); then
  warn "macOS $OSVER detected. Apple Intelligence (the AI naming step) needs macOS 15.1+. The shortcut will import but the naming step may not work."
else
  ok "macOS $OSVER"
fi

# ---------------------------------------------------------------------------
# Detect screenshot save location + iCloud sync
# ---------------------------------------------------------------------------
step "Finding where your screenshots are saved…"
RAW_LOC="$(defaults read com.apple.screencapture location 2>/dev/null || true)"
if [[ -z "$RAW_LOC" ]]; then
  WATCH_DIR="$HOME/Desktop"
else
  # expand a leading ~ and resolve to absolute
  WATCH_DIR="${RAW_LOC/#\~/$HOME}"
fi
# normalize (no trailing slash)
WATCH_DIR="${WATCH_DIR%/}"
[[ -d "$WATCH_DIR" ]] || die "Screenshot folder doesn't exist: $WATCH_DIR"
ok "Screenshots save to: $WATCH_DIR"

# Honor a custom screenshot filename prefix (`defaults write com.apple.screencapture name`).
CUSTOM_NAME="$(defaults read com.apple.screencapture name 2>/dev/null || true)"
if [[ -n "$CUSTOM_NAME" ]]; then
  PREFIX="$CUSTOM_NAME"
fi
if [[ "$PREFIX" != "Screenshot" ]]; then
  warn "Your screenshots use a custom prefix \"$PREFIX\". The watcher will match it, but you must ALSO edit the shortcut's \"If … begins with Screenshot\" condition to \"$PREFIX\" or renaming won't trigger."
fi

# iCloud detection: the folder lives under Mobile Documents, OR it's the Desktop
# while Desktop & Documents iCloud sync is on. The mirror dir may not be
# materialized on a fresh login, so also consult the Finder sync preference.
ICLOUD_DESKTOP="$HOME/Library/Mobile Documents/com~apple~CloudDocs/Desktop"
IS_ICLOUD="no"
case "$WATCH_DIR" in
  "$HOME/Library/Mobile Documents/"*) IS_ICLOUD="yes";;
esac
if [[ "$WATCH_DIR" == "$HOME/Desktop" ]]; then
  if [[ -d "$ICLOUD_DESKTOP" ]] \
     || [[ "$(defaults read com.apple.finder FXICloudDriveDesktop 2>/dev/null || echo 0)" == "1" ]]; then
    IS_ICLOUD="yes"
  fi
fi

if [[ "$MODE" == "auto" ]]; then
  if [[ "$IS_ICLOUD" == "yes" ]]; then
    MODE="watcher"
    warn "That folder is iCloud-synced. macOS Folder automations are unreliable on iCloud folders, so I'll use the launchd watcher (needs Full Disk Access)."
  else
    MODE="folder"
    ok "Not iCloud-synced — the simple native Folder automation will work (no Full Disk Access needed)."
  fi
else
  say "Trigger forced to: $MODE"
fi

# ---------------------------------------------------------------------------
# Import the shortcut (sign locally, then open for import)
# ---------------------------------------------------------------------------
step "Importing the \"$SHORTCUT_NAME\" shortcut…"
if shortcuts list 2>/dev/null | grep -qx "$SHORTCUT_NAME"; then
  warn "A shortcut named \"$SHORTCUT_NAME\" already exists. Delete it first if you want the updated version, then re-run. Continuing with the existing one."
else
  TMP_DIR="$(mktemp -d)"
  # `shortcuts sign` picks its parser by file extension and rejects a plain
  # .xml source with a generic "incorrect format" error, even though it's a
  # valid plist — feed it a .wflow-suffixed copy instead.
  TMP_WFLOW="$TMP_DIR/$SHORTCUT_NAME.wflow"
  TMP_SIGNED="$TMP_DIR/$SHORTCUT_NAME.shortcut"
  cp "$XML_SRC" "$TMP_WFLOW"
  if shortcuts sign --mode anyone --input "$TMP_WFLOW" --output "$TMP_SIGNED" 2>/dev/null; then
    open "$TMP_SIGNED"
    ok "Opened the shortcut in Shortcuts.app — click ${B}Add Shortcut${X} to finish importing."
    say "Waiting for you to add it…"
    for _ in {1..60}; do
      shortcuts list 2>/dev/null | grep -qx "$SHORTCUT_NAME" && break
      sleep 1
    done
    if shortcuts list 2>/dev/null | grep -qx "$SHORTCUT_NAME"; then
      ok "Imported."
    else
      warn "Didn't detect it yet — make sure you clicked Add. The rest of the setup will still proceed."
    fi
  else
    die "Signing failed. You can import manually: open '$XML_SRC' after signing, or build it with the Shortcuts Playground plugin."
  fi
fi

# ---------------------------------------------------------------------------
# Trigger setup
# ---------------------------------------------------------------------------
# Context-aware escaping. zsh ${var//pat/repl} is literal (non-regex), so the
# placeholder match is safe; we still must escape the *values* for their target
# format: XML for the plist, double-quoted-shell for the watcher script.
xml_esc() { local s="$1"; s="${s//&/&amp;}"; s="${s//</&lt;}"; s="${s//>/&gt;}"; print -r -- "$s"; }
sh_esc()  { local s="$1"; s="${s//\\/\\\\}"; s="${s//\`/\\\`}"; s="${s//\$/\\\$}"; s="${s//\"/\\\"}"; print -r -- "$s"; }

render_sh() { # watcher script — values go inside double-quoted shell literals
  local c; c="$(<"$1")"
  c="${c//__WATCH_DIR__/$(sh_esc "$WATCH_DIR")}"
  c="${c//__SHORTCUT_NAME__/$(sh_esc "$SHORTCUT_NAME")}"
  c="${c//__PREFIX__/$(sh_esc "$PREFIX")}"
  c="${c//__LOG_FILE__/$(sh_esc "$LOG")}"
  print -r -- "$c" > "$2"
}

render_plist() { # LaunchAgent — values go inside XML <string> elements
  local c; c="$(<"$1")"
  c="${c//__LABEL__/$(xml_esc "$LABEL")}"
  c="${c//__APP_EXEC__/$(xml_esc "$APP_EXEC")}"
  c="${c//__WATCH_DIR__/$(xml_esc "$WATCH_DIR")}"
  c="${c//__LOG_FILE__/$(xml_esc "$LOG")}"
  c="${c//__ERR_FILE__/$(xml_esc "$ERRLOG")}"
  if [[ -n "${EXTRA_WATCH_LINE:-}" ]]; then
    c="${c//__EXTRA_WATCH__/$EXTRA_WATCH_LINE}"   # path inside already XML-escaped
  else
    c="${c//$'\n'__EXTRA_WATCH__/}"               # drop the placeholder line entirely
  fi
  print -r -- "$c" > "$2"
}

if [[ "$MODE" == "watcher" ]]; then
  step "Installing the launchd watcher…"
  mkdir -p "$HOME/Library/Scripts" "$HOME/Library/LaunchAgents" "$LOGDIR" \
           "$APP/Contents/MacOS"

  # App bundle — Full Disk Access can be granted to an .app (but not to /bin/zsh),
  # so the watcher runs inside one.
  cat > "$APP/Contents/Info.plist" <<PLISTEOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleExecutable</key><string>ScreenshotRenamer</string>
	<key>CFBundleIdentifier</key><string>com.screenshotrenamer.app</string>
	<key>CFBundleName</key><string>ScreenshotRenamer</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleVersion</key><string>1.0</string>
	<key>LSUIElement</key><true/>
	<key>LSBackgroundOnly</key><true/>
</dict>
</plist>
PLISTEOF

  printf '#!/bin/zsh\nexec /bin/zsh "%s" "$@"\n' "$WATCHER" > "$APP_EXEC"
  chmod +x "$APP_EXEC"

  # Also watch the iCloud mirror path — that's what actually delivers events for
  # iCloud-synced Desktops. render() injects this (or drops the placeholder line).
  EXTRA_WATCH_LINE=""
  if [[ "$IS_ICLOUD" == "yes" && -d "$ICLOUD_DESKTOP" && "$WATCH_DIR" == "$HOME/Desktop" ]]; then
    EXTRA_WATCH_LINE=$'\t\t<string>'"$(xml_esc "$ICLOUD_DESKTOP")"$'</string>'
  fi

  render_sh "$TPL_DIR/watcher.sh.template" "$WATCHER"
  chmod +x "$WATCHER"
  render_plist "$TPL_DIR/launchagent.plist.template" "$PLIST"

  # (Re)load — bootout is best-effort, but bootstrap must succeed or we'd leave
  # the user with no watcher after the bootout. Retry once for transient races.
  launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
  if ! launchctl bootstrap "gui/$(id -u)" "$PLIST" 2>/dev/null; then
    sleep 1
    launchctl bootstrap "gui/$(id -u)" "$PLIST" 2>/dev/null \
      || die "Couldn't load the launchd watcher. Check $PLIST and $ERRLOG, then re-run ./install.sh --watcher"
  fi
  ok "Watcher installed and loaded."

  step "${B}One manual step — grant Full Disk Access${X}"
  cat <<EOF
  The watcher needs Full Disk Access to read/rename files in $WATCH_DIR.

  1. I'll open the Full Disk Access pane now.
  2. Click ${B}+${X}, press ${B}Cmd+Shift+G${X}, paste:  $APP
     (or navigate to it) and add ${B}ScreenshotRenamer.app${X}.
  3. Make sure its toggle is ${B}ON${X}.
EOF
  open "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles" 2>/dev/null || true

else
  step "Set up the Folder automation (one-time, in the UI)"
  cat <<EOF
  Your screenshot folder isn't iCloud-synced, so the built-in automation works:

  1. Open ${B}Shortcuts.app${X} → ${B}Automation${X} tab → ${B}+${X} → ${B}Folder${X}.
  2. Folder: ${B}$WATCH_DIR${X}
  3. When Any Item Is: ${B}Added${X}  •  ${B}Run Immediately${X}  •  turn ${B}off${X} "Notify When Run".
  4. Action: ${B}Run Shortcut${X} → ${B}$SHORTCUT_NAME${X}. Save.
  5. Make sure the automation's enable toggle is ${B}ON${X}.

  If it ever stops firing, re-run:  ${B}./install.sh --watcher${X}  (the always-reliable mode).
EOF
fi

# ---------------------------------------------------------------------------
# Shared final steps
# ---------------------------------------------------------------------------
step "${B}Enable shell scripts in Shortcuts${X} (required once)"
cat <<EOF
  Shortcuts.app → Settings (Cmd+,) → ${B}Advanced${X} → turn on ${B}Allow Running Scripts${X}.
EOF

step "Optional: sharper names via ChatGPT"
cat <<EOF
  Default is Apple Intelligence (private — nothing leaves your Mac).
  For sharper names, open the shortcut → ${B}Use Model${X} action → pick ${B}ChatGPT${X}.
  Requires the ChatGPT extension in System Settings → Apple Intelligence & Siri (18+, region-dependent).
  Tradeoff: your screenshot is sent to OpenAI on each run.
EOF

step "${G}Setup complete.${X}"
say "Take a screenshot to test. Logs (watcher mode): $LOG"
