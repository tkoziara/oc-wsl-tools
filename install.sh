#!/usr/bin/env bash
#
# install.sh - install the opencode tools for WSL.
#
# What it does:
#   1. installs the tools into ~/.local/bin (paste-image also gets a
#      canonical copy in ~/.config/opencode/scripts)
#   2. records what it installed, so uninstall.sh can undo exactly that
#
# Nothing else is touched. Your opencode configuration is NOT modified:
# the tools that edit it (opencode-model-caps, opencode-provider-del and
# the browser plugin scripts) are tools you run, not things that are run
# for you. That is deliberate.
#
# Usage:
#   ./install.sh [options]
#
# Options:
#   --no-browser       do not install the browser plugin scripts
#   --no-paste-image   do not install paste-image
#   --dry-run          show what would happen, change nothing
#   --uninstall        run uninstall.sh instead
#   -h, --help         show this help
#
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
. "$HERE/lib/common.sh"

OPT_BROWSER=1
OPT_PASTE_IMAGE=1
OPT_DRY_RUN=0

usage() {
    sed -n '3,20p' "$0" | sed 's/^# \{0,1\}//'
    exit "${1:-0}"
}

while [ $# -gt 0 ]; do
    case "$1" in
        --no-browser)     OPT_BROWSER=0 ;;
        --no-paste-image) OPT_PASTE_IMAGE=0 ;;
        --dry-run)        OPT_DRY_RUN=1 ;;
        --uninstall)      exec "$HERE/uninstall.sh" ;;
        -h|--help)        usage 0 ;;
        *)                die "unknown option: $1 (try --help)" ;;
    esac
    shift
done

# --------------------------------------------------------------------------
# 1. preflight
# --------------------------------------------------------------------------

log "checking the environment"

command -v python3 >/dev/null 2>&1 || die "python3 is required but was not found"
ok "python3 ($(python3 -V 2>&1 | awk '{print $2}'))"

if detect_wsl; then
    ok "WSL (${WSL_DISTRO_NAME:-unknown distribution})"
else
    warn "this does not look like WSL."
    warn "paste-image needs the Windows clipboard; the other tools work anywhere."
fi

# Optional dependencies. A missing one does not stop the install: the tool
# says so itself when it runs, and the dependency may well arrive later.
if detect_powershell >/dev/null 2>&1; then
    ok "powershell.exe (Windows interop)"
else
    warn "powershell.exe was not found - paste-image needs the WSL interop"
fi

if command -v jq >/dev/null 2>&1; then
    ok "jq ($(jq --version))"
else
    warn "jq was not found - the browser plugin scripts need it (apt install jq)"
fi

if detect_opencode; then
    ok "opencode ($(opencode --version 2>/dev/null | head -1))"
else
    warn "the opencode binary is not on PATH - the config tools will not work"
fi

# --------------------------------------------------------------------------
# 2. select the tools
# --------------------------------------------------------------------------

SELECTED=()
for entry in "${ALL_TOOLS[@]}"; do
    name="${entry%%|*}"
    case "$name" in
        paste-image.sh)
            [ "$OPT_PASTE_IMAGE" = 1 ] && SELECTED+=("$entry") ;;
        browser-plugin-*)
            [ "$OPT_BROWSER" = 1 ] && SELECTED+=("$entry") ;;
        *)
            SELECTED+=("$entry") ;;
    esac
done

[ "${#SELECTED[@]}" -gt 0 ] || die "every tool was switched off - nothing to do"

# --------------------------------------------------------------------------
# 3. install
# --------------------------------------------------------------------------

log "installing the tools"

mkdir -p "$BIN_DIR" "$OPENCODE_SCRIPTS_DIR"
[ "$OPT_DRY_RUN" = 1 ] || mkdir -p "$BACKUP_DIR"

for entry in "${SELECTED[@]}"; do
    src_name="${entry%%|*}"
    rest="${entry#*|}"
    cmd_name="${rest%%|*}"
    rest="${rest#*|}"
    dest="${rest%%|*}"
    needs="${rest#*|}"

    src="$HERE/tools/$src_name"
    [ -f "$src" ] || die "missing tool file: $src"

    # Report a missing dependency, but install anyway.
    if [ -n "$needs" ]; then
        IFS=',' read -r -a want_list <<< "$needs"
        for want in "${want_list[@]}"; do
            feature_present "$want" || \
                warn "$cmd_name wants '$want', which is not available here"
        done
    fi

    # Back up whatever is there now, but only the FIRST time. A re-run must
    # not overwrite the pristine copy with an already-installed file.
    backup="$BACKUP_DIR/$(backup_name_for "$dest")"
    if [ ! -e "$backup" ]; then
        if [ -e "$dest" ] || [ -L "$dest" ]; then
            if [ "$OPT_DRY_RUN" = 1 ]; then
                ok "would back up the existing $dest"
            else
                cp -p "$dest" "$backup" 2>/dev/null || : > "$backup"
                ok "backed up the existing $dest"
            fi
        else
            [ "$OPT_DRY_RUN" = 1 ] || : > "$backup"
        fi
    fi

    if [ "$OPT_DRY_RUN" = 1 ]; then
        ok "would install $cmd_name -> $dest"
        continue
    fi

    install -m 0755 "$src" "$dest"
    manifest_add "$dest" "file" "$(file_sha256 "$dest")" "$(basename "$backup")"
    ok "$cmd_name -> $dest"
done

# --------------------------------------------------------------------------
# 4. the paste-image symlink
# --------------------------------------------------------------------------

if [ "$OPT_PASTE_IMAGE" = 1 ]; then
    link="$BIN_DIR/paste-image"
    target="$OPENCODE_SCRIPTS_DIR/paste-image.sh"

    link_backup="$BACKUP_DIR/$(backup_name_for "$link")"
    if [ ! -e "$link_backup" ]; then
        if [ -L "$link" ]; then
            if [ "$OPT_DRY_RUN" = 1 ]; then
                ok "would back up the existing $link"
            else
                readlink "$link" > "$link_backup"
            fi
        elif [ -e "$link" ]; then
            if [ "$OPT_DRY_RUN" = 1 ]; then
                ok "would back up the existing $link"
            else
                cp -p "$link" "$link_backup"
            fi
        else
            [ "$OPT_DRY_RUN" = 1 ] || : > "$link_backup"
        fi
    fi

    if [ "$OPT_DRY_RUN" = 1 ]; then
        ok "would link $link -> $target"
    else
        rm -f "$link"
        ln -s "$target" "$link"
        manifest_add "$link" "symlink" "$(file_sha256 "$target")" "$(basename "$link_backup")"
        ok "$link -> $target"
    fi
fi

# --------------------------------------------------------------------------
# 5. the clipboard mirror - pointed at, not shipped
# --------------------------------------------------------------------------

if [ -x "$BIN_DIR/opencode-clipmirror" ]; then
    ok "the clipboard mirror is already installed (opencode-clipmirror)"
elif command -v opencode-clipmirror >/dev/null 2>&1; then
    ok "the clipboard mirror is already on PATH (opencode-clipmirror)"
else
    warn "the clipboard mirror is NOT installed."
    warn "opencode's copy from the TUI does not reliably reach the Windows"
    warn "clipboard without it. It lives in its own repository:"
    warn "    git clone $CLIPMIRROR_REPO_URL"
    warn "    cd oc-wsl-clipboard-fix && ./install.sh"
fi

# --------------------------------------------------------------------------
# 6. done
# --------------------------------------------------------------------------

echo
if [ "$OPT_DRY_RUN" = 1 ]; then
    log "dry run - nothing was changed"
else
    log "installed"
    echo
    echo "  tools:   $(printf '%s ' "${SELECTED[@]}" | tr ' ' '\n' | wc -l) installed"
    echo "  manifest: $MANIFEST"
    echo
    echo "  to see what you have:  ls -1 $BIN_DIR | grep -E 'opencode|paste-image'"
    echo "  to remove everything:  $HERE/uninstall.sh"
fi
echo
