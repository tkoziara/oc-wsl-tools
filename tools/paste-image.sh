#!/usr/bin/env bash
#
# paste-image — copy an image from the Windows clipboard into WSL.
#
# WHY THIS EXISTS
#   OpenCode 2.0.28 cannot paste images from the Windows clipboard on WSL.
#   Its host clipboard read returns text but not image/png, and the code path
#   falls through to a bare `return` with no error and no log -- so Ctrl+V
#   does nothing at all. Tracked upstream as anomalyco/opencode#49895
#   (still open). Text paste is unaffected.
#
#   This script does the job itself via PowerShell interop, which needs no
#   Linux packages (no xclip / xsel / wl-clipboard required).
#
# USAGE
#   Win+Shift+S to grab a screenshot, then:
#     paste-image                 save it, print the path, copy path to clipboard
#     paste-image --no-copy       save it and print the path only
#     paste-image --print         save it, print the path, and do not copy
#   Then paste the path into the prompt, or reference it with @<path>.
#
# ENVIRONMENT
#   PASTE_IMAGE_DIR   where to save (default: $XDG_DATA_HOME/opencode/images)
#   PASTE_IMAGE_KEEP  how many old images to retain (default: 50)

set -euo pipefail

DEST="${PASTE_IMAGE_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/opencode/images}"
KEEP="${PASTE_IMAGE_KEEP:-50}"
COPY_PATH=1

for arg in "$@"; do
  case "$arg" in
    --no-copy|--print) COPY_PATH=0 ;;
    -h|--help) awk 'NR>1 && /^#/ {sub(/^# ?/,""); print; next} NR>1 {exit}' "$0"; exit 0 ;;
    *) echo "paste-image: unknown option '$arg' (try --help)" >&2; exit 2 ;;
  esac
done

die() { printf 'paste-image: %s\n' "$1" >&2; exit 1; }

command -v powershell.exe >/dev/null 2>&1 \
  || die "powershell.exe not found — this script needs WSL interop (Windows path access)"

mkdir -p "$DEST" || die "cannot create $DEST"

# Pull the clipboard bitmap and emit it as base64 PNG on stdout.
#
# Base64 rather than letting PowerShell write the file itself: that keeps the
# destination path entirely in bash, so it cannot be mangled by WSL path
# translation, and it forces the PNG encoder instead of letting .NET infer a
# format from the file extension.
payload="$(
  powershell.exe -NoProfile -NonInteractive -Command '
    $ErrorActionPreference = "Stop"
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    $img = [System.Windows.Forms.Clipboard]::GetImage()
    if ($null -eq $img) { exit 3 }
    $ms = New-Object System.IO.MemoryStream
    $img.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
    [Convert]::ToBase64String($ms.ToArray())
  ' 2>/dev/null | tr -d '\r\n'
)" && rc=0 || rc=$?

if [ "$rc" -eq 3 ] || [ -z "$payload" ]; then
  die "no image on the Windows clipboard — press Win+Shift+S (or copy an image) and retry"
fi
[ "$rc" -eq 0 ] || die "PowerShell failed (exit $rc) while reading the clipboard"

out="$DEST/clip-$(date +%Y%m%d-%H%M%S)-$$.png"
printf '%s' "$payload" | base64 -d > "$out" 2>/dev/null \
  || { rm -f "$out"; die "base64 decode failed — clipboard payload was not valid image data"; }

# Only trust it if it really is a PNG. Compare the 8-byte signature exactly:
# it contains \r and \n, so a line-oriented grep can never match it.
sig="$(head -c 8 "$out" | od -An -tx1 | tr -d ' \n')"
if [ "$sig" != "89504e470d0a1a0a" ]; then
  rm -f "$out"
  die "decoded data was not a valid PNG (got signature '$sig') — refusing to leave a broken file behind"
fi

# Trim old captures so the directory does not grow without bound.
if [ "$KEEP" -gt 0 ] 2>/dev/null; then
  ls -1t "$DEST"/clip-*.png 2>/dev/null | tail -n +"$((KEEP + 1))" | while read -r old; do
    rm -f "$old"
  done
fi

size=$(stat -c %s "$out" 2>/dev/null || echo '?')
dims=$( { command -v identify >/dev/null 2>&1 && identify -format '%wx%h' "$out" 2>/dev/null; } || true )

if [ "$COPY_PATH" -eq 1 ]; then
  # Text paste works, so hand the user a path they can paste straight in.
  printf '%s' "$out" | clip.exe 2>/dev/null \
    && copied=" (path also copied — paste with Ctrl+V)" \
    || copied=" (could not reach the Windows clipboard; copy the path manually)"
else
  copied=""
fi

printf 'saved %s (%s bytes%s)%s\n' "$out" "$size" "${dims:+, $dims}" "$copied"
printf '%s\n' "$out"
