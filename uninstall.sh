#!/usr/bin/env bash
#
# uninstall.sh - remove the opencode tools installed by install.sh.
#
# It undoes exactly what install.sh recorded, and nothing else:
#   * a tool that was replaced is restored from its pristine copy
#   * a tool that did not exist before is removed
#   * a tool you have EDITED since the install is left alone, and reported
#     - your work is not this script's to delete
#
# Usage:
#   ./uninstall.sh [options]
#
# Options:
#   --purge        also delete the manifest, the backups and the state
#                  directory (the tools' own state is left alone)
#   --keep-state   keep the state directory even with --purge
#   -h, --help     show this help
#
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
. "$HERE/lib/common.sh"

OPT_PURGE=0
OPT_KEEP_STATE=0

usage() {
    sed -n '3,18p' "$0" | sed 's/^# \{0,1\}//'
    exit "${1:-0}"
}

while [ $# -gt 0 ]; do
    case "$1" in
        --purge)      OPT_PURGE=1 ;;
        --keep-state) OPT_KEEP_STATE=1 ;;
        -h|--help)    usage 0 ;;
        *)            die "unknown option: $1 (try --help)" ;;
    esac
    shift
done

if [ ! -f "$MANIFEST" ]; then
    log "nothing is recorded as installed"
    if [ "$OPT_PURGE" = 1 ]; then
        rm -rf "$TOOLS_STATE_DIR"
        ok "removed $TOOLS_STATE_DIR"
    fi
    echo
    log "nothing to do"
    echo
    exit 0
fi

log "removing the installed tools"

REMOVED=0
KEPT=0
RESTORED=0

# Read the manifest into a plain list first: removing files while iterating
# over the manifest would change what is left to read.
ENTRIES=()
while IFS=$'\t' read -r path kind sha backup; do
    [ -n "$path" ] && ENTRIES+=("$path"$'\t'"$kind"$'\t'"$sha"$'\t'"$backup")
done < <(manifest_entries)

for entry in "${ENTRIES[@]}"; do
    IFS=$'\t' read -r path kind sha backup <<< "$entry"

    if [ "$kind" = "symlink" ]; then
        # A symlink we created: remove it, unless it was there before (then
        # restore whatever it pointed at).
        if [ -L "$path" ]; then
            backup_path="$BACKUP_DIR/$backup"
            if [ -s "$backup_path" ]; then
                rm -f "$path"
                ln -s "$(cat "$backup_path")" "$path"
                ok "restored the previous $path"
                RESTORED=$((RESTORED+1))
            else
                rm -f "$path"
                ok "removed $path"
                REMOVED=$((REMOVED+1))
            fi
        elif [ -e "$path" ]; then
            warn "$path is no longer a symlink - left alone"
            KEPT=$((KEPT+1))
        fi
        continue
    fi

    [ -e "$path" ] || continue

    # Has the file been changed since it was installed?
    current="$(file_sha256 "$path")"
    if [ -n "$sha" ] && [ "$current" != "$sha" ]; then
        warn "$path has been modified since the install - left alone"
        KEPT=$((KEPT+1))
        continue
    fi

    backup_path="$BACKUP_DIR/$backup"
    if [ -s "$backup_path" ]; then
        cp -p "$backup_path" "$path"
        ok "restored $path (the version that was there before)"
        RESTORED=$((RESTORED+1))
    else
        rm -f "$path"
        ok "removed $path (it did not exist before the install)"
        REMOVED=$((REMOVED+1))
    fi
done

# --------------------------------------------------------------------------
# cleanup
# --------------------------------------------------------------------------

# An empty directory the installer created is removed too. Only if it is
# empty: a directory that still holds something is not this script's to
# delete.
rmdir "$OPENCODE_SCRIPTS_DIR" 2>/dev/null && ok "removed the empty $OPENCODE_SCRIPTS_DIR"

if [ "$OPT_PURGE" = 1 ]; then
    if [ "$OPT_KEEP_STATE" = 1 ]; then
        rm -f "$MANIFEST"
        rm -rf "$BACKUP_DIR"
        ok "removed the manifest and the backups"
    else
        rm -rf "$TOOLS_STATE_DIR"
        ok "removed $TOOLS_STATE_DIR"
    fi
else
    # Keep the manifest: re-running install.sh then knows what is there.
    rm -f "$MANIFEST"
    ok "removed the manifest (re-run install.sh to install again)"
fi

echo
log "uninstalled"
echo
echo "  removed:  $REMOVED"
echo "  restored: $RESTORED"
[ "$KEPT" -gt 0 ] && echo "  kept:     $KEPT  (modified since the install)"
echo
