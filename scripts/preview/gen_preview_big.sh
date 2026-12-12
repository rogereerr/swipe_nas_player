#!/bin/bash
# Generate full-size preview sidecars for every video under ROOT.
#
#   bash gen_preview_big.sh "<ROOT>" [FFMPEG] [FFPROBE] [WORKDIR]
#
# For each video, writes <video-dir>/swipe_nas_player预览/<video-name>.jpg at
# up to 1920x1080, and removes any legacy small `<video>.jpg` next to the
# video. Idempotent: existing previews are skipped.
#
# All paths are arguments / environment variables — nothing is hardcoded to a
# particular NAS. Defaults suit a typical Synology static-ffmpeg install.
export LANG=en_US.UTF-8
ROOT="$1"
FFMPEG="${2:-${FFMPEG:-ffmpeg}}"
FFPROBE="${3:-${FFPROBE:-ffprobe}}"
WORK="${4:-${WORKDIR:-$HOME/.swipe-preview}}"
mkdir -p "$WORK" 2>/dev/null || true
TAG=$(printf '%s' "$ROOT" | md5sum | cut -c1-8)
LOG="$WORK/gen_big_${TAG}.log"
: > "$LOG"
echo "START $(date '+%F %T') ROOT=$ROOT FFMPEG=$FFMPEG" >> "$LOG"

ok=0; fail=0; skip=0; deleted=0
while IFS= read -r -d '' f; do
  dir=$(dirname "$f")
  base=$(basename "$f")
  pd="$dir/swipe_nas_player预览"
  out="$pd/$base.jpg"
  if [ -s "$out" ]; then
    skip=$((skip+1)); continue
  fi
  mkdir -p "$pd" 2>/dev/null || true
  dur=$("$FFPROBE" -v error -show_entries format=duration -of csv=p=0 "$f" 2>/dev/null </dev/null)
  case "$dur" in ''|*[!0-9.]*) dur=2 ;; esac
  ss=$(awk -v d="$dur" 'BEGIN{t=d*0.1; if(t>d*0.5)t=d*0.5; if(t<0.5)t=0.5; if(t>15)t=15; printf "%.2f",t}' </dev/null)
  if "$FFMPEG" -nostdin -v error -ss "$ss" -i "$f" -frames:v 1 \
      -vf "scale=1920:1080:force_original_aspect_ratio=decrease" \
      -update 1 -q:v 3 -y "$out" >/dev/null 2>>"$LOG" && [ -s "$out" ]; then
    ok=$((ok+1))
    old="${f}.jpg"
    if [ -s "$old" ]; then
      rm -f "$old" 2>/dev/null && deleted=$((deleted+1))
    fi
    echo "OK $f" >> "$LOG"
  else
    rm -f "$out" 2>/dev/null
    fail=$((fail+1)); echo "FAIL $f" >> "$LOG"
  fi
done < <(find "$ROOT" -type f \( -iname '*.mp4' -o -iname '*.mkv' -o -iname '*.avi' -o -iname '*.mov' -o -iname '*.m4v' -o -iname '*.ts' -o -iname '*.wmv' \) -print0 2>/dev/null)

echo "DONE $(date '+%F %T') ok=$ok skip=$skip fail=$fail deleted_old=$deleted" | tee -a "$LOG"
