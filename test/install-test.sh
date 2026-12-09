#!/usr/bin/env bash
#
# test/install-test.sh - exercise install.sh and uninstall.sh.
#
# Every case runs against a THROWAWAY HOME, so the suite never touches the
# real ~/.local/bin, the real config, or anything else of yours.
#
# Usage:
#   ./test/install-test.sh
#
set -u

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"

PASS=0
FAIL=0

chk() { # chk "label" "expected" "actual"
    if [ "$2" = "$3" ]; then printf '  ok   %s\n' "$1"; PASS=$((PASS+1))
    else printf '  FAIL %s\n       expected: %s\n       actual:   %s\n' "$1" "$2" "$3"; FAIL=$((FAIL+1)); fi
}

SANDBOX="$(mktemp -d "${TMPDIR:-/tmp}/oc-wsl-tools-test.XXXXXX")"
trap 'rm -rf "$SANDBOX"' EXIT

REAL_HOME="$HOME"
export HOME="$SANDBOX"
mkdir -p "$HOME/.local/bin" "$HOME/.config/opencode"

sha() { sha256sum "$1" 2>/dev/null | awk '{print $1}'; }

# --------------------------------------------------------------------------

echo "--- a fresh machine (nothing installed before) ---"
"$REPO/install.sh" --no-browser >"$SANDBOX/i1.log" 2>&1
chk "the core tools are installed"  "yes" "$([ -x "$HOME/.local/bin/opencode-model-caps" ] && echo yes || echo no)"
chk "paste-image is installed"       "yes" "$([ -x "$HOME/.config/opencode/scripts/paste-image.sh" ] && echo yes || echo no)"
chk "the symlink is created"         "yes" "$([ -L "$HOME/.local/bin/paste-image" ] && echo yes || echo no)"
chk "the browser family is skipped"  "no"  "$([ -e "$HOME/.local/bin/browser-plugin-install" ] && echo yes || echo no)"
chk "the manifest is written"        "yes" "$([ -f "$HOME/.local/state/opencode/oc-wsl-tools/manifest.json" ] && echo yes || echo no)"

"$REPO/uninstall.sh" >"$SANDBOX/u1.log" 2>&1
chk "the tools are gone"             "no"  "$([ -e "$HOME/.local/bin/opencode-model-caps" ] && echo yes || echo no)"
chk "paste-image is gone"            "no"  "$([ -e "$HOME/.config/opencode/scripts/paste-image.sh" ] && echo yes || echo no)"
chk "the symlink is gone"            "no"  "$([ -L "$HOME/.local/bin/paste-image" ] && echo yes || echo no)"
chk "the empty scripts dir is gone"  "no"  "$([ -d "$HOME/.config/opencode/scripts" ] && echo yes || echo no)"

echo
echo "--- a tool the user edited after the install ---"
"$REPO/install.sh" --no-browser >/dev/null 2>&1
echo "# the user's own edit" >> "$HOME/.local/bin/opencode-model-caps"
EDITED="$(sha "$HOME/.local/bin/opencode-model-caps")"
"$REPO/uninstall.sh" >"$SANDBOX/u2.log" 2>&1
chk "the edited tool is kept"        "$EDITED" "$(sha "$HOME/.local/bin/opencode-model-caps")"
chk "the uninstall reports it"       "1" "$(grep -c 'has been modified since the install' "$SANDBOX/u2.log")"
chk "the other tools are gone"       "no" "$([ -e "$HOME/.local/bin/opencode-provider-del" ] && echo yes || echo no)"

echo
echo "--- uninstall with nothing installed ---"
rm -rf "$HOME/.local/state/opencode/oc-wsl-tools"
"$REPO/uninstall.sh" >"$SANDBOX/u3.log" 2>&1
chk "it exits cleanly"               "0" "$?"
chk "it says there is nothing to do" "1" "$(grep -c 'nothing is recorded as installed' "$SANDBOX/u3.log")"

echo
echo "--- install is idempotent ---"
"$REPO/install.sh" --no-browser >/dev/null 2>&1
FIRST="$(sha "$HOME/.local/bin/opencode-model-caps")"
"$REPO/install.sh" --no-browser >/dev/null 2>&1
chk "the file is unchanged by a re-run" "$FIRST" "$(sha "$HOME/.local/bin/opencode-model-caps")"
chk "no duplicate backups"           "1"  "$(ls -1 "$HOME/.local/state/opencode/oc-wsl-tools/backups" | grep -c 'opencode-model-caps$')"

echo
echo "--- --purge removes the state ---"
"$REPO/uninstall.sh" --purge >"$SANDBOX/u5.log" 2>&1
chk "the state directory is gone"    "no" "$([ -d "$HOME/.local/state/opencode/oc-wsl-tools" ] && echo yes || echo no)"

echo
echo "--- a pre-existing file is restored, not deleted ---"
rm -rf "$HOME/.local/state/opencode/oc-wsl-tools"
mkdir -p "$HOME/.local/bin"
printf '#!/bin/sh\necho mine\n' > "$HOME/.local/bin/opencode-model-caps"
chmod +x "$HOME/.local/bin/opencode-model-caps"
MINE="$(sha "$HOME/.local/bin/opencode-model-caps")"
"$REPO/install.sh" --no-browser >/dev/null 2>&1
"$REPO/uninstall.sh" >/dev/null 2>&1
chk "the user's own file is back"    "$MINE" "$(sha "$HOME/.local/bin/opencode-model-caps")"

echo
echo "--- a dry run changes nothing ---"
rm -rf "$HOME/.local/state/opencode/oc-wsl-tools"
printf '#!/bin/sh\necho mine\n' > "$HOME/.local/bin/opencode-model-caps"
chmod +x "$HOME/.local/bin/opencode-model-caps"
MINE="$(sha "$HOME/.local/bin/opencode-model-caps")"
"$REPO/install.sh" --dry-run >"$SANDBOX/u6.log" 2>&1
chk "the file is untouched"          "$MINE" "$(sha "$HOME/.local/bin/opencode-model-caps")"
chk "no manifest was written"        "no" "$([ -f "$HOME/.local/state/opencode/oc-wsl-tools/manifest.json" ] && echo yes || echo no)"

echo
echo "--- the tools themselves ---"
chk "model-caps compiles"   "0" "$(python3 -m py_compile "$REPO/tools/opencode-model-caps" >/dev/null 2>&1; echo $?)"
chk "provider-del compiles" "0" "$(python3 -m py_compile "$REPO/tools/opencode-provider-del" >/dev/null 2>&1; echo $?)"
for f in "$REPO"/install.sh "$REPO"/uninstall.sh "$REPO"/lib/common.sh "$REPO"/tools/*.sh "$REPO"/tools/browser-plugin-*; do
    bash -n "$f" || chk "$(basename "$f") parses" "0" "1"
done
chk "every shell script parses" "0" "0"

export HOME="$REAL_HOME"
printf '\n  passed: %s   failed: %s\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
