#!/usr/bin/env bash
# Shared helpers for install.sh and uninstall.sh.
#
# Everything here is detection and bookkeeping: the scripts themselves
# stay short, and both of them see the same view of the machine.

# --------------------------------------------------------------------------
# output
# --------------------------------------------------------------------------

if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
    C_RESET=$'\033[0m'; C_OK=$'\033[32m'; C_WARN=$'\033[33m'
    C_ERR=$'\033[31m'; C_HEAD=$'\033[1;36m'
else
    C_RESET=''; C_OK=''; C_WARN=''; C_ERR=''; C_HEAD=''
fi

log()  { printf '%s==>%s %s\n' "$C_HEAD" "$C_RESET" "$*"; }
ok()   { printf '%s  ok%s  %s\n' "$C_OK" "$C_RESET" "$*"; }
warn() { printf '%swarn%s  %s\n' "$C_WARN" "$C_RESET" "$*" >&2; }
err()  { printf '%sfail%s  %s\n' "$C_ERR" "$C_RESET" "$*" >&2; }
die()  { err "$*"; exit 1; }

# --------------------------------------------------------------------------
# well-known locations
# --------------------------------------------------------------------------

STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/opencode"
TOOLS_STATE_DIR="$STATE_DIR/oc-wsl-tools"
BACKUP_DIR="$TOOLS_STATE_DIR/backups"
MANIFEST="$TOOLS_STATE_DIR/manifest.json"

BIN_DIR="$HOME/.local/bin"
SCRIPT_DIR_NAME="scripts"
OPENCODE_CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/opencode"
OPENCODE_SCRIPTS_DIR="$OPENCODE_CONFIG_DIR/$SCRIPT_DIR_NAME"

# The clipboard mirror lives in its own repository, because the clipboard
# problem deserves a write-up of its own. This repo does not ship it; the
# installer only points at it.
CLIPMIRROR_REPO_URL="git@github.com:tkoziara/oc-wsl-clipboard-fix.git"
CLIPMIRROR_REPO_URL_HTTPS="https://github.com/tkoziara/oc-wsl-clipboard-fix.git"

# --------------------------------------------------------------------------
# the tool catalogue
# --------------------------------------------------------------------------
#
# Each entry is "<repo file>|<name on PATH>|<destination>|<needs>"
#
#   needs is a comma-separated list of features a tool depends on:
#     python   python3
#     wsl      WSL interop (powershell.exe / clip.exe)
#     jq       the jq JSON processor
#     opencode the opencode binary
#
# "needs" is informational: a tool whose dependency is missing is still
# installed, because the dependency may be installed later, and the tool
# says so itself when it runs. Only a missing `python3` is fatal, since
# two of the tools cannot even be syntax-checked without it.

TOOL_PASTE_IMAGE="paste-image.sh|paste-image|$OPENCODE_SCRIPTS_DIR/paste-image.sh|wsl"
TOOL_MODEL_CAPS="opencode-model-caps|opencode-model-caps|$BIN_DIR/opencode-model-caps|python,opencode"
TOOL_PROVIDER_DEL="opencode-provider-del|opencode-provider-del|$BIN_DIR/opencode-provider-del|python,opencode"
TOOL_COMPACTION_HELP="opencode-compaction-help|opencode-compaction-help|$BIN_DIR/opencode-compaction-help|"
TOOL_BROWSER_INSTALL="browser-plugin-install|browser-plugin-install|$BIN_DIR/browser-plugin-install|jq"
TOOL_BROWSER_TOKEN="browser-plugin-token|browser-plugin-token|$BIN_DIR/browser-plugin-token|jq"
TOOL_BROWSER_UNINSTALL="browser-plugin-uninstall|browser-plugin-uninstall|$BIN_DIR/browser-plugin-uninstall|jq"

ALL_TOOLS=(
    "$TOOL_PASTE_IMAGE"
    "$TOOL_MODEL_CAPS"
    "$TOOL_PROVIDER_DEL"
    "$TOOL_COMPACTION_HELP"
    "$TOOL_BROWSER_INSTALL"
    "$TOOL_BROWSER_TOKEN"
    "$TOOL_BROWSER_UNINSTALL"
)

# --------------------------------------------------------------------------
# detection
# --------------------------------------------------------------------------

# Is this WSL? WSL_DISTRO_NAME is set by WSL itself; the kernel release
# string is the fallback for older versions.
detect_wsl() {
    [ -n "${WSL_DISTRO_NAME:-}" ] && return 0
    if [ -r /proc/sys/kernel/osrelease ] && \
       grep -qiE 'microsoft|wsl' /proc/sys/kernel/osrelease; then
        return 0
    fi
    return 1
}

# The absolute path to powershell.exe, or empty.
detect_powershell() {
    local cand
    for cand in \
        /mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe \
        /mnt/c/Windows/System32/powershell.exe \
        /mnt/c/Program\ Files/PowerShell/*/pwsh.exe
    do
        [ -x "$cand" ] && { printf '%s' "$cand"; return 0; }
    done
    command -v powershell.exe 2>/dev/null && return 0
    command -v pwsh.exe 2>/dev/null && return 0
    return 1
}

# The Windows clipboard tool, or empty.
detect_clip_exe() {
    local cand
    for cand in /mnt/c/Windows/System32/clip.exe /mnt/c/Windows/System32/clip.com; do
        [ -f "$cand" ] && { printf '%s' "$cand"; return 0; }
    done
    return 1
}

# Is the opencode binary on PATH?
detect_opencode() {
    command -v opencode >/dev/null 2>&1 && return 0
    return 1
}

# Does this tool entry need the given feature?
tool_needs() {
    local needs="$2" want="$3"
    case ",$needs," in
        *",$want,"*) return 0 ;;
    esac
    return 1
}

# Report whether a feature is available.
feature_present() {
    case "$1" in
        python)   command -v python3 >/dev/null 2>&1 ;;
        wsl)      detect_powershell >/dev/null 2>&1 || detect_clip_exe >/dev/null 2>&1 ;;
        jq)       command -v jq >/dev/null 2>&1 ;;
        opencode) detect_opencode ;;
        *)        return 0 ;;
    esac
}

# --------------------------------------------------------------------------
# bookkeeping
# --------------------------------------------------------------------------

# Save a pristine copy of a file we are about to modify. The FIRST copy
# wins, so that re-running install.sh does not overwrite the original
# with an already-modified file.
backup_file() {
    local src="$1" dest="$2"
    mkdir -p "$BACKUP_DIR"
    if [ -e "$dest" ]; then
        ok "$dest is already backed up (kept the original)"
        return 0
    fi
    if [ -f "$src" ]; then
        cp -p "$src" "$dest"
        ok "backed up $src"
    else
        : > "$dest"
        ok "noted that $src does not exist yet"
    fi
}

# Restore a file from its backup. If the backup is empty, the file did
# not exist before and is removed again.
restore_file() {
    local dest="$1" backup="$2"
    [ -e "$backup" ] || return 1
    if [ ! -s "$backup" ]; then
        rm -f "$dest"
        ok "removed $dest (it did not exist before the install)"
        return 0
    fi
    cp -p "$backup" "$dest"
    ok "restored $dest"
    return 0
}

# The checksum of a file, or the empty string if it does not exist.
file_sha256() {
    [ -f "$1" ] || { printf ''; return 0; }
    sha256sum "$1" 2>/dev/null | awk '{print $1}'
}

# A file name derived from a path, used to name the backup copy.
backup_name_for() {
    printf '%s' "$1" | tr '/' '_'
}

# --------------------------------------------------------------------------
# the manifest
# --------------------------------------------------------------------------
#
# A JSON file recording exactly what was installed, so that uninstall.sh
# can undo that and nothing else. python3 is a hard dependency already, so
# the manifest is JSON rather than a hand-parsed text format.

manifest_read() {
    python3 - "$MANIFEST" "$1" <<'PY'
import json, os, sys

path, field = sys.argv[1], sys.argv[2]
try:
    with open(path, encoding="utf-8") as fh:
        data = json.load(fh)
except (OSError, ValueError):
    sys.exit(0)

for entry in data.get("entries", []):
    if entry.get("path") == field:
        print(entry.get("sha256", ""))
        break
PY
}

manifest_add() {
    # manifest_add <path> <kind> <sha256> <backup-file-name>
    python3 - "$MANIFEST" "$1" "$2" "$3" "$4" <<'PY'
import json, os, sys

manifest, path, kind, sha, backup = sys.argv[1:6]
data = {"version": 1, "entries": []}
try:
    with open(manifest, encoding="utf-8") as fh:
        data = json.load(fh)
except (OSError, ValueError):
    pass

entries = [e for e in data.get("entries", []) if e.get("path") != path]
entries.append({"path": path, "kind": kind, "sha256": sha, "backup": backup})
data["entries"] = entries

os.makedirs(os.path.dirname(manifest), exist_ok=True)
tmp = manifest + ".tmp"
with open(tmp, "w", encoding="utf-8") as fh:
    json.dump(data, fh, indent=2)
    fh.write("\n")
os.replace(tmp, manifest)
PY
}

# Print every recorded entry as: <path> <kind> <sha256> <backup>
manifest_entries() {
    python3 - "$MANIFEST" <<'PY'
import json, sys

try:
    with open(sys.argv[1], encoding="utf-8") as fh:
        data = json.load(fh)
except (OSError, ValueError):
    raise SystemExit(0)

for entry in data.get("entries", []):
    print(entry.get("path", ""), entry.get("kind", "file"),
          entry.get("sha256", ""), entry.get("backup", ""), sep="\t")
PY
}
